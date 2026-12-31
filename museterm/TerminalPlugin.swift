import Foundation

/// A preference declared by a plugin. Values stay in the host; plugins never store a secret here.
nonisolated struct TerminalPluginPreference: Equatable, Sendable {
    nonisolated enum Kind: String, Equatable, Sendable {
        case text
        case boolean
        case dropdown
    }

    nonisolated struct Choice: Equatable, Sendable {
        let title: String
        let value: String
    }

    let name: String
    let kind: Kind
    let title: String
    let choices: [Choice]
    let defaultBool: Bool?
    let defaultString: String?

    init(
        name: String,
        kind: Kind,
        title: String,
        choices: [Choice],
        defaultBool: Bool? = nil,
        defaultString: String? = nil
    ) {
        self.name = name
        self.kind = kind
        self.title = title
        self.choices = choices
        self.defaultBool = defaultBool
        self.defaultString = defaultString
    }
}

/// A command declared by a plugin manifest. The palette can show it without running the plugin.
nonisolated struct TerminalPluginCommand: Equatable, Sendable {
    static let maximumPriority = 380

    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let priority: Int
    let exportName: String
}

/// A screen classifier declared by the manifest. The host never calls it until the
/// `agent.screen.read` permission is granted and the runtime classifier is enabled.
nonisolated struct TerminalPluginScreenProvider: Equatable, Sendable {
    let id: String
    let kinds: [TerminalAgentKind]
    let executables: [String]
    let exportName: String
    let ruleVersion: Int
    let priority: Int
}

/// A sidecar panel declared by a plugin manifest. Can render either via MuseTerm's
/// native SwiftUI chat UI (`chat`) or a sandboxed local WebView (`webview`).
/// Pure-WebView panels (`kind == .webview` with empty `exportName`) run without spawning a worker process.
nonisolated struct TerminalPluginSidecarPanel: Identifiable, Equatable, Sendable {
    nonisolated enum Kind: String, Codable, Equatable, Sendable {
        case chat
        case webview
    }

    let id: String
    let title: String
    let symbol: String
    let kind: Kind
    let exportName: String
    let webEntry: String?
    let priority: Int
    var minWidth: Double? = nil
    var defaultWidth: Double? = nil
    var maxWidth: Double? = nil
    /// Whether this sidecar panel appears as a dedicated icon in the right sidebar rail.
    var sidebarEntry: Bool = true

    var isPureWebView: Bool {
        kind == .webview && exportName.isEmpty
    }
}

/// A centered overlay modal surface declared by a plugin manifest (e.g. onboarding guide).
/// Rendered in a sandboxed non-persistent WebView; third-party plugins cannot auto-open.
nonisolated struct TerminalPluginModalSurface: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let webEntry: String
    let width: Double
    let height: Double
    let autoOpenOnFirstLaunch: Bool
    let priority: Int
}

/// A floating desktop stage widget declared by a plugin manifest (e.g. interactive pet companion).
/// Hosted in a transparent click-through NSPanel managed by MuseTerm core.
nonisolated struct TerminalPluginStageWidget: Identifiable, Equatable, Sendable {
    nonisolated enum Corner: String, Codable, Equatable, Sendable {
        case bottomRight
        case bottomLeft
        case topRight
        case topLeft
    }

    let id: String
    let title: String
    let symbol: String
    let webEntry: String
    let defaultCorner: Corner
    let width: Double
    let height: Double
    let priority: Int
}

/// One installed plugin, read from its package.json. `enabled` is the user's switch and defaults to off.
nonisolated struct TerminalPlugin: Identifiable, Equatable, Sendable {
    let id: String
    let directory: URL
    let displayName: String
    let description: String
    let version: String
    let runtime: TerminalPluginRuntimePreference
    let permissions: [String]
    let commands: [TerminalPluginCommand]
    let preferences: [TerminalPluginPreference]
    let screenProviders: [TerminalPluginScreenProvider]
    let autoRespondProviders: [TerminalPluginAutoRespondProvider]
    let keyRemaps: [TerminalPluginKeyRemap]
    let attentionHooks: [TerminalPluginAttentionHook]
    let sidecarPanels: [TerminalPluginSidecarPanel]
    let modalSurfaces: [TerminalPluginModalSurface]
    let stageWidgets: [TerminalPluginStageWidget]
    let defaultEnabled: Bool
    let suggestExport: String?
    let recordingExport: String?
    var enabled: Bool
    var source: String
    /// True after a manifest gained a permission that the user has not confirmed yet.
    var requiresPermissionReview: Bool = false

    var isBundled: Bool {
        source.hasPrefix("bundled:")
    }

    var entryURL: URL {
        directory.appendingPathComponent(entry)
    }

    /// Relative path declared by the manifest. The host never substitutes another file.
    let entry: String

    init(
        id: String,
        directory: URL,
        displayName: String,
        description: String = "",
        version: String,
        runtime: TerminalPluginRuntimePreference = .auto,
        permissions: [String],
        commands: [TerminalPluginCommand],
        preferences: [TerminalPluginPreference],
        screenProviders: [TerminalPluginScreenProvider],
        autoRespondProviders: [TerminalPluginAutoRespondProvider],
        keyRemaps: [TerminalPluginKeyRemap] = [],
        attentionHooks: [TerminalPluginAttentionHook] = [],
        sidecarPanels: [TerminalPluginSidecarPanel] = [],
        modalSurfaces: [TerminalPluginModalSurface] = [],
        stageWidgets: [TerminalPluginStageWidget] = [],
        defaultEnabled: Bool = false,
        suggestExport: String?,
        recordingExport: String?,
        enabled: Bool,
        source: String,
        requiresPermissionReview: Bool = false,
        entry: String
    ) {
        self.id = id
        self.directory = directory
        self.displayName = displayName
        self.description = description
        self.version = version
        self.runtime = runtime
        self.permissions = permissions
        self.commands = commands
        self.preferences = preferences
        self.screenProviders = screenProviders
        self.autoRespondProviders = autoRespondProviders
        self.keyRemaps = keyRemaps
        self.attentionHooks = attentionHooks
        self.sidecarPanels = sidecarPanels
        self.modalSurfaces = modalSurfaces
        self.stageWidgets = stageWidgets
        self.defaultEnabled = defaultEnabled
        self.suggestExport = suggestExport
        self.recordingExport = recordingExport
        self.enabled = enabled
        self.source = source
        self.requiresPermissionReview = requiresPermissionReview
        self.entry = entry
    }
}

/// The result of running one declared export. `fill` never includes a return; the host confirms it first.
nonisolated enum TerminalPluginResult: Equatable, Sendable {
    case message(title: String, body: String?)
    case fill(command: String)
    case openSidecar(panelID: String, width: Double?)
    case closeSidecar(panelID: String)
    case suggestions([(command: String, explanation: String)])
    case screen(TerminalAgentScreenDetection)
    case autoRespond(TerminalPluginAutoRespondDecision)
    case attentionHook(TerminalPluginAttentionHookResult)

    static func == (lhs: TerminalPluginResult, rhs: TerminalPluginResult) -> Bool {
        switch (lhs, rhs) {
        case let (.message(leftTitle, leftBody), .message(rightTitle, rightBody)):
            return leftTitle == rightTitle && leftBody == rightBody
        case let (.fill(left), .fill(right)):
            return left == right
        case let (.openSidecar(leftPanelID, leftWidth), .openSidecar(rightPanelID, rightWidth)):
            return leftPanelID == rightPanelID && leftWidth == rightWidth
        case let (.closeSidecar(leftPanelID), .closeSidecar(rightPanelID)):
            return leftPanelID == rightPanelID
        case let (.suggestions(left), .suggestions(right)):
            return left.map { "\($0.command)\n\($0.explanation)" } == right.map { "\($0.command)\n\($0.explanation)" }
        case let (.screen(left), .screen(right)):
            return left == right
        case let (.autoRespond(left), .autoRespond(right)):
            return left == right
        case let (.attentionHook(left), .attentionHook(right)):
            return left == right
        default:
            return false
        }
    }
}

/// What a plugin is told after a recording has been saved. No bytes, no text, no secret lengths.
nonisolated struct TerminalPluginRecordingEvent: Equatable, Sendable {
    let id: String
    let title: String
    let eventCount: Int
    let durationMilliseconds: Int
    let hasProtectedInput: Bool
    let requiresUserAuthentication: Bool
    let allowsAutomationPlayback: Bool
}

/// Where a command would run. Command exports only receive the first three fields.
nonisolated struct TerminalPluginTabContext: Equatable, Sendable {
    let id: String
    let targetKind: String
    let environment: String
    let targetName: String
    let user: String?
    let host: String?
    let workingDirectory: String?
    let shell: String?
}

nonisolated struct TerminalPluginIssue: Equatable {
    let path: String
    let message: String
}

nonisolated struct TerminalPluginManifestFailure: Error {
    let issues: [TerminalPluginIssue]
}

nonisolated enum TerminalPluginError: LocalizedError, Equatable {
    case notInstalled(String)
    case disabled(String)
    case missingExport(String)
    case missingPermission(String)
    case timedOut
    case failed(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .notInstalled(let id): return L10n.format("plugin.error.not_installed", id)
        case .disabled(let name): return L10n.format("plugin.error.disabled", name)
        case .missingExport(let name): return L10n.format("plugin.error.missing_export", name)
        case .missingPermission(let permission): return L10n.format("plugin.error.missing_permission", permission)
        case .timedOut: return L10n.string("plugin.error.timed_out")
        case .failed(let reason): return L10n.format("plugin.error.failed", reason)
        case .invalidResponse(let reason): return L10n.format("plugin.error.invalid_response", reason)
        }
    }
}
