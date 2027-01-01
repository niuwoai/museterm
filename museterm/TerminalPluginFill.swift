import AppKit
import Foundation

/// Writes a plugin command into the selected tab. Every non-empty command asks first, including
/// one the risk analyzer calls read-only. Nothing here appends a return.
enum TerminalPluginFill {
    @MainActor
    @discardableResult
    static func apply(
        _ command: String,
        plugin: TerminalPlugin,
        in workspace: TerminalWorkspace,
        selectedID: TerminalSession.ID?,
        environment: TerminalEnvironmentKind?,
        approval: @MainActor (String, String) -> Bool = confirm
    ) throws -> Bool {
        guard let line = try approvedLine(command, plugin: plugin, in: workspace, selectedID: selectedID,
                                          environment: environment, approval: approval) else { return false }
        _ = try workspace.sendToolInput(to: "selected", bytes: Array(line.utf8))
        return true
    }

    @MainActor
    static func approvedLine(
        _ command: String, plugin: TerminalPlugin, in workspace: TerminalWorkspace,
        selectedID: TerminalSession.ID?, environment: TerminalEnvironmentKind?,
        approval: @MainActor (String, String) -> Bool = confirm
    ) throws -> String? {
        guard plugin.permissions.contains("terminal.fill") else {
            throw TerminalPluginError.missingPermission("terminal.fill")
        }
        let line = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, command.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        guard let selectedID, let target = workspace.selectedTab, target.id == selectedID,
              target.environment == environment else {
            throw TerminalPluginError.failed(L10n.string("plugin.fill.blocked"))
        }
        let label = "\(plugin.displayName) → #\(target.shortID) · \(target.environment.rawValue)"
        guard approval(label, line) else { return nil }
        let risk = TerminalCommandRiskAnalyzer.profile(for: line)
        if environment == .production || risk.level == .dangerous {
            guard approval(label, line) else { return nil }
        }
        guard workspace.selectedTab?.id == selectedID, target.environment == environment else {
            throw TerminalPluginError.failed(L10n.string("plugin.fill.blocked"))
        }
        return line
    }

    private static func confirm(label: String, command: String) -> Bool {
        confirm(label: label, command: command, message: "plugin.confirm.message")
    }

    static func confirmInspection(label: String, command: String) -> Bool {
        confirm(label: label, command: command, message: "plugin.confirm.inspection")
    }

    private static func confirm(label: String, command: String, message: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = L10n.string("plugin.confirm.title")
        alert.informativeText = L10n.format(message, label, command)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string("plugin.confirm.action"))
        alert.addButton(withTitle: L10n.string("action.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
