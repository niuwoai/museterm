import Foundation

nonisolated struct MobileLANCommandOutput: Equatable {
    let status: Int32
    let stdout: String
    let stderr: String
    let timedOut: Bool

    var succeeded: Bool { status == 0 && !timedOut }
}

nonisolated protocol MobileLANCommandRunning {
    func run(executable: URL, arguments: [String], timeout: TimeInterval) -> MobileLANCommandOutput
}

nonisolated enum MobileLANChildEnvironment {
    private static let allowedKeys: Set<String> = [
        "PATH", "HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "LC_ALL", "SHELL",
        "WILLDEEP_HOME", "WILLDEEP_CONFIG", "XDG_CONFIG_HOME",
    ]

    static func filtered(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        environment.filter { allowedKeys.contains($0.key) }
    }
}

nonisolated struct MobileLANProcessCommandRunner: MobileLANCommandRunning {
    func run(executable: URL, arguments: [String], timeout: TimeInterval) -> MobileLANCommandOutput {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.environment = MobileLANChildEnvironment.filtered()
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do {
            try process.run()
        } catch {
            return MobileLANCommandOutput(status: -1, stdout: "", stderr: "", timedOut: false)
        }

        let stdout = PipeCapture(outputPipe)
        let stderr = PipeCapture(errorPipe)
        let deadline = DispatchTime.now() + timeout
        guard exited.wait(timeout: deadline) == .success else {
            if process.isRunning { process.terminate() }
            return MobileLANCommandOutput(status: -1, stdout: "", stderr: "", timedOut: true)
        }
        guard let output = stdout.read(by: deadline), let errors = stderr.read(by: deadline) else {
            return MobileLANCommandOutput(status: -1, stdout: "", stderr: "", timedOut: true)
        }
        return MobileLANCommandOutput(status: process.terminationStatus, stdout: output, stderr: errors, timedOut: false)
    }

    private final class PipeCapture: @unchecked Sendable {
        private let done = DispatchSemaphore(value: 0)
        private var data = Data()

        init(_ pipe: Pipe) {
            DispatchQueue.global(qos: .utility).async { [self] in
                let handle = pipe.fileHandleForReading
                // Keep draining to unblock the command, but cap retained output.
                let limit = 256 * 1024
                while let chunk = try? handle.read(upToCount: 4096), !chunk.isEmpty {
                    if data.count < limit { data.append(chunk.prefix(limit - data.count)) }
                }
                done.signal()
            }
        }

        func read(by deadline: DispatchTime) -> String? {
            guard done.wait(timeout: deadline) == .success else { return nil }
            return String(data: data, encoding: .utf8) ?? ""
        }
    }
}

nonisolated struct MobileLANCommandClosureRunner: MobileLANCommandRunning {
    let handler: (URL, [String], TimeInterval) -> MobileLANCommandOutput

    func run(executable: URL, arguments: [String], timeout: TimeInterval) -> MobileLANCommandOutput {
        handler(executable, arguments, timeout)
    }
}

nonisolated struct MobileLANCapabilities: Equatable {
    let protocolVersion: String?
    let serverVersion: String?
    let capabilities: [String]
    let operations: [String]
    let transports: [String]

    static func parse(_ output: String) -> MobileLANCapabilities? {
        guard let data = output.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = root["status"] as? String,
              status == "ok",
              let payload = root["data"] as? [String: Any] else {
            return nil
        }
        return MobileLANCapabilities(
            protocolVersion: payload["protocol_version"] as? String,
            serverVersion: payload["server_version"] as? String,
            capabilities: payload["capabilities"] as? [String] ?? [],
            operations: payload["operations"] as? [String] ?? [],
            transports: payload["transports"] as? [String] ?? []
        )
    }
}

nonisolated struct MobileLANProbe: Equatable {
    nonisolated enum Availability: Equatable {
        case ready
        case missingExecutable
        case unsupportedGateway
        case daemonStopped
        case probeFailed
    }

    nonisolated enum DaemonState: Equatable {
        case running(pid: Int?, address: String?, version: String?)
        case stopped
        case unavailable

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }
    }

    let executablePath: String?
    let executableIdentity: MobileLANExecutableIdentity?
    let version: String?
    let daemon: DaemonState
    let cliSupportsGateway: Bool
    let capabilities: MobileLANCapabilities?
    let availability: Availability

    var isReady: Bool { availability == .ready }
    var canStartDaemon: Bool { cliSupportsGateway && daemon == .stopped && executableIdentity != nil }
}

nonisolated struct MobileLANExecutableIdentity: Equatable {
    let url: URL
    let volume: UInt64
    let inode: UInt64
    let modifiedAt: Date
    let size: UInt64

    init?(url: URL, fileManager: FileManager) {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let volume = attributes[.systemNumber] as? NSNumber,
              let inode = attributes[.systemFileNumber] as? NSNumber,
              let modifiedAt = attributes[.modificationDate] as? Date,
              let size = attributes[.size] as? NSNumber else { return nil }
        self.url = url
        self.volume = volume.uint64Value
        self.inode = inode.uint64Value
        self.modifiedAt = modifiedAt
        self.size = size.uint64Value
    }
}

nonisolated struct MobileLANProbeService {
    let runner: MobileLANCommandRunning
    let fileManager: FileManager
    let searchPaths: [String]

    init(
        runner: MobileLANCommandRunning = MobileLANProcessCommandRunner(),
        fileManager: FileManager = .default,
        searchPaths: [String]? = nil
    ) {
        self.runner = runner
        self.fileManager = fileManager
        self.searchPaths = searchPaths ?? Self.defaultSearchPaths()
    }

    static func defaultSearchPaths() -> [String] {
        var paths: [String] = []
        if let path = ProcessInfo.processInfo.environment["PATH"], !path.isEmpty {
            paths.append(contentsOf: path.split(separator: ":").map(String.init).filter { $0.hasPrefix("/") })
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        paths.append(contentsOf: [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(home)/.cargo/bin",
            "\(home)/bin",
            "\(home)/.local/bin",
            "\(home)/.willdeep/bin",
        ])
        return paths
    }

    /// A user-selected path wins. A directory is interpreted as a container
    /// that holds the `willdeep` binary.
    func resolveExecutable(userPath: String) -> URL? {
        let trimmed = userPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            var candidate = (trimmed as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate, isDirectory: &isDirectory),
               isDirectory.boolValue {
                candidate = (candidate as NSString).appendingPathComponent("willdeep")
            }
            return executableURL(at: candidate)
        }
        return automaticExecutables().first
    }

    private func automaticExecutables() -> [URL] {
        var seen = Set<URL>()
        return searchPaths.compactMap { directory in
            executableURL(at: (directory as NSString).appendingPathComponent("willdeep"))
        }.filter { seen.insert($0.resolvingSymlinksInPath()).inserted }
    }

    private func commandNames(for executable: URL) -> Set<String> {
        let output = runner.run(executable: executable, arguments: ["--help"], timeout: 5)
        return output.succeeded ? Self.parseCommandNames(output.stdout + "\n" + output.stderr) : []
    }

    private func gatewayCandidate(userPath: String, mode: MobileLANAccessMode) -> (URL, Set<String>)? {
        if !userPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return resolveExecutable(userPath: userPath).map { ($0, commandNames(for: $0)) }
        }
        var fallback: (URL, Set<String>)?
        for executable in automaticExecutables() {
            let commands = commandNames(for: executable)
            if commands.contains(mode.rawValue) { return (executable, commands) }
            if fallback == nil { fallback = (executable, commands) }
        }
        return fallback
    }

    /// Read-only probe: `--version`, `--help`, `daemon status` and
    /// `daemon capabilities`. It never starts, stops or upgrades the Daemon,
    /// and never executes a gateway subcommand (older CLIs may treat an
    /// unknown subcommand as a prompt).
    func probe(userPath: String, mode: MobileLANAccessMode = .lan) -> MobileLANProbe {
        guard let (executable, commands) = gatewayCandidate(userPath: userPath, mode: mode) else {
            return MobileLANProbe(
                executablePath: nil,
                executableIdentity: nil,
                version: nil,
                daemon: .unavailable,
                cliSupportsGateway: false,
                capabilities: nil,
                availability: .missingExecutable
            )
        }

        let executableIdentity = MobileLANExecutableIdentity(url: executable, fileManager: fileManager)
        let versionOutput = runner.run(executable: executable, arguments: ["--version"], timeout: 5)
        guard versionOutput.succeeded,
              let version = Self.parseVersion(versionOutput.stdout + "\n" + versionOutput.stderr) else {
            return MobileLANProbe(
                executablePath: executable.path,
                executableIdentity: nil,
                version: nil,
                daemon: .unavailable,
                cliSupportsGateway: false,
                capabilities: nil,
                availability: .probeFailed
            )
        }

        if mode == .internet {
            // mobile-control owns an isolated runtime. The normal daemon's status and
            // capability set are irrelevant and must not gate public pairing.
            let enabled = commands.contains(mode.rawValue)
            return MobileLANProbe(
                executablePath: executable.path,
                executableIdentity: executableIdentity,
                version: version,
                daemon: .unavailable,
                cliSupportsGateway: enabled,
                capabilities: nil,
                availability: enabled ? .ready : .unsupportedGateway
            )
        }
        let daemon = commands.contains("daemon") ? daemonStatus(for: executable) : .unavailable
        var capabilities: MobileLANCapabilities?
        if daemon.isRunning {
            let output = runner.run(executable: executable, arguments: ["daemon", "capabilities"], timeout: 6)
            if output.succeeded { capabilities = MobileLANCapabilities.parse(output.stdout) }
        }

        // The selected binary itself must advertise the subcommand; a newer
        // running Daemon does not prove that an older CLI can launch it safely.
        let supportsGateway = commands.contains(mode.rawValue)
        let daemonSupportsGateway = capabilities?.operations.contains("session.create_registered") ?? false

        let availability: MobileLANProbe.Availability
        if !supportsGateway {
            availability = .unsupportedGateway
        } else if daemon == .stopped {
            availability = .daemonStopped
        } else if capabilities == nil {
            availability = .probeFailed
        } else if !daemonSupportsGateway {
            availability = .unsupportedGateway
        } else {
            availability = .ready
        }

        return MobileLANProbe(
            executablePath: executable.path,
            executableIdentity: executableIdentity,
            version: version,
            daemon: daemon,
            cliSupportsGateway: supportsGateway,
            capabilities: capabilities,
            availability: availability
        )
    }

    /// Called only after the executable advertises mobile-control. Older
    /// gateways can still start but cannot retain phone pairings across restarts.
    func supportsAccessEpoch(at executablePath: String) -> Bool? {
        guard let executable = executableURL(at: executablePath) else { return nil }
        let output = runner.run(executable: executable, arguments: [MobileLANAccessMode.internet.rawValue, "--help"], timeout: 5)
        guard output.succeeded else { return nil }
        return (output.stdout + "\n" + output.stderr).contains(MobileLANProtocol.accessEpochOption)
    }

    /// Run only on explicit user action. Recheck the probed executable and its
    /// current Daemon state before invoking the CLI's lock-protected start.
    func startDaemon(from probe: MobileLANProbe, userPath: String) -> Result<Void, MobileLANGatewayError> {
        let hasOverride = !userPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard probe.canStartDaemon,
              let identity = probe.executableIdentity,
              let path = probe.executablePath,
              let executable = executableURL(at: path),
              hasOverride ? resolveExecutable(userPath: userPath) == executable : automaticExecutables().contains(executable),
              identity == MobileLANExecutableIdentity(url: executable, fileManager: fileManager) else {
            return .failure(.local(.probeFailed))
        }

        switch daemonStatus(for: executable) {
        case .running:
            return .success(())
        case .unavailable:
            return .failure(.local(.probeFailed))
        case .stopped:
            break
        }
        guard identity == MobileLANExecutableIdentity(url: executable, fileManager: fileManager) else {
            return .failure(.local(.probeFailed))
        }
        let result = runner.run(executable: executable, arguments: ["daemon", "start"], timeout: 12)
        return result.succeeded ? .success(()) : .failure(.local(.daemonStartFailed))
    }

    private func daemonStatus(for executable: URL) -> MobileLANProbe.DaemonState {
        Self.parseDaemonStatus(runner.run(executable: executable, arguments: ["daemon", "status"], timeout: 6))
    }

    static func parseVersion(_ output: String) -> String? {
        let firstLine = output.split(whereSeparator: \.isNewline).first.map(String.init) ?? output
        for token in firstLine.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let value = String(token)
            let digits = value.prefix { $0.isNumber }
            guard !digits.isEmpty,
                  value.contains("."),
                  value.first?.isNumber == true else {
                continue
            }
            return value
        }
        return nil
    }

    static func parseCommandNames(_ help: String) -> Set<String> {
        var names = Set<String>()
        var inCommands = false
        // components(separatedBy:) preserves blank lines, which mark the end
        // of the Commands section; String.split omits them by default.
        for line in help.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "Commands:" {
                inCommands = true
                continue
            }
            if inCommands {
                if trimmed.isEmpty { break }
                // Command rows start with two spaces; option rows never enter
                // this section.
                guard line.hasPrefix("  "), !line.hasPrefix("   ") else { continue }
                if let name = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).first {
                    names.insert(String(name))
                }
            }
        }
        return names
    }

    static func parseDaemonStatus(_ output: MobileLANCommandOutput) -> MobileLANProbe.DaemonState {
        guard output.succeeded else { return .unavailable }
        let text = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard output.stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .unavailable }
        if text == "WillDeep Runtime Daemon is stopped." || text == "stopped" {
            return .stopped
        }
        guard text.hasPrefix("running\tpid=") else { return .unavailable }
        return .running(
            pid: firstMatch(in: text, pattern: #"pid=(\d+)"#).flatMap(Int.init),
            address: firstMatch(in: text, pattern: #"address=([^\s]+)"#),
            version: firstMatch(in: text, pattern: #"version=([^\s]+)"#)
        )
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = expression.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let valueRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[valueRange])
    }

    private func executableURL(at path: String) -> URL? {
        guard path.hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, fileManager.isExecutableFile(atPath: url.path) else { return nil }
        return url
    }
}
