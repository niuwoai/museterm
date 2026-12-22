import Foundation

/// Host Capabilities Bridge for Sidecar plugins.
/// Enforces per-plugin permissions and keeps all API keys, secrets, and PTY write gates
/// strictly inside the Swift host process.
@MainActor
final class TerminalPluginHostBridge {
    weak var workspace: TerminalWorkspace?
    weak var preferences: TerminalPreferences?

    init(workspace: TerminalWorkspace? = nil, preferences: TerminalPreferences? = nil) {
        self.workspace = workspace
        self.preferences = preferences
    }

    func handleRPC(
        method: String,
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession
    ) async throws -> [String: Any] {
        switch method {
        case "host.ai.listProviders":
            try requirePermission("ai.chat", on: plugin)
            return listProvidersPayload()

        case "host.ai.streamChat":
            try requirePermission("ai.chat", on: plugin)
            return try await streamChat(params: params, session: session)

        case "host.terminal.getContext":
            try requirePermission("terminal.read_context", on: plugin)
            return terminalContextPayload()

        case "host.terminal.fill":
            try requirePermission("terminal.fill", on: plugin)
            guard let command = params["command"] as? String else {
                throw TerminalPluginError.invalidResponse("Missing command")
            }
            try fillTerminal(command: command, plugin: plugin)
            return ["ok": true]

        case "host.playbook.submitDraft":
            try requirePermission("playbook.draft", on: plugin)
            try submitPlaybookDraft(params: params)
            return ["ok": true]

        case "host.storage.get":
            try requirePermission("storage", on: plugin)
            guard let key = validStorageKey(params["key"] as? String) else {
                throw TerminalPluginError.invalidResponse("Invalid storage key")
            }
            let store = loadStorage(for: plugin.id)
            return ["value": store[key] ?? NSNull()]

        case "host.storage.set":
            try requirePermission("storage", on: plugin)
            guard let key = validStorageKey(params["key"] as? String) else {
                throw TerminalPluginError.invalidResponse("Invalid storage key")
            }
            var store = loadStorage(for: plugin.id)
            store[key] = params["value"] ?? NSNull()
            try saveStorage(store, for: plugin.id)
            return ["ok": true]

        case "host.storage.delete":
            try requirePermission("storage", on: plugin)
            guard let key = validStorageKey(params["key"] as? String) else {
                throw TerminalPluginError.invalidResponse("Invalid storage key")
            }
            var store = loadStorage(for: plugin.id)
            store.removeValue(forKey: key)
            try saveStorage(store, for: plugin.id)
            return ["ok": true]

        default:
            throw TerminalPluginError.invalidResponse("Unsupported host method: \(method)")
        }
    }

    func fillTerminal(command: String, plugin: TerminalPlugin) throws {
        guard let workspace else {
            throw TerminalPluginError.failed("No active terminal workspace")
        }
        let cleaned = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !cleaned.contains("\n"), !cleaned.contains("\r") else {
            throw TerminalPluginError.invalidResponse("terminal.fill requires a single-line command without newlines")
        }
        try TerminalPluginFill.apply(
            cleaned,
            plugin: plugin,
            in: workspace,
            selectedID: workspace.selectedTab?.id,
            environment: workspace.selectedTab?.environment
        )
    }

    // MARK: - AI Provider Proxy (zero API key exposure)

    private func listProvidersPayload() -> [String: Any] {
        guard let preferences else {
            return ["current": ["provider": "", "model": ""], "providers": []]
        }
        let providers: [[String: Any]] = AIProviderKind.allCases.map { kind in
            let hasKey = kind.isLocalProvider || !preferences.loadAIAPIKey(for: kind).isEmpty
            return [
                "id": kind.rawValue,
                "name": kind.name,
                "defaultModel": kind.defaultModel,
                "isLocal": kind.isLocalProvider,
                "configured": hasKey,
            ]
        }
        return [
            "current": [
                "provider": preferences.aiProvider.rawValue,
                "model": preferences.aiModel,
            ],
            "providers": providers,
        ]
    }

    private func streamChat(
        params: [String: Any],
        session: TerminalPluginSidecarSession
    ) async throws -> [String: Any] {
        guard let preferences else {
            throw TerminalPluginError.failed("MuseTerm AI preferences unavailable")
        }
        let streamID = (params["streamId"] as? String) ?? UUID().uuidString
        let providerRaw = (params["provider"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let modelRaw = (params["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let config: AIExplainClient.Configuration
        if let providerRaw, !providerRaw.isEmpty,
           let kind = AIProviderKind(rawValue: providerRaw),
           let modelRaw, !modelRaw.isEmpty {
            config = try await AIExplainClient.Configuration.resolving(
                preferences: preferences,
                choice: AICommandModelChoice(provider: kind, model: modelRaw)
            )
        } else if let modelRaw, !modelRaw.isEmpty {
            config = try await AIExplainClient.Configuration.resolving(
                preferences: preferences,
                choice: AICommandModelChoice(provider: preferences.aiProvider, model: modelRaw)
            )
        } else {
            config = try await AIExplainClient.Configuration.resolving(preferences: preferences)
        }

        let explicitSystem = (params["systemPrompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawMessages = (params["messages"] as? [[String: Any]]) ?? []
        var systemParts: [String] = []
        if let explicitSystem, !explicitSystem.isEmpty { systemParts.append(explicitSystem) }
        var transcriptLines: [String] = []
        for msg in rawMessages {
            let role = (msg["role"] as? String) ?? "user"
            let content = (msg["content"] as? String) ?? ""
            guard !content.isEmpty else { continue }
            if role == "system" {
                systemParts.append(content)
            } else {
                let prefix = role == "assistant" ? "Assistant" : "User"
                transcriptLines.append("\(prefix): \(content)")
            }
        }
        let systemPrompt = TerminalSecretBoundary.redact(
            systemParts.isEmpty ? "You are a helpful terminal assistant inside MuseTerm." : systemParts.joined(separator: "\n\n")
        )
        let userPrompt = TerminalSecretBoundary.redact(transcriptLines.joined(separator: "\n\n"))
        guard !userPrompt.isEmpty else {
            throw TerminalPluginError.invalidResponse("messages cannot be empty")
        }

        let client = AIExplainClient(configuration: config)
        let fullText = try await client.stream(
            systemPrompt: systemPrompt,
            userPrompt: userPrompt,
            output: .text
        ) { delta in
            let safe = TerminalSecretBoundary.redact(delta)
            session.deliverAIStreamChunk(streamID: streamID, delta: safe)
        }
        return [
            "text": TerminalSecretBoundary.redact(fullText),
            "provider": config.provider.rawValue,
            "model": config.model,
        ]
    }

    // MARK: - Redacted Terminal Context

    private func terminalContextPayload() -> [String: Any] {
        guard let tab = workspace?.selectedTab else {
            return ["tab": NSNull()]
        }
        let targetKind: String
        switch tab.launchConfiguration {
        case .ssh: targetKind = "ssh"
        default: targetKind = "local"
        }
        let rawScreen = tab.controller.redactedVisibleScreenText()
        let tailLines = rawScreen.split(separator: "\n", omittingEmptySubsequences: false).suffix(40).joined(separator: "\n")
        let recentCommands: [[String: Any]] = tab.commandBlocks.suffix(5).map { block in
            [
                "command": TerminalSecretBoundary.redact(block.command),
                "exitCode": block.exitCode.map(Int.init) as Any,
                "outputTail": TerminalSecretBoundary.redact(String(block.outputTail.prefix(600))),
            ]
        }
        return [
            "tabID": tab.id.uuidString,
            "title": TerminalSecretBoundary.redact(tab.tabTitle),
            "targetKind": targetKind,
            "environment": tab.environment.rawValue,
            "workingDirectory": tab.currentDirectory.map(TerminalSecretBoundary.redact) as Any,
            "shell": tab.shellName.map(TerminalSecretBoundary.redact) as Any,
            "screenTail": TerminalSecretBoundary.redact(String(tailLines.suffix(6_000))),
            "recentCommands": recentCommands,
        ]
    }

    // MARK: - Playbook Draft Submission

    private func submitPlaybookDraft(params: [String: Any]) throws {
        guard let draftObj = params["draft"] as? [String: Any] else {
            throw TerminalPluginError.invalidResponse("Missing draft object")
        }
        let jsonData = try JSONSerialization.data(withJSONObject: draftObj)
        guard jsonData.count <= PlaybookDraft.maxBytes else {
            throw TerminalPluginError.failed("Playbook draft exceeds size limit")
        }
        let decoded = try JSONDecoder().decode(MCPHTTPJSON.self, from: jsonData)
        let draft = try PlaybookDraft.make(decoded, source: .mcp)
        try TerminalToolBridge.shared.playbookInbox.enqueue(draft)
    }

    // MARK: - Isolated Per-Plugin Storage

    private static let maxStorageBytes = 1_048_576

    private func validStorageKey(_ key: String?) -> String? {
        guard let key, !key.isEmpty, key.utf8.count <= 128,
              key.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return key
    }

    private func storageURL(for pluginID: String) -> URL {
        TerminalPluginStore.shared.pluginDataDirectory(for: pluginID)
            .appendingPathComponent("kv.json")
    }

    private func loadStorage(for pluginID: String) -> [String: Any] {
        let url = storageURL(for: pluginID)
        guard let data = try? Data(contentsOf: url),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return dict
    }

    private func saveStorage(_ dictionary: [String: Any], for pluginID: String) throws {
        let data = try JSONSerialization.data(withJSONObject: dictionary, options: [.sortedKeys])
        guard data.count <= Self.maxStorageBytes else {
            throw TerminalPluginError.failed("Plugin storage exceeds 1 MB limit")
        }
        let url = storageURL(for: pluginID)
        try TerminalToolPrivateWriter.write(data, to: url)
    }

    private func requirePermission(_ permission: String, on plugin: TerminalPlugin) throws {
        guard plugin.permissions.contains(permission) else {
            throw TerminalPluginError.missingPermission(permission)
        }
    }
}
