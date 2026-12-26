import Foundation
import os

/// Host-owned auto-respond for Agent approval menus. Plugins may only propose; this type alone
/// decides whether the affirmative numbered choice may be sent, and it never lets a plugin choose
/// arbitrary keystrokes.
@MainActor
final class TerminalAgentAutoRespondCoordinator {
    static let shared = TerminalAgentAutoRespondCoordinator()

    private static let logger = Logger(subsystem: "im.some.museterm", category: "agent-auto-respond")
    nonisolated static let ownerPrefix = "plugin-auto-respond"
    nonisolated static let builtInDeniedCommandNeedles: [String] = [
        "release_mac_apps",
        "notarytool",
        "notarize",
        "rm -rf",
        "rm -fr",
        "git push --force",
        "git push -f ",
        "git reset --hard",
        "sudo ",
        "| sh",
        "| bash",
        "curl |",
        "wget |",
    ]

    private let providers: @MainActor () -> [TerminalPlugin]
    private let executable: (TerminalPlugin) -> URL?

    init(
        providers: @escaping @MainActor () -> [TerminalPlugin] = {
            TerminalPluginStore.shared.enabledPlugins(with: "agent.auto_respond")
        },
        executable: @escaping (TerminalPlugin) -> URL? = {
            TerminalPluginRuntime.resolve(for: $0)?.executableURL
        }
    ) {
        self.providers = providers
        self.executable = executable
    }

    private var handledFingerprints: [String: String] = [:]
    private var inFlightKeys = Set<String>()
    private var lastDecisionByTab: [String: String] = [:]

    enum Action: Equatable {
        case ignore(reason: String)
        case skip(reason: String)
        case send(choice: Int, prompt: TerminalAgentApprovalPrompt, fingerprint: String, tabKey: String)
    }

    /// Evaluates a freshly observed approval screen. The caller must re-read the live screen, call
    /// `confirmStillSendable`, then `sendToolInput` itself — this type never writes the PTY.
    func evaluate(
        session: TerminalSession,
        kind: TerminalAgentKind,
        runID: UUID,
        screen: String,
        detection: TerminalAgentScreenDetection,
        preferences: TerminalPreferences
    ) -> Action {
        let tabKey = "\(session.id.uuidString):\(runID.uuidString)"
        guard preferences.agentAutoRespondEnabled else {
            clear(tabKey: tabKey)
            return .ignore(reason: "disabled")
        }
        guard detection.activity == .blocked, detection.blockReason == .approval else {
            clear(tabKey: tabKey)
            return .ignore(reason: "not_approval")
        }
        guard case .localShell = session.launchConfiguration else {
            return .ignore(reason: "not_local")
        }
        // Local shells still carry Mobile Control `runtimeInfo` when the runtime
        // service is enabled. Only attach-only recovered terminals are out of scope.
        guard !session.runtimeAttachOnly else {
            return .ignore(reason: "attach_only")
        }
        if let lease = session.aiLease, !lease.owner.hasPrefix(Self.ownerPrefix) {
            return .ignore(reason: "foreign_lease")
        }
        guard session.fileTransferStatus?.isActive != true,
              session.sessionTunnelStatus?.occupiesTerminal != true,
              !session.isPlayingShortcut else {
            return .ignore(reason: "busy")
        }
        guard let prompt = TerminalAgentScreenRules.parseApprovalPrompt(screen: screen),
              prompt.kind != .file || kind == .agy,
              prompt.selectedIsAffirmative,
              (1...9).contains(prompt.selectedNumber) else {
            return .skip(reason: "unparsed_or_non_affirmative")
        }

        let fingerprint = Self.fingerprint(screen: screen)
        if handledFingerprints[tabKey] == fingerprint {
            return .ignore(reason: "deduped")
        }
        guard inFlightKeys.insert(tabKey).inserted else {
            return .ignore(reason: "in_flight")
        }
        defer { inFlightKeys.remove(tabKey) }

        if let denyReason = Self.hostDenyReason(
            prompt: prompt,
            customDangerousCommandRules: preferences.customDangerousCommandRules,
            customDeniedTools: preferences.agentAutoRespondDeniedTools
        ) {
            handledFingerprints[tabKey] = fingerprint
            lastDecisionByTab[tabKey] = "skip:\(denyReason)"
            Self.logger.info("auto-respond skip kind=\(kind.rawValue, privacy: .public) reason=\(denyReason, privacy: .public)")
            return .skip(reason: denyReason)
        }

        let pluginDecision = askPluginIfPresent(kind: kind, prompt: prompt)
        if pluginDecision == .skip {
            handledFingerprints[tabKey] = fingerprint
            lastDecisionByTab[tabKey] = "skip:plugin"
            return .skip(reason: "plugin_skip")
        }

        // Reserve the fingerprint before the host sends. Local Mobile Control
        // writes are acknowledged asynchronously; without this, the next 1s
        // sample can double-fire while the first write is still in flight.
        handledFingerprints[tabKey] = fingerprint
        lastDecisionByTab[tabKey] = "pending:\(prompt.kind.rawValue)"
        return .send(
            choice: prompt.selectedNumber,
            prompt: prompt,
            fingerprint: fingerprint,
            tabKey: tabKey
        )
    }

    func clearPendingSend(tabKey: String) {
        handledFingerprints.removeValue(forKey: tabKey)
        lastDecisionByTab[tabKey] = "failed"
    }

    /// Drops a reserved fingerprint when the live screen changed before send.
    /// Distinct from `clearPendingSend`, which records a write failure.
    func abortPendingSend(tabKey: String) {
        handledFingerprints.removeValue(forKey: tabKey)
        lastDecisionByTab[tabKey] = "aborted"
    }

    /// Confirms the live screen still matches the evaluated approval before the caller sends keys.
    func confirmStillSendable(
        kind: TerminalAgentKind,
        liveScreen: String,
        prompt: TerminalAgentApprovalPrompt
    ) -> Bool {
        guard TerminalAgentScreenRules.detect(kind: kind, screen: liveScreen).blockReason == .approval,
              let livePrompt = TerminalAgentScreenRules.parseApprovalPrompt(screen: liveScreen),
              livePrompt.selectedIsAffirmative,
              livePrompt == prompt else {
            return false
        }
        return true
    }

    func markSent(tabKey: String, fingerprint: String, prompt: TerminalAgentApprovalPrompt) {
        handledFingerprints[tabKey] = fingerprint
        lastDecisionByTab[tabKey] = "sent:\(prompt.kind.rawValue)"
        Self.logger.info(
            "auto-respond sent approval=\(prompt.kind.rawValue, privacy: .public) choice=\(prompt.selectedNumber, privacy: .public)"
        )
    }

    func markSendFailed(reason: String) {
        Self.logger.error("auto-respond send failed: \(reason, privacy: .public)")
    }

    func lastDecisionSummary(for tabKey: String) -> String? {
        lastDecisionByTab[tabKey]
    }

    /// Pure host policy used by tests and by the coordinator before any plugin is consulted.
    nonisolated static func hostDenyReason(
        prompt: TerminalAgentApprovalPrompt,
        customDangerousCommandRules: String,
        customDeniedTools: String
    ) -> String? {
        switch prompt.kind {
        case .command:
            let normalized = prompt.subject.lowercased()
            if builtInDeniedCommandNeedles.contains(where: { normalized.contains($0) }) {
                return "builtin_denylist"
            }
            let risk = TerminalCommandRiskAnalyzer.profile(for: prompt.subject)
            if risk.level == .dangerous {
                return "risk_dangerous"
            }
            if SafetyInputAnalyzer.dangerousRule(
                for: prompt.subject,
                customRulesText: customDangerousCommandRules
            ) != nil {
                return "custom_dangerous_rule"
            }
            return nil
        case .tool:
            let denied = deniedToolNeedles(from: customDeniedTools)
            let subject = prompt.subject.lowercased()
            if denied.contains(where: { subject == $0 || subject.hasPrefix($0) || subject.contains($0) }) {
                return "denied_tool"
            }
            return nil
        case .file:
            return nil
        }
    }

    private enum PluginProposal {
        case approve
        case skip
        case absent
    }

    private func askPluginIfPresent(
        kind: TerminalAgentKind,
        prompt: TerminalAgentApprovalPrompt
    ) -> PluginProposal {
        let plugins = providers()
        guard let selection = TerminalPluginAutoRespondRegistry.selection(for: kind, plugins: plugins) else {
            return .absent
        }
        // A selected provider can hold additional denials and user opt-outs. Do not bypass them.
        guard let nodeExecutable = executable(selection.plugin) else {
            Self.logger.error("auto-respond skipped: no runtime for selected approval provider")
            return .skip
        }
        do {
            let result = try TerminalPluginRunner.run(
                .autoRespond(
                    plugin: selection.plugin,
                    provider: selection.provider,
                    kind: kind,
                    approvalKind: prompt.kind,
                    subject: prompt.subject,
                    riskLevel: prompt.kind == .command
                        ? TerminalCommandRiskAnalyzer.profile(for: prompt.subject).level.rawValue
                        : "unknown",
                    selectedNumber: prompt.selectedNumber
                ),
                nodeExecutable: nodeExecutable,
                sandbox: true
            )
            guard case .autoRespond(let decision) = result else { return .skip }
            return decision == .approve ? .approve : .skip
        } catch {
            Self.logger.error("auto-respond plugin failed: \(error.localizedDescription, privacy: .private)")
            // Fail closed when a plugin is installed and enabled but misbehaves.
            return .skip
        }
    }

    private func clear(tabKey: String) {
        handledFingerprints.removeValue(forKey: tabKey)
    }

    nonisolated private static func fingerprint(screen: String) -> String {
        var hasher = Hasher()
        hasher.combine(screen)
        return String(hasher.finalize())
    }

    nonisolated private static func deniedToolNeedles(from text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return nil }
            return trimmed
        }
    }
}

nonisolated struct TerminalPluginAutoRespondProvider: Equatable, Sendable {
    let id: String
    let kinds: [TerminalAgentKind]
    let exportName: String
    let priority: Int
}

nonisolated struct TerminalPluginAutoRespondSelection: Equatable {
    let plugin: TerminalPlugin
    let provider: TerminalPluginAutoRespondProvider
}

nonisolated enum TerminalPluginAutoRespondRegistry {
    static func selection(for kind: TerminalAgentKind, plugins: [TerminalPlugin]) -> TerminalPluginAutoRespondSelection? {
        plugins.flatMap { plugin in
            plugin.autoRespondProviders
                .filter { $0.kinds.contains(kind) }
                .map { TerminalPluginAutoRespondSelection(plugin: plugin, provider: $0) }
        }
        .sorted { precedes($0, $1) }
        .first
    }

    private static func precedes(
        _ lhs: TerminalPluginAutoRespondSelection,
        _ rhs: TerminalPluginAutoRespondSelection
    ) -> Bool {
        if lhs.provider.priority != rhs.provider.priority {
            return lhs.provider.priority > rhs.provider.priority
        }
        return lhs.plugin.id < rhs.plugin.id
    }
}

nonisolated enum TerminalPluginAutoRespondDecision: String, Equatable, Sendable {
    case approve
    case skip
}
