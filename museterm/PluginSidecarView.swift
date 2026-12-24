import AppKit
import Combine
import SwiftUI
import WebKit

extension Notification.Name {
    static let openPluginSidecar = Notification.Name("museTermOpenPluginSidecar")
    static let togglePluginSidecar = Notification.Name("museTermTogglePluginSidecar")
}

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

/// Manages long-lived Sidecar plugin sessions and remembers the active sidecar panel across toggles.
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
    private var sessions: [Key: TerminalPluginSidecarSession] = [:]
    private let hostBridge = TerminalPluginHostBridge()

    func rememberActivePanel(pluginID: String, panelID: String) {
        UserDefaults.standard.set(pluginID, forKey: Keys.lastPluginID)
        UserDefaults.standard.set(panelID, forKey: Keys.lastPanelID)
    }

    func resolvePanelToOpen() -> (pluginID: String, panelID: String)? {
        let preferred = TerminalPluginStore.shared.enabledSidebarEntryPanels()
        let panels = preferred.isEmpty ? TerminalPluginStore.shared.enabledSidecarPanels() : preferred
        guard !panels.isEmpty else { return nil }
        if let savedPlugin = UserDefaults.standard.string(forKey: Keys.lastPluginID),
           let savedPanel = UserDefaults.standard.string(forKey: Keys.lastPanelID),
           panels.contains(where: { $0.plugin.id == savedPlugin && $0.panel.id == savedPanel }) {
            return (savedPlugin, savedPanel)
        }
        return (panels[0].plugin.id, panels[0].panel.id)
    }

    func session(
        for plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        workspace: TerminalWorkspace,
        preferences: TerminalPreferences
    ) -> TerminalPluginSidecarSession {
        hostBridge.workspace = workspace
        hostBridge.preferences = preferences
        let key = Key(pluginID: plugin.id, panelID: panel.id)
        if let existing = sessions[key], existing.plugin.version == plugin.version, existing.plugin.enabled == plugin.enabled {
            return existing
        }
        sessions[key]?.stop()
        let created = TerminalPluginSidecarSession(
            plugin: plugin,
            panel: panel,
            hostBridge: hostBridge
        )
        sessions[key] = created
        return created
    }

    func stop(pluginID: String) {
        let matching = sessions.keys.filter { $0.pluginID == pluginID }
        for key in matching {
            sessions.removeValue(forKey: key)?.stop()
        }
    }

    func stopAll() {
        for (_, session) in sessions { session.stop() }
        sessions.removeAll()
    }
}

/// Resizable right-side container hosting either a native SwiftUI Sidecar Chat panel
/// (`kind == .chat`) or a sandboxed local WebView (`kind == .webview`), respecting per-panel
/// `minWidth` / `defaultWidth` requirements declared in the plugin manifest.
struct PluginSidecarPanelView: View {
    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    @ObservedObject var workspace: TerminalWorkspace
    @ObservedObject var preferences: TerminalPreferences
    let onDismiss: () -> Void

    @State private var width: CGFloat = 390
    @State private var dragStartWidth: CGFloat?
    @State private var showLogs = false

    private var panelKey: String { "\(plugin.id)::\(panel.id)" }
    private var widthStorageKey: String { "plugin.sidecar.width.\(panelKey)" }
    private var minPanelWidth: CGFloat { CGFloat(panel.minWidth ?? 320) }
    private var maxPanelWidth: CGFloat { max(minPanelWidth + 320, 880) }
    private var defaultPanelWidth: CGFloat {
        let preferred = CGFloat(panel.defaultWidth ?? max(390, panel.minWidth ?? 390))
        return min(max(preferred, minPanelWidth), maxPanelWidth)
    }

    private var session: TerminalPluginSidecarSession {
        PluginSidecarHostManager.shared.session(
            for: plugin,
            panel: panel,
            workspace: workspace,
            preferences: preferences
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            resizeHandle
            PluginSidecarSessionBody(
                session: session,
                plugin: plugin,
                panel: panel,
                preferences: preferences,
                showLogs: $showLogs,
                onDismiss: onDismiss
            )
            .frame(width: max(width, minPanelWidth))
            .frame(maxHeight: .infinity)
            .background(preferences.skin.sidebarBackground)
        }
        .onAppear { syncWidthForCurrentPanel() }
        .onChange(of: panelKey) { _ in syncWidthForCurrentPanel() }
    }

    private func syncWidthForCurrentPanel() {
        let saved = UserDefaults.standard.double(forKey: widthStorageKey)
        if saved > 0 {
            width = min(max(CGFloat(saved), minPanelWidth), maxPanelWidth)
        } else {
            width = defaultPanelWidth
        }
    }

    private var resizeHandle: some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(preferences.skin.hairline.opacity(dragStartWidth != nil ? 0.9 : 0.45))
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if dragStartWidth == nil { dragStartWidth = width }
                        let base = dragStartWidth ?? width
                        width = min(max(base - value.translation.width, minPanelWidth), maxPanelWidth)
                    }
                    .onEnded { _ in
                        dragStartWidth = nil
                        UserDefaults.standard.set(Double(width), forKey: widthStorageKey)
                    }
            )
    }
}

private struct PluginSidecarSessionBody: View {
    @ObservedObject var session: TerminalPluginSidecarSession
    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    @ObservedObject var preferences: TerminalPreferences
    @Binding var showLogs: Bool
    let onDismiss: () -> Void

    @State private var draftText = ""
    @State private var includeContext = true
    @State private var selectedProvider: AIProviderKind
    @State private var selectedModel: String
    @State private var webReloadToken = 0

    init(
        session: TerminalPluginSidecarSession,
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        preferences: TerminalPreferences,
        showLogs: Binding<Bool>,
        onDismiss: @escaping () -> Void
    ) {
        self.session = session
        self.plugin = plugin
        self.panel = panel
        self.preferences = preferences
        self._showLogs = showLogs
        self.onDismiss = onDismiss
        _selectedProvider = State(initialValue: preferences.aiProvider)
        _selectedModel = State(initialValue: preferences.aiModel.isEmpty ? preferences.aiProvider.defaultModel : preferences.aiModel)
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
            if allPanels.count > 1 {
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
            if !panel.isPureWebView {
                Button {
                    showLogs.toggle()
                } label: {
                    Image(systemName: "terminal")
                }
                .buttonStyle(.borderless)
                .help(L10n.string("plugin.sidecar.logs.title"))
            }

            Button {
                if panel.isPureWebView {
                    webReloadToken += 1
                } else {
                    session.stop()
                    Task { try? await session.start() }
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help(L10n.string("plugin.sidecar.restart"))

            if panel.kind == .chat {
                Button {
                    session.clearMessages()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(L10n.string("plugin.sidecar.clear"))
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help(L10n.string("action.close"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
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
                Picker("", selection: $selectedProvider) {
                    ForEach(AIProviderKind.allCases) { kind in
                        Text(kind.name).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .frame(maxWidth: 120)
                .onChange(of: selectedProvider) { next in
                    selectedModel = next == preferences.aiProvider && !preferences.aiModel.isEmpty
                        ? preferences.aiModel
                        : next.defaultModel
                }

                TextField("Model", text: $selectedModel)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                    .controlSize(.small)
            }
            Spacer(minLength: 4)
            if plugin.permissions.contains("terminal.read_context") {
                Toggle(L10n.string("plugin.sidecar.context_toggle"), isOn: $includeContext)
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
                text: $draftText,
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
            .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(10)
    }

    private func submitDraft() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draftText = ""
        Task {
            await session.sendUserMessage(
                text,
                includeTerminalContext: includeContext,
                provider: selectedProvider.rawValue,
                model: selectedModel.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    @ViewBuilder
    private var webviewContent: some View {
        if let webEntry = panel.webEntry {
            let htmlURL = plugin.directory.appendingPathComponent(webEntry)
            if FileManager.default.fileExists(atPath: htmlURL.path) {
                PluginSidecarWebView(
                    webEntry: webEntry,
                    pluginDirectory: plugin.directory,
                    pluginID: plugin.id,
                    panelID: panel.id,
                    skin: preferences.skin,
                    session: session
                )
                .id("\(plugin.id)::\(panel.id)::\(webReloadToken)")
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
/// - Exposes `window.museterm = { postMessage(payload), onMessage(cb), pluginId, panelId, locale, theme }`
/// - Injects MuseTerm `--mt-*` skin tokens + `--willdeep-*` / `window.willdeep` compatibility shims
private struct PluginSidecarWebView: NSViewRepresentable {
    let webEntry: String
    let pluginDirectory: URL
    let pluginID: String
    let panelID: String
    let skin: TerminalVisualSkin
    let session: TerminalPluginSidecarSession

    func makeCoordinator() -> Coordinator {
        Coordinator(pluginDirectory: pluginDirectory, session: session)
    }

    func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "musetermSidecar")
        let locale = Locale.preferredLanguages.first ?? "zh-Hans"
        let isDark = skin.preferredColorScheme == .dark
        let cssBlock = Self.jsonString(Self.sidecarSkinCSS(for: skin))
        let bridgeScript = """
        (function() {
          window.__musetermListeners = [];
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
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        context.coordinator.lastSkin = skin
        session.onWebMessageFromPlugin = { [weak webView] json in
            let escaped = Self.jsonString(json)
            webView?.evaluateJavaScript("window.__musetermDeliver && window.__musetermDeliver(\(escaped));")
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

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "musetermSidecar")
        coordinator.session.onWebMessageFromPlugin = nil
    }

    private static func sidecarSkinCSS(for skin: TerminalVisualSkin) -> String {
        let base = PluginSkinTokens.cssVariablesBlock(for: skin)
        return base + "\n:root { --willdeep-bg: var(--mt-bg); --willdeep-fg: var(--mt-fg); }\n"
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let pluginDirectory: URL
        let session: TerminalPluginSidecarSession
        var schemeHandler: PluginLocalSchemeHandler?
        var lastSkin: TerminalVisualSkin?
        weak var webView: WKWebView?

        init(pluginDirectory: URL, session: TerminalPluginSidecarSession) {
            self.pluginDirectory = pluginDirectory.standardizedFileURL
            self.session = session
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "musetermSidecar", let text = message.body as? String else { return }
            Task { @MainActor in
                await session.sendWebMessageFromView(text)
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
