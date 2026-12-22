import Foundation

nonisolated enum TerminalPluginRuntimeKind: String, Codable, Equatable, Sendable {
    case bun
    case node
}

nonisolated enum TerminalPluginRuntimePreference: String, Codable, Equatable, Sendable {
    case auto
    case bun
    case node
}

/// Resolves and runs the plugin runtime. Prefers Bun (native TypeScript + ESM) and
/// retains full backwards compatibility with existing Node.js plugins.
nonisolated enum TerminalPluginRuntime {
    static let bunPathKey = "plugin.bun.path"
    static let nodePathKey = TerminalPluginSettings.nodePathKey

    struct ResolvedRuntime: Equatable, Sendable {
        let kind: TerminalPluginRuntimeKind
        let executableURL: URL
    }

    static func configuredBunPath() -> String {
        UserDefaults.standard.string(forKey: bunPathKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func configuredNodePath() -> String {
        UserDefaults.standard.string(forKey: nodePathKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func detectBunExecutable(configuredPath: String? = nil) -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates: [String] = []
        let configured = (configuredPath ?? configuredBunPath()).trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty { candidates.append(configured) }
        if let resourceURL = Bundle.main.resourceURL {
            candidates.append(resourceURL.appendingPathComponent("bun").path)
            candidates.append(resourceURL.appendingPathComponent("runtime/bun").path)
        }
        candidates.append(contentsOf: [
            "\(home)/.bun/bin/bun",
            "/opt/homebrew/bin/bun",
            "/usr/local/bin/bun",
            "/usr/bin/bun",
        ])
        for path in candidates where !path.isEmpty {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func detectNodeExecutable(configuredPath: String? = nil) -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        let configured = (configuredPath ?? configuredNodePath()).trimmingCharacters(in: .whitespacesAndNewlines)
        if !configured.isEmpty { candidates.append(configured) }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
        ])
        for path in candidates where !path.isEmpty {
            if fm.isExecutableFile(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    static func kind(for executableURL: URL) -> TerminalPluginRuntimeKind {
        let base = executableURL.lastPathComponent.lowercased()
        if base == "bun" || base.hasPrefix("bun-") { return .bun }
        return .node
    }

    static func requiresBun(entry: String, preference: TerminalPluginRuntimePreference) -> Bool {
        if preference == .bun { return true }
        let lower = entry.lowercased()
        return lower.hasSuffix(".ts") || lower.hasSuffix(".tsx") || lower.hasSuffix(".mts")
    }

    static func resolve(
        for plugin: TerminalPlugin,
        bunOverride: String? = nil,
        nodeOverride: String? = nil
    ) -> ResolvedRuntime? {
        let needsBun = requiresBun(entry: plugin.entry, preference: plugin.runtime)
        if needsBun {
            guard let bun = detectBunExecutable(configuredPath: bunOverride) else { return nil }
            return ResolvedRuntime(kind: .bun, executableURL: bun)
        }
        if plugin.runtime == .node {
            if let node = detectNodeExecutable(configuredPath: nodeOverride) {
                return ResolvedRuntime(kind: .node, executableURL: node)
            }
            if let bun = detectBunExecutable(configuredPath: bunOverride) {
                return ResolvedRuntime(kind: .bun, executableURL: bun)
            }
            return nil
        }
        // `.auto` with JS entry: prefer Bun if available, fall back to Node.
        if let bun = detectBunExecutable(configuredPath: bunOverride) {
            return ResolvedRuntime(kind: .bun, executableURL: bun)
        }
        if let node = detectNodeExecutable(configuredPath: nodeOverride) {
            return ResolvedRuntime(kind: .node, executableURL: node)
        }
        return nil
    }

    /// Best-effort single executable URL for legacy call sites that accept one `URL`.
    static func preferredExecutableURL(for plugin: TerminalPlugin? = nil) -> URL {
        if let plugin, let resolved = resolve(for: plugin) {
            return resolved.executableURL
        }
        if let bun = detectBunExecutable() { return bun }
        if let node = detectNodeExecutable() { return node }
        let configured = configuredBunPath()
        if !configured.isEmpty { return URL(fileURLWithPath: configured) }
        return URL(fileURLWithPath: configuredNodePath())
    }

    static func inlineArguments(kind: TerminalPluginRuntimeKind, script: String) -> [String] {
        switch kind {
        case .bun:
            return ["-e", script]
        case .node:
            return ["--input-type=module", "-e", script]
        }
    }

    static func version(of executableURL: URL) -> String? {
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else { return nil }
        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["--version"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return text?.isEmpty == false ? text : nil
        } catch {
            return nil
        }
    }
}
