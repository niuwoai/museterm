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
    private let fileManager = FileManager.default

    init(directory: URL? = nil) {
        directoryOverride = directory
        reload()
    }

    var directory: URL {
        if let directoryOverride { return directoryOverride }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("MuseTerm", isDirectory: true)
            .appendingPathComponent("Plugins", isDirectory: true)
    }

    func reload() {
        plugins = load()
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
        guard var state = readState(), state[id] != nil else { return }
        state[id]?.enabled = enabled
        if enabled, let plugin = plugins.first(where: { $0.id == id }) {
            // Enabling means the user just confirmed the permissions shown in the alert.
            state[id]?.confirmedPermissions = plugin.permissions
            state[id]?.requiresPermissionReview = false
        }
        try? write(state)
        reload()
    }

    func remove(id: String) {
        let destination = directory.appendingPathComponent(Self.directoryName(for: id), isDirectory: true)
        try? fileManager.removeItem(at: destination)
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
        guard let entries = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return [] }
        var stateChanged = false
        let plugins = entries.compactMap { entry -> TerminalPlugin? in
            guard let data = try? Data(contentsOf: entry.appendingPathComponent("package.json")),
                  case .success(let draft) = TerminalPluginManifest.read(packageData: data) else { return nil }
            var record = state[draft.id]
            var enabled = record?.enabled ?? false
            if enabled {
                if let confirmed = record?.confirmedPermissions {
                    // A plugin that gains a permission must be confirmed again before it runs.
                    if !Set(draft.permissions).isSubset(of: Set(confirmed)) {
                        enabled = false
                        record?.enabled = false
                        record?.requiresPermissionReview = true
                        state[draft.id] = record
                        stateChanged = true
                    }
                } else if draft.permissions.contains("agent.screen.read")
                            || draft.permissions.contains("agent.auto_respond") {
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
                    ? (draft.permissions.contains("agent.screen.read")
                        || draft.permissions.contains("agent.auto_respond"))
                    : !Set(draft.permissions).isSubset(of: Set(confirmed))
                if !stillGrowing {
                    // A later manifest update removed the extra permission; the hint is stale.
                    record?.requiresPermissionReview = false
                    state[draft.id] = record
                    stateChanged = true
                }
            }
            return TerminalPlugin(
                id: draft.id,
                directory: entry,
                displayName: draft.displayName,
                version: draft.version,
                permissions: draft.permissions,
                commands: draft.commands,
                preferences: draft.preferences,
                screenProviders: draft.screenProviders,
                autoRespondProviders: draft.autoRespondProviders,
                suggestExport: draft.suggestExport.isEmpty ? nil : draft.suggestExport,
                recordingExport: draft.recordingExport.isEmpty ? nil : draft.recordingExport,
                enabled: enabled,
                source: record?.source ?? "local",
                requiresPermissionReview: record?.requiresPermissionReview ?? false,
                entry: draft.entry
            )
        }.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if stateChanged { try? write(state) }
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
