import Darwin
import Foundation

/// One private non-interactive SSH channel per scheduled host. No tab, no PTY,
/// no password prompt, no arbitrary playbook or input from another session.
@MainActor
final class OpsScheduledTransport: OpsTransport {
    private let profile: SSHConnectionProfile
    private let allowed: Set<String>
    private let stillApproved: () -> Bool
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let parser = TerminalShellIntegrationParser()
    private var directory: URL?
    private static let maximumOutput = 32_768

    init(profile: SSHConnectionProfile, metrics: [OpsMetric], rules: String,
         stillApproved: @escaping () -> Bool) throws {
        guard Self.supports(profile), !metrics.isEmpty else { throw OpsFailure.invalid }
        guard metrics.allSatisfy({ Self.permitted($0, rules: rules) }) else { throw OpsFailure.rejected }
        self.profile = profile
        self.allowed = Set(metrics.map(\.command))
        self.stillApproved = stillApproved
    }

    static func permitted(_ metric: OpsMetric, rules: String) -> Bool {
        SafetyInputAnalyzer.dangerousRule(for: metric.command, customRulesText: rules) == nil &&
            !TerminalSecretBoundary.rejectsInput(Array(metric.command.utf8))
    }

    static func supports(_ profile: SSHConnectionProfile) -> Bool {
        let routes = [(profile.host, profile.user, profile.port, profile.identityFiles)] +
            profile.jumpHosts.map { ($0.host, $0.user, $0.port, $0.identityFiles) }
        return profile.extraOptions.allSatisfy(TabOpsTransport.supportedOption) &&
            routes.allSatisfy { host, user, port, files in
                !host.isEmpty && (1...65535).contains(port) &&
                (host + user).rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil &&
                !files.contains { $0.rangeOfCharacter(from: .controlCharacters.union(.newlines)) != nil }
            }
    }

    static func configuration(_ source: SSHConnectionProfile) -> String {
        var clean = source
        clean.portForwards = []
        clean.connectionReuseEnabled = false
        clean.startupCommands = []
        // OpenSSH takes the first applicable value. Cover jump hosts too.
        return """
        Host *
          BatchMode yes
          StrictHostKeyChecking yes
          UpdateHostKeys no
          ConnectionAttempts 1
          ConnectTimeout 15
          ClearAllForwardings yes
          ForwardAgent no
          ForwardX11 no
          ControlMaster no
          ControlPath none
          PermitLocalCommand no
          RequestTTY no

        """ + SSHConfigMaterializer.renderConfig(profile: clean)
    }

    func prepare(timeout: Duration) async throws {
        try checkApproval()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("museterm-check-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        directory = dir
        let config = dir.appendingPathComponent("ssh.conf")
        try Self.configuration(profile).write(to: config, atomically: true, encoding: .utf8)
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        process.arguments = ["-T", "-F", config.path, SSHConfigMaterializer.targetAlias(for: profile),
                             "exec /bin/bash --noprofile --norc -s"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard fcntl(output.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK) != -1,
              fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw OpsFailure.invalid }
        try process.run()
        let id = UUID()
        let ready = "builtin printf '\\033]777;MuseTerm;ops=\(id.uuidString),0,\\a'\n"
        let receipt = try await exchange(Data(ready.utf8), id: id, timeout: timeout)
        guard receipt.code == 0, receipt.reading == nil else { throw OpsFailure.unverified }
    }

    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        guard let metric = command.metric, allowed.contains(metric.command),
              command.text == metric.command else { throw OpsFailure.rejected }
        var data = Data(try command.wire().dropLast())
        data.append(10)
        return try await exchange(data, id: command.id, timeout: timeout)
    }

    private func checkApproval() throws {
        try Task.checkCancellation()
        guard stillApproved() else { throw OpsFailure.changed }
    }

    private func exchange(_ data: Data, id: UUID, timeout: Duration) async throws -> OpsReceipt {
        try checkApproval()
        guard process.isRunning else { throw OpsFailure.disconnected }
        let deadline = ContinuousClock.now + timeout
        do { try input.fileHandleForWriting.write(contentsOf: data) }
        catch { throw OpsFailure.disconnected }
        var total = 0
        var bytes = [UInt8](repeating: 0, count: 4096)
        while true {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { throw OpsFailure.timeout }
            let count = Darwin.read(output.fileHandleForReading.fileDescriptor, &bytes, bytes.count)
            if count < 0 && (errno == EAGAIN || errno == EINTR) {
                try await Task.sleep(for: .milliseconds(60))
                continue
            }
            guard count > 0 else { throw OpsFailure.disconnected }
            total += count
            guard total <= Self.maximumOutput else { throw OpsFailure.unverified }
            let events = parser.accept(bytes.prefix(count))
            if events.isEmpty { continue }
            guard events.count == 1, case .playbookStep(let received, let code, let value) = events[0],
                  received == id else { throw OpsFailure.unverified }
            try checkApproval()
            return .init(code: code, reading: value)
        }
    }

    func release() {
        do { try input.fileHandleForWriting.close() }
        catch { NSLog("MuseTerm: scheduled SSH input was already closed") }
        if process.isRunning { process.terminate() }
        if let directory {
            do { try FileManager.default.removeItem(at: directory) }
            catch { NSLog("MuseTerm: could not clean up private SSH check configuration") }
            self.directory = nil
        }
    }
}
