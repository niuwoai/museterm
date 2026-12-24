import Foundation

/// Lightweight local WillDeep CLI bridge for the Desktop Pet AI chat container.
/// Requires only that `willdeep` is installed locally on this Mac — no QR pairing or mobile gateway setup needed.
/// Mirrors `willdeep-android`'s 1-tab-1-session MuseTerm container by scoping prompts with redacted MuseTerm tab context.
@MainActor
final class PluginWillDeepChatService {
    static let shared = PluginWillDeepChatService()

    struct ProviderProfile: Equatable {
        let name: String
        let provider: String
        let api: String
        let model: String
        let isDefault: Bool
    }

    struct Status {
        let installed: Bool
        let executablePath: String?
        let version: String?
        let profiles: [ProviderProfile]
    }

    struct ChatReply {
        let text: String
        let sessionID: String?
        let profile: String?
        let model: String?
    }

    private var activeProcess: Process?
    private let probeService = MobileLANProbeService()

    private init() {}

    func status() async -> Status {
        let userPath = MobileLANGatewayManager.shared.willdeepPath
        let service = probeService
        return await Task.detached(priority: .userInitiated) {
            guard let exe = service.resolveExecutable(userPath: userPath) else {
                return Status(installed: false, executablePath: nil, version: nil, profiles: [])
            }
            let runner = MobileLANProcessCommandRunner()
            let verOut = runner.run(executable: exe, arguments: ["--version"], timeout: 5)
            let version = verOut.succeeded
                ? (verOut.stdout + "\n" + verOut.stderr).trimmingCharacters(in: .whitespacesAndNewlines)
                : nil
            let provOut = runner.run(executable: exe, arguments: ["provider", "list"], timeout: 6)
            let profiles = provOut.succeeded ? Self.parseProviderList(provOut.stdout) : []
            return Status(
                installed: true,
                executablePath: exe.path,
                version: version,
                profiles: profiles
            )
        }.value
    }

    func cancelActiveChat() {
        if let proc = activeProcess, proc.isRunning {
            proc.terminate()
        }
        activeProcess = nil
    }

    func send(
        message: String,
        tabContextSummary: String,
        workingDirectory: String?,
        profile: String?,
        model: String?,
        sessionID: String?
    ) async throws -> ChatReply {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TerminalPluginError.invalidResponse("Message cannot be empty")
        }

        let userPath = MobileLANGatewayManager.shared.willdeepPath
        guard let exe = probeService.resolveExecutable(userPath: userPath) else {
            throw TerminalPluginError.failed("willdeep is not installed on this Mac")
        }

        cancelActiveChat()

        var args = ["run", "--output", "json", "--max-turns", "8"]
        if let sessionID, !sessionID.isEmpty {
            args += ["--session", sessionID]
        }
        if let profile, !profile.isEmpty {
            args += ["--profile", profile]
        }
        if let model, !model.isEmpty {
            args += ["--model", model]
        }
        if let workingDirectory, !workingDirectory.isEmpty,
           FileManager.default.fileExists(atPath: workingDirectory) {
            args += ["--workspace", workingDirectory]
        }

        let prompt: String
        if tabContextSummary.isEmpty {
            prompt = trimmed
        } else {
            prompt = """
            [MuseTerm Companion Context]
            \(tabContextSummary)
            If you need to inspect or interact with a MuseTerm tab, use the configured museterm MCP tools. Keep replies concise and helpful.

            User message:
            \(trimmed)
            """
        }
        args.append(prompt)

        let proc = Process()
        proc.executableURL = exe
        proc.arguments = args
        proc.environment = MobileLANChildEnvironment.filtered()
        if let workingDirectory, !workingDirectory.isEmpty,
           FileManager.default.fileExists(atPath: workingDirectory) {
            proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
        } else {
            proc.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe
        activeProcess = proc

        let (exitCode, stdoutData, stderrData): (Int32, Data, Data) = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try proc.run()
                } catch {
                    cont.resume(throwing: error)
                    return
                }
                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                cont.resume(returning: (proc.terminationStatus, outData, errData))
            }
        }

        if activeProcess === proc {
            activeProcess = nil
        }

        let stdoutText = String(decoding: stdoutData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let stderrText = String(decoding: stderrData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)

        guard exitCode == 0 else {
            let reason = stderrText.isEmpty ? (stdoutText.isEmpty ? "willdeep exited with code \(exitCode)" : stdoutText) : stderrText
            throw TerminalPluginError.failed(TerminalSecretBoundary.redact(String(reason.prefix(400))))
        }

        return Self.parseRunOutput(stdoutText, requestedProfile: profile, requestedModel: model, fallbackSessionID: sessionID)
    }

    // MARK: - Output Parsers (nonisolated for unit testing)

    nonisolated static func parseProviderList(_ output: String) -> [ProviderProfile] {
        var profiles: [ProviderProfile] = []
        let lines = output.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if trimmed.hasPrefix("NAME ") || trimmed.hasPrefix("NAME\t") || trimmed == "NAME" {
                continue
            }
            if line.hasPrefix(" ") || line.hasPrefix("\t") {
                if trimmed.hasPrefix("model="), !profiles.isEmpty {
                    let model = String(trimmed.dropFirst("model=".count)).trimmingCharacters(in: .whitespaces)
                    let last = profiles.removeLast()
                    profiles.append(ProviderProfile(
                        name: last.name,
                        provider: last.provider,
                        api: last.api,
                        model: model,
                        isDefault: last.isDefault
                    ))
                }
                continue
            }
            let columns = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            guard columns.count >= 2 else { continue }
            let name = columns[0]
            let provider = columns[1]
            let api = columns.count >= 3 ? columns[2] : "auto"
            let isDefault = columns.contains("yes")
            profiles.append(ProviderProfile(
                name: name,
                provider: provider,
                api: api,
                model: "",
                isDefault: isDefault
            ))
        }
        return profiles
    }

    nonisolated static func parseRunOutput(
        _ raw: String,
        requestedProfile: String?,
        requestedModel: String?,
        fallbackSessionID: String?
    ) -> ChatReply {
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let text = extractReplyText(from: obj) ?? raw
            let sessionID = (obj["session_id"] as? String)
                ?? (obj["sessionId"] as? String)
                ?? (obj["data"] as? [String: Any])?["session_id"] as? String
                ?? fallbackSessionID
            return ChatReply(
                text: TerminalSecretBoundary.redact(text.trimmingCharacters(in: .whitespacesAndNewlines)),
                sessionID: sessionID,
                profile: requestedProfile,
                model: (obj["model"] as? String) ?? requestedModel
            )
        }
        return ChatReply(
            text: TerminalSecretBoundary.redact(raw),
            sessionID: fallbackSessionID,
            profile: requestedProfile,
            model: requestedModel
        )
    }

    nonisolated private static func extractReplyText(from obj: [String: Any]) -> String? {
        for key in ["reply", "response", "final_text", "finalText", "output", "text", "content", "message"] {
            if let s = obj[key] as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return s
            }
        }
        if let data = obj["data"] as? [String: Any], let nested = extractReplyText(from: data) {
            return nested
        }
        if let result = obj["result"] as? [String: Any], let nested = extractReplyText(from: result) {
            return nested
        }
        return nil
    }
}
