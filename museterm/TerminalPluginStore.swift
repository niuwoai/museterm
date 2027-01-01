import Combine
import Foundation

/// Installed plugins live under Application Support, one directory each, mode 0700.
/// A plugin stays disabled until the user confirms its permissions.
final class TerminalPluginStore: ObservableObject {
    static let shared: TerminalPluginStore = {
        if let root = ProcessInfo.processInfo.environment["MUSETERM_PLUGIN_TEST_ROOT"], !root.isEmpty {
            return TerminalPluginStore(directory: URL(fileURLWithPath: root, isDirectory: true))
        }
        return TerminalPluginStore()
    }()

    @Published private(set) var plugins: [TerminalPlugin] = []
    @Published var lastError = ""

    private let directoryOverride: URL?
    private let bundledDirectoryOverride: URL?
    private let fileManager = FileManager.default
    private static let sensitivePermissions: Set<String> = [
        "agent.screen.read",
        "agent.auto_respond",
        "agent.key_remap",
        "attention.hook",
        "sidecar.panel",
        "ai.chat",
        "terminal.tabs",
        "terminal.inspect",
        "terminal.read_context",
        "playbook.draft",
        "paste.history",
        "ui.modal",
        "ui.stage",
        "app.guide",
    ]

    init(directory: URL? = nil, bundledDirectory: URL? = nil) {
        directoryOverride = directory
        if let bundledDirectory {
            bundledDirectoryOverride = bundledDirectory
        } else if directory != nil {
            bundledDirectoryOverride = nil
        } else {
            bundledDirectoryOverride = Bundle.main.resourceURL?
                .appendingPathComponent("BundledPlugins", isDirectory: true)
        }
        reload()
    }

    var directory: URL {
        if let directoryOverride { return directoryOverride }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MuseTerm", isDirectory: true)
            .appendingPathComponent("Plugins", isDirectory: true)
    }

    var dataRootDirectory: URL {
        directory.deletingLastPathComponent().appendingPathComponent("PluginData", isDirectory: true)
    }

    func pluginDataDirectory(for id: String) -> URL {
        let dir = dataRootDirectory.appendingPathComponent(Self.directoryName(for: id), isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    var pasteHistoryDirectory: URL {
        let dir = dataRootDirectory
            .appendingPathComponent("_shared", isDirectory: true)
            .appendingPathComponent("paste-history", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir
    }

    func enabledSidecarPanels() -> [(plugin: TerminalPlugin, panel: TerminalPluginSidecarPanel)] {
        enabledPlugins(with: "sidecar.panel")
            .flatMap { plugin in
                plugin.sidecarPanels.map { (plugin: plugin, panel: $0) }
            }
            .sorted { lhs, rhs in
                if lhs.panel.priority != rhs.panel.priority { return lhs.panel.priority > rhs.panel.priority }
                return lhs.panel.title.localizedStandardCompare(rhs.panel.title) == .orderedAscending
            }
    }

    /// Enabled sidecar panels that opted into an icon entry on the right sidebar rail.
    func enabledSidebarEntryPanels() -> [(plugin: TerminalPlugin, panel: TerminalPluginSidecarPanel)] {
        enabledSidecarPanels().filter { $0.panel.sidebarEntry }
    }

    func enabledModalSurfaces() -> [(plugin: TerminalPlugin, surface: TerminalPluginModalSurface)] {
        enabledPlugins(with: "ui.modal")
            .flatMap { plugin in
                plugin.modalSurfaces.map { (plugin: plugin, surface: $0) }
            }
            .sorted { lhs, rhs in
                if lhs.surface.priority != rhs.surface.priority { return lhs.surface.priority > rhs.surface.priority }
                return lhs.surface.title.localizedStandardCompare(rhs.surface.title) == .orderedAscending
            }
    }

    func enabledStageWidgets() -> [(plugin: TerminalPlugin, widget: TerminalPluginStageWidget)] {
        enabledPlugins(with: "ui.stage")
            .flatMap { plugin in
                plugin.stageWidgets.map { (plugin: plugin, widget: $0) }
            }
            .sorted { lhs, rhs in
                if lhs.widget.priority != rhs.widget.priority { return lhs.widget.priority > rhs.widget.priority }
                return lhs.widget.title.localizedStandardCompare(rhs.widget.title) == .orderedAscending
            }
    }

    func reload() {
        plugins = load()
        Task { @MainActor in
            PluginUIEventBus.shared.emitPluginsChanged()
        }
    }

    /// Copies a local directory. The copy is marked unsigned and stays disabled.
    func installLocal(from source: URL) throws {
        let package = try Data(contentsOf: source.appendingPathComponent("package.json"))
        let draft = try Self.draft(from: package)
        let destination = directory.appendingPathComponent(Self.directoryName(for: draft.id), isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            throw TerminalPluginError.failed(L10n.format("plugin.error.already_installed", draft.displayName))
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.copyItem(at: source, to: destination)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
        try writeState(id: draft.id, enabled: false, source: "local")
        reload()
    }

    /// Installs one package named by the catalog, with `--omit=dev --ignore-scripts`.
    /// A lifecycle script or a file/git dependency is rejected before npm runs.
    func installFromCatalog(packageName: String, version: String, catalogDirectory: URL, nodeExecutable: URL) throws {
        let source = catalogDirectory.appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent(packageName, isDirectory: true)
        let package = try Data(contentsOf: source.appendingPathComponent("package.json"))
        let draft = try Self.draft(from: package)
        guard draft.id == packageName else {
            throw TerminalPluginError.failed(L10n.format("plugin.error.invalid_response", packageName))
        }
        let destination = directory.appendingPathComponent(Self.directoryName(for: draft.id), isDirectory: true)
        if fileManager.fileExists(atPath: destination.path) {
            throw TerminalPluginError.failed(L10n.format("plugin.error.already_installed", draft.displayName))
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let staging = directory.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        try fileManager.copyItem(at: source, to: staging)
        try TerminalPluginInstaller.installDependencies(
            in: staging,
            nodeExecutable: nodeExecutable
        )
        let installed = try Data(contentsOf: staging.appendingPathComponent("package.json"))
        _ = try Self.draft(from: installed)
        try fileManager.moveItem(at: staging, to: destination)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
        try writeState(id: draft.id, enabled: false, source: "catalog:\(version)")
        reload()
    }

    func setEnabled(_ enabled: Bool, id: String) {
        guard let plugin = plugins.first(where: { $0.id == id }) else { return }
        var state = readState() ?? [:]
        var record = state[id] ?? PluginState(enabled: enabled, source: plugin.source)
        record.enabled = enabled
        record.source = plugin.source
        if enabled {
            // Enabling means the user just confirmed the permissions shown in the alert.
            record.confirmedPermissions = plugin.permissions
            record.requiresPermissionReview = false
        }
        state[id] = record
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? write(state)
        reload()
    }

    /// Safely validates and installs a plugin from a local `.zip` archive (or downloaded GitHub/server archive).
    @discardableResult
    func installZip(
        from zipURL: URL,
        source: String = "zip",
        subpath: String? = nil,
        allowReplace: Bool = false,
        runtimeExecutable: URL? = nil
    ) throws -> TerminalPlugin {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = directory.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: staging) }
        let extracted = try TerminalPluginArchiveInstaller.extractAndValidate(
            zipURL: zipURL,
            into: staging,
            subpath: subpath
        )
        let draft = extracted.draft
        let destination = directory.appendingPathComponent(Self.directoryName(for: draft.id), isDirectory: true)
        let existed = fileManager.fileExists(atPath: destination.path)
        if existed && !allowReplace {
            throw TerminalPluginError.failed(L10n.format("plugin.error.already_installed", draft.displayName))
        }
        if extracted.hasDependencies {
            let exe = runtimeExecutable ?? TerminalPluginRuntime.preferredExecutableURL()
            try TerminalPluginInstaller.installDependencies(in: extracted.rootDirectory, nodeExecutable: exe)
            // Re-validate manifest after dependency install.
            let installedPkg = try Data(contentsOf: extracted.rootDirectory.appendingPathComponent("package.json"))
            _ = try Self.draft(from: installedPkg)
        }
        let existingState = readState()?[draft.id]
        if existed {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: extracted.rootDirectory, to: destination)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.path)
        var state = readState() ?? [:]
        if existed, var prev = existingState {
            prev.source = source
            // Keep enabled only if permissions did not grow; otherwise require re-confirmation.
            let confirmed = Set(prev.confirmedPermissions ?? [])
            if prev.enabled && !Set(draft.permissions).isSubset(of: confirmed) {
                prev.enabled = false
                prev.requiresPermissionReview = true
            }
            state[draft.id] = prev
            try write(state)
        } else {
            try writeState(id: draft.id, enabled: false, source: source)
        }
        reload()
        guard let installed = plugins.first(where: { $0.id == draft.id }) else {
            throw TerminalPluginError.failed(L10n.format("plugin.error.failed", draft.displayName))
        }
        return installed
    }

    /// Downloads and installs a plugin entry from a remote server or GitHub repository registry.
    @MainActor
    @discardableResult
    func installFromRegistryEntry(
        _ entry: TerminalPluginRegistryEntry,
        allowReplace: Bool = false
    ) async throws -> TerminalPlugin {
        if let localDir = entry.localCatalogDirectory {
            let runtime = TerminalPluginRuntime.preferredExecutableURL()
            if allowReplace { remove(id: entry.id) }
            try installFromCatalog(
                packageName: entry.id,
                version: entry.version,
                catalogDirectory: localDir,
                nodeExecutable: runtime
            )
            guard let installed = plugins.first(where: { $0.id == entry.id }) else {
                throw TerminalPluginError.failed(L10n.format("plugin.error.failed", entry.displayName))
            }
            return installed
        }
        guard let zipRemoteURL = entry.resolvedZipURL else {
            throw TerminalPluginError.failed(L10n.string("plugin.registry.error.missing_download"))
        }
        let downloaded = try await TerminalPluginRegistryClient.downloadZip(
            from: zipRemoteURL,
            expectedSHA256: entry.sha256
        )
        defer { try? FileManager.default.removeItem(at: downloaded) }
        return try installZip(
            from: downloaded,
            source: "registry:\(entry.registryName):\(entry.version)",
            subpath: entry.resolvedSubpath,
            allowReplace: allowReplace
        )
    }

    func remove(id: String) {
        if let plugin = plugins.first(where: { $0.id == id }), plugin.isBundled {
            return
        }
        let destination = directory.appendingPathComponent(Self.directoryName(for: id), isDirectory: true)
        try? fileManager.removeItem(at: destination)
        let dataDir = dataRootDirectory.appendingPathComponent(Self.directoryName(for: id), isDirectory: true)
        try? fileManager.removeItem(at: dataDir)
        if var state = readState() {
            state.removeValue(forKey: id)
            try? write(state)
        }
        reload()
    }

    func enabledPlugins(with permission: String) -> [TerminalPlugin] {
        plugins.filter { $0.enabled && $0.permissions.contains(permission) }
    }

    private func load() -> [TerminalPlugin] {
        var state = readState() ?? [:]
        let userEntries = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let bundledEntries: [URL]
        if let bundledDirectoryOverride {
            bundledEntries = (try? fileManager.contentsOfDirectory(
                at: bundledDirectoryOverride,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
        } else {
            bundledEntries = []
        }

        var stateChanged = false
        var seenIDs = Set<String>()
        let candidateEntries: [(url: URL, isBundled: Bool)] =
            userEntries.map { ($0, false) } + bundledEntries.map { ($0, true) }

        let plugins = candidateEntries.compactMap { candidate -> TerminalPlugin? in
            let entry = candidate.url
            guard let data = try? Data(contentsOf: entry.appendingPathComponent("package.json")),
                  case .success(let draft) = TerminalPluginManifest.read(packageData: data) else { return nil }
            guard seenIDs.insert(draft.id).inserted else { return nil }
            let defaultSource = candidate.isBundled ? "bundled:\(draft.version)" : "local"
            var record = state[draft.id]
            let isFirstLaunchBundledAutoEnable = candidate.isBundled && draft.defaultEnabled && record == nil
            var enabled = record?.enabled ?? isFirstLaunchBundledAutoEnable
            let hasSensitive = draft.permissions.contains(where: Self.sensitivePermissions.contains)
            if isFirstLaunchBundledAutoEnable {
                // Only first-party bundled companion plugins may start enabled on first launch.
                // Third-party plugins always start disabled until the user explicitly confirms permissions.
                record = PluginState(
                    enabled: true,
                    source: defaultSource,
                    confirmedPermissions: draft.permissions,
                    requiresPermissionReview: false
                )
                state[draft.id] = record
                stateChanged = true
            } else if enabled {
                if let confirmed = record?.confirmedPermissions {
                    // A plugin that gains a permission must be confirmed again before it runs.
                    if !Set(draft.permissions).isSubset(of: Set(confirmed)) {
                        enabled = false
                        record?.enabled = false
                        record?.requiresPermissionReview = true
                        state[draft.id] = record
                        stateChanged = true
                    }
                } else if hasSensitive {
                    // New sensitive permissions: an already-enabled plugin must opt in explicitly.
                    enabled = false
                    record?.enabled = false
                    record?.requiresPermissionReview = true
                    state[draft.id] = record
                    stateChanged = true
                } else {
                    // Older state files did not record what the user confirmed. Treat the current
                    // permissions as confirmed once, then require confirmation for future growth.
                    record?.confirmedPermissions = draft.permissions
                    record?.requiresPermissionReview = false
                    state[draft.id] = record
                    stateChanged = true
                }
            } else if record?.requiresPermissionReview == true {
                let confirmed = record?.confirmedPermissions ?? []
                let stillGrowing = confirmed.isEmpty
                    ? hasSensitive
                    : !Set(draft.permissions).isSubset(of: Set(confirmed))
                if !stillGrowing {
                    // A later manifest update removed the extra permission; the hint is stale.
                    record?.requiresPermissionReview = false
                    state[draft.id] = record
                    stateChanged = true
                }
            }
            let effectiveSource = candidate.isBundled ? defaultSource : (record?.source ?? defaultSource)
            return TerminalPlugin(
                id: draft.id,
                directory: entry,
                displayName: draft.displayName,
                description: draft.description,
                version: draft.version,
                runtime: draft.runtime,
                permissions: draft.permissions,
                commands: draft.commands,
                preferences: draft.preferences,
                screenProviders: draft.screenProviders,
                autoRespondProviders: draft.autoRespondProviders,
                keyRemaps: draft.keyRemaps,
                attentionHooks: draft.attentionHooks,
                sidecarPanels: draft.sidecarPanels,
                modalSurfaces: draft.modalSurfaces,
                stageWidgets: draft.stageWidgets,
                defaultEnabled: draft.defaultEnabled,
                suggestExport: draft.suggestExport.isEmpty ? nil : draft.suggestExport,
                recordingExport: draft.recordingExport.isEmpty ? nil : draft.recordingExport,
                enabled: enabled,
                source: effectiveSource,
                requiresPermissionReview: record?.requiresPermissionReview ?? false,
                entry: draft.entry
            )
        }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if stateChanged {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try? write(state)
        }
        return plugins
    }

    private struct PluginState: Codable {
        var enabled: Bool
        var source: String
        var confirmedPermissions: [String]? = nil
        var requiresPermissionReview: Bool? = nil
    }

    private func readState() -> [String: PluginState]? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("state.json")) else { return nil }
        return try? JSONDecoder().decode([String: PluginState].self, from: data)
    }

    private func writeState(id: String, enabled: Bool, source: String) throws {
        var state = readState() ?? [:]
        state[id] = PluginState(enabled: enabled, source: source)
        try write(state)
    }

    private func write(_ state: [String: PluginState]) throws {
        let data = try JSONEncoder().encode(state)
        try data.write(to: directory.appendingPathComponent("state.json"), options: .atomic)
    }

    private static func draft(from data: Data) throws -> TerminalPluginManifest.PluginDraft {
        switch TerminalPluginManifest.read(packageData: data) {
        case .success(let draft): return draft
        case .failure(let failure):
            throw TerminalPluginError.failed(failure.issues.map { "\($0.path) \($0.message)" }.joined(separator: "\n"))
        }
    }

    /// A package scope separator cannot be a path component.
    static func directoryName(for packageID: String) -> String {
        packageID.replacingOccurrences(of: "/", with: "__")
    }
}
