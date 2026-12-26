import Foundation

/// The host applies the user's AGY setting locally. No reminder data goes to the optimizer.
/// Third-party reminder providers still go through the separate attention.hook permission.
enum TerminalAGYReminderPolicy {
    static let pluginID = "@niuwoai/museterm-agy-optimizer"
    static let modeKey = "approval-reminder-mode"

    static func decision(
        context: TerminalAttentionHookEventContext,
        plugins: [TerminalPlugin],
        defaults: UserDefaults = .standard
    ) -> TerminalPluginAttentionHookDecision {
        guard context.isAgent, context.agentKind == .agy, context.attentionKind == .approval,
              context.autoRespondEnabled else { return .allow }
        let providers = plugins.filter { $0.enabled && $0.permissions.contains("agent.auto_respond") }
        guard let provider = TerminalPluginAutoRespondRegistry.selection(for: .agy, plugins: providers),
              provider.plugin.id == pluginID, provider.plugin.attentionHooks.isEmpty,
              provider.plugin.preferences.contains(where: { $0.name == modeKey && $0.kind == .dropdown })
        else { return .allow }

        // Only an explicit user choice can silence reminders, never a manifest-supplied default.
        let stored = defaults.dictionary(forKey: "plugin.preferences.\(pluginID)") ?? [:]
        guard stored["enable-auto-respond"] as? Bool != false else { return .allow }
        switch stored[modeKey] as? String {
        case "suppress": return .suppress
        case "delay", nil: return .delay(milliseconds: TerminalPluginAttentionHook.defaultDelayMilliseconds)
        default: return .allow
        }
    }
}
