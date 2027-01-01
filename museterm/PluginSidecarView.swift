import AppKit
import Combine
import SwiftUI
import WebKit

/// Vertical icon rail docked on the leading edge of the right sidebar.
/// Displays one icon per enabled plugin sidecar panel that declares `sidebarEntry == true`.
/// Automatically hides when no such plugin is enabled; clicking an icon expands or collapses
/// that plugin's panel on the right at its declared/remembered width.
struct PluginSidecarRailView: View {
    @ObservedObject var preferences: TerminalPreferences
    let activePluginID: String?
    let activePanelID: String?
    let onSelectPanel: (_ pluginID: String, _ panelID: String) -> Void

    @ObservedObject private var pluginStore = TerminalPluginStore.shared

    static let railWidth: CGFloat = 38

    var body: some View {
        let entries = pluginStore.enabledSidebarEntryPanels()
        if !entries.isEmpty {
            VStack(spacing: 0) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 6) {
                        ForEach(entries.indices, id: \.self) { idx in
                            let entry = entries[idx]
                            let isActive = activePluginID == entry.plugin.id && activePanelID == entry.panel.id
                            PluginSidecarRailIconButton(
                                title: entry.panel.title,
                                symbol: entry.panel.symbol,
                                isActive: isActive,
                                accent: preferences.skin.accent,
                                onTap: {
                                    onSelectPanel(entry.plugin.id, entry.panel.id)
                                },
                                onManagePlugins: {
                                    SettingsWindowOpener.open(preferences: preferences, tab: .plugins)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                }

                Spacer(minLength: 4)

                Rectangle()
                    .fill(preferences.skin.hairline.opacity(0.45))
                    .frame(width: 18, height: 1)
                    .padding(.bottom, 6)

                PluginSidecarRailManageButton(
                    accent: preferences.skin.accent,
                    onTap: {
                        SettingsWindowOpener.open(preferences: preferences, tab: .plugins)
                    }
                )
                .padding(.bottom, 8)
            }
            .frame(width: Self.railWidth)
            .frame(maxHeight: .infinity)
            .background(preferences.skin.sidebarBackground.opacity(preferences.windowOpacity))
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(preferences.skin.hairline.opacity(0.45))
                    .frame(width: 1)
            }
        }
    }
}

private struct PluginSidecarRailIconButton: View {
    let title: String
    let symbol: String
    let isActive: Bool
    let accent: Color
    let onTap: () -> Void
    let onManagePlugins: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onTap) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(backgroundColor)
                    .frame(width: 28, height: 28)

                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(foregroundColor)
            }
            .frame(width: PluginSidecarRailView.railWidth, height: 30)
            .overlay(alignment: .trailing) {
                if isActive {
                    Capsule()
                        .fill(accent)
                        .frame(width: 2.5, height: 14)
                        .padding(.trailing, 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
        .help(title)
        .accessibilityLabel(title)
        .contextMenu {
            Button(action: onTap) {
                Label(
                    isActive ? L10n.string("plugin.sidecar.toggle.close") : L10n.format("plugin.sidecar.open_action", title),
                    systemImage: symbol
                )
            }
            Divider()
            Button(action: onManagePlugins) {
                Label(L10n.string("plugin.center.title"), systemImage: "puzzlepiece.extension")
            }
        }
    }

    private var backgroundColor: Color {
        if isActive {
            return accent.opacity(0.16)
        }
        return isHovering ? Color.primary.opacity(0.08) : Color.clear
    }

    private var foregroundColor: Color {
        if isActive {
            return accent
        }
        return isHovering ? Color.primary : Color.secondary
    }
}

private struct PluginSidecarRailManageButton: View {
    let accent: Color
    let onTap: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onTap) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovering ? Color.primary.opacity(0.08) : Color.clear)
                    .frame(width: 28, height: 28)

                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isHovering ? accent : Color.secondary)
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovering = hovering
            }
        }
        .help(L10n.string("plugin.center.title"))
        .accessibilityLabel(L10n.string("plugin.center.title"))
    }
}

/// Resizable right-side container hosting either a native SwiftUI Sidecar Chat panel
/// (`kind == .chat`) or a sandboxed local WebView (`kind == .webview`), respecting per-panel
/// `minWidth` / `defaultWidth` / `maxWidth` bounds declared in the manifest or updated via host API.
struct PluginSidecarPanelView: View {
    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    @ObservedObject var workspace: TerminalWorkspace
    @ObservedObject var preferences: TerminalPreferences
    var availableMaxWidth: CGFloat? = nil
    var isOccludedByOverlay: Bool = false
    let onDismiss: () -> Void
    let onDock: () -> Void

    @ObservedObject private var sidecarManager = PluginSidecarHostManager.shared
    @State private var width: CGFloat = 390
    @State private var dragStartWidth: CGFloat?
    @State private var isHoveringResizeHandle = false

    private var panelKey: String { "\(plugin.id)::\(panel.id)" }
    private var widthBounds: PluginSidecarWidthBounds {
        sidecarManager.widthBounds(for: plugin.id, panel: panel)
    }
    private var minPanelWidth: CGFloat { CGFloat(widthBounds.minWidth) }
    private var maxPanelWidth: CGFloat { CGFloat(widthBounds.maxWidth) }
    private var effectiveDisplayWidth: CGFloat {
        CGFloat(widthBounds.effectiveDisplayWidth(
            preferred: Double(width),
            availableMaxWidth: availableMaxWidth.map(Double.init)
        ))
    }
    private var effectiveDragCeiling: CGFloat {
        if let availableMaxWidth {
            return min(maxPanelWidth, max(CGFloat(PluginSidecarWidthBounds.hostMinWidth), availableMaxWidth))
        }
        return maxPanelWidth
    }

    private var session: TerminalPluginSidecarSession {
        sidecarManager.session(
            for: plugin,
            panel: panel,
            workspace: workspace,
            preferences: preferences
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            resizeHandle
            PluginSidecarMount(pluginID: plugin.id, panel: panel, manager: sidecarManager,
                               overlay: isOccludedByOverlay, onDismiss: onDismiss, onDock: onDock) { placement in
                PluginSidecarSessionBody(session: session, plugin: plugin, panel: panel,
                    preferences: preferences, placement: placement)
            }
            .frame(width: effectiveDisplayWidth)
            .frame(maxHeight: .infinity)
        }
        .onAppear { syncWidthForCurrentPanel() }
        .onChange(of: panelKey) { _ in syncWidthForCurrentPanel() }
        .onChange(of: sidecarManager.layoutVersion) { _ in syncWidthForCurrentPanel() }
    }

    private func syncWidthForCurrentPanel() {
        width = CGFloat(sidecarManager.preferredWidth(for: plugin.id, panel: panel))
    }

    private var resizeHandle: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(preferences.skin.hairline.opacity(isHoveringResizeHandle || dragStartWidth != nil ? 0.9 : 0.45))
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartWidth == nil { dragStartWidth = effectiveDisplayWidth }
                        let base = dragStartWidth ?? effectiveDisplayWidth
                        let lower = min(minPanelWidth, effectiveDragCeiling)
                        width = min(max(base - value.translation.width, lower), effectiveDragCeiling)
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        let persisted = sidecarManager.setUserDraggedWidth(
                            Double(width),
                            pluginID: plugin.id,
                            panel: panel
                        )
                        width = CGFloat(persisted)
                    }
            )
            .onHover { hovering in
                isHoveringResizeHandle = hovering
                if hovering {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .onDisappear {
                if isHoveringResizeHandle {
                    NSCursor.pop()
                    isHoveringResizeHandle = false
                }
            }
    }
}

/// Observes AppKit window visibility, key window state, and `firstResponder` changes
/// to emit accurate `focus` / `blur` and `visibilityChange` events for the mounted sidecar panel.
private struct PluginSidecarFocusObserverView: NSViewRepresentable {
    let pluginID: String
    let panelID: String
    let isOccludedByOverlay: Bool
    let sidecarManager: PluginSidecarHostManager

    func makeCoordinator() -> Coordinator {
        Coordinator(
            pluginID: pluginID,
            panelID: panelID,
            isOccludedByOverlay: isOccludedByOverlay,
            sidecarManager: sidecarManager
        )
    }

    func makeNSView(context: Context) -> ObserverNSView {
        let view = ObserverNSView()
        view.onWindowChange = { [weak coordinator = context.coordinator, weak view] window in
            guard let view else { return }
            coordinator?.attach(to: window, hostView: view)
        }
        return view
    }

    func updateNSView(_ nsView: ObserverNSView, context: Context) {
        context.coordinator.update(
            pluginID: pluginID,
            panelID: panelID,
            isOccludedByOverlay: isOccludedByOverlay
        )
        if let window = nsView.window {
            context.coordinator.attach(to: window, hostView: nsView)
        }
    }

    static func dismantleNSView(_ nsView: ObserverNSView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ObserverNSView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator {
        private var pluginID: String
        private var panelID: String
        private var isOccludedByOverlay: Bool
        private let sidecarManager: PluginSidecarHostManager
        private weak var observedWindow: NSWindow?
        private weak var hostView: NSView?
        private var firstResponderObservation: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []

        init(
            pluginID: String,
            panelID: String,
            isOccludedByOverlay: Bool,
            sidecarManager: PluginSidecarHostManager
        ) {
            self.pluginID = pluginID
            self.panelID = panelID
            self.isOccludedByOverlay = isOccludedByOverlay
            self.sidecarManager = sidecarManager
        }

        func update(pluginID: String, panelID: String, isOccludedByOverlay: Bool) {
            let changed = self.pluginID != pluginID
                || self.panelID != panelID
                || self.isOccludedByOverlay != isOccludedByOverlay
            self.pluginID = pluginID
            self.panelID = panelID
            self.isOccludedByOverlay = isOccludedByOverlay
            if changed {
                evaluateFocus(reason: isOccludedByOverlay ? "overlay_presented" : "panel_updated")
            }
        }

        func attach(to window: NSWindow?, hostView: NSView) {
            self.hostView = hostView
            if observedWindow === window {
                evaluateFocus(reason: "panel_attached")
                return
            }
            detachObserversOnly()
            observedWindow = window
            guard let window else { return }

            let center = NotificationCenter.default
            observers.append(center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.evaluateFocus(reason: "window_active")
                }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.setFocused(false, reason: "window_inactive")
                }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didMiniaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reportVisibility(reason: "window_miniaturized")
                }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didDeminiaturizeNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reportVisibility(reason: "window_deminiaturized")
                    self?.evaluateFocus(reason: "window_deminiaturized")
                }
            })
            observers.append(center.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let win = self.observedWindow else { return }
                    let visible = win.occlusionState.contains(.visible) && !win.isMiniaturized
                    self.reportVisibility(reason: visible ? "window_visible" : "window_occluded")
                    if visible {
                        self.evaluateFocus(reason: "window_visible")
                    }
                }
            })
            observers.append(center.addObserver(
                forName: NSApplication.didHideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reportVisibility(reason: "app_hidden")
                }
            })
            observers.append(center.addObserver(
                forName: NSApplication.didUnhideNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.reportVisibility(reason: "app_unhidden")
                    self?.evaluateFocus(reason: "app_unhidden")
                }
            })

            firstResponderObservation = window.observe(\.firstResponder, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    self?.evaluateFocus(reason: "responder_changed")
                }
            }

            reportVisibility(reason: "window_attached")
            evaluateFocus(reason: "window_attached")
        }

        private func reportVisibility(reason: String) {
            guard let window = observedWindow else { return }
            let visible = !NSApp.isHidden && !window.isMiniaturized && window.occlusionState.contains(.visible)
            sidecarManager.updateWindowVisibility(visible, pluginID: pluginID, panelID: panelID, reason: reason)
        }

        func detach() {
            setFocused(false, reason: "panel_unmounted")
            detachObserversOnly()
            observedWindow = nil
            hostView = nil
        }

        private func detachObserversOnly() {
            firstResponderObservation?.invalidate()
            firstResponderObservation = nil
            let center = NotificationCenter.default
            for token in observers {
                center.removeObserver(token)
            }
            observers.removeAll()
        }

        private func evaluateFocus(reason: String) {
            guard !isOccludedByOverlay,
                  let window = observedWindow,
                  let hostView,
                  window.isKeyWindow,
                  let responderView = window.firstResponder as? NSView,
                  responderView !== window.contentView else {
                setFocused(false, reason: reason)
                return
            }
            let panelRect = hostView.convert(hostView.bounds, to: nil)
            let responderRect = responderView.convert(responderView.bounds, to: nil)
            let isInsidePanel = responderView.isDescendant(of: hostView)
                || (
                    panelRect.width > 0
                        && panelRect.height > 0
                        && panelRect.contains(CGPoint(x: responderRect.midX, y: responderRect.midY))
                )
            setFocused(isInsidePanel, reason: isInsidePanel ? "panel_focus" : reason)
        }

        private func setFocused(_ focused: Bool, reason: String) {
            sidecarManager.updateFocus(
                pluginID: pluginID,
                panelID: panelID,
                isFocused: focused,
                reason: reason
            )
        }
    }
}

nonisolated enum PluginSidecarMenuAction: String, Hashable {
    case logs = "plugin.sidecar.logs.title"
    case restart = "plugin.sidecar.restart"
    case reload = "plugin.sidecar.reload"
    case clear = "plugin.sidecar.clear"

    static func items(for panel: TerminalPluginSidecarPanel) -> [Self] {
        if panel.isPureWebView { return [.reload] }
        return panel.kind == .chat ? [.logs, .restart, .clear] : [.logs, .restart]
    }

    var symbol: String {
        switch self {
        case .logs: return "terminal"
        case .restart, .reload: return "arrow.clockwise"
        case .clear: return "trash"
        }
    }
}

struct PluginSidecarSessionBody: View {
    @ObservedObject var session: TerminalPluginSidecarSession
    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    @ObservedObject var preferences: TerminalPreferences
    let hostBridge: TerminalPluginHostBridge
    @ObservedObject var placement: PluginSidecarPlacement
    @State private var showLogs = false

    @ObservedObject private var draft: Draft

    // Changing windows can recreate SwiftUI's graph, including its @State.
    // Keep the draft and page alive for the lifetime of the hosting view.
    @MainActor
    private final class Draft: ObservableObject {
        @Published var text = ""
        @Published var includeContext = true
        @Published var selectedProvider: AIProviderKind
        @Published var selectedModel: String
        @Published var page = PluginSidecarWebView.Page()

        init(preferences: TerminalPreferences) {
            selectedProvider = preferences.aiProvider
            selectedModel = preferences.aiModel.isEmpty ? preferences.aiProvider.defaultModel : preferences.aiModel
        }
    }

    init(
        session: TerminalPluginSidecarSession,
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        preferences: TerminalPreferences,
        placement: PluginSidecarPlacement
    ) {
        self.session = session
        self.plugin = plugin
        self.panel = panel
        self.preferences = preferences
        self.hostBridge = session.hostBridge
        self.placement = placement
        draft = Draft(preferences: preferences)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let error = session.lastError, !error.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
            }
            switch panel.kind {
            case .chat:
                chatContent
            case .webview:
                webviewContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(preferences.skin.sidebarBackground)
        .tint(preferences.skin.accent)
        .preferredColorScheme(preferences.skin.preferredColorScheme)
        .background(PluginSidecarFocusObserverView(
            pluginID: plugin.id, panelID: panel.id, isOccludedByOverlay: placement.overlay,
            sidecarManager: .shared
        ))
        .task(id: "\(plugin.id)::\(panel.id)") {
            if !session.isRunning {
                do {
                    try await session.start()
                } catch {
                    // `session.lastError` or alert surfaces failure cleanly
                }
            }
        }
        .popover(isPresented: $showLogs) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L10n.string("plugin.sidecar.logs.title"))
                        .font(.headline)
                    Spacer()
                    Text("\(plugin.displayName) · \(session.isRunning ? "Running" : "Stopped")")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                ScrollView {
                    if session.logs.isEmpty {
                        Text(L10n.string("plugin.sidecar.logs.empty"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(session.logs.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(14)
            .frame(width: 420, height: 260)
        }
    }

    private var header: some View {
        let allPanels = TerminalPluginStore.shared.enabledSidecarPanels()
        return HStack(spacing: 8) {
            Image(systemName: panel.symbol)
                .foregroundStyle(preferences.skin.accent)
            if allPanels.count > 1 && !placement.isDetached {
                Menu {
                    ForEach(allPanels.indices, id: \.self) { idx in
                        let entry = allPanels[idx]
                        Button {
                            NotificationCenter.default.post(
                                name: .openPluginSidecar,
                                object: nil,
                                userInfo: [
                                    "pluginID": entry.plugin.id,
                                    "panelID": entry.panel.id,
                                    "forceOpen": true,
                                ]
                            )
                        } label: {
                            Label(entry.panel.title, systemImage: entry.panel.symbol)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(panel.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        Text("\(plugin.displayName) · \(panel.kind == .chat ? "Chat" : "WebView")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(panel.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text("\(plugin.displayName) · \(panel.kind == .chat ? "Chat" : "WebView")")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            let placementHelp = L10n.string(placement.isDetached ? "plugin.sidecar.dock" : "plugin.sidecar.detach")
            Button(action: placement.toggle) {
                Image(systemName: placement.isDetached ? "sidebar.right" : "arrow.up.right.square")
                    .frame(width: 20, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text(placementHelp))
            .help(placementHelp)
            moreMenu
            Button(action: placement.dismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help(L10n.string("action.close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var moreMenu: some View {
        Menu {
            ForEach(PluginSidecarMenuAction.items(for: panel), id: \.self) { action in
                if action == .clear { Divider() }
                Button(role: action == .clear ? .destructive : nil) {
                    switch action {
                    case .logs: showLogs = true
                    case .restart: Task { await session.restart() }
                    case .reload: draft.page = PluginSidecarWebView.Page()
                    case .clear: session.clearMessages()
                    }
                } label: {
                    Label(L10n.string(action.rawValue), systemImage: action.symbol)
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 20, height: 22)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(L10n.string("plugin.sidecar.more")))
        .help(L10n.string("plugin.sidecar.more"))
    }

    private var chatContent: some View {
        VStack(spacing: 0) {
            if plugin.permissions.contains("ai.chat") || plugin.permissions.contains("terminal.read_context") {
                chatToolbar
                Divider()
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if session.messages.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L10n.format("plugin.sidecar.empty.title", panel.title))
                                    .font(.subheadline.weight(.medium))
                                Text(L10n.string("plugin.sidecar.empty.detail"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(session.messages) { msg in
                            messageRow(msg)
                                .id(msg.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: session.messages.count) { _ in
                    if let last = session.messages.last {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(last.id, anchor: .bottom)
                        }
                    }
                }
            }

            if let status = session.statusText, !status.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button(L10n.string("action.stop")) {
                        session.cancelActiveWork()
                    }
                    .font(.caption)
                    .buttonStyle(.borderless)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(preferences.skin.controlFill.opacity(0.45))
            }

            Divider()
            composer
        }
    }

    private var chatToolbar: some View {
        HStack(spacing: 8) {
            if plugin.permissions.contains("ai.chat") {
                Picker("", selection: $draft.selectedProvider) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.name).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 120)
                .onChange(of: draft.selectedProvider) { next in
                    draft.selectedModel = next == preferences.aiProvider && !preferences.aiModel.isEmpty
                        ? preferences.aiModel
                        : next.defaultModel
                }

                TextField("Model", text: $draft.selectedModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .controlSize(.small)
            }
            Spacer(minLength: 4)
            if plugin.permissions.contains("terminal.read_context") {
                Toggle(L10n.string("plugin.sidecar.context_toggle"), isOn: $draft.includeContext)
                    .toggleStyle(.checkbox)
                    .font(.caption)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func messageRow(_ message: SidecarChatMessage) -> some View {
        let isUser = message.role == "user"
        return VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                Text(LocalizedStringKey(message.text))
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if message.isStreaming {
                    ProgressView()
                        .controlSize(.mini)
                }
                if !message.actions.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(message.actions) { action in
                            Button {
                                Task { await session.sendAction(action) }
                            } label: {
                                Label(
                                    action.label,
                                    systemImage: action.kind == "fill"
                                        ? "terminal"
                                        : (action.kind == "playbook" ? "list.bullet.rectangle" : "sparkles")
                                )
                                .font(.caption)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(10)
            .background(
                isUser
                    ? preferences.skin.accent.opacity(0.16)
                    : preferences.skin.controlFill.opacity(0.65)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(
                L10n.string("plugin.sidecar.input.placeholder"),
                text: $draft.text,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .lineLimit(1...6)
            .font(.callout)
            .padding(8)
            .background(preferences.skin.controlFill.opacity(0.55))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onSubmit {
                submitDraft()
            }

            Button {
                submitDraft()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(10)
    }

    private func submitDraft() {
        let text = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft.text = ""
        Task {
            await session.sendUserMessage(
                text,
                includeTerminalContext: draft.includeContext,
                provider: draft.selectedProvider.rawValue,
                model: draft.selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    @ViewBuilder
    private var webviewContent: some View {
        if let webEntry = panel.webEntry {
            let htmlURL = plugin.directory.appendingPathComponent(webEntry)
            if FileManager.default.fileExists(atPath: htmlURL.path) {
                PluginSidecarWebView(
                    page: draft.page,
                    webEntry: webEntry,
                    plugin: plugin,
                    pluginDirectory: plugin.directory,
                    pluginID: plugin.id,
                    panelID: panel.id,
                    skin: preferences.skin,
                    session: session,
                    hostBridge: hostBridge
                )
                .id(ObjectIdentifier(draft.page))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(L10n.format("plugin.error.missing_export", webEntry))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            Text(L10n.string("plugin.sidecar.webview.missing_entry"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Sandboxed local URL scheme handler serving `museterm-plugin://plugin/<relPath>` strictly
/// from `pluginDirectory`. Enables ES modules (`<script type="module">`), relative assets,
/// and `localStorage` without CORS errors while forbidding network access or path escapes.
final class PluginLocalSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "museterm-plugin"
    static let host = "plugin"

    private let rootDirectory: URL

    init(pluginDirectory: URL) {
        self.rootDirectory = pluginDirectory.resolvingSymlinksInPath().standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == Self.host else {
            urlSchemeTask.didFailWithError(URLError(.unsupportedURL))
            return
        }

        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawPath.isEmpty, !rawPath.contains("..") else {
            urlSchemeTask.didFailWithError(URLError(.noPermissionsToReadFile))
            return
        }

        let candidate = rootDirectory.appendingPathComponent(rawPath)
        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let rootPrefix = rootDirectory.path.hasSuffix("/") ? rootDirectory.path : (rootDirectory.path + "/")
        guard resolved.path.hasPrefix(rootPrefix),
              FileManager.default.fileExists(atPath: resolved.path),
              let data = try? Data(contentsOf: resolved) else {
            urlSchemeTask.didFailWithError(URLError(.fileDoesNotExist))
            return
        }

        let mime = Self.mimeType(for: resolved.pathExtension.lowercased())
        let headers: [String: String] = [
            "Content-Type": mime,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store",
        ]
        if let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } else {
            urlSchemeTask.didFailWithError(URLError(.cannotLoadFromNetwork))
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs", "cjs": return "application/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "svg": return "image/svg+xml"
        case "png": return "image/png"
        case "webp": return "image/webp"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "wasm": return "application/wasm"
        case "mp3": return "audio/mpeg"
        case "wav": return "audio/wav"
        case "ogg": return "audio/ogg"
        default: return "application/octet-stream"
        }
    }
}

/// Sandboxed local WKWebView for `kind: "webview"` Sidecar panels.
/// - Non-persistent data store (isolated storage/cookies)
/// - Serves assets via `museterm-plugin://plugin/...` strictly inside `pluginDirectory`
/// - Exposes `window.museterm = { postMessage, onMessage, onLifecycle, onOpen, onClose, onVisibilityChange, onFocus, onBlur, sidecar, pluginId, panelId, locale, theme }`
/// - Injects MuseTerm `--mt-*` skin tokens + `--willdeep-*` / `window.willdeep` compatibility shims
/// A web panel is a narrower client than its plugin's Worker.
nonisolated enum SidecarWebRequest {
    static func permits(_ method: String, isMainFrame: Bool) -> Bool {
        guard isMainFrame else { return false }
        switch method {
        case "host.sidecar.open", "host.sidecar.close",
             "host.sidecar.setWidth", "host.sidecar.getState":
            return true
        default:
            return false
        }
    }
}

private struct PluginSidecarWebView: NSViewRepresentable {
    @MainActor
    final class Page {
        var webView: WKWebView?
        var coordinator: Coordinator?
    }

    let page: Page
    let webEntry: String
    let plugin: TerminalPlugin
    let pluginDirectory: URL
    let pluginID: String
    let panelID: String
    let skin: TerminalVisualSkin
    let session: TerminalPluginSidecarSession
    let hostBridge: TerminalPluginHostBridge

    func makeCoordinator() -> Coordinator {
        if let coordinator = page.coordinator { return coordinator }
        let coordinator = Coordinator(
            plugin: plugin,
            pluginDirectory: pluginDirectory,
            session: session,
            hostBridge: hostBridge
        )
        page.coordinator = coordinator
        return coordinator
    }

    func makeNSView(context: Context) -> WKWebView {
        if let webView = page.webView { return webView }
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "musetermSidecar")
        contentController.add(context.coordinator, name: "musetermSidecarRPC")
        let locale = Locale.preferredLanguages.first ?? "zh-Hans"
        let isDark = skin.preferredColorScheme == .dark
        let cssBlock = Self.jsonString(Self.sidecarSkinCSS(for: skin))
        let bridgeScript = """
        (function() {
          window.__musetermListeners = [];
          window.__musetermLifecycleListeners = [];
          const typedLifecycle = {
            open: [],
            close: [],
            visibilityChange: [],
            focus: [],
            blur: []
          };
          const pendingRPC = new Map();
          let nextRPCId = 1;

          function callSidecarRPC(method, params) {
            return new Promise((resolve, reject) => {
              const id = String(nextRPCId++);
              pendingRPC.set(id, { resolve, reject });
              window.webkit.messageHandlers.musetermSidecarRPC.postMessage(JSON.stringify({
                id,
                method,
                params: params || {}
              }));
            });
          }

          function addTypedListener(kind, cb) {
            if (typeof cb !== "function" || !typedLifecycle[kind]) return () => {};
            typedLifecycle[kind].push(cb);
            return () => {
              const idx = typedLifecycle[kind].indexOf(cb);
              if (idx >= 0) typedLifecycle[kind].splice(idx, 1);
            };
          }

          window.museterm = {
            pluginId: \(Self.jsonString(pluginID)),
            panelId: \(Self.jsonString(panelID)),
            locale: \(Self.jsonString(locale)),
            theme: \(Self.jsonString(isDark ? "dark" : "light")),
            postMessage(payload) {
              window.webkit.messageHandlers.musetermSidecar.postMessage(JSON.stringify(payload));
            },
            onMessage(cb) {
              if (typeof cb === "function") window.__musetermListeners.push(cb);
            },
            onLifecycle(cb) {
              if (typeof cb !== "function") return () => {};
              window.__musetermLifecycleListeners.push(cb);
              return () => {
                const idx = window.__musetermLifecycleListeners.indexOf(cb);
                if (idx >= 0) window.__musetermLifecycleListeners.splice(idx, 1);
              };
            },
            onOpen(cb) { return addTypedListener("open", cb); },
            onClose(cb) { return addTypedListener("close", cb); },
            onVisibilityChange(cb) { return addTypedListener("visibilityChange", cb); },
            onFocus(cb) { return addTypedListener("focus", cb); },
            onBlur(cb) { return addTypedListener("blur", cb); },
            sidecar: {
              open(options) { return callSidecarRPC("host.sidecar.open", options || {}); },
              close(options) { return callSidecarRPC("host.sidecar.close", options || {}); },
              setWidth(options) { return callSidecarRPC("host.sidecar.setWidth", options || {}); },
              getState(options) { return callSidecarRPC("host.sidecar.getState", options || {}); }
            }
          };
          window.willdeep = window.willdeep || {
            getContext() {
              return { locale: window.museterm.locale };
            }
          };
          window.__musetermApplySkin = function(cssText, theme) {
            if (theme) window.museterm.theme = theme;
            let el = document.getElementById("museterm-sidecar-skin");
            if (!el) {
              el = document.createElement("style");
              el.id = "museterm-sidecar-skin";
              (document.head || document.documentElement).appendChild(el);
            }
            el.textContent = cssText;
          };
          window.__musetermDeliver = function(jsonText) {
            let payload;
            try { payload = JSON.parse(jsonText); } catch { payload = jsonText; }
            for (const cb of window.__musetermListeners) {
              try { cb(payload); } catch {}
            }
          };
          window.__musetermDeliverLifecycle = function(jsonText) {
            let event;
            try { event = JSON.parse(jsonText); } catch { return; }
            const bucket = event && event.type ? typedLifecycle[event.type] : null;
            if (Array.isArray(bucket)) {
              for (const cb of bucket.slice()) {
                try { cb(event); } catch {}
              }
            }
            for (const cb of window.__musetermLifecycleListeners.slice()) {
              try { cb(event); } catch {}
            }
          };
          window.__musetermSidecarReply = function(id, ok, payloadJSON, errorMessage) {
            const entry = pendingRPC.get(id);
            if (!entry) return;
            pendingRPC.delete(id);
            if (ok) {
              let data = {};
              try { data = JSON.parse(payloadJSON); } catch {}
              entry.resolve(data);
            } else {
              entry.reject(new Error(errorMessage || "Host RPC failed"));
            }
          };
          const initialCSS = \(cssBlock);
          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", () => window.__musetermApplySkin(initialCSS), { once: true });
          } else {
            window.__musetermApplySkin(initialCSS);
          }
        })();
        """
        contentController.addUserScript(WKUserScript(
            source: bridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .nonPersistent()
        let schemeHandler = PluginLocalSchemeHandler(pluginDirectory: pluginDirectory)
        config.setURLSchemeHandler(schemeHandler, forURLScheme: PluginLocalSchemeHandler.scheme)
        context.coordinator.schemeHandler = schemeHandler

        let webView = WKWebView(frame: .zero, configuration: config)
        page.webView = webView
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        context.coordinator.lastSkin = skin
        session.onWebMessageFromPlugin = { [weak webView] json in
            let escaped = Self.jsonString(json)
            webView?.evaluateJavaScript("window.__musetermDeliver && window.__musetermDeliver(\(escaped));")
        }
        session.onLifecycleEventForWebView = { [weak coordinator = context.coordinator] event in
            coordinator?.deliverLifecycleEvent(event)
        }

        let normalizedEntry = webEntry.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let entryURL = URL(string: "\(PluginLocalSchemeHandler.scheme)://\(PluginLocalSchemeHandler.host)/\(normalizedEntry)") {
            webView.load(URLRequest(url: entryURL))
        } else {
            let fallbackURL = pluginDirectory.appendingPathComponent(webEntry)
            webView.loadFileURL(fallbackURL, allowingReadAccessTo: pluginDirectory)
        }
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if context.coordinator.lastSkin != skin {
            context.coordinator.lastSkin = skin
            let cssJS = Self.jsonString(Self.sidecarSkinCSS(for: skin))
            let themeJS = Self.jsonString(skin.preferredColorScheme == .dark ? "dark" : "light")
            nsView.evaluateJavaScript("window.__musetermApplySkin && window.__musetermApplySkin(\(cssJS), \(themeJS));")
        }
    }

    // Dismantling the SwiftUI wrapper also happens during a window transfer.
    // The page owns its message handlers. Session callbacks reference it weakly.

    private static func sidecarSkinCSS(for skin: TerminalVisualSkin) -> String {
        let base = PluginSkinTokens.cssVariablesBlock(for: skin)
        return base + "\n:root { --willdeep-bg: var(--mt-bg); --willdeep-fg: var(--mt-fg); }\n"
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    private static func jsonObjectString(_ dict: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let plugin: TerminalPlugin
        let pluginDirectory: URL
        let session: TerminalPluginSidecarSession
        let hostBridge: TerminalPluginHostBridge
        var schemeHandler: PluginLocalSchemeHandler?
        var lastSkin: TerminalVisualSkin?
        weak var webView: WKWebView?
        private var isDocumentLoaded = false
        private var pendingLifecycleEvents: [PluginSidecarLifecycleEvent] = []

        init(
            plugin: TerminalPlugin,
            pluginDirectory: URL,
            session: TerminalPluginSidecarSession,
            hostBridge: TerminalPluginHostBridge
        ) {
            self.plugin = plugin
            self.pluginDirectory = pluginDirectory.standardizedFileURL
            self.session = session
            self.hostBridge = hostBridge
        }

        func deliverLifecycleEvent(_ event: PluginSidecarLifecycleEvent) {
            if isDocumentLoaded {
                evaluateLifecycle(event)
            } else {
                pendingLifecycleEvents.append(event)
                if pendingLifecycleEvents.count > 32 {
                    pendingLifecycleEvents.removeFirst(pendingLifecycleEvents.count - 32)
                }
            }
        }

        private func evaluateLifecycle(_ event: PluginSidecarLifecycleEvent) {
            let json = PluginSidecarWebView.jsonObjectString(event.payloadDictionary)
            let escaped = PluginSidecarWebView.jsonString(json)
            webView?.evaluateJavaScript("window.__musetermDeliverLifecycle && window.__musetermDeliverLifecycle(\(escaped));")
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let webView, message.webView === webView, let text = message.body as? String else { return }
            let name = message.name
            let isMainFrame = message.frameInfo.isMainFrame
            Task { @MainActor [weak self] in
                guard let self else { return }
                if name == "musetermSidecar" {
                    await self.session.sendWebMessageFromView(text)
                } else if name == "musetermSidecarRPC" {
                    await self.handleSidecarRPC(text, isMainFrame: isMainFrame)
                }
            }
        }

        private func handleSidecarRPC(_ jsonText: String, isMainFrame: Bool) async {
            guard isMainFrame else { return }
            guard let data = jsonText.data(using: .utf8),
                  let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = envelope["id"] as? String,
                  let method = envelope["method"] as? String else { return }
            guard SidecarWebRequest.permits(method, isMainFrame: isMainFrame),
                  let params = envelope["params"] as? [String: Any] else {
                deliverRPCReply(id: id, ok: false, payloadJSON: "{}", errorMessage: "invalid_sidecar_request")
                return
            }
            do {
                let result = try await hostBridge.handleRPC(
                    method: method,
                    params: params,
                    plugin: plugin,
                    session: session
                )
                deliverRPCReply(
                    id: id,
                    ok: true,
                    payloadJSON: PluginSidecarWebView.jsonObjectString(result),
                    errorMessage: nil
                )
            } catch {
                deliverRPCReply(
                    id: id,
                    ok: false,
                    payloadJSON: "{}",
                    errorMessage: error.localizedDescription
                )
            }
        }

        private func deliverRPCReply(id: String, ok: Bool, payloadJSON: String, errorMessage: String?) {
            let idJS = PluginSidecarWebView.jsonString(id)
            let payloadJS = PluginSidecarWebView.jsonString(payloadJSON)
            let errJS = errorMessage.map(PluginSidecarWebView.jsonString) ?? "null"
            let js = "window.__musetermSidecarReply && window.__musetermSidecarReply(\(idJS), \(ok ? "true" : "false"), \(payloadJS), \(errJS));"
            webView?.evaluateJavaScript(js, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isDocumentLoaded = true
            let queued = pendingLifecycleEvents
            pendingLifecycleEvents.removeAll()
            if !queued.isEmpty {
                for event in queued {
                    evaluateLifecycle(event)
                }
            } else if session.lifecycleState.isOpen {
                let state = session.lifecycleState
                evaluateLifecycle(PluginSidecarLifecycleEvent(
                    kind: .open,
                    pluginID: plugin.id,
                    panelID: session.panel.id,
                    isOpen: true,
                    isVisible: state.isVisible,
                    isFocused: false,
                    reason: "webview_loaded"
                ))
                if state.isVisible {
                    evaluateLifecycle(PluginSidecarLifecycleEvent(
                        kind: .visibilityChange,
                        pluginID: plugin.id,
                        panelID: session.panel.id,
                        isOpen: true,
                        isVisible: true,
                        isFocused: false,
                        reason: "webview_loaded"
                    ))
                }
                if state.isFocused {
                    evaluateLifecycle(PluginSidecarLifecycleEvent(
                        kind: .focus,
                        pluginID: plugin.id,
                        panelID: session.panel.id,
                        isOpen: true,
                        isVisible: true,
                        isFocused: true,
                        reason: "webview_loaded"
                    ))
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if url.scheme?.lowercased() == PluginLocalSchemeHandler.scheme,
               url.host?.lowercased() == PluginLocalSchemeHandler.host {
                decisionHandler(.allow)
                return
            }
            if url.isFileURL,
               url.standardizedFileURL.path.hasPrefix(pluginDirectory.path) {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
        }
    }
}
