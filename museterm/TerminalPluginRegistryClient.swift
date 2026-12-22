import Foundation

/// A configured remote plugin registry (HTTP server or GitHub repository index.json).
nonisolated struct TerminalPluginRegistrySource: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var urlString: String
    var enabled: Bool = true
    var isBuiltIn: Bool = false

    static let officialDefault = TerminalPluginRegistrySource(
        id: UUID(uuidString: "A10E4B20-9C3D-4F11-B88A-000000000001")!,
        name: "MuseTerm Official Registry",
        urlString: "https://raw.githubusercontent.com/niuwoai/museterm-plugins-manifest/main/index.json",
        enabled: true,
        isBuiltIn: true
    )

    var url: URL? { URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) }

    static func isAllowedRegistryURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return false }
        if scheme == "https" { return true }
        if scheme == "http" && (host == "127.0.0.1" || host == "localhost" || host == "::1") { return true }
        return false
    }
}

/// One plugin entry fetched from a remote server or GitHub index.json.
nonisolated struct TerminalPluginRegistryEntry: Equatable, Identifiable, Sendable {
    struct GitHubSource: Codable, Equatable, Sendable {
        let repo: String
        var ref: String? = nil
        var subpath: String? = nil
    }

    let id: String
    let version: String
    let displayName: String
    let description: String
    let author: String?
    let repository: String?
    let tags: [String]
    let permissions: [String]
    let runtime: TerminalPluginRuntimePreference
    let hasSidecar: Bool
    let downloadURL: URL?
    let sha256: String?
    let github: GitHubSource?
    let registryName: String
    let localCatalogDirectory: URL?

    var resolvedZipURL: URL? {
        if let downloadURL { return downloadURL }
        if let github, !github.repo.isEmpty {
            let ref = (github.ref?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "main"
            return URL(string: "https://github.com/\(github.repo)/archive/refs/heads/\(ref).zip")
        }
        if let repository, let parsed = Self.githubRepo(from: repository) {
            return URL(string: "https://github.com/\(parsed)/archive/refs/heads/main.zip")
        }
        return nil
    }

    var resolvedSubpath: String? { github?.subpath }

    private static func githubRepo(from repository: String) -> String? {
        let cleaned = repository
            .replacingOccurrences(of: "git+", with: "")
            .replacingOccurrences(of: ".git", with: "")
        guard let url = URL(string: cleaned), url.host?.lowercased() == "github.com" else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        return "\(parts[0])/\(parts[1])"
    }
}

/// Fetches, parses, caches, and downloads plugins from HTTP server or GitHub repository registries.
nonisolated enum TerminalPluginRegistryClient {
    static let sourcesStorageKey = "plugin.registry.sources.v1"

    static func loadSources(defaults: UserDefaults = .standard) -> [TerminalPluginRegistrySource] {
        guard let data = defaults.data(forKey: sourcesStorageKey),
              let saved = try? JSONDecoder().decode([TerminalPluginRegistrySource].self, from: data),
              !saved.isEmpty else {
            return [.officialDefault]
        }
        return saved
    }

    static func saveSources(_ sources: [TerminalPluginRegistrySource], defaults: UserDefaults = .standard) {
        let list = sources.isEmpty ? [.officialDefault] : sources
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: sourcesStorageKey)
        }
    }

    /// Parses either a top-level array `[ { ... } ]` (legacy museterm-plugins-manifest format)
    /// or a structured object `{ "schemaVersion": 1, "name": "...", "plugins": [ ... ] }`.
    static func parseIndex(
        data: Data,
        registryName: String,
        baseURL: URL? = nil,
        localCatalogDirectory: URL? = nil
    ) throws -> [TerminalPluginRegistryEntry] {
        let raw = try JSONSerialization.jsonObject(with: data)
        let items: [[String: Any]]
        let effectiveRegistryName: String
        if let array = raw as? [[String: Any]] {
            items = array
            effectiveRegistryName = registryName
        } else if let object = raw as? [String: Any], let array = object["plugins"] as? [[String: Any]] {
            items = array
            effectiveRegistryName = (object["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                .nonEmptyOrNil ?? registryName
        } else {
            throw TerminalPluginError.invalidResponse("Registry index must be a JSON array or object with a plugins array.")
        }

        return items.compactMap { item -> TerminalPluginRegistryEntry? in
            let id = (item["name"] as? String ?? item["id"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let version = (item["version"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !version.isEmpty else { return nil }
            let displayName = localizedText(item["displayName"]) ?? id
            let description = localizedText(item["description"]) ?? ""
            let author = (item["author"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
            let repository = (item["repository"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
            let tags = (item["tags"] as? [String]) ?? []
            let permissions = (item["permissions"] as? [String]) ?? []
            let runtime = TerminalPluginRuntimePreference(rawValue: (item["runtime"] as? String ?? "auto").lowercased()) ?? .auto
            let hasSidecar = (item["hasSidecar"] as? Bool) ?? permissions.contains("sidecar.panel")
            let rawDownload = (item["downloadUrl"] as? String ?? item["downloadURL"] as? String ?? item["zipUrl"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let downloadURL: URL? = rawDownload.flatMap { candidate in
                if let absolute = URL(string: candidate), absolute.scheme != nil {
                    return TerminalPluginRegistrySource.isAllowedRegistryURL(absolute) ? absolute : nil
                }
                if let baseURL, let relative = URL(string: candidate, relativeTo: baseURL)?.absoluteURL {
                    return TerminalPluginRegistrySource.isAllowedRegistryURL(relative) ? relative : nil
                }
                return nil
            }
            let sha256 = (item["sha256"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
            var github: TerminalPluginRegistryEntry.GitHubSource?
            if let gh = item["github"] as? [String: Any], let repo = gh["repo"] as? String, !repo.isEmpty {
                github = .init(
                    repo: repo.trimmingCharacters(in: .whitespacesAndNewlines),
                    ref: (gh["ref"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil,
                    subpath: (gh["subpath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
                )
            }
            return TerminalPluginRegistryEntry(
                id: id,
                version: version,
                displayName: displayName,
                description: description,
                author: author,
                repository: repository,
                tags: tags,
                permissions: permissions,
                runtime: runtime,
                hasSidecar: hasSidecar,
                downloadURL: downloadURL,
                sha256: sha256,
                github: github,
                registryName: effectiveRegistryName,
                localCatalogDirectory: localCatalogDirectory
            )
        }
    }

    static func fetchEntries(
        from source: TerminalPluginRegistrySource,
        session: URLSession = .shared
    ) async throws -> [TerminalPluginRegistryEntry] {
        guard let url = source.url, TerminalPluginRegistrySource.isAllowedRegistryURL(url) else {
            throw TerminalPluginError.failed(L10n.string("plugin.registry.error.invalid_url"))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("MuseTerm/\(AppVersion.value)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw TerminalPluginError.failed("HTTP \(http.statusCode)")
        }
        return try parseIndex(data: data, registryName: source.name, baseURL: url)
    }

    static func downloadZip(
        from url: URL,
        expectedSHA256: String? = nil,
        session: URLSession = .shared
    ) async throws -> URL {
        guard TerminalPluginRegistrySource.isAllowedRegistryURL(url) else {
            throw TerminalPluginError.failed(L10n.string("plugin.registry.error.invalid_url"))
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.setValue("MuseTerm/\(AppVersion.value)", forHTTPHeaderField: "User-Agent")
        let (tempURL, response) = try await session.download(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: tempURL)
            throw TerminalPluginError.failed("HTTP \(http.statusCode)")
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-download-\(UUID().uuidString).zip")
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: tempURL, to: destination)
        if let expectedSHA256, !expectedSHA256.isEmpty {
            do {
                try TerminalPluginArchiveInstaller.verifySHA256(of: destination, expectedHex: expectedSHA256)
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
        }
        return destination
    }

    private static func localizedText(_ value: Any?) -> String? {
        if let text = value as? String {
            return text.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        }
        guard let map = value as? [String: Any] else { return nil }
        let preferred = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true ? "zh-Hans" : "en"
        if let primary = (map[preferred] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil {
            return primary
        }
        return (map["en"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
    }
}

private extension String {
    nonisolated var nonEmptyOrNil: String? {
        isEmpty ? nil : self
    }
}
