import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Full-featured Plugin Center for MuseTerm:
/// - Installed plugins management (Bun/Node badges, Sidecar launch, permissions, preferences)
/// - Remote Registry / GitHub Index discovery & one-click install / update
/// - Local `.zip` drag-and-drop or file picker installation
/// - Custom registry source management & Bun runtime configuration
struct PluginCenterView: View {
    private enum Tab: String, CaseIterable {
        case installed
        case discover
        case registries
    }

    @ObservedObject var pluginStore: TerminalPluginStore
    @ObservedObject var preferences: TerminalPreferences

    @State private var activeTab: Tab = .installed
    @State private var searchQuery = ""
    @State private var bunPath = TerminalPluginRuntime.configuredBunPath()
    @State private var nodePath = TerminalPluginRuntime.configuredNodePath()
    @State private var bunVersionText: String?
    @State private var showAdvancedRuntime = false

    @State private var sources: [TerminalPluginRegistrySource] = TerminalPluginRegistryClient.loadSources()
    @State private var discoveredEntries: [TerminalPluginRegistryEntry] = []
    @State private var isRefreshingRegistry = false
    @State private var installingIDs: Set<String> = []
    @State private var statusMessage = ""
    @State private var statusIsError = false
    @State private var isDropTargeted = false

    @State private var newRegistryName = ""
    @State private var newRegistryURL = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerBar
            runtimeBar
            tabBar

            if !statusMessage.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(statusIsError ? .orange : .green)
                    Text(statusMessage)
                        .font(.caption)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        statusMessage = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(8)
                .background((statusIsError ? Color.orange : Color.green).opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            switch activeTab {
            case .installed:
                installedSection
            case .discover:
                discoverSection
            case .registries:
                registriesSection
            }
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(preferences.skin.accent, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .background(preferences.skin.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay {
                        Label(L10n.string("plugin.center.drop_zip"), systemImage: "doc.zipper")
                            .font(.headline)
                    }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDroppedFiles(providers)
        }
        .onAppear {
            refreshBunStatus()
        }
    }

    // MARK: - Header & Runtime

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.string("plugin.center.title"))
                    .font(.headline)
                Text(L10n.string("plugin.center.subtitle"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                chooseZipPlugin()
            } label: {
                Label(L10n.string("plugin.center.install_zip"), systemImage: "doc.zipper")
            }
            Button {
                chooseLocalFolder()
            } label: {
                Label(L10n.string("plugin.install.choose"), systemImage: "folder.badge.plus")
            }
            Button {
                pluginStore.reload()
                refreshBunStatus()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help(L10n.string("plugin.reload"))
        }
    }

    private var runtimeBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: bunVersionText != nil ? "bolt.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(bunVersionText != nil ? .green : .orange)
                if let version = bunVersionText,
                   let url = TerminalPluginRuntime.detectBunExecutable(configuredPath: bunPath) {
                    Text(L10n.format("plugin.runtime.bun_ready", version))
                        .font(.caption.weight(.medium))
                    Text(url.path)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text(L10n.string("plugin.runtime.bun_missing"))
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button(L10n.string(showAdvancedRuntime ? "plugin.runtime.hide_paths" : "plugin.runtime.configure_paths")) {
                    showAdvancedRuntime.toggle()
                }
                .font(.caption)
                .buttonStyle(.borderless)
            }

            if showAdvancedRuntime {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Bun:")
                            .font(.caption)
                            .frame(width: 44, alignment: .leading)
                        TextField("/Users/you/.bun/bin/bun", text: $bunPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .onChange(of: bunPath) { value in
                                UserDefaults.standard.set(value, forKey: TerminalPluginRuntime.bunPathKey)
                                refreshBunStatus()
                            }
                    }
                    HStack {
                        Text("Node:")
                            .font(.caption)
                            .frame(width: 44, alignment: .leading)
                        TextField(L10n.string("plugin.node.path"), text: $nodePath)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .onChange(of: nodePath) { value in
                                UserDefaults.standard.set(value, forKey: TerminalPluginSettings.nodePathKey)
                            }
                    }
                }
            }
        }
        .padding(10)
        .background(preferences.skin.controlFill.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
    }

    private var tabBar: some View {
        HStack {
            Picker("", selection: $activeTab) {
                Text(L10n.format("plugin.center.tab.installed", pluginStore.plugins.count)).tag(Tab.installed)
                Text(L10n.string("plugin.center.tab.discover")).tag(Tab.discover)
                Text(L10n.string("plugin.center.tab.registries")).tag(Tab.registries)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: activeTab) { tab in
                if tab == .discover && discoveredEntries.isEmpty {
                    Task { await refreshRegistries() }
                }
            }
        }
    }

    // MARK: - Installed Tab

    private var installedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(L10n.string("plugin.center.search_placeholder"), text: $searchQuery)
                .textFieldStyle(.roundedBorder)

            let filtered = pluginStore.plugins.filter { plugin in
                let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !q.isEmpty else { return true }
                return plugin.displayName.lowercased().contains(q)
                    || plugin.id.lowercased().contains(q)
                    || plugin.description.lowercased().contains(q)
            }

            if filtered.isEmpty {
                Text(L10n.string("plugin.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(filtered) { plugin in
                    installedCard(plugin)
                }
            }
        }
    }

    private func installedCard(_ plugin: TerminalPlugin) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(plugin.displayName)
                            .font(.subheadline.weight(.semibold))
                        badge(
                            TerminalPluginRuntime.requiresBun(entry: plugin.entry, preference: plugin.runtime) ? "Bun TS" : "JS",
                            color: .accentColor
                        )
                        if !plugin.sidecarPanels.isEmpty {
                            badge("Sidecar", color: .purple)
                        }
                    }
                    Text("\(plugin.id) · v\(plugin.version) · \(sourceTitle(plugin))")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    if !plugin.description.isEmpty {
                        Text(plugin.description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                Toggle(L10n.string(plugin.enabled ? "plugin.disable" : "plugin.enable"), isOn: Binding(
                    get: { plugin.enabled },
                    set: { requested in
                        if requested {
                            confirmEnable(plugin)
                        } else {
                            PluginSidecarHostManager.shared.stop(pluginID: plugin.id)
                            pluginStore.setEnabled(false, id: plugin.id)
                        }
                    }
                ))
                .toggleStyle(.switch)
                .labelsHidden()

                if !plugin.isBundled {
                    Button(role: .destructive) {
                        PluginSidecarHostManager.shared.stop(pluginID: plugin.id)
                        pluginStore.remove(id: plugin.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(L10n.string("plugin.remove"))
                }
            }

            if plugin.enabled && (!plugin.sidecarPanels.isEmpty || !plugin.modalSurfaces.isEmpty || !plugin.stageWidgets.isEmpty) {
                HStack(spacing: 6) {
                    ForEach(plugin.sidecarPanels) { panel in
                        Button {
                            NotificationCenter.default.post(
                                name: .openPluginSidecar,
                                object: nil,
                                userInfo: ["pluginID": plugin.id, "panelID": panel.id]
                            )
                        } label: {
                            Label(L10n.format("plugin.sidecar.open_action", panel.title), systemImage: panel.symbol)
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ForEach(plugin.modalSurfaces) { surface in
                        Button {
                            NotificationCenter.default.post(
                                name: .openPluginModal,
                                object: nil,
                                userInfo: ["pluginID": plugin.id, "surfaceID": surface.id]
                            )
                        } label: {
                            Label(L10n.format("plugin.sidecar.open_action", surface.title), systemImage: surface.symbol)
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    ForEach(plugin.stageWidgets) { widget in
                        Button {
                            PluginDesktopPetManager.shared.selectStagePlugin(pluginID: plugin.id)
                        } label: {
                            Label(
                                PluginDesktopPetManager.shared.activePluginID == plugin.id && PluginDesktopPetManager.shared.isVisible
                                    ? L10n.format("plugin.stage.active_action", widget.title)
                                    : L10n.format("plugin.stage.activate_action", widget.title),
                                systemImage: widget.symbol
                            )
                            .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Text(plugin.permissions.map(Self.permissionDescription).joined(separator: "\n"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if plugin.requiresPermissionReview {
                Text(L10n.string("plugin.permission.review_required"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !plugin.preferences.isEmpty {
                Divider().padding(.vertical, 2)
                Text(L10n.string("plugin.preferences.title"))
                    .font(.caption.weight(.semibold))
                ForEach(plugin.preferences, id: \.name) { preference in
                    TerminalPluginPreferenceEditor(pluginID: plugin.id, preference: preference)
                }
            }

            if !plugin.screenProviders.isEmpty && plugin.permissions.contains("agent.screen.read") {
                Button(L10n.string("plugin.screen.debug.action")) {
                    testPluginScreen(plugin)
                }
                .font(.caption)
            }
        }
        .padding(10)
        .background(preferences.skin.controlFill.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Discover Tab (Server / GitHub Registry)

    private var discoverSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField(L10n.string("plugin.center.search_registry"), text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await refreshRegistries() }
                } label: {
                    if isRefreshingRegistry {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(L10n.string("plugin.center.refresh"), systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshingRegistry)
            }

            let filtered = discoveredEntries.filter { entry in
                let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !q.isEmpty else { return true }
                return entry.displayName.lowercased().contains(q)
                    || entry.id.lowercased().contains(q)
                    || entry.description.lowercased().contains(q)
                    || entry.tags.contains { $0.lowercased().contains(q) }
            }

            if isRefreshingRegistry && discoveredEntries.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.string("plugin.center.loading_registry"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 12)
            } else if filtered.isEmpty {
                Text(L10n.string("plugin.center.discover_empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(filtered) { entry in
                    discoverCard(entry)
                }
            }
        }
    }

    private func discoverCard(_ entry: TerminalPluginRegistryEntry) -> some View {
        let installed = pluginStore.plugins.first { $0.id == entry.id }
        let isInstalling = installingIDs.contains(entry.id)
        let hasUpdate = installed != nil && installed?.version != entry.version

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(entry.displayName)
                            .font(.subheadline.weight(.semibold))
                        if entry.runtime == .bun {
                            badge("Bun TS", color: .accentColor)
                        }
                        if entry.hasSidecar {
                            badge("Sidecar", color: .purple)
                        }
                    }
                    Text("\(entry.id) · v\(entry.version) · \(entry.registryName)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isInstalling {
                    ProgressView().controlSize(.small)
                } else if let installed, !hasUpdate {
                    Text(L10n.format("plugin.center.installed_badge", installed.version))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Button(L10n.string(hasUpdate ? "plugin.center.update" : "plugin.install")) {
                        Task { await installEntry(entry, allowReplace: hasUpdate) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            if !entry.description.isEmpty {
                Text(entry.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !entry.tags.isEmpty {
                HStack(spacing: 4) {
                    ForEach(entry.tags.prefix(5), id: \.self) { tag in
                        badge("#\(tag)", color: .secondary)
                    }
                }
            }
        }
        .padding(10)
        .background(preferences.skin.controlFill.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Registries Tab

    private var registriesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("plugin.registry.description"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach($sources) { $source in
                HStack(spacing: 8) {
                    Toggle("", isOn: $source.enabled)
                        .labelsHidden()
                        .onChange(of: source.enabled) { _ in
                            TerminalPluginRegistryClient.saveSources(sources)
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(source.name).font(.subheadline.weight(.medium))
                            if source.isBuiltIn {
                                badge(L10n.string("plugin.registry.official"), color: .accentColor)
                            }
                        }
                        Text(source.urlString)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if !source.isBuiltIn {
                        Button(role: .destructive) {
                            sources.removeAll { $0.id == source.id }
                            TerminalPluginRegistryClient.saveSources(sources)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .padding(8)
                .background(preferences.skin.controlFill.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string("plugin.registry.add_title"))
                    .font(.caption.weight(.semibold))
                TextField(L10n.string("plugin.registry.name_placeholder"), text: $newRegistryName)
                    .textFieldStyle(.roundedBorder)
                TextField("https://raw.githubusercontent.com/org/repo/main/index.json", text: $newRegistryURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption.monospaced())
                Button(L10n.string("plugin.registry.add_button")) {
                    addRegistrySource()
                }
                .disabled(newRegistryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          || newRegistryURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - Actions

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private func refreshBunStatus() {
        if let url = TerminalPluginRuntime.detectBunExecutable(configuredPath: bunPath) {
            bunVersionText = TerminalPluginRuntime.version(of: url) ?? "installed"
        } else {
            bunVersionText = nil
        }
    }

    private func refreshRegistries() async {
        isRefreshingRegistry = true
        defer { isRefreshingRegistry = false }
        var combined: [TerminalPluginRegistryEntry] = []
        var seen = Set<String>()
        var errors: [String] = []

        for source in sources where source.enabled {
            do {
                let entries = try await TerminalPluginRegistryClient.fetchEntries(from: source)
                for entry in entries where seen.insert(entry.id).inserted {
                    combined.append(entry)
                }
            } catch {
                errors.append("\(source.name): \(error.localizedDescription)")
            }
        }

        // Also include local catalog checkout if available on disk.
        let localIndex = TerminalPluginCatalog.load()
        if !localIndex.plugins.isEmpty {
            for local in localIndex.plugins where seen.insert(local.name).inserted {
                combined.append(TerminalPluginRegistryEntry(
                    id: local.name,
                    version: local.version,
                    displayName: local.name,
                    description: local.description,
                    author: nil,
                    repository: nil,
                    tags: ["local-catalog"],
                    permissions: [],
                    runtime: .auto,
                    hasSidecar: false,
                    downloadURL: nil,
                    sha256: nil,
                    github: nil,
                    registryName: L10n.string("plugin.source.catalog"),
                    localCatalogDirectory: localIndex.directory
                ))
            }
        }

        discoveredEntries = combined
        if !errors.isEmpty && combined.isEmpty {
            showStatus(errors.joined(separator: " · "), isError: true)
        } else if !errors.isEmpty {
            showStatus(L10n.format("plugin.center.partial_refresh", errors.joined(separator: " · ")), isError: true)
        }
    }

    private func installEntry(_ entry: TerminalPluginRegistryEntry, allowReplace: Bool) async {
        installingIDs.insert(entry.id)
        defer { installingIDs.remove(entry.id) }
        do {
            let installed = try await pluginStore.installFromRegistryEntry(entry, allowReplace: allowReplace)
            showStatus(L10n.format("plugin.center.installed_ok", installed.displayName), isError: false)
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func chooseZipPlugin() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip]
        panel.prompt = L10n.string("plugin.center.install_zip")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        installZipFile(url)
    }

    private func installZipFile(_ url: URL) {
        do {
            let installed = try pluginStore.installZip(from: url, source: "zip", allowReplace: true)
            showStatus(L10n.format("plugin.center.installed_ok", installed.displayName), isError: false)
            activeTab = .installed
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.string("plugin.install.choose")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try pluginStore.installLocal(from: url)
            showStatus(L10n.string("plugin.install.done"), isError: false)
            activeTab = .installed
        } catch {
            showStatus(error.localizedDescription, isError: true)
        }
    }

    private func handleDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                if url.pathExtension.lowercased() == "zip" {
                    installZipFile(url)
                } else {
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        do {
                            try pluginStore.installLocal(from: url)
                            showStatus(L10n.string("plugin.install.done"), isError: false)
                            activeTab = .installed
                        } catch {
                            showStatus(error.localizedDescription, isError: true)
                        }
                    }
                }
            }
        }
        return true
    }

    private func addRegistrySource() {
        let name = newRegistryName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawURL = newRegistryURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: rawURL), TerminalPluginRegistrySource.isAllowedRegistryURL(url) else {
            showStatus(L10n.string("plugin.registry.error.invalid_url"), isError: true)
            return
        }
        sources.append(TerminalPluginRegistrySource(id: UUID(), name: name, urlString: url.absoluteString, enabled: true, isBuiltIn: false))
        TerminalPluginRegistryClient.saveSources(sources)
        newRegistryName = ""
        newRegistryURL = ""
        showStatus(L10n.string("plugin.registry.added"), isError: false)
    }

    private func confirmEnable(_ plugin: TerminalPlugin) {
        let alert = NSAlert()
        alert.messageText = L10n.format("plugin.enable.confirm.title", plugin.displayName)
        alert.informativeText = plugin.permissions.map(Self.permissionDescription).joined(separator: "\n")
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string("plugin.enable"))
        alert.addButton(withTitle: L10n.string("action.cancel"))
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            pluginStore.setEnabled(true, id: plugin.id)
        }
    }

    private func testPluginScreen(_ plugin: TerminalPlugin) {
        guard let context = TerminalToolBridge.shared.pluginScreenDebugContext(
            pluginID: plugin.id, tabSelector: nil
        ) else {
            showStatus(L10n.string("plugin.screen.debug.unavailable"), isError: true)
            return
        }
        showStatus(L10n.string("plugin.screen.debug.running"), isError: false)
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = TerminalPluginScreenDebug.run(context)
            DispatchQueue.main.async {
                showStatus(outcome.message, isError: !outcome.ok)
            }
        }
    }

    private func sourceTitle(_ plugin: TerminalPlugin) -> String {
        if plugin.isBundled { return L10n.string("plugin.source.bundled") }
        if plugin.source == "zip" { return "ZIP" }
        if plugin.source.hasPrefix("registry:") { return L10n.string("plugin.source.registry") }
        return plugin.source == "local"
            ? L10n.string("plugin.source.local")
            : L10n.string("plugin.source.catalog")
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    static func permissionDescription(_ permission: String) -> String {
        switch permission {
        case "palette": return L10n.string("plugin.permission.palette")
        case "terminal.fill": return L10n.string("plugin.permission.terminal_fill")
        case "ai.suggest": return L10n.string("plugin.permission.ai_suggest")
        case "recording.observe": return L10n.string("plugin.permission.recording_observe")
        case "agent.screen.read": return L10n.string("plugin.permission.agent_screen_read")
        case "agent.auto_respond": return L10n.string("plugin.permission.agent_auto_respond")
        case "agent.key_remap": return L10n.string("plugin.permission.agent_key_remap")
        case "attention.hook": return L10n.string("plugin.permission.attention_hook")
        case "sidecar.panel": return L10n.string("plugin.permission.sidecar_panel")
        case "ai.chat": return L10n.string("plugin.permission.ai_chat")
        case "terminal.read_context": return L10n.string("plugin.permission.terminal_read_context")
        case "terminal.tabs": return L10n.string("plugin.permission.terminal_tabs")
        case "terminal.inspect": return L10n.string("plugin.permission.terminal_inspect")
        case "playbook.draft": return L10n.string("plugin.permission.playbook_draft")
        case "storage": return L10n.string("plugin.permission.storage")
        case "paste.history": return L10n.string("plugin.permission.paste_history")
        case "ui.modal": return L10n.string("plugin.permission.ui_modal")
        case "ui.stage": return L10n.string("plugin.permission.ui_stage")
        case "app.guide": return L10n.string("plugin.permission.app_guide")
        default: return L10n.string("plugin.permission.unknown")
        }
    }
}
