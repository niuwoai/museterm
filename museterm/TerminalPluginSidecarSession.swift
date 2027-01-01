import Combine
import Foundation

/// Action button attached to a Sidecar chat message (e.g. fill command into terminal,
/// submit playbook draft, or trigger custom plugin callback).
nonisolated struct SidecarChatAction: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let kind: String // "fill" | "playbook" | "custom"
    let command: String?
    let payloadJSON: String?
}

/// One message rendered inside the native SwiftUI Sidecar chat UI.
nonisolated struct SidecarChatMessage: Identifiable, Equatable, Sendable {
    let id: String
    let role: String // "user" | "assistant" | "system"
    var text: String
    var isStreaming: Bool
    var actions: [SidecarChatAction]
    let timestamp: Date
}

/// Resolved and validated width bounds for a plugin Sidecar panel.
nonisolated struct PluginSidecarWidthBounds: Equatable, Sendable {
    static let hostMinWidth: Double = 280
    static let hostMaxMinWidth: Double = 900
    static let hostMaxDefaultWidth: Double = 960
    static let hostMaxWidth: Double = 1200
    static let fallbackMinWidth: Double = 320
    static let fallbackDefaultWidth: Double = 390
    static let fallbackMaxWidthFloor: Double = 880
    static let minimumTerminalSafeWidth: Double = 320

    nonisolated struct RuntimeOverride: Equatable, Sendable {
        var minWidth: Double?
        var defaultWidth: Double?
        var maxWidth: Double?
    }

    let minWidth: Double
    let defaultWidth: Double
    let maxWidth: Double

    static func resolved(
        for panel: TerminalPluginSidecarPanel,
        override: RuntimeOverride? = nil
    ) -> PluginSidecarWidthBounds {
        let rawMin = override?.minWidth ?? panel.minWidth
        let rawMax = override?.maxWidth ?? panel.maxWidth
        let rawDefault = override?.defaultWidth ?? panel.defaultWidth

        let resolvedMin: Double
        if let rawMin {
            resolvedMin = min(max(rawMin, hostMinWidth), hostMaxMinWidth)
        } else if let rawMax {
            let clampedMax = min(max(rawMax, hostMinWidth), hostMaxWidth)
            resolvedMin = min(max(min(fallbackMinWidth, clampedMax), hostMinWidth), hostMaxMinWidth)
        } else {
            resolvedMin = fallbackMinWidth
        }

        let resolvedMax: Double
        if let rawMax {
            resolvedMax = max(resolvedMin, min(max(rawMax, hostMinWidth), hostMaxWidth))
        } else {
            resolvedMax = min(hostMaxWidth, max(resolvedMin + 320, fallbackMaxWidthFloor))
        }

        let preferredDefault = rawDefault ?? max(fallbackDefaultWidth, resolvedMin)
        let resolvedDefault = min(max(preferredDefault, resolvedMin), resolvedMax)
        return PluginSidecarWidthBounds(
            minWidth: resolvedMin,
            defaultWidth: resolvedDefault,
            maxWidth: resolvedMax
        )
    }

    static func validateRuntimeUpdate(
        panel: TerminalPluginSidecarPanel,
        existingOverride: RuntimeOverride?,
        minWidth: Double?,
        defaultWidth: Double?,
        maxWidth: Double?,
        width: Double?
    ) throws -> (override: RuntimeOverride, bounds: PluginSidecarWidthBounds, clampedWidth: Double?) {
        if let minWidth {
            guard minWidth.isFinite, (hostMinWidth...hostMaxMinWidth).contains(minWidth) else {
                throw TerminalPluginError.invalidResponse("minWidth must be between \(Int(hostMinWidth)) and \(Int(hostMaxMinWidth))")
            }
        }
        if let defaultWidth {
            guard defaultWidth.isFinite, (hostMinWidth...hostMaxDefaultWidth).contains(defaultWidth) else {
                throw TerminalPluginError.invalidResponse("defaultWidth must be between \(Int(hostMinWidth)) and \(Int(hostMaxDefaultWidth))")
            }
        }
        if let maxWidth {
            guard maxWidth.isFinite, (hostMinWidth...hostMaxWidth).contains(maxWidth) else {
                throw TerminalPluginError.invalidResponse("maxWidth must be between \(Int(hostMinWidth)) and \(Int(hostMaxWidth))")
            }
        }
        if let width {
            guard width.isFinite, width > 0 else {
                throw TerminalPluginError.invalidResponse("width must be a finite positive number")
            }
        }

        var nextOverride = existingOverride ?? RuntimeOverride()
        if let minWidth { nextOverride.minWidth = minWidth }
        if let defaultWidth { nextOverride.defaultWidth = defaultWidth }
        if let maxWidth { nextOverride.maxWidth = maxWidth }

        let effectiveDeclaredMin = nextOverride.minWidth ?? panel.minWidth
        let effectiveDeclaredMax = nextOverride.maxWidth ?? panel.maxWidth
        let effectiveDeclaredDefault = nextOverride.defaultWidth ?? panel.defaultWidth

        let effectiveMinForCheck = effectiveDeclaredMin ?? (
            effectiveDeclaredMax.map { min(fallbackMinWidth, $0) } ?? fallbackMinWidth
        )
        let effectiveMaxForCheck = effectiveDeclaredMax ?? min(
            hostMaxWidth,
            max(effectiveMinForCheck + 320, fallbackMaxWidthFloor)
        )

        if effectiveMinForCheck > effectiveMaxForCheck {
            throw TerminalPluginError.invalidResponse("minWidth cannot exceed maxWidth")
        }
        if let explicitDefault = defaultWidth {
            if explicitDefault < effectiveMinForCheck || explicitDefault > effectiveMaxForCheck {
                throw TerminalPluginError.invalidResponse("defaultWidth must fall within [minWidth, maxWidth]")
            }
        } else if let existingDefault = effectiveDeclaredDefault,
                  minWidth != nil || maxWidth != nil,
                  existingDefault < effectiveMinForCheck || existingDefault > effectiveMaxForCheck {
            // Keep persisted/manifest default clamped when only bounds were tightened.
            nextOverride.defaultWidth = min(max(existingDefault, effectiveMinForCheck), effectiveMaxForCheck)
        }

        let bounds = resolved(for: panel, override: nextOverride)
        let clampedWidth = width.map { bounds.clamped($0) }
        return (nextOverride, bounds, clampedWidth)
    }

    func clamped(_ candidate: Double) -> Double {
        min(max(candidate, minWidth), maxWidth)
    }

    func effectiveDisplayWidth(preferred: Double, availableMaxWidth: Double?) -> Double {
        let clampedPreferred = clamped(preferred)
        guard let availableMaxWidth, availableMaxWidth.isFinite else {
            return clampedPreferred
        }
        let safeCeiling = max(Self.hostMinWidth, availableMaxWidth)
        return min(clampedPreferred, safeCeiling)
    }

    static func availableSidecarMaxWidth(
        windowWidth: Double,
        leftSidebarWidth: Double,
        railWidth: Double,
        resizeHandleWidth: Double = 8
    ) -> Double {
        max(
            hostMinWidth,
            windowWidth - leftSidebarWidth - railWidth - resizeHandleWidth - minimumTerminalSafeWidth
        )
    }
}

nonisolated enum PluginSidecarLifecycleEventKind: String, Codable, Equatable, Sendable {
    case open
    case close
    case visibilityChange
    case focus
    case blur
}

nonisolated struct PluginSidecarLifecycleEvent: Equatable, Sendable {
    let kind: PluginSidecarLifecycleEventKind
    let pluginID: String
    let panelID: String
    let isOpen: Bool
    let isVisible: Bool
    let isFocused: Bool
    let reason: String

    var rpcMethod: String {
        switch kind {
        case .open: return "sidecar.open"
        case .close: return "sidecar.close"
        case .visibilityChange: return "sidecar.visibilityChange"
        case .focus: return "sidecar.focus"
        case .blur: return "sidecar.blur"
        }
    }

    var payloadDictionary: [String: Any] {
        [
            "type": kind.rawValue,
            "pluginId": pluginID,
            "panelId": panelID,
            "isOpen": isOpen,
            "isVisible": isVisible,
            "isFocused": isFocused,
            "visible": isVisible,
            "focused": isFocused,
            "reason": reason,
        ]
    }
}

nonisolated struct PluginSidecarLifecycleState: Equatable, Sendable {
    var isOpen = false
    var isVisible = false
    var isFocused = false
}

/// Deterministic state machine tracking sidecar panel open/close, visibility, and focus transitions.
/// Guarantees ordered, non-duplicated events across long-lived sessions and panel switches.
nonisolated struct PluginSidecarLifecycleCoordinator: Sendable {
    nonisolated struct Key: Hashable, Sendable {
        let pluginID: String
        let panelID: String
    }

    private(set) var activeKey: Key?
    private(set) var isWindowVisible = true
    private(set) var isOverlayOccluded = false
    private var states: [Key: PluginSidecarLifecycleState] = [:]

    func state(pluginID: String, panelID: String) -> PluginSidecarLifecycleState {
        states[Key(pluginID: pluginID, panelID: panelID)] ?? PluginSidecarLifecycleState()
    }

    mutating func setActivePanel(
        pluginID: String,
        panelID: String,
        reason: String
    ) -> [PluginSidecarLifecycleEvent] {
        let nextKey = Key(pluginID: pluginID, panelID: panelID)
        if activeKey == nextKey, states[nextKey]?.isOpen == true {
            return []
        }
        var events: [PluginSidecarLifecycleEvent] = []
        if let previous = activeKey, previous != nextKey {
            events.append(contentsOf: closeEvents(for: previous, reason: reason))
        }
        activeKey = nextKey
        let visible = isWindowVisible
        states[nextKey] = PluginSidecarLifecycleState(isOpen: true, isVisible: visible, isFocused: false)
        events.append(PluginSidecarLifecycleEvent(
            kind: .open,
            pluginID: pluginID,
            panelID: panelID,
            isOpen: true,
            isVisible: visible,
            isFocused: false,
            reason: reason
        ))
        if visible {
            events.append(PluginSidecarLifecycleEvent(
                kind: .visibilityChange,
                pluginID: pluginID,
                panelID: panelID,
                isOpen: true,
                isVisible: true,
                isFocused: false,
                reason: reason
            ))
        }
        return events
    }

    mutating func clearActivePanel(reason: String) -> [PluginSidecarLifecycleEvent] {
        guard let previous = activeKey else { return [] }
        activeKey = nil
        return closeEvents(for: previous, reason: reason)
    }

    mutating func setWindowVisible(_ visible: Bool, reason: String) -> [PluginSidecarLifecycleEvent] {
        guard isWindowVisible != visible else { return [] }
        isWindowVisible = visible
        guard let key = activeKey, var current = states[key], current.isOpen else { return [] }
        var events: [PluginSidecarLifecycleEvent] = []
        if !visible {
            if current.isFocused {
                current.isFocused = false
                events.append(PluginSidecarLifecycleEvent(
                    kind: .blur,
                    pluginID: key.pluginID,
                    panelID: key.panelID,
                    isOpen: true,
                    isVisible: current.isVisible,
                    isFocused: false,
                    reason: reason
                ))
            }
            if current.isVisible {
                current.isVisible = false
                events.append(PluginSidecarLifecycleEvent(
                    kind: .visibilityChange,
                    pluginID: key.pluginID,
                    panelID: key.panelID,
                    isOpen: true,
                    isVisible: false,
                    isFocused: false,
                    reason: reason
                ))
            }
        } else if !current.isVisible {
            current.isVisible = true
            events.append(PluginSidecarLifecycleEvent(
                kind: .visibilityChange,
                pluginID: key.pluginID,
                panelID: key.panelID,
                isOpen: true,
                isVisible: true,
                isFocused: false,
                reason: reason
            ))
        }
        states[key] = current
        return events
    }

    mutating func setOverlayOccluded(_ occluded: Bool, reason: String) -> [PluginSidecarLifecycleEvent] {
        guard isOverlayOccluded != occluded else { return [] }
        isOverlayOccluded = occluded
        guard occluded, let key = activeKey, var current = states[key], current.isFocused else {
            return []
        }
        current.isFocused = false
        states[key] = current
        return [
            PluginSidecarLifecycleEvent(
                kind: .blur,
                pluginID: key.pluginID,
                panelID: key.panelID,
                isOpen: current.isOpen,
                isVisible: current.isVisible,
                isFocused: false,
                reason: reason
            )
        ]
    }

    mutating func setFocus(
        pluginID: String,
        panelID: String,
        isFocused: Bool,
        reason: String
    ) -> [PluginSidecarLifecycleEvent] {
        let key = Key(pluginID: pluginID, panelID: panelID)
        guard var current = states[key], current.isOpen else { return [] }
        if isFocused {
            guard current.isVisible, !isOverlayOccluded, !current.isFocused else { return [] }
            current.isFocused = true
            states[key] = current
            return [
                PluginSidecarLifecycleEvent(
                    kind: .focus,
                    pluginID: pluginID,
                    panelID: panelID,
                    isOpen: true,
                    isVisible: true,
                    isFocused: true,
                    reason: reason
                )
            ]
        } else {
            guard current.isFocused else { return [] }
            current.isFocused = false
            states[key] = current
            return [
                PluginSidecarLifecycleEvent(
                    kind: .blur,
                    pluginID: pluginID,
                    panelID: panelID,
                    isOpen: current.isOpen,
                    isVisible: current.isVisible,
                    isFocused: false,
                    reason: reason
                )
            ]
        }
    }

    func snapshotEvents(
        for pluginID: String,
        panelID: String,
        reason: String
    ) -> [PluginSidecarLifecycleEvent] {
        let current = state(pluginID: pluginID, panelID: panelID)
        guard current.isOpen else { return [] }
        var events: [PluginSidecarLifecycleEvent] = [
            PluginSidecarLifecycleEvent(
                kind: .open,
                pluginID: pluginID,
                panelID: panelID,
                isOpen: true,
                isVisible: current.isVisible,
                isFocused: false,
                reason: reason
            )
        ]
        if current.isVisible {
            events.append(PluginSidecarLifecycleEvent(
                kind: .visibilityChange,
                pluginID: pluginID,
                panelID: panelID,
                isOpen: true,
                isVisible: true,
                isFocused: false,
                reason: reason
            ))
        }
        if current.isFocused {
            events.append(PluginSidecarLifecycleEvent(
                kind: .focus,
                pluginID: pluginID,
                panelID: panelID,
                isOpen: true,
                isVisible: true,
                isFocused: true,
                reason: reason
            ))
        }
        return events
    }

    private mutating func closeEvents(
        for key: Key,
        reason: String
    ) -> [PluginSidecarLifecycleEvent] {
        guard var current = states[key], current.isOpen else { return [] }
        var events: [PluginSidecarLifecycleEvent] = []
        if current.isFocused {
            current.isFocused = false
            events.append(PluginSidecarLifecycleEvent(
                kind: .blur,
                pluginID: key.pluginID,
                panelID: key.panelID,
                isOpen: true,
                isVisible: current.isVisible,
                isFocused: false,
                reason: reason
            ))
        }
        if current.isVisible {
            current.isVisible = false
            events.append(PluginSidecarLifecycleEvent(
                kind: .visibilityChange,
                pluginID: key.pluginID,
                panelID: key.panelID,
                isOpen: false,
                isVisible: false,
                isFocused: false,
                reason: reason
            ))
        }
        current.isOpen = false
        events.append(PluginSidecarLifecycleEvent(
            kind: .close,
            pluginID: key.pluginID,
            panelID: key.panelID,
            isOpen: false,
            isVisible: false,
            isFocused: false,
            reason: reason
        ))
        states[key] = current
        return events
    }
}

/// Manages long-lived Sidecar plugin sessions, remembers active panels and per-panel width
/// bounds/persistence, and dispatches ordered lifecycle events (`open`, `close`,
/// `visibilityChange`, `focus`, `blur`) to worker sessions and WebViews.
@MainActor
final class PluginSidecarHostManager: ObservableObject {
    static let shared = PluginSidecarHostManager()

    private enum Keys {
        static let lastPluginID = "plugin.sidecar.lastPluginID"
        static let lastPanelID = "plugin.sidecar.lastPanelID"
    }

    private struct Key: Hashable {
        let pluginID: String
        let panelID: String
    }

    @Published var isSidecarVisible = false
    @Published private(set) var activePluginID: String?
    @Published private(set) var activePanelID: String?
    @Published private(set) var layoutVersion = 0

    let userDefaults: UserDefaults
    let notificationCenter: NotificationCenter
    private var sessions: [Key: TerminalPluginSidecarSession] = [:]
    private var widthOverrides: [Key: PluginSidecarWidthBounds.RuntimeOverride] = [:]
    private var preferredWidths: [Key: Double] = [:]
    private var lifecycle = PluginSidecarLifecycleCoordinator()
    private var windows: [Key: PluginSidecarWindowController] = [:]
    private var detachedStates: [Key: PluginSidecarLifecycleCoordinator] = [:]

    init(
        userDefaults: UserDefaults = .standard,
        notificationCenter: NotificationCenter = .default
    ) {
        self.userDefaults = userDefaults
        self.notificationCenter = notificationCenter
    }

    func rememberActivePanel(pluginID: String, panelID: String) {
        userDefaults.set(pluginID, forKey: Keys.lastPluginID)
        userDefaults.set(panelID, forKey: Keys.lastPanelID)
    }

    func resolvePanelToOpen() -> (pluginID: String, panelID: String)? {
        let preferred = TerminalPluginStore.shared.enabledSidebarEntryPanels()
        let panels = preferred.isEmpty ? TerminalPluginStore.shared.enabledSidecarPanels() : preferred
        guard !panels.isEmpty else { return nil }
        if let savedPlugin = userDefaults.string(forKey: Keys.lastPluginID),
           let savedPanel = userDefaults.string(forKey: Keys.lastPanelID),
           panels.contains(where: { $0.plugin.id == savedPlugin && $0.panel.id == savedPanel }) {
            return (savedPlugin, savedPanel)
        }
        return (panels[0].plugin.id, panels[0].panel.id)
    }

    // MARK: - Width Bounds & Persistence

    func widthStorageKey(pluginID: String, panelID: String) -> String {
        "plugin.sidecar.width.\(pluginID)::\(panelID)"
    }

    func widthBounds(
        for pluginID: String,
        panel: TerminalPluginSidecarPanel
    ) -> PluginSidecarWidthBounds {
        let key = Key(pluginID: pluginID, panelID: panel.id)
        return PluginSidecarWidthBounds.resolved(for: panel, override: widthOverrides[key])
    }

    func preferredWidth(
        for pluginID: String,
        panel: TerminalPluginSidecarPanel
    ) -> Double {
        let key = Key(pluginID: pluginID, panelID: panel.id)
        let bounds = widthBounds(for: pluginID, panel: panel)
        if let cached = preferredWidths[key] {
            return bounds.clamped(cached)
        }
        let saved = userDefaults.double(forKey: widthStorageKey(pluginID: pluginID, panelID: panel.id))
        if saved > 0 {
            return bounds.clamped(saved)
        }
        return bounds.defaultWidth
    }

    @discardableResult
    func setUserDraggedWidth(
        _ width: Double,
        pluginID: String,
        panel: TerminalPluginSidecarPanel
    ) -> Double {
        let key = Key(pluginID: pluginID, panelID: panel.id)
        let bounds = widthBounds(for: pluginID, panel: panel)
        let clamped = bounds.clamped(width)
        preferredWidths[key] = clamped
        userDefaults.set(clamped, forKey: widthStorageKey(pluginID: pluginID, panelID: panel.id))
        layoutVersion += 1
        return clamped
    }

    @discardableResult
    func configureWidth(
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        width: Double?,
        minWidth: Double?,
        defaultWidth: Double?,
        maxWidth: Double?
    ) throws -> (bounds: PluginSidecarWidthBounds, width: Double) {
        let key = Key(pluginID: plugin.id, panelID: panel.id)
        let validated = try PluginSidecarWidthBounds.validateRuntimeUpdate(
            panel: panel,
            existingOverride: widthOverrides[key],
            minWidth: minWidth,
            defaultWidth: defaultWidth,
            maxWidth: maxWidth,
            width: width
        )
        widthOverrides[key] = validated.override

        let storageKey = widthStorageKey(pluginID: plugin.id, panelID: panel.id)
        let resolvedWidth: Double
        if let explicitWidth = validated.clampedWidth {
            resolvedWidth = explicitWidth
            preferredWidths[key] = resolvedWidth
            userDefaults.set(resolvedWidth, forKey: storageKey)
        } else if let existingPreferred = preferredWidths[key] {
            resolvedWidth = validated.bounds.clamped(existingPreferred)
            preferredWidths[key] = resolvedWidth
            userDefaults.set(resolvedWidth, forKey: storageKey)
        } else {
            let saved = userDefaults.double(forKey: storageKey)
            if saved > 0 {
                resolvedWidth = validated.bounds.clamped(saved)
                preferredWidths[key] = resolvedWidth
                userDefaults.set(resolvedWidth, forKey: storageKey)
            } else {
                resolvedWidth = validated.bounds.defaultWidth
                preferredWidths[key] = resolvedWidth
            }
        }
        layoutVersion += 1
        return (validated.bounds, resolvedWidth)
    }

    // MARK: - Lifecycle Dispatch

    func didDetach(_ controller: PluginSidecarWindowController) {
        let key = Key(pluginID: controller.pluginID, panelID: controller.panel.id)
        windows[key] = controller
        // Transfer the live state instead of sending close/open to a running plugin.
        var state = lifecycle
        if state.activeKey?.pluginID == key.pluginID && state.activeKey?.panelID == key.panelID {
            _ = lifecycle.clearActivePanel(reason: "detached")
            _ = state.setOverlayOccluded(false, reason: "detached")
        } else {
            state = PluginSidecarLifecycleCoordinator()
            deliver(state.setActivePanel(pluginID: key.pluginID, panelID: key.panelID, reason: "detached"))
        }
        detachedStates[key] = state
    }

    func takeWindowForDock(pluginID: String, panelID: String) -> PluginSidecarWindowController? {
        let key = Key(pluginID: pluginID, panelID: panelID)
        guard let window = windows.removeValue(forKey: key) else { return nil }
        transferToDock(key)
        return window
    }

    private func transferToDock(_ key: Key) {
        guard let state = detachedStates.removeValue(forKey: key) else { return }
        deliver(lifecycle.clearActivePanel(reason: "panel_switched"))
        lifecycle = state
    }

    func didCloseWindow(_ controller: PluginSidecarWindowController) {
        let key = Key(pluginID: controller.pluginID, panelID: controller.panel.id)
        guard windows[key] === controller else { return }
        windows.removeValue(forKey: key)
        if var state = detachedStates.removeValue(forKey: key) {
            deliver(state.clearActivePanel(reason: "window_closed"))
        }
    }

    func bringWindowForward(pluginID: String, panelID: String) -> Bool {
        guard let controller = windows[Key(pluginID: pluginID, panelID: panelID)] else { return false }
        controller.bringForward()
        return true
    }

    func closeWindow(pluginID: String, panelID: String) {
        windows[Key(pluginID: pluginID, panelID: panelID)]?.dismiss()
    }

    func reconcileWindows(with plugins: [TerminalPlugin]) {
        for (key, controller) in windows {
            guard let plugin = plugins.first(where: { $0.id == key.pluginID }),
                  plugin.enabled, plugin.permissions.contains("sidecar.panel"),
                  plugin.version == sessions[key]?.plugin.version,
                  plugin.sidecarPanels.contains(controller.panel) else {
                controller.dismiss()
                sessions.removeValue(forKey: key)?.stop()
                continue
            }
        }
    }

    func isPanelOpen(pluginID: String, panelID: String) -> Bool {
        lifecycleState(pluginID: pluginID, panelID: panelID).isOpen
    }

    func lifecycleState(pluginID: String, panelID: String) -> PluginSidecarLifecycleState {
        let key = Key(pluginID: pluginID, panelID: panelID)
        return (detachedStates[key] ?? lifecycle).state(pluginID: pluginID, panelID: panelID)
    }

    func updateActivePanel(
        pluginID: String?,
        panelID: String?,
        reason: String
    ) {
        let events: [PluginSidecarLifecycleEvent]
        if let pluginID, let panelID {
            transferToDock(Key(pluginID: pluginID, panelID: panelID))
            activePluginID = pluginID
            activePanelID = panelID
            isSidecarVisible = true
            events = lifecycle.setActivePanel(pluginID: pluginID, panelID: panelID, reason: reason)
        } else {
            activePluginID = nil
            activePanelID = nil
            isSidecarVisible = false
            events = lifecycle.clearActivePanel(reason: reason)
        }
        deliver(events)
    }

    func updateWindowVisibility(_ visible: Bool, reason: String) {
        deliver(lifecycle.setWindowVisible(visible, reason: reason))
    }

    func updateWindowVisibility(_ visible: Bool, pluginID: String, panelID: String, reason: String) {
        let key = Key(pluginID: pluginID, panelID: panelID)
        if let events = detachedStates[key]?.setWindowVisible(visible, reason: reason) {
            deliver(events)
        } else if lifecycle.activeKey == nil ||
            lifecycle.activeKey == .init(pluginID: pluginID, panelID: panelID) {
            updateWindowVisibility(visible, reason: reason)
        }
    }

    func updateOverlayOcclusion(_ occluded: Bool, reason: String) {
        deliver(lifecycle.setOverlayOccluded(occluded, reason: reason))
    }

    func updateFocus(
        pluginID: String,
        panelID: String,
        isFocused: Bool,
        reason: String
    ) {
        let key = Key(pluginID: pluginID, panelID: panelID)
        let events = detachedStates[key]?.setFocus(pluginID: pluginID, panelID: panelID,
                                                   isFocused: isFocused, reason: reason)
        deliver(events ?? lifecycle.setFocus(pluginID: pluginID, panelID: panelID, isFocused: isFocused, reason: reason))
    }

    private func deliver(_ events: [PluginSidecarLifecycleEvent]) {
        for event in events {
            let key = Key(pluginID: event.pluginID, panelID: event.panelID)
            sessions[key]?.deliverLifecycleEvent(event)
        }
    }

    // MARK: - Session Management

    func session(
        for plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        workspace: TerminalWorkspace,
        preferences: TerminalPreferences
    ) -> TerminalPluginSidecarSession {
        let result = session(for: plugin, panel: panel)
        result.hostBridge.workspace = workspace
        result.hostBridge.preferences = preferences
        return result
    }

    func session(
        for plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        sandboxEnabled: Bool = true,
        runtimeOverride: URL? = nil
    ) -> TerminalPluginSidecarSession {
        let key = Key(pluginID: plugin.id, panelID: panel.id)
        if let existing = sessions[key], existing.plugin.version == plugin.version, existing.plugin.enabled == plugin.enabled {
            return existing
        }
        sessions[key]?.stop()
        let created = TerminalPluginSidecarSession(
            plugin: plugin,
            panel: panel,
            hostBridge: TerminalPluginHostBridge(sidecarManager: self, notificationCenter: notificationCenter),
            sandboxEnabled: sandboxEnabled,
            runtimeOverride: runtimeOverride
        )
        sessions[key] = created
        let snapshot = lifecycle.snapshotEvents(for: plugin.id, panelID: panel.id, reason: "session_attach")
        for event in snapshot {
            created.deliverLifecycleEvent(event)
        }
        return created
    }

    func stop(pluginID: String) {
        for (key, controller) in windows where key.pluginID == pluginID { controller.dismiss() }
        if activePluginID == pluginID {
            updateActivePanel(pluginID: nil, panelID: nil, reason: "plugin_stopped")
        }
        let matching = sessions.keys.filter { $0.pluginID == pluginID }
        for key in matching {
            sessions.removeValue(forKey: key)?.stop()
        }
        let overrideKeys = widthOverrides.keys.filter { $0.pluginID == pluginID }
        for key in overrideKeys {
            widthOverrides.removeValue(forKey: key)
        }
    }

    func stopAll() {
        for controller in windows.values { controller.dismiss() }
        updateActivePanel(pluginID: nil, panelID: nil, reason: "shutdown")
        for (_, session) in sessions { session.stop() }
        sessions.removeAll()
        widthOverrides.removeAll()
        preferredWidths.removeAll()
    }
}

/// Bidirectional NDJSON JSON-RPC 2.0 session hosting a long-lived sandboxed Bun (or Node)
/// worker process for one plugin Sidecar panel (`chat` or `webview`).
@MainActor
final class TerminalPluginSidecarSession: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var messages: [SidecarChatMessage] = []
    @Published private(set) var statusText: String?
    @Published private(set) var lastError: String?
    @Published private(set) var logs: [String] = []
    @Published private(set) var lifecycleState = PluginSidecarLifecycleState()

    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    let hostBridge: TerminalPluginHostBridge
    var inspection: TerminalInspection?
    var onWebMessageFromPlugin: ((String) -> Void)?
    var onLifecycleEventForWebView: ((PluginSidecarLifecycleEvent) -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var tempDirectory: URL?
    private var stdoutBuffer = Data()
    private var nextHostID = 1
    private var pendingHostReplies: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private var hasCompletedInit = false
    private var pendingLifecycleEvents: [PluginSidecarLifecycleEvent] = []
    private let maxPendingLifecycleEvents = 32
    private let maxLogLines = 200
    private let sandboxEnabled: Bool
    private let runtimeOverride: URL?

    init(
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        hostBridge: TerminalPluginHostBridge,
        sandboxEnabled: Bool = true,
        runtimeOverride: URL? = nil
    ) {
        self.plugin = plugin
        self.panel = panel
        self.hostBridge = hostBridge
        self.sandboxEnabled = sandboxEnabled
        self.runtimeOverride = runtimeOverride
    }

    func start() async throws {
        guard !isRunning else { return }
        if panel.isPureWebView {
            // Pure-WebView sidecar panels (e.g. classic games) run directly in the sandboxed WebView
            // without spawning any Bun/Node worker process.
            isRunning = true
            hasCompletedInit = true
            pendingLifecycleEvents.removeAll()
            lastError = nil
            return
        }
        guard plugin.enabled else { throw TerminalPluginError.disabled(plugin.displayName) }
        guard plugin.permissions.contains("sidecar.panel") else {
            throw TerminalPluginError.missingPermission("sidecar.panel")
        }
        let resolved: TerminalPluginRuntime.ResolvedRuntime
        if let override = runtimeOverride {
            resolved = .init(kind: TerminalPluginRuntime.kind(for: override), executableURL: override)
        } else if let auto = TerminalPluginRuntime.resolve(for: plugin) {
            resolved = auto
        } else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.bun_or_node_missing"))
        }
        guard FileManager.default.isExecutableFile(atPath: resolved.executableURL.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.bun_or_node_missing"))
        }
        guard FileManager.default.fileExists(atPath: plugin.entryURL.path) else {
            throw TerminalPluginError.missingExport(plugin.entry)
        }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-sidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        tempDirectory = temp

        let storageDir: URL? = plugin.permissions.contains("storage")
            ? TerminalPluginStore.shared.pluginDataDirectory(for: plugin.id)
            : nil
        let pasteHistoryDir: URL? = plugin.permissions.contains("paste.history")
            ? hostBridge.pasteHistory.directory
            : nil

        let runtimeArgs = TerminalPluginRuntime.inlineArguments(kind: resolved.kind, script: Self.sidecarBootstrap)
        let proc = Process()
        if sandboxEnabled {
            let profileURL = temp.appendingPathComponent("sidecar.sb")
            let context = TerminalPluginSandbox.context()
            let paths = TerminalPluginSandbox.paths(
                pluginDirectory: plugin.directory,
                temporaryDirectory: temp,
                context: context,
                runtimeExecutable: resolved.executableURL,
                storageDirectory: storageDir,
                pasteHistoryDirectory: pasteHistoryDir
            )
            try TerminalPluginSandbox.profile(for: paths).write(to: profileURL, atomically: true, encoding: .utf8)
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            proc.arguments = ["-f", profileURL.path, resolved.executableURL.path] + runtimeArgs
        } else {
            proc.executableURL = resolved.executableURL
            proc.arguments = runtimeArgs
        }
        proc.currentDirectoryURL = plugin.directory
        let prefsJSON = (try? JSONSerialization.data(withJSONObject: TerminalPluginRunner.preferenceValues(plugin)))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        proc.environment = [
            "PATH": "\(resolved.executableURL.deletingLastPathComponent().path):/usr/bin:/bin",
            "HOME": temp.path,
            "TMPDIR": temp.path,
            "MUSETERM_PLUGIN_ENTRY": plugin.entryURL.path,
            "MUSETERM_SIDECAR_EXPORT": panel.exportName,
            "MUSETERM_SIDECAR_PANEL_ID": panel.id,
            "MUSETERM_SIDECAR_PREFS": prefsJSON,
        ]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        stderrHandle = errPipe.fileHandleForReading
        process = proc
        lastError = nil

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                guard self?.stdoutHandle === handle else { return }
                self?.consumeStdout(chunk)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: chunk, as: UTF8.self)
            Task { @MainActor [weak self] in
                guard self?.stderrHandle === handle else { return }
                self?.appendStderr(text)
            }
        }
        proc.terminationHandler = { [weak self] terminated in
            let code = terminated.terminationStatus
            Task { @MainActor [weak self] in
                // The previous worker can finish after the replacement has already started.
                guard self?.process === terminated else { return }
                self?.handleProcessTerminated(status: code)
            }
        }

        try proc.run()
        isRunning = true

        do {
            _ = try await sendHostRequest(method: "sidecar.init", params: ["panelId": panel.id])
            hasCompletedInit = true
            flushPendingLifecycleEvents()
        } catch {
            if process === proc { stop() }
            throw error
        }
    }

    func restart() async {
        stop()
        do {
            try await start()
        } catch {
            if !isRunning { lastError = error.localizedDescription }
        }
    }

    func stop() {
        inspection?.cancel()
        inspection = nil
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            writeJSONLine(["jsonrpc": "2.0", "method": "sidecar.dispose", "params": [:]])
            proc.terminate()
        }
        try? stdinHandle?.close()
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stdoutBuffer.removeAll()
        stderrHandle = nil
        isRunning = false
        hasCompletedInit = false
        pendingLifecycleEvents.removeAll()
        statusText = nil
        let pending = pendingHostReplies
        pendingHostReplies.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: TerminalPluginError.failed("Sidecar session stopped"))
        }
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
            self.tempDirectory = nil
        }
    }

    func sendUserMessage(
        _ text: String,
        includeTerminalContext: Bool,
        provider: String?,
        model: String?
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastError = nil
        messages.append(SidecarChatMessage(
            id: "u-\(UUID().uuidString)",
            role: "user",
            text: trimmed,
            isStreaming: false,
            actions: [],
            timestamp: Date()
        ))
        do {
            if !isRunning { try await start() }
            var params: [String: Any] = [
                "text": trimmed,
                "includeTerminalContext": includeTerminalContext,
            ]
            if let provider, !provider.isEmpty { params["provider"] = provider }
            if let model, !model.isEmpty { params["model"] = model }
            _ = try await sendHostRequest(method: "sidecar.message", params: params)
        } catch {
            lastError = error.localizedDescription
            statusText = nil
        }
    }

    func sendAction(_ action: SidecarChatAction) async {
        if action.kind == "fill", let cmd = action.command, !cmd.isEmpty {
            do {
                try hostBridge.fillTerminal(command: cmd, plugin: plugin)
            } catch {
                lastError = error.localizedDescription
            }
            return
        }
        do {
            if !isRunning { try await start() }
            var params: [String: Any] = ["actionId": action.id]
            if let command = action.command { params["command"] = command }
            if let payloadJSON = action.payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                params["payload"] = obj
            }
            _ = try await sendHostRequest(method: "sidecar.action", params: params)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func sendWebMessageFromView(_ payloadJSON: String) async {
        do {
            if !isRunning { try await start() }
            let payload: Any
            if let data = payloadJSON.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data) {
                payload = decoded
            } else {
                payload = payloadJSON
            }
            _ = try await sendHostRequest(method: "sidecar.webMessage", params: ["payload": payload])
        } catch {
            lastError = error.localizedDescription
        }
    }

    func cancelActiveWork() {
        guard isRunning else { return }
        writeJSONLine(["jsonrpc": "2.0", "method": "sidecar.cancel", "params": [:]])
        statusText = nil
        for index in messages.indices where messages[index].isStreaming {
            messages[index].isStreaming = false
        }
    }

    func clearMessages() {
        messages.removeAll()
        lastError = nil
        statusText = nil
    }

    /// Sends a streaming AI chunk notification down to the Bun plugin worker.
    func deliverAIStreamChunk(streamID: String, delta: String) {
        guard isRunning else { return }
        writeJSONLine([
            "jsonrpc": "2.0",
            "method": "host.ai.chunk",
            "params": ["streamId": streamID, "delta": delta],
        ])
    }

    /// Delivers a lifecycle event (`open`, `close`, `visibilityChange`, `focus`, `blur`)
    /// to both the worker controller (queued until `sidecar.init` completes) and any attached WebView.
    func deliverLifecycleEvent(_ event: PluginSidecarLifecycleEvent) {
        lifecycleState = PluginSidecarLifecycleState(
            isOpen: event.isOpen,
            isVisible: event.isVisible,
            isFocused: event.isFocused
        )
        onLifecycleEventForWebView?(event)
        guard !panel.isPureWebView else { return }
        if isRunning && hasCompletedInit {
            sendLifecycleNotification(event)
        } else {
            pendingLifecycleEvents.append(event)
            if pendingLifecycleEvents.count > maxPendingLifecycleEvents {
                pendingLifecycleEvents.removeFirst(pendingLifecycleEvents.count - maxPendingLifecycleEvents)
            }
        }
    }

    private func flushPendingLifecycleEvents() {
        guard isRunning && hasCompletedInit && !panel.isPureWebView else { return }
        let queued = pendingLifecycleEvents
        pendingLifecycleEvents.removeAll()
        if !queued.isEmpty {
            for event in queued {
                sendLifecycleNotification(event)
            }
        } else if lifecycleState.isOpen {
            let openEvent = PluginSidecarLifecycleEvent(
                kind: .open,
                pluginID: plugin.id,
                panelID: panel.id,
                isOpen: true,
                isVisible: lifecycleState.isVisible,
                isFocused: false,
                reason: "worker_started"
            )
            sendLifecycleNotification(openEvent)
            if lifecycleState.isVisible {
                sendLifecycleNotification(PluginSidecarLifecycleEvent(
                    kind: .visibilityChange,
                    pluginID: plugin.id,
                    panelID: panel.id,
                    isOpen: true,
                    isVisible: true,
                    isFocused: false,
                    reason: "worker_started"
                ))
            }
            if lifecycleState.isFocused {
                sendLifecycleNotification(PluginSidecarLifecycleEvent(
                    kind: .focus,
                    pluginID: plugin.id,
                    panelID: panel.id,
                    isOpen: true,
                    isVisible: true,
                    isFocused: true,
                    reason: "worker_started"
                ))
            }
        }
    }

    private func sendLifecycleNotification(_ event: PluginSidecarLifecycleEvent) {
        writeJSONLine([
            "jsonrpc": "2.0",
            "method": event.rpcMethod,
            "params": event.payloadDictionary,
        ])
    }

    // MARK: - Wire framing

    private func sendHostRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        guard isRunning else { throw TerminalPluginError.failed("Sidecar runtime is not running") }
        let id = "h-\(nextHostID)"
        nextHostID += 1
        return try await withCheckedThrowingContinuation { continuation in
            pendingHostReplies[id] = continuation
            writeJSONLine([
                "jsonrpc": "2.0",
                "id": id,
                "method": method,
                "params": params,
            ])
        }
    }

    private func writeJSONLine(_ object: [String: Any]) {
        guard let stdinHandle,
              let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        var line = data
        line.append(0x0A)
        try? stdinHandle.write(contentsOf: line)
    }

    private func consumeStdout(_ chunk: Data) {
        stdoutBuffer.append(chunk)
        while let newline = stdoutBuffer.firstIndex(of: 0x0A) {
            let lineData = Data(stdoutBuffer[..<newline])
            stdoutBuffer.removeSubrange(...newline)
            guard !lineData.isEmpty else { continue }
            handleIncomingLine(lineData)
        }
    }

    private func handleIncomingLine(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        // 1. Response to a host-initiated request (id starts with "h-")
        if let id = object["id"] as? String, object["method"] == nil,
           let continuation = pendingHostReplies.removeValue(forKey: id) {
            if let errorObj = object["error"] as? [String: Any] {
                let message = (errorObj["message"] as? String) ?? "Plugin error"
                continuation.resume(throwing: TerminalPluginError.failed(message))
            } else {
                continuation.resume(returning: (object["result"] as? [String: Any]) ?? [:])
            }
            return
        }
        guard let method = object["method"] as? String else { return }
        let params = (object["params"] as? [String: Any]) ?? [:]
        // 2. Notification from plugin -> UI
        if object["id"] == nil {
            handlePluginNotification(method: method, params: params)
            return
        }
        // 3. Reverse RPC request from plugin -> Host Capabilities Bridge
        let requestID = object["id"]!
        let caller = process
        Task { @MainActor [weak self, weak caller] in
            guard let self, let caller, self.process === caller else { return }
            do {
                let result = try await self.hostBridge.handleRPC(
                    method: method,
                    params: params,
                    plugin: self.plugin,
                    session: self
                )
                guard self.process === caller else { return }
                self.writeJSONLine(["jsonrpc": "2.0", "id": requestID, "result": result])
            } catch {
                guard self.process === caller else { return }
                self.writeJSONLine([
                    "jsonrpc": "2.0",
                    "id": requestID,
                    "error": ["code": -32000, "message": error.localizedDescription],
                ])
            }
        }
    }

    private func handlePluginNotification(method: String, params: [String: Any]) {
        switch method {
        case "ui.postMessage":
            let id = (params["id"] as? String) ?? "m-\(UUID().uuidString)"
            let role = (params["role"] as? String) ?? "assistant"
            let text = TerminalSecretBoundary.redact((params["text"] as? String) ?? "")
            let streaming = (params["streaming"] as? Bool) ?? false
            let actions = Self.parseActions(params["actions"])
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].text = text
                messages[idx].isStreaming = streaming
                if !actions.isEmpty { messages[idx].actions = actions }
            } else {
                messages.append(SidecarChatMessage(
                    id: id,
                    role: role,
                    text: text,
                    isStreaming: streaming,
                    actions: actions,
                    timestamp: Date()
                ))
            }
        case "ui.appendDelta":
            guard let id = params["messageId"] as? String,
                  let delta = params["delta"] as? String else { return }
            let safeDelta = TerminalSecretBoundary.redact(delta)
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].text += safeDelta
                messages[idx].isStreaming = true
            } else {
                messages.append(SidecarChatMessage(
                    id: id,
                    role: "assistant",
                    text: safeDelta,
                    isStreaming: true,
                    actions: [],
                    timestamp: Date()
                ))
            }
        case "ui.finishMessage":
            guard let id = params["messageId"] as? String else { return }
            let actions = Self.parseActions(params["actions"])
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].isStreaming = false
                if !actions.isEmpty { messages[idx].actions = actions }
            }
        case "ui.setStatus":
            let text = (params["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            statusText = (text?.isEmpty == false) ? text : nil
        case "ui.postWebMessage":
            guard let payload = params["payload"],
                  let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            onWebMessageFromPlugin?(json)
        default:
            break
        }
    }

    private static func parseActions(_ raw: Any?) -> [SidecarChatAction] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  let label = item["label"] as? String, !label.isEmpty else { return nil }
            let kind = (item["kind"] as? String) ?? "custom"
            let command = item["command"] as? String
            var payloadJSON: String?
            if let payload = item["payload"],
               let data = try? JSONSerialization.data(withJSONObject: payload),
               let text = String(data: data, encoding: .utf8) {
                payloadJSON = text
            }
            return SidecarChatAction(id: id, label: label, kind: kind, command: command, payloadJSON: payloadJSON)
        }
    }

    private func appendStderr(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map { TerminalSecretBoundary.redact(String($0)) }
        logs.append(contentsOf: lines)
        if logs.count > maxLogLines {
            logs.removeFirst(logs.count - maxLogLines)
        }
    }

    private func handleProcessTerminated(status: Int32) {
        guard process != nil else { return }
        inspection?.cancel()
        inspection = nil
        isRunning = false
        hasCompletedInit = false
        pendingLifecycleEvents.removeAll()
        statusText = nil
        let pending = pendingHostReplies
        pendingHostReplies.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: TerminalPluginError.failed("Sidecar plugin exited with status \(status)"))
        }
        if status != 0 {
            lastError = L10n.format("plugin.sidecar.exited", Int(status))
        }
    }

    /// Bun/Node ESM bootstrap for long-lived bidirectional Sidecar panels.
    static let sidecarBootstrap = #"""
    import { createInterface } from "node:readline";
    const entry = process.env.MUSETERM_PLUGIN_ENTRY;
    const exportName = process.env.MUSETERM_SIDECAR_EXPORT;
    const preferences = JSON.parse(process.env.MUSETERM_SIDECAR_PREFS || "{}");

    let nextPluginId = 1;
    const pendingHostCalls = new Map();
    const aiStreamListeners = new Map();

    const send = (obj) => {
      process.stdout.write(JSON.stringify(obj) + "\n");
    };

    const callHost = (method, params = {}) => new Promise((resolve, reject) => {
      const id = `p-${nextPluginId++}`;
      pendingHostCalls.set(id, { resolve, reject });
      send({ jsonrpc: "2.0", id, method, params });
    });

    const hostAPI = {
      preferences,
      ai: {
        listProviders: () => callHost("host.ai.listProviders", {}),
        listModels: (provider) => callHost("host.ai.listModels", { provider }),
        streamChat: async (req, onChunk) => {
          const streamId = `s-${nextPluginId++}`;
          if (typeof onChunk === "function") {
            aiStreamListeners.set(streamId, onChunk);
          }
          try {
            return await callHost("host.ai.streamChat", { ...req, streamId });
          } finally {
            aiStreamListeners.delete(streamId);
          }
        },
      },
      terminal: {
        listTabs: () => callHost("host.terminal.listTabs"),
        focusTab: (tabID) => callHost("host.terminal.focusTab", { tabID }),
        newTab: () => callHost("host.terminal.newTab"),
        getContext: (tabID) => callHost("host.terminal.getContext", { tabID }),
        fill: (command, tabID) => callHost("host.terminal.fill", { command, tabID }),
        beginInspection: (options) => callHost("host.terminal.beginInspection", options),
        waitInspection: (id) => callHost("host.terminal.waitInspection", { id }),
        cancelInspection: (id) => callHost("host.terminal.cancelInspection", { id }),
      },
      playbook: {
        submitDraft: (draft) => callHost("host.playbook.submitDraft", { draft }),
      },
      storage: {
        get: (key) => callHost("host.storage.get", { key }).then((r) => r?.value ?? null),
        set: (key, value) => callHost("host.storage.set", { key, value }).then(() => undefined),
        delete: (key) => callHost("host.storage.delete", { key }).then(() => undefined),
      },
      pasteHistory: {
        list: (options = {}) => callHost("host.pasteHistory.list", options),
        getText: (id) => callHost("host.pasteHistory.getText", { id }),
        getImage: (id) => callHost("host.pasteHistory.getImage", { id }),
        copyImage: (id) => callHost("host.pasteHistory.copyImage", { id }),
        clear: () => callHost("host.pasteHistory.clear", {}).then(() => undefined),
      },
      sidecar: {
        open: (options = {}) => callHost("host.sidecar.open", options),
        close: (options = {}) => callHost("host.sidecar.close", options),
        setWidth: (options = {}) => callHost("host.sidecar.setWidth", options),
        getState: (options = {}) => callHost("host.sidecar.getState", options),
      },
      ui: {
        postMessage: (msg) => send({ jsonrpc: "2.0", method: "ui.postMessage", params: msg }),
        appendDelta: (messageId, delta) => send({ jsonrpc: "2.0", method: "ui.appendDelta", params: { messageId, delta } }),
        finishMessage: (messageId, actions = []) => send({ jsonrpc: "2.0", method: "ui.finishMessage", params: { messageId, actions } }),
        setStatus: (status) => send({ jsonrpc: "2.0", method: "ui.setStatus", params: { status } }),
        postWebMessage: (payload) => send({ jsonrpc: "2.0", method: "ui.postWebMessage", params: { payload } }),
      },
    };

    const mod = await import(entry);
    const factory = mod[exportName] ?? mod.default;
    if (typeof factory !== "function") {
      throw new Error(`Missing sidecar export: ${exportName}`);
    }
    const controller = await factory(hostAPI);

    const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
    rl.on("line", async (line) => {
      if (!line.trim()) return;
      let msg;
      try { msg = JSON.parse(line); } catch { return; }
      if (msg.id && !msg.method && pendingHostCalls.has(msg.id)) {
        const pending = pendingHostCalls.get(msg.id);
        pendingHostCalls.delete(msg.id);
        if (msg.error) pending.reject(new Error(msg.error.message || "Host RPC error"));
        else pending.resolve(msg.result);
        return;
      }
      if (msg.method === "host.ai.chunk") {
        const cb = aiStreamListeners.get(msg.params?.streamId);
        if (cb) {
          try { cb(msg.params?.delta || ""); } catch {}
        }
        return;
      }
      if (msg.method === "sidecar.dispose") {
        try { await controller?.onDispose?.(); } catch {}
        process.exit(0);
      }
      if (msg.method === "sidecar.cancel") {
        try { await controller?.onCancel?.(); } catch {}
        return;
      }
      const lifecycleHandlers = {
        "sidecar.open": "onOpen",
        "sidecar.close": "onClose",
        "sidecar.visibilityChange": "onVisibilityChange",
        "sidecar.focus": "onFocus",
        "sidecar.blur": "onBlur",
      };
      if (Object.prototype.hasOwnProperty.call(lifecycleHandlers, msg.method)) {
        const handlerName = lifecycleHandlers[msg.method];
        const event = msg.params ?? {};
        try { await controller?.[handlerName]?.(event); } catch {}
        try { await controller?.onLifecycle?.(event); } catch {}
        return;
      }
      const respond = (result, error) => {
        if (!msg.id) return;
        if (error) send({ jsonrpc: "2.0", id: msg.id, error: { code: -32000, message: String(error.message || error) } });
        else send({ jsonrpc: "2.0", id: msg.id, result: result ?? {} });
      };
      try {
        if (msg.method === "sidecar.init") {
          await controller?.onInit?.();
          respond({ ok: true });
        } else if (msg.method === "sidecar.message") {
          await controller?.onMessage?.(msg.params ?? {});
          respond({ ok: true });
        } else if (msg.method === "sidecar.action") {
          await controller?.onAction?.(msg.params ?? {});
          respond({ ok: true });
        } else if (msg.method === "sidecar.webMessage") {
          await controller?.onWebMessage?.(msg.params?.payload);
          respond({ ok: true });
        } else {
          respond(null, new Error(`Unsupported method: ${msg.method}`));
        }
      } catch (err) {
        respond(null, err);
      }
    });
    """#
}
