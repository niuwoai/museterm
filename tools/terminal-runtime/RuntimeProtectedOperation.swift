import Darwin
import Foundation

/// Executes a registered template without a shell. The secret payload only
/// reaches the child's stdin; arguments are template-owned, and stdout/stderr
/// are never returned raw.
nonisolated enum RuntimeProtectedOperation {
    static let maximumStandardInputBytes = 16_384
    static let maximumCapturedOutputBytes = 65_536
    static let maximumArgumentBytes = 4_096
    static let maximumArguments = 32
    static let maximumTimeout: TimeInterval = 30

    static func run(_ request: TerminalRuntimeProtectedRequest) -> TerminalRuntimeProtectedResult {
        guard isValid(request) else { return .init(status: .invalid) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: request.executable)
        process.arguments = request.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: request.directory)
        // A fixed, minimal environment avoids inheriting terminal secrets.
        process.environment = [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "HOME": request.directory,
            "LANG": "en_US.UTF-8"
        ]
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        do { try process.run() } catch { return .init(status: .failed) }

        let payload = request.stdinData
        DispatchQueue.global(qos: .utility).async {
            do { try input.fileHandleForWriting.write(contentsOf: payload) }
            catch { /* The child may exit without reading stdin. */ }
            try? input.fileHandleForWriting.close()
        }
        // Drain both pipes concurrently so a chatty child cannot deadlock.
        var captured = Data()
        let captureLock = NSLock()
        let group = DispatchGroup()
        for (handle, isStandardOutput) in [(output.fileHandleForReading, true), (errors.fileHandleForReading, false)] {
            group.enter()
            DispatchQueue.global(qos: .utility).async {
                defer { group.leave() }
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    if isStandardOutput {
                        captureLock.lock()
                        if captured.count < maximumCapturedOutputBytes {
                            captured.append(contentsOf: chunk.prefix(maximumCapturedOutputBytes - captured.count))
                        }
                        captureLock.unlock()
                    }
                }
                try? handle.close()
            }
        }
        let timeoutFlag = LockedFlag()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + request.timeoutSeconds)
        timer.setEventHandler {
            if process.isRunning {
                timeoutFlag.set()
                process.terminate()
                let pid = process.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
                    if process.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
        timer.resume()
        let completed = group.wait(timeout: .now() + request.timeoutSeconds + 2) == .success
        process.waitUntilExit()
        timer.cancel()
        guard completed else { return .init(status: .timedOut) }
        if timeoutFlag.value { return .init(status: .timedOut) }
        if process.terminationReason == .uncaughtSignal || process.terminationStatus != 0 {
            return .init(status: .failed)
        }
        captureLock.lock()
        let standardOutput = captured
        captureLock.unlock()
        guard let fields = request.projectedFields else {
            return .init(status: .succeeded)
        }
        return project(standardOutput, fields: fields)
    }

    private final class LockedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func set() { lock.lock(); flag = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }

    private static func isValid(_ request: TerminalRuntimeProtectedRequest) -> Bool {
        let executable = request.executable
        let directory = request.directory
        let timeout = request.timeoutSeconds
        guard executable.hasPrefix("/"), executable.utf8.count < Int(PATH_MAX),
              directory.hasPrefix("/"), directory.utf8.count < Int(PATH_MAX),
              request.arguments.count <= maximumArguments,
              request.arguments.allSatisfy({ !$0.contains("\0") && $0.utf8.count <= maximumArgumentBytes }),
              request.arguments.reduce(0, { $0 + $1.utf8.count }) <= 16_384,
              !request.stdinData.isEmpty, request.stdinData.count <= maximumStandardInputBytes,
              timeout.isFinite, timeout >= 0.2, timeout <= maximumTimeout,
              FileManager.default.isExecutableFile(atPath: executable) else { return false }
        if let fields = request.projectedFields {
            guard !fields.isEmpty, fields.count <= 16, Set(fields).count == fields.count else { return false }
            guard fields.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 64 }) else { return false }
        }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private static func project(_ data: Data, fields: [String]) -> TerminalRuntimeProtectedResult {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .init(status: .outputRejected)
        }
        var projected: [String: TerminalRuntimeProtectedValue] = [:]
        for field in fields {
            guard let raw = object[field], let value = TerminalRuntimeProtectedValue(json: raw) else {
                return .init(status: .outputRejected)
            }
            projected[field] = value
        }
        return .init(status: .succeeded, fields: projected)
    }
}
