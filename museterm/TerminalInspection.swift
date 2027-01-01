import Foundation
import SwiftTerm

/// Only complete, fixed command lines can cross the automatic Return boundary.
enum TerminalInspectionPolicy {
    static let files = ["/etc/os-release", "/etc/hostname", "/etc/hosts", "/etc/issue",
                        "README.md", "README.txt", "CHANGELOG.md", "LICENSE"]
    static let commands = Set(["/bin/df -h", "/bin/df -h /", "/bin/pwd", "/usr/bin/uptime"]
        + files.map { "/usr/bin/head -c 4096 " + $0 })

    static func allows(_ line: String, environment: TerminalEnvironmentKind, rules: String) -> Bool {
        guard environment != .production, commands.contains(line), let name = line.split(separator: " ").first else { return false }
        let short = URL(fileURLWithPath: String(name)).lastPathComponent + line.dropFirst(name.count)
        return SafetyInputAnalyzer.dangerousRule(for: line, customRulesText: rules) == nil &&
            SafetyInputAnalyzer.dangerousRule(for: String(short), customRulesText: rules) == nil
    }

    static func sensitive(_ line: String) -> Bool {
        let lower = line.lowercased()
        return [".env", ".ssh", ".aws", ".kube", ".netrc", "id_rsa", "id_ed25519", "secret", "token",
                "shadow", "passwd", "password", "credential", ".pem", ".key", "printenv", "keychain"]
            .contains(where: lower.contains) || ["env", "set", "export"].contains(lower)
    }

    static func bundled(_ plugin: TerminalPlugin) -> Bool {
        guard plugin.id == "@niuwoai/museterm-termbot", plugin.isBundled,
              let root = Bundle.main.resourceURL else { return false }
        let expected = root.appendingPathComponent("BundledPlugins/@niuwoai__museterm-termbot")
        return plugin.directory.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path
    }
}

/// Only listens between the exact submitted line and its first shell end marker.
/// A screen snapshot can include unrelated commands and misses fast, coalesced output.
final class TerminalInspectionCapture {
    private let command: String
    private let automatic: Bool
    private let requiresStart: Bool
    private let parser = TerminalShellIntegrationParser()
    private var filter = TerminalBellParser()
    private var offset: UInt64 = 0
    private var buffer = Data()
    private var prefix = Data()
    private var filled = false
    private var started = false
    private var submitted = false
    private static let maximumBytes = 32_768
    private static let maximumCharacters = 6_000
    private(set) var result: [String: Any]?

    init(command: String, automatic: Bool, shell: String) {
        self.command = command
        self.automatic = automatic
        requiresStart = shell == "zsh"
    }

    func input(_ bytes: [UInt8], fromTool: Bool) {
        guard result == nil else { return }
        if !filled && fromTool && bytes == Array((command + (automatic ? "\r" : "")).utf8) {
            filled = true
            submitted = automatic
        } else if filled && !submitted && !fromTool && (bytes == [13] || bytes == [10]) {
            submitted = true
        } else {
            cancel()
        }
    }

    func cancel() {
        buffer.removeAll()
        prefix.removeAll()
        result = ["status": "changed"]
    }

    func receive(_ bytes: ArraySlice<UInt8>) {
        guard result == nil, submitted else { return }
        var consumed = 0
        for marker in parser.acceptLocated(bytes, at: offset) {
            let end = Int(marker.endOffset - offset)
            append(bytes.dropFirst(consumed).prefix(end - consumed))
            consumed = end
            switch marker.event {
            case .commandStarted(let text):
                guard !started, text == command else { return cancel() }
                started = true
                buffer.removeAll()
                prefix.removeAll()
                filter = TerminalBellParser()
            case .commandFinished(let status):
                guard started || !requiresStart else { return cancel() }
                return complete(status)
            default: return cancel()
            }
        }
        append(bytes.dropFirst(consumed))
        offset += UInt64(bytes.count)
    }

    private func append(_ bytes: ArraySlice<UInt8>) {
        buffer.append(filter.consume(bytes).visible)
        guard buffer.count > Self.maximumBytes else { return }
        // Keep the header and root filesystem even on hosts with many mounts.
        if prefix.isEmpty { prefix = buffer.prefix(Self.maximumBytes / 2) }
        buffer.removeFirst(buffer.count - Self.maximumBytes / 2)
    }

    private func complete(_ status: Int32) {
        let raw = String(decoding: prefix + buffer, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        let text = TerminalSecretBoundary.redact(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        let shortened = !prefix.isEmpty || text.count > Self.maximumCharacters
        let half = Self.maximumCharacters / 2 - 2
        let output = shortened ? String(text.prefix(half)) + "\n…\n" + String(text.suffix(half)) : text
        result = ["status": "completed", "exitCode": Int(status),
                  "output": output, "truncated": shortened || (command.hasPrefix("/usr/bin/head -c 4096 ") && buffer.count >= 4096)]
        buffer.removeAll()
        prefix.removeAll()
    }
}

@MainActor
final class TerminalInspection {
    let id = UUID().uuidString
    private weak var tab: TerminalSession?
    private weak var workspace: TerminalWorkspace?
    private let generation: UUID
    private let environment: TerminalEnvironmentKind
    private let revision: UUID
    private let identity: OpsIdentity
    private let capture: TerminalInspectionCapture
    private var outcome: [String: Any]?
    private var waiter: CheckedContinuation<[String: Any], Never>?
    private var watchdog: Task<Void, Never>?

    private init(_ line: String, automatic: Bool, workspace: TerminalWorkspace, tab: TerminalSession, identity: OpsIdentity) {
        self.workspace = workspace
        self.tab = tab
        self.identity = identity
        generation = tab.processRunID
        environment = tab.environment
        revision = tab.playbookChannel.inputRevision
        capture = .init(command: line, automatic: automatic, shell: identity.shell)
    }

    private var valid: Bool {
        guard let tab, workspace?.tabs.contains(where: { $0 === tab }) == true,
              case .running = tab.state, tab.processRunID == generation, tab.environment == environment,
              tab.runtimeConnectionIssue == nil, tab.playbookChannel.identity == identity,
              !tab.controller.terminalView.isReplayingHistoricalOutput,
              tab.controller.terminalView.terminalInputStateSnapshot()?.isAlternateBuffer == false else { return false }
        return true
    }

    private var writable: Bool {
        guard let tab else { return false }
        return valid && tab.playbookChannel.ready && tab.playbookChannel.inputRevision == revision &&
            !tab.isPlayingShortcut && !tab.playbookChannel.reserved && outcome == nil
    }

    static func begin(_ params: [String: Any], in workspace: TerminalWorkspace, tab: TerminalSession,
                      session: TerminalPluginSidecarSession,
                      approval: @MainActor (String, String) -> Bool = TerminalPluginFill.confirmInspection) async throws -> [String: Any] {
        guard let line = params["command"] as? String, !line.isEmpty, line.count <= 600,
              let automatic = params["automatic"] as? Bool, session.inspection == nil, tab.inspection == nil,
              params["environment"] as? String == tab.environment.rawValue,
              params["runID"] as? String == tab.processRunID.uuidString,
              params["inputRevision"] as? String == tab.playbookChannel.inputRevision.uuidString,
              tab.playbookAvailable, !tab.isPlayingShortcut,
              tab.controller.terminalView.terminalInputStateSnapshot()?.isAlternateBuffer == false
        else { return ["status": "unavailable"] }
        guard let identity = tab.playbookChannel.identity, !TerminalInspectionPolicy.sensitive(line) else {
            return ["status": "untracked"]
        }
        guard tab.playbookChannel.ready, tab.commandBlocks.last?.commandLifecycleState != .running else {
            return ["status": "unavailable"]
        }

        let watch = TerminalInspection(line, automatic: automatic, workspace: workspace, tab: tab, identity: identity)
        if automatic {
            guard TerminalInspectionPolicy.bundled(session.plugin),
                  TerminalInspectionPolicy.allows(line, environment: tab.environment,
                    rules: workspace.preferences?.customDangerousCommandRules ?? "") else { return ["status": "review"] }
        } else {
            guard try TerminalPluginFill.approvedLine(line, plugin: session.plugin, in: workspace,
                selectedID: tab.id, environment: tab.environment,
                approval: approval) == line else { return ["status": "declined"] }
        }
        guard watch.writable, session.isRunning, session.inspection == nil, tab.inspection == nil,
              tab.playbookAvailable, automatic || workspace.selectedTab === tab else { return ["status": "unavailable"] }
        return try await watch.submit(Array((line + (automatic ? "\r" : "")).utf8), tab: tab, session: session)
    }

    private func submit(_ bytes: [UInt8], tab: TerminalSession, session: TerminalPluginSidecarSession) async throws -> [String: Any] {
        try tab.authorizeAIInput(owner: nil)
        session.inspection = self
        tab.inspection = self
        do {
            if tab.controller.runtimeHandle == nil {
                try tab.controller.sendToolInput(bytes: bytes)
            } else {
                try await writeRuntime(bytes, tab: tab)
            }
        } catch {
            cancel()
            if session.inspection === self { session.inspection = nil }
            throw error
        }
        monitor()
        return ["status": "watching", "id": id]
    }

    private func writeRuntime(_ bytes: [UInt8], tab: TerminalSession) async throws {
        let lease = try tab.runtimeToolInputOwner(requested: nil)
        defer {
            if lease.releaseAfterWrite, tab.aiLease?.owner == lease.owner {
                tab.releaseAIControl(reason: "assistant_filled")
            }
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                try tab.controller.enqueueRuntimeToolInput(bytes, owner: lease.owner,
                    validateWrite: { [weak self] in
                        guard let self, self.writable else { return false }
                        self.tab?.playbookChannel.invalidate()
                        return true
                    },
                    completion: { continuation.resume(with: $0) })
            } catch { continuation.resume(throwing: error) }
        }
    }

    func input(_ bytes: [UInt8], fromTool: Bool) {
        capture.input(bytes, fromTool: fromTool)
        if let result = capture.result { finish(result) }
    }

    func receive(_ bytes: ArraySlice<UInt8>) {
        guard valid else { return cancel() }
        capture.receive(bytes)
        if let result = capture.result { finish(result) }
    }

    private func monitor() {
        guard outcome == nil else { return }
        watchdog = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(180)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self else { return }
                guard valid else { return cancel() }
                if ContinuousClock.now >= deadline { return finish(["status": "timeout"]) }
            }
        }
    }

    func result() async -> [String: Any] {
        if let outcome { return outcome }
        guard waiter == nil else { return ["status": "cancelled"] }
        return await withCheckedContinuation { waiter = $0 }
    }

    func cancel() { finish(["status": "cancelled"]) }

    private func finish(_ result: [String: Any]) {
        guard outcome == nil else { return }
        watchdog?.cancel()
        if tab?.inspection === self { tab?.inspection = nil }
        outcome = result
        waiter?.resume(returning: result)
        waiter = nil
    }
}
