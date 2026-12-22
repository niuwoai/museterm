import AppKit
import Combine
import SwiftUI
import WebKit

extension Notification.Name {
    static let openPluginSidecar = Notification.Name("museTermOpenPluginSidecar")
}

/// Compact sidebar toolbar button to toggle or pick an enabled plugin Sidecar panel.
struct PluginSidecarToolbarButton: View {
    @ObservedObject private var pluginStore = TerminalPluginStore.shared

    var body: some View {
        let panels = pluginStore.enabledSidecarPanels()
        if panels.count == 1, let entry = panels.first {
            Button {
                NotificationCenter.default.post(
                    name: .openPluginSidecar,
                    object: nil,
                    userInfo: ["pluginID": entry.plugin.id, "panelID": entry.panel.id]
                )
            } label: {
                Image(systemName: entry.panel.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .help(entry.panel.title)
        } else if panels.count > 1 {
            Menu {
                ForEach(panels, id: \.panel.id) { entry in
                    Button {
                        NotificationCenter.default.post(
                            name: .openPluginSidecar,
                            object: nil,
                            userInfo: ["pluginID": entry.plugin.id, "panelID": entry.panel.id]
                        )
                    } label: {
                        Label(entry.panel.title, systemImage: entry.panel.symbol)
                    }
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24, height: 24)
            .help(L10n.string("plugin.sidecar.menu.help"))
        }
    }
}

/// Manages long-lived Sidecar plugin sessions across panel toggles and tab switches.
@MainActor
final class PluginSidecarHostManager: ObservableObject {
    static let shared = PluginSidecarHostManager()

    private struct Key: Hashable {
        let pluginID: String
        let panelID: String
    }

    private var sessions: [Key: TerminalPluginSidecarSession] = [:]
    private let hostBridge = TerminalPluginHostBridge()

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
/// (`kind == .chat`) or a sandboxed local WebView (`kind == .webview`) driven by a Bun plugin.
struct PluginSidecarPanelView: View {
    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    @ObservedObject var workspace: TerminalWorkspace
    @ObservedObject var preferences: TerminalPreferences
    let onDismiss: () -> Void

    @State private var width: CGFloat = 390
    @State private var dragStartWidth: CGFloat?
    @State private var showLogs = false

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
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(preferences.skin.sidebarBackground)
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
                        width = min(max(base - value.translation.width, 320), 600)
                    }
                    .onEnded { _ in dragStartWidth = nil }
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
        HStack(spacing: 8) {
            Image(systemName: panel.symbol)
                .foregroundStyle(preferences.skin.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(panel.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text("\(plugin.displayName) · \(panel.kind == .chat ? "Chat" : "WebView")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                showLogs.toggle()
            } label: {
                Image(systemName: "terminal")
            }
            .buttonStyle(.borderless)
            .help(L10n.string("plugin.sidecar.logs.title"))

            Button {
                session.stop()
                Task { try? await session.start() }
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
                    htmlURL: htmlURL,
                    pluginDirectory: plugin.directory,
                    pluginID: plugin.id,
                    panelID: panel.id,
                    isDark: preferences.skin.preferredColorScheme == .dark,
                    session: session
                )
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

/// Sandboxed local WKWebView for `kind: "webview"` Sidecar panels.
/// - Non-persistent data store (isolated storage/cookies)
/// - Restricts navigation strictly to local files inside `pluginDirectory`
/// - Exposes `window.museterm = { postMessage(payload), onMessage(cb), pluginId, panelId, theme }`
private struct PluginSidecarWebView: NSViewRepresentable {
    let htmlURL: URL
    let pluginDirectory: URL
    let pluginID: String
    let panelID: String
    let isDark: Bool
    let session: TerminalPluginSidecarSession

    func makeCoordinator() -> Coordinator {
        Coordinator(pluginDirectory: pluginDirectory, session: session)
    }

    func makeNSView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        contentController.add(context.coordinator, name: "musetermSidecar")
        let bridgeScript = """
        window.__musetermListeners = [];
        window.museterm = {
          pluginId: \(Self.jsonString(pluginID)),
          panelId: \(Self.jsonString(panelID)),
          theme: \(Self.jsonString(isDark ? "dark" : "light")),
          postMessage(payload) {
            window.webkit.messageHandlers.musetermSidecar.postMessage(JSON.stringify(payload));
          },
          onMessage(cb) {
            if (typeof cb === "function") window.__musetermListeners.push(cb);
          }
        };
        window.__musetermDeliver = function(jsonText) {
          let payload;
          try { payload = JSON.parse(jsonText); } catch { payload = jsonText; }
          for (const cb of window.__musetermListeners) {
            try { cb(payload); } catch {}
          }
        };
        """
        contentController.addUserScript(WKUserScript(
            source: bridgeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        context.coordinator.webView = webView
        session.onWebMessageFromPlugin = { [weak webView] json in
            let escaped = Self.jsonString(json)
            webView?.evaluateJavaScript("window.__musetermDeliver && window.__musetermDeliver(\(escaped));")
        }
        webView.loadFileURL(htmlURL, allowingReadAccessTo: pluginDirectory)
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "musetermSidecar")
        coordinator.session.onWebMessageFromPlugin = nil
    }

    private static func jsonString(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return text
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let pluginDirectory: URL
        let session: TerminalPluginSidecarSession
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
            if url.isFileURL,
               url.standardizedFileURL.path.hasPrefix(pluginDirectory.path) {
                decisionHandler(.allow)
                return
            }
            decisionHandler(.cancel)
        }
    }
}
