import Foundation
import os

/// Delivery channels that plugins with `attention.hook` may intercept, delay, or suppress.
nonisolated enum TerminalAttentionReminderChannel: String, Codable, CaseIterable, Hashable, Sendable {
    case notification
    case pet
}

/// Declarative action taken by an attention hook when no dynamic JS export is declared.
nonisolated enum TerminalAttentionHookAction: String, Codable, Equatable, Sendable {
    case delay
    case suppress
}

/// Declarative activation condition evaluated natively by the Swift host.
nonisolated enum TerminalAttentionHookCondition: String, Codable, Equatable, Sendable {
    case always
    case autoRespondEnabled = "auto_respond_enabled"
}

/// One attention reminder hook declared in `museterm.attentionHooks` under the `attention.hook` permission.
/// Supports zero-overhead declarative delay/suppress rules as well as optional sandboxed JS export hooks.
nonisolated struct TerminalPluginAttentionHook: Equatable, Sendable {
    static let maximumDelayMilliseconds = 30_000
    static let defaultDelayMilliseconds = 3_000

    let id: String
    let channels: [TerminalAttentionReminderChannel]
    let kinds: [TerminalAgentKind]?
    let attentionKinds: [TerminalAttentionKind]?
    let action: TerminalAttentionHookAction?
    let delayMilliseconds: Int
    let exportName: String?
    let when: TerminalAttentionHookCondition
    let preferenceName: String?
    let priority: Int
}

/// Decision returned for a single reminder channel.
nonisolated enum TerminalPluginAttentionHookDecision: Equatable, Sendable {
    case allow
    case delay(milliseconds: Int)
    case suppress
}

/// Result returned by a dynamic JS `attentionHook` export.
nonisolated struct TerminalPluginAttentionHookResult: Equatable, Sendable {
    let decision: TerminalPluginAttentionHookDecision
    let channels: [TerminalAttentionReminderChannel]?
    let reason: String?
}

/// Sanitized attention metadata passed to declarative matching and JS attention hooks.
/// Never carries terminal bytes, command text, or secrets.
nonisolated struct TerminalAttentionHookEventContext: Equatable, Sendable {
    let tabID: UUID
    let tabTitle: String
    let isAgent: Bool
    let agentKind: TerminalAgentKind?
    let attentionKind: TerminalAttentionKind
    let requiresAnswer: Bool
    let autoRespondEnabled: Bool
    let requestedChannels: [TerminalAttentionReminderChannel]
}

/// Host-owned coordinator that evaluates enabled `attention.hook` plugins to determine whether
/// each reminder channel (`notification`, `pet`) should deliver immediately, wait, or be suppressed.
enum TerminalAttentionHookCoordinator {
    private static let logger = Logger(subsystem: "im.some.museterm", category: "attention-hook")

    struct Candidate: Equatable {
        let plugin: TerminalPlugin
        let hook: TerminalPluginAttentionHook
    }

    /// Selects and orders matching hooks using host-native filters (`channels`, `kinds`,
    /// `attentionKinds`, `when`, and boolean `preference`).
    static func matchingCandidates(
        context: TerminalAttentionHookEventContext,
        plugins: [TerminalPlugin],
        preferenceLookup: (TerminalPlugin, String) -> Bool = TerminalAgentKeyRemapCoordinator.defaultBooleanPreference
    ) -> [Candidate] {
        let requested = Set(context.requestedChannels)
        guard !requested.isEmpty else { return [] }

        return plugins
            .filter { $0.enabled && $0.permissions.contains("attention.hook") }
            .flatMap { plugin in
                plugin.attentionHooks.compactMap { hook -> Candidate? in
                    guard !requested.isDisjoint(with: hook.channels) else { return nil }
                    if hook.when == .autoRespondEnabled && !context.autoRespondEnabled {
                        return nil
                    }
                    if let kinds = hook.kinds {
                        guard let agentKind = context.agentKind, kinds.contains(agentKind) else { return nil }
                    }
                    if let attentionKinds = hook.attentionKinds, !attentionKinds.contains(context.attentionKind) {
                        return nil
                    }
                    if let preferenceName = hook.preferenceName, !preferenceLookup(plugin, preferenceName) {
                        return nil
                    }
                    return Candidate(plugin: plugin, hook: hook)
                }
            }
            .sorted { lhs, rhs in
                if lhs.hook.priority != rhs.hook.priority {
                    return lhs.hook.priority > rhs.hook.priority
                }
                if lhs.plugin.id != rhs.plugin.id {
                    return lhs.plugin.id < rhs.plugin.id
                }
                return lhs.hook.id < rhs.hook.id
            }
    }

    /// Evaluates matching hooks and returns the combined decision for each requested channel.
    /// Precedence per channel: `.suppress` > max `.delay(ms)` > `.allow`.
    /// Dynamic JS hooks run off the main thread and fail open (`.allow` or declarative fallback) on error.
    static func evaluate(
        context: TerminalAttentionHookEventContext,
        plugins: [TerminalPlugin],
        nodeExecutable: URL? = nil,
        sandbox: Bool = true,
        sandboxContext: TerminalPluginSandbox.Context? = nil,
        preferenceLookup: (TerminalPlugin, String) -> Bool = TerminalAgentKeyRemapCoordinator.defaultBooleanPreference
    ) async -> [TerminalAttentionReminderChannel: TerminalPluginAttentionHookDecision] {
        var decisions: [TerminalAttentionReminderChannel: TerminalPluginAttentionHookDecision] = [:]
        for channel in context.requestedChannels {
            decisions[channel] = .allow
        }

        let candidates = matchingCandidates(
            context: context,
            plugins: plugins,
            preferenceLookup: preferenceLookup
        )
        guard !candidates.isEmpty else { return decisions }

        for candidate in candidates {
            let applicableChannels = candidate.hook.channels.filter { context.requestedChannels.contains($0) }
            guard !applicableChannels.isEmpty else { continue }

            let result: TerminalPluginAttentionHookResult
            if let exportName = candidate.hook.exportName, !exportName.isEmpty {
                result = await evaluateDynamic(
                    candidate: candidate,
                    context: context,
                    applicableChannels: applicableChannels,
                    nodeExecutable: nodeExecutable,
                    sandbox: sandbox,
                    sandboxContext: sandboxContext
                )
            } else {
                result = declarativeResult(for: candidate.hook, applicableChannels: applicableChannels)
            }

            let targetChannels: [TerminalAttentionReminderChannel]
            if let specified = result.channels, !specified.isEmpty {
                let allowed = Set(applicableChannels)
                targetChannels = specified.filter { allowed.contains($0) }
            } else {
                targetChannels = applicableChannels
            }

            for channel in targetChannels {
                decisions[channel] = combine(decisions[channel] ?? .allow, result.decision)
            }
        }

        return decisions
    }

    /// Synchronous evaluation helper for purely declarative hooks (zero subprocess overhead).
    static func evaluateDeclarativeOnly(
        context: TerminalAttentionHookEventContext,
        plugins: [TerminalPlugin],
        preferenceLookup: (TerminalPlugin, String) -> Bool = TerminalAgentKeyRemapCoordinator.defaultBooleanPreference
    ) -> [TerminalAttentionReminderChannel: TerminalPluginAttentionHookDecision] {
        var decisions: [TerminalAttentionReminderChannel: TerminalPluginAttentionHookDecision] = [:]
        for channel in context.requestedChannels {
            decisions[channel] = .allow
        }
        let candidates = matchingCandidates(
            context: context,
            plugins: plugins,
            preferenceLookup: preferenceLookup
        )
        for candidate in candidates where candidate.hook.exportName == nil {
            let applicable = candidate.hook.channels.filter { context.requestedChannels.contains($0) }
            let result = declarativeResult(for: candidate.hook, applicableChannels: applicable)
            for channel in applicable {
                decisions[channel] = combine(decisions[channel] ?? .allow, result.decision)
            }
        }
        return decisions
    }

    private static func declarativeResult(
        for hook: TerminalPluginAttentionHook,
        applicableChannels: [TerminalAttentionReminderChannel]
    ) -> TerminalPluginAttentionHookResult {
        switch hook.action {
        case .suppress:
            return TerminalPluginAttentionHookResult(
                decision: .suppress,
                channels: applicableChannels,
                reason: "declarative_suppress"
            )
        case .delay:
            let clamped = min(max(hook.delayMilliseconds, 0), TerminalPluginAttentionHook.maximumDelayMilliseconds)
            return TerminalPluginAttentionHookResult(
                decision: clamped > 0 ? .delay(milliseconds: clamped) : .allow,
                channels: applicableChannels,
                reason: "declarative_delay"
            )
        case nil:
            return TerminalPluginAttentionHookResult(
                decision: .allow,
                channels: applicableChannels,
                reason: nil
            )
        }
    }

    private static func evaluateDynamic(
        candidate: Candidate,
        context: TerminalAttentionHookEventContext,
        applicableChannels: [TerminalAttentionReminderChannel],
        nodeExecutable: URL?,
        sandbox: Bool,
        sandboxContext: TerminalPluginSandbox.Context?
    ) async -> TerminalPluginAttentionHookResult {
        guard let nodeExecutable else {
            return declarativeResult(for: candidate.hook, applicableChannels: applicableChannels)
        }
        let call = TerminalPluginRunner.Call.attentionHook(
            plugin: candidate.plugin,
            hook: candidate.hook,
            context: context,
            channels: applicableChannels
        )
        return await Task.detached(priority: .userInitiated) {
            do {
                let output = try TerminalPluginRunner.run(
                    call,
                    nodeExecutable: nodeExecutable,
                    sandbox: sandbox,
                    sandboxContext: sandboxContext
                )
                if case .attentionHook(let hookResult) = output {
                    return hookResult
                }
                return declarativeResult(for: candidate.hook, applicableChannels: applicableChannels)
            } catch {
                logger.error(
                    "attention hook plugin=\(candidate.plugin.id, privacy: .public) hook=\(candidate.hook.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"
                )
                // Fail open (or to explicit declarative fallback) so a faulty plugin never silently drops alerts.
                return declarativeResult(for: candidate.hook, applicableChannels: applicableChannels)
            }
        }.value
    }

    static func combine(
        _ lhs: TerminalPluginAttentionHookDecision,
        _ rhs: TerminalPluginAttentionHookDecision
    ) -> TerminalPluginAttentionHookDecision {
        switch (lhs, rhs) {
        case (.suppress, _), (_, .suppress):
            return .suppress
        case let (.delay(a), .delay(b)):
            return .delay(milliseconds: min(max(a, b), TerminalPluginAttentionHook.maximumDelayMilliseconds))
        case let (.delay(ms), .allow), let (.allow, .delay(ms)):
            return ms > 0 ? .delay(milliseconds: min(ms, TerminalPluginAttentionHook.maximumDelayMilliseconds)) : .allow
        case (.allow, .allow):
            return .allow
        }
    }
}
