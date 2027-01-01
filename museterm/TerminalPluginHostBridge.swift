import AppKit
import Foundation

extension Notification.Name {
    static let openPluginSidecar = Notification.Name("museTermOpenPluginSidecar")
    static let closePluginSidecar = Notification.Name("museTermClosePluginSidecar")
    static let togglePluginSidecar = Notification.Name("museTermTogglePluginSidecar")
    static let openPluginModal = Notification.Name("museTermOpenPluginModal")
    static let closePluginModal = Notification.Name("museTermClosePluginModal")
    static let openSessionTunnelSheet = Notification.Name("museTermOpenSessionTunnelSheet")
}

/// Host Capabilities Bridge for Sidecar, Modal, and Desktop Stage plugins.
/// Enforces per-plugin permissions and keeps all API keys, secrets, and PTY write gates
/// strictly inside the Swift host process.
@MainActor
final class TerminalPluginHostBridge {
    weak var workspace: TerminalWorkspace?
    weak var preferences: TerminalPreferences?
    let pasteHistory: TerminalPasteHistory
    private weak var sidecarManagerRef: PluginSidecarHostManager?
    let notificationCenter: NotificationCenter

    private var sidecarManager: PluginSidecarHostManager {
        sidecarManagerRef ?? .shared
    }

    init(
        workspace: TerminalWorkspace? = nil,
        preferences: TerminalPreferences? = nil,
        pasteHistory: TerminalPasteHistory = .shared,
        sidecarManager: PluginSidecarHostManager? = nil,
        notificationCenter: NotificationCenter = .default
    ) {
        self.workspace = workspace
        self.preferences = preferences
        self.pasteHistory = pasteHistory
        self.sidecarManagerRef = sidecarManager
        self.notificationCenter = notificationCenter
    }

    func handleRPC(
        method: String,
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession? = nil
    ) async throws -> [String: Any] {
        switch method {
        case "host.ai.listProviders":
            try requirePermission("ai.chat", on: plugin)
            return listProvidersPayload()

        case "host.ai.listModels":
            try requirePermission("ai.chat", on: plugin)
            guard plugin.enabled, let preferences, let raw = params["provider"] as? String,
                  let provider = AIProviderKind(rawValue: raw) else {
                throw TerminalPluginError.invalidResponse("Invalid AI provider")
            }
            let discovery = try modelDiscovery(provider, preferences: preferences)
            let names = try await discovery.fetch()
            let choice = AICommandModelChoice(provider: provider,
                model: provider == preferences.aiProvider ? preferences.aiModel : "")
            return ["models": choice.models(discovered: names)]

        case "host.ai.streamChat":
            try requirePermission("ai.chat", on: plugin)
            guard let session else {
                throw TerminalPluginError.failed("Streaming AI chat requires an active sidecar session")
            }
            return try await streamChat(params: params, session: session)

        case "host.app.getGuideState":
            try requirePermission("app.guide", on: plugin)
            return guideStatePayload()

        case "host.ui.openSettings":
            try requirePermission("app.guide", on: plugin)
            openSettings(tabName: params["tab"] as? String)
            return ["ok": true]

        case "host.ui.openAIAssistant":
            try requirePermission("app.guide", on: plugin)
            let prompt = (params["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            openAIAssistant(prompt: prompt)
            return ["ok": true]

        case "host.ui.openPluginCenter":
            try requirePermission("app.guide", on: plugin)
            openSettings(tabName: "plugins")
            return ["ok": true]

        case "host.ui.openCommandPalette":
            try requirePermission("app.guide", on: plugin)
            activateMainWindow()
            NotificationCenter.default.post(name: .showCommandPalette, object: nil)
            return ["ok": true]

        case "host.ui.openSessionTunnel":
            try requirePermission("app.guide", on: plugin)
            activateMainWindow()
            NotificationCenter.default.post(name: .closePluginModal, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                NotificationCenter.default.post(name: .openSessionTunnelSheet, object: nil)
            }
            return ["ok": true]

        case "host.ui.openFileTransfer":
            try requirePermission("app.guide", on: plugin)
            activateMainWindow()
            NotificationCenter.default.post(name: .closePluginModal, object: nil)
            preferences?.setSidebarSection(.fileTransfer, visible: true)
            preferences?.setSidebarSection(.fileTransfer, expanded: true)
            PluginUIEventBus.shared.emitFileTransferUsed()
            return ["ok": true]

        case "host.ui.startRecording":
            try requirePermission("app.guide", on: plugin)
            activateMainWindow()
            NotificationCenter.default.post(name: .closePluginModal, object: nil)
            preferences?.setSidebarSection(.shortcuts, visible: true)
            preferences?.setSidebarSection(.shortcuts, expanded: true)
            if let tab = workspace?.selectedTab, !tab.isRecording {
                workspace?.startRecordingSelectedTab()
            } else {
                PluginUIEventBus.shared.emitRecordingUsed()
            }
            return ["ok": true]

        case "host.willdeep.status":
            try requirePermission("app.guide", on: plugin)
            return await willdeepStatusPayload()

        case "host.willdeep.chat":
            try requirePermission("app.guide", on: plugin)
            return try await willdeepChatPayload(params: params)

        case "host.willdeep.cancel":
            try requirePermission("app.guide", on: plugin)
            PluginWillDeepChatService.shared.cancelActiveChat()
            return ["ok": true]

        case "host.ui.focusTab":
            try requirePermission("app.guide", on: plugin)
            let tabIDString = (params["tabID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let focused = focusTab(idString: tabIDString)
            return ["ok": focused]

        case "host.ui.openModal":
            guard plugin.permissions.contains("ui.modal") || plugin.permissions.contains("app.guide") else {
                throw TerminalPluginError.missingPermission("ui.modal")
            }
            let targetPluginID = (params["pluginID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let targetSurfaceID = (params["surfaceID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let opened = openModal(pluginID: targetPluginID, surfaceID: targetSurfaceID)
            return ["ok": opened]

        case "host.ui.closeModal":
            try requirePermission("ui.modal", on: plugin)
            let handoffToPet = (params["handoffToPet"] as? Bool) ?? false
            let remainingSteps = (params["remainingSteps"] as? Int) ?? 0
            NotificationCenter.default.post(
                name: .closePluginModal,
                object: nil,
                userInfo: ["handoffToPet": handoffToPet, "remainingSteps": remainingSteps]
            )
            return ["ok": true]

        case "host.ui.setQuietMode":
            guard plugin.permissions.contains("ui.stage") || plugin.permissions.contains("app.guide") else {
                throw TerminalPluginError.missingPermission("ui.stage")
            }
            if let hidden = params["hidden"] as? Bool {
                PluginGuidePreferences.shared.stageHidden = hidden
            }
            if let minutes = params["minutes"] as? Int {
                PluginGuidePreferences.shared.setQuiet(minutes: minutes)
            }
            return [
                "ok": true,
                "isQuiet": PluginGuidePreferences.shared.isQuietActive,
                "hidden": PluginGuidePreferences.shared.stageHidden,
            ]

        case "host.ui.celebrate":
            try requirePermission("app.guide", on: plugin)
            let markCompleted = (params["markCompleted"] as? Bool) ?? false
            if markCompleted {
                PluginGuidePreferences.shared.hasCelebratedAllTodos = true
            }
            PluginCelebrationOverlay.shared.triggerConfetti()
            return ["ok": true]

        case "host.terminal.listTabs", "host.terminal.focusTab", "host.terminal.newTab":
            try requirePermission("terminal.tabs", on: plugin)
            guard let workspace, plugin.enabled else { throw unavailableTab }
            if method == "host.terminal.listTabs" {
                return ["tabs": workspace.tabs.map { tabSummary($0, in: workspace) }]
            }
            if method == "host.terminal.newTab" {
                return tabSummary(workspace.newTab(), in: workspace)
            }
            let target = try requestedTab(params, plugin: plugin)
            workspace.select(target)
            return tabSummary(target, in: workspace)

        case "host.terminal.getContext":
            try requirePermission("terminal.read_context", on: plugin)
            if params["tabID"] != nil {
                return terminalContextPayload(try requestedTab(params, plugin: plugin))
            }
            return terminalContextPayload(workspace?.selectedTab)

        case "host.terminal.beginInspection", "host.terminal.waitInspection", "host.terminal.cancelInspection":
            for name in ["terminal.inspect", "terminal.tabs", "terminal.read_context", "terminal.fill", "ai.chat"] {
                try requirePermission(name, on: plugin)
            }
            guard let session, session.isRunning, session.plugin == plugin, plugin.enabled,
                  plugin.id == "@niuwoai/museterm-termbot",
                  let workspace else { throw unavailableTab }
            if method == "host.terminal.beginInspection" {
                let tab = try requestedTab(params, plugin: plugin)
                return try await TerminalInspection.begin(params, in: workspace, tab: tab, session: session)
            }
            guard let inspection = session.inspection, params["id"] as? String == inspection.id else {
                return ["status": "cancelled"]
            }
            if method == "host.terminal.cancelInspection" { inspection.cancel() }
            let result = await inspection.result()
            if session.inspection === inspection { session.inspection = nil }
            return result

        case "host.terminal.fill":
            try requirePermission("terminal.fill", on: plugin)
            guard let command = params["command"] as? String else {
                throw TerminalPluginError.invalidResponse("Missing command")
            }
            if params["tabID"] != nil {
                let target = try requestedTab(params, plugin: plugin)
                guard target.id == workspace?.selectedID else { throw unavailableTab }
            }
            return ["ok": try fillTerminal(command: command, plugin: plugin)]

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

        case "host.pasteHistory.list":
            try requirePermission("paste.history", on: plugin)
            return try pasteHistoryListPayload(params: params)

        case "host.pasteHistory.getText":
            try requirePermission("paste.history", on: plugin)
            return try pasteHistoryTextPayload(params: params)

        case "host.pasteHistory.getImage":
            try requirePermission("paste.history", on: plugin)
            return try pasteHistoryImagePayload(params: params)

        case "host.pasteHistory.copyImage":
            try requirePermission("paste.history", on: plugin)
            return try pasteHistoryCopyImagePayload(params: params)

        case "host.pasteHistory.clear":
            try requirePermission("paste.history", on: plugin)
            pasteHistory.clear()
            return ["ok": true]

        case "host.sidecar.open":
            return try openSidecar(params: params, plugin: plugin, session: session)

        case "host.sidecar.close":
            return try closeSidecar(params: params, plugin: plugin, session: session)

        case "host.sidecar.setWidth":
            return try setSidecarWidth(params: params, plugin: plugin, session: session)

        case "host.sidecar.getState":
            return try getSidecarState(params: params, plugin: plugin, session: session)

        default:
            throw TerminalPluginError.invalidResponse("Unsupported host method: \(method)")
        }
    }

    @discardableResult
    func fillTerminal(command: String, plugin: TerminalPlugin) throws -> Bool {
        guard let workspace else {
            throw TerminalPluginError.failed("No active terminal workspace")
        }
        return try TerminalPluginFill.apply(
            command,
            plugin: plugin,
            in: workspace,
            selectedID: workspace.selectedTab?.id,
            environment: workspace.selectedTab?.environment
        )
    }

    // MARK: - AI Provider Proxy (zero API key exposure)

    private func modelDiscovery(_ provider: AIProviderKind, preferences: TerminalPreferences) throws -> AIModelDiscovery {
        let base = provider == preferences.aiProvider ? preferences.aiBaseURL : provider.defaultBaseURL
        let url = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { throw AIExplainError.missingBaseURL }
        let saved = preferences.loadAIAPIKey(for: provider)
        let key = saved.isEmpty && provider == .magpie ? AIProviderKind.magpieLocalGatewayAPIKey : saved
        guard provider.isLocalProvider || !key.isEmpty else { throw AIExplainError.missingAPIKey(provider.name) }
        return AIModelDiscovery(provider: provider, baseURL: url, apiKey: key)
    }

    private func listProvidersPayload() -> [String: Any] {
        guard let preferences else {
            return ["current": ["provider": "", "model": ""], "providers": []]
        }
        let providers: [[String: Any]] = AIProviderKind.allCases.map { kind in
            let hasKey = kind.isLocalProvider || !preferences.loadAIAPIKey(for: kind).isEmpty
            let base = kind == preferences.aiProvider ? preferences.aiBaseURL : kind.defaultBaseURL
            return [
                "id": kind.rawValue,
                "name": kind.name,
                "defaultModel": kind.defaultModel,
                "isLocal": kind.isLocalProvider,
                "configured": hasKey && !base.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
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
        if let providerRaw, !providerRaw.isEmpty, let modelRaw, !modelRaw.isEmpty {
            guard let kind = AIProviderKind(rawValue: providerRaw) else {
                throw TerminalPluginError.invalidResponse("Invalid AI provider")
            }
            let endpoint = try modelDiscovery(kind, preferences: preferences)
            config = AIExplainClient.Configuration(provider: kind, providerName: kind.name,
                model: modelRaw, baseURL: endpoint.baseURL, apiKey: endpoint.apiKey)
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

    private var unavailableTab: TerminalPluginError {
        .failed(L10n.string("plugin.tabs.unavailable"))
    }

    private func requestedTab(_ params: [String: Any], plugin: TerminalPlugin) throws -> TerminalSession {
        try requirePermission("terminal.tabs", on: plugin)
        guard plugin.enabled, let raw = params["tabID"] as? String,
              let id = UUID(uuidString: raw),
              let tab = workspace?.tabs.first(where: { $0.id == id }) else { throw unavailableTab }
        return tab
    }

    private func tabSummary(_ tab: TerminalSession, in workspace: TerminalWorkspace) -> [String: Any] {
        let kind: String
        if case .ssh = tab.launchConfiguration { kind = "ssh" } else { kind = "local" }
        let title = TerminalSecretBoundary.redact(tab.tabTitle)
            .components(separatedBy: .controlCharacters).joined(separator: " ")
        return [
            "id": tab.id.uuidString, "shortID": tab.shortID, "title": String(title.prefix(120)),
            "runID": tab.processRunID.uuidString, "inputRevision": tab.playbookChannel.inputRevision.uuidString,
            "targetKind": kind, "environment": tab.environment.rawValue, "isSelected": tab.id == workspace.selectedID
        ]
    }

    private func terminalContextPayload(_ tab: TerminalSession?) -> [String: Any] {
        guard let tab else {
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

    // MARK: - Paste History

    private func pasteHistoryListPayload(params: [String: Any]) throws -> [String: Any] {
        let offset = (params["offset"] as? Int) ?? 0
        let limit = (params["limit"] as? Int) ?? TerminalPasteHistory.defaultPageLimit
        let kind: TerminalPasteHistory.Kind?
        if let rawKind = params["kind"] as? String, !rawKind.isEmpty {
            guard let parsed = TerminalPasteHistory.Kind(rawValue: rawKind) else {
                throw TerminalPluginError.invalidResponse("Invalid paste history kind: \(rawKind)")
            }
            kind = parsed
        } else {
            kind = nil
        }

        let page = pasteHistory.list(offset: offset, limit: limit, kind: kind)
        let items: [[String: Any]] = page.items.map { item in
            var dict: [String: Any] = [
                "id": item.id,
                "kind": item.kind.rawValue,
                "timestamp": item.timestamp,
                "byteCount": item.byteCount,
            ]
            switch item.kind {
            case .text:
                dict["preview"] = item.preview ?? ""
                dict["truncated"] = item.truncated
            case .image:
                dict["imageFilename"] = item.imageFilename ?? ""
                if let width = item.imageWidth { dict["width"] = width }
                if let height = item.imageHeight { dict["height"] = height }
            }
            return dict
        }
        return [
            "items": items,
            "total": page.total,
            "offset": page.offset,
            "limit": page.limit,
            "hasMore": page.hasMore,
        ]
    }

    private func pasteHistoryTextPayload(params: [String: Any]) throws -> [String: Any] {
        guard let id = (params["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            throw TerminalPluginError.invalidResponse("Missing id")
        }
        guard let entry = pasteHistory.textEntry(id: id) else {
            return ["found": false, "text": NSNull()]
        }
        return [
            "found": true,
            "id": entry.id,
            "text": entry.text ?? "",
            "byteCount": entry.byteCount,
            "truncated": entry.truncated ?? false,
            "timestamp": entry.timestamp,
        ]
    }

    private func pasteHistoryImagePayload(params: [String: Any]) throws -> [String: Any] {
        guard let id = (params["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            throw TerminalPluginError.invalidResponse("Missing id")
        }
        guard let resolved = pasteHistory.imageEntry(id: id) else {
            return ["found": false, "path": NSNull()]
        }
        let secretPath = MuseTermLocalSecretStore.defaultDirectory.standardizedFileURL.path
        let resolvedPath = resolved.fileURL.standardizedFileURL.path
        guard resolvedPath != secretPath, !resolvedPath.hasPrefix(secretPath + "/") else {
            throw TerminalPluginError.failed("Paste history image path overlaps secret directory")
        }
        var payload: [String: Any] = [
            "found": true,
            "id": resolved.entry.id,
            "filename": resolved.entry.imageFilename ?? resolved.fileURL.lastPathComponent,
            "path": resolvedPath,
            "mimeType": "image/png",
            "byteCount": resolved.entry.byteCount,
            "timestamp": resolved.entry.timestamp,
        ]
        if let width = resolved.entry.imageWidth { payload["width"] = width }
        if let height = resolved.entry.imageHeight { payload["height"] = height }
        return payload
    }

    private func pasteHistoryCopyImagePayload(params: [String: Any]) throws -> [String: Any] {
        guard let id = (params["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else {
            throw TerminalPluginError.invalidResponse("Missing id")
        }
        guard let resolved = pasteHistory.imageEntry(id: id) else {
            return ["ok": false, "found": false]
        }
        let secretPath = MuseTermLocalSecretStore.defaultDirectory.standardizedFileURL.path
        let resolvedPath = resolved.fileURL.standardizedFileURL.path
        guard resolvedPath != secretPath, !resolvedPath.hasPrefix(secretPath + "/") else {
            throw TerminalPluginError.failed("Paste history image path overlaps secret directory")
        }
        guard let copied = pasteHistory.copyImageToPasteboard(id: id) else {
            return ["ok": false, "found": true]
        }
        return [
            "ok": true,
            "found": true,
            "id": copied.entry.id,
            "byteCount": copied.byteCount,
        ]
    }

    private func requirePermission(_ permission: String, on plugin: TerminalPlugin) throws {
        guard plugin.permissions.contains(permission) else {
            throw TerminalPluginError.missingPermission(permission)
        }
    }

    // MARK: - Sidecar Panel Control (strictly scoped to plugin's own declared panels)

    private func resolveOwnedSidecarPanel(
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession?
    ) throws -> TerminalPluginSidecarPanel {
        guard plugin.enabled else {
            throw TerminalPluginError.disabled(plugin.displayName)
        }
        try requirePermission("sidecar.panel", on: plugin)

        if let rawPluginID = (params["pluginId"] as? String) ?? (params["pluginID"] as? String) {
            let trimmedPluginID = rawPluginID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedPluginID.isEmpty && trimmedPluginID != plugin.id {
                throw TerminalPluginError.missingPermission("sidecar.panel")
            }
        }

        let rawPanelID = ((params["panelId"] as? String) ?? (params["panelID"] as? String))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let targetPanelID: String
        if let rawPanelID, !rawPanelID.isEmpty {
            targetPanelID = rawPanelID
        } else if let sessionPanelID = session?.panel.id {
            targetPanelID = sessionPanelID
        } else if plugin.sidecarPanels.count == 1, let onlyPanel = plugin.sidecarPanels.first {
            targetPanelID = onlyPanel.id
        } else {
            throw TerminalPluginError.invalidResponse("Missing panelId")
        }

        guard let panel = plugin.sidecarPanels.first(where: { $0.id == targetPanelID }) else {
            throw TerminalPluginError.invalidResponse("Unknown sidecar panel: \(targetPanelID)")
        }
        return panel
    }

    private func optionalStrictDouble(_ params: [String: Any], key: String) throws -> Double? {
        guard let raw = params[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite else {
            throw TerminalPluginError.invalidResponse("\(key) must be a finite number")
        }
        return number.doubleValue
    }

    private func sidecarStatePayload(
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        ok: Bool = true,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        let bounds = sidecarManager.widthBounds(for: plugin.id, panel: panel)
        let width = sidecarManager.preferredWidth(for: plugin.id, panel: panel)
        let lifecycle = sidecarManager.lifecycleState(pluginID: plugin.id, panelID: panel.id)
        var payload: [String: Any] = [
            "ok": ok,
            "pluginId": plugin.id,
            "panelId": panel.id,
            "isOpen": lifecycle.isOpen,
            "isVisible": lifecycle.isVisible,
            "isFocused": lifecycle.isFocused,
            "width": width,
            "minWidth": bounds.minWidth,
            "defaultWidth": bounds.defaultWidth,
            "maxWidth": bounds.maxWidth,
        ]
        for (key, value) in extra {
            payload[key] = value
        }
        return payload
    }

    private func openSidecar(
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession?
    ) throws -> [String: Any] {
        let panel = try resolveOwnedSidecarPanel(params: params, plugin: plugin, session: session)
        let width = try optionalStrictDouble(params, key: "width")
        let minWidth = try optionalStrictDouble(params, key: "minWidth")
        let defaultWidth = try optionalStrictDouble(params, key: "defaultWidth")
        let maxWidth = try optionalStrictDouble(params, key: "maxWidth")

        if width != nil || minWidth != nil || defaultWidth != nil || maxWidth != nil {
            _ = try sidecarManager.configureWidth(
                plugin: plugin,
                panel: panel,
                width: width,
                minWidth: minWidth,
                defaultWidth: defaultWidth,
                maxWidth: maxWidth
            )
        }

        if workspace?.selectedTab?.sessionTunnelStatus?.occupiesTerminal == true {
            return sidecarStatePayload(
                plugin: plugin,
                panel: panel,
                ok: false,
                extra: [
                    "opened": false,
                    "blockedBySessionTunnel": true,
                ]
            )
        }

        sidecarManager.rememberActivePanel(pluginID: plugin.id, panelID: panel.id)
        if NSApp != nil, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            activateMainWindow()
        }
        notificationCenter.post(
            name: .openPluginSidecar,
            object: nil,
            userInfo: [
                "pluginID": plugin.id,
                "panelID": panel.id,
                "forceOpen": true,
            ]
        )
        return sidecarStatePayload(
            plugin: plugin,
            panel: panel,
            ok: true,
            extra: ["opened": true]
        )
    }

    private func closeSidecar(
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession?
    ) throws -> [String: Any] {
        let panel = try resolveOwnedSidecarPanel(params: params, plugin: plugin, session: session)
        let wasOpen = sidecarManager.isPanelOpen(pluginID: plugin.id, panelID: panel.id)
        notificationCenter.post(
            name: .closePluginSidecar,
            object: nil,
            userInfo: [
                "pluginID": plugin.id,
                "panelID": panel.id,
            ]
        )
        return [
            "ok": true,
            "closed": wasOpen,
            "pluginId": plugin.id,
            "panelId": panel.id,
        ]
    }

    private func setSidecarWidth(
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession?
    ) throws -> [String: Any] {
        let panel = try resolveOwnedSidecarPanel(params: params, plugin: plugin, session: session)
        let width = try optionalStrictDouble(params, key: "width")
        let minWidth = try optionalStrictDouble(params, key: "minWidth")
        let defaultWidth = try optionalStrictDouble(params, key: "defaultWidth")
        let maxWidth = try optionalStrictDouble(params, key: "maxWidth")

        guard width != nil || minWidth != nil || defaultWidth != nil || maxWidth != nil else {
            throw TerminalPluginError.invalidResponse("setWidth requires at least one of width, minWidth, defaultWidth, or maxWidth")
        }

        _ = try sidecarManager.configureWidth(
            plugin: plugin,
            panel: panel,
            width: width,
            minWidth: minWidth,
            defaultWidth: defaultWidth,
            maxWidth: maxWidth
        )
        return sidecarStatePayload(plugin: plugin, panel: panel, ok: true)
    }

    private func getSidecarState(
        params: [String: Any],
        plugin: TerminalPlugin,
        session: TerminalPluginSidecarSession?
    ) throws -> [String: Any] {
        let panel = try resolveOwnedSidecarPanel(params: params, plugin: plugin, session: session)
        return sidecarStatePayload(plugin: plugin, panel: panel, ok: true)
    }

    // MARK: - Guide State & Safe Native UI Navigation (zero secret exposure)

    func guideStatePayload() -> [String: Any] {
        let store = TerminalPluginStore.shared
        let guidePrefs = PluginGuidePreferences.shared
        let aiConfigured: Bool
        let activeProvider: String
        let activeProviderName: String
        let activeModel: String
        let skinDict: [String: Any]
        if let preferences {
            aiConfigured = AIProviderKind.allCases.contains { kind in
                if kind.isLocalProvider {
                    return preferences.aiProvider == kind
                }
                return !preferences.loadAIAPIKey(for: kind).isEmpty
            }
            activeProvider = preferences.aiProvider.rawValue
            activeProviderName = preferences.aiProvider.name
            activeModel = preferences.aiModel.isEmpty ? preferences.aiProvider.defaultModel : preferences.aiModel
            skinDict = PluginSkinTokens.dictionary(for: preferences.skin)
        } else {
            aiConfigured = false
            activeProvider = ""
            activeProviderName = ""
            activeModel = ""
            skinDict = PluginSkinTokens.dictionary(for: .seaSalt)
        }
        let installedPlugins = store.plugins
        let enabledPlugins = installedPlugins.filter(\.enabled)
        let extraPlugins = enabledPlugins.filter { !$0.isBundled || !$0.defaultEnabled }
        let activeTabKind: String
        if let tab = workspace?.selectedTab {
            switch tab.launchConfiguration {
            case .ssh: activeTabKind = "ssh"
            default: activeTabKind = "local"
            }
        } else {
            activeTabKind = "none"
        }
        let hasEnabledOnboarding = store.enabledModalSurfaces().isEmpty == false
        let locale = Locale.preferredLanguages.first ?? "zh-Hans"
        return [
            "aiConfigured": aiConfigured,
            "activeProvider": activeProvider,
            "activeProviderName": activeProviderName,
            "activeModel": activeModel,
            "installedPluginCount": installedPlugins.count,
            "enabledPluginCount": enabledPlugins.count,
            "enabledExtraPluginCount": extraPlugins.count,
            "hasUsedAICommand": guidePrefs.hasUsedAICommand,
            "hasUsedPalette": guidePrefs.hasUsedPalette,
            "hasUsedSessionTunnel": guidePrefs.hasUsedSessionTunnel,
            "hasUsedFileTransfer": guidePrefs.hasUsedFileTransfer,
            "hasUsedRecording": guidePrefs.hasUsedRecording,
            "hasCustomizedSkin": guidePrefs.hasCustomizedSkin,
            "hasCelebratedAllTodos": guidePrefs.hasCelebratedAllTodos,
            "activeTabKind": activeTabKind,
            "hasOnboardingSurface": hasEnabledOnboarding,
            "isQuiet": guidePrefs.isQuietActive,
            "quietUntil": guidePrefs.stageQuietUntil.map { Int($0.timeIntervalSince1970 * 1000) } ?? NSNull(),
            "locale": locale,
            "appVersion": AppVersion.displayValue,
            "skin": skinDict,
        ]
    }

    private func activateMainWindow() {
        _ = TerminalMainWindowRegistry.shared.reopenHiddenWindowIfNeeded()
        if #available(macOS 14.0, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func openSettings(tabName: String?) {
        guard let preferences else { return }
        let tab: SettingsTab
        switch tabName?.lowercased() {
        case "ai": tab = .ai
        case "plugins": tab = .plugins
        case "appearance": tab = .appearance
        case "notifications": tab = .notifications
        default: tab = .appearance
        }
        SettingsWindowOpener.open(preferences: preferences, tab: tab)
    }

    private func openAIAssistant(prompt: String?) {
        activateMainWindow()
        NotificationCenter.default.post(name: .closePluginModal, object: nil)
        var userInfo: [String: Any] = [:]
        if let prompt, !prompt.isEmpty {
            userInfo["prompt"] = String(prompt.prefix(300))
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .showAICommandAssistant, object: nil, userInfo: userInfo)
        }
    }

    private func focusTab(idString: String) -> Bool {
        activateMainWindow()
        guard let workspace else { return false }
        if let uuid = UUID(uuidString: idString),
           let tab = workspace.tabs.first(where: { $0.id == uuid }) {
            workspace.select(tab)
            return true
        }
        if let shortID = TabShortID.normalizedCandidate(idString) {
            let matches = workspace.tabs.filter { $0.shortID == shortID }
            if matches.count == 1, let tab = matches.first {
                workspace.select(tab)
                return true
            }
        }
        return false
    }

    private func openModal(pluginID: String?, surfaceID: String?) -> Bool {
        let surfaces = TerminalPluginStore.shared.enabledModalSurfaces()
        let resolved: (plugin: TerminalPlugin, surface: TerminalPluginModalSurface)?
        if let pluginID, !pluginID.isEmpty {
            resolved = surfaces.first { entry in
                entry.plugin.id == pluginID && (surfaceID == nil || surfaceID?.isEmpty == true || entry.surface.id == surfaceID)
            }
        } else {
            resolved = surfaces.first
        }
        guard let target = resolved else { return false }
        activateMainWindow()
        NotificationCenter.default.post(
            name: .openPluginModal,
            object: nil,
            userInfo: ["pluginID": target.plugin.id, "surfaceID": target.surface.id]
        )
        return true
    }

    // MARK: - Local WillDeep Chat Bridge (no pairing needed; requires local `willdeep` CLI)

    private func willdeepStatusPayload() async -> [String: Any] {
        let status = await PluginWillDeepChatService.shared.status()
        let profiles: [[String: Any]] = status.profiles.map { p in
            [
                "name": p.name,
                "provider": p.provider,
                "api": p.api,
                "model": p.model,
                "isDefault": p.isDefault,
            ]
        }
        let tabs: [[String: Any]] = (workspace?.tabs ?? []).map { tab in
            let kind: String
            switch tab.launchConfiguration {
            case .ssh: kind = "ssh"
            default: kind = "local"
            }
            return [
                "id": tab.id.uuidString,
                "shortID": tab.shortID,
                "title": TerminalSecretBoundary.redact(tab.tabTitle),
                "targetKind": kind,
                "workingDirectory": tab.currentDirectory.map(TerminalSecretBoundary.redact) ?? "",
                "agent": tab.agentStatus?.kind.rawValue ?? "",
                "isSelected": tab.id == workspace?.selectedID,
            ]
        }
        return [
            "installed": status.installed,
            "version": status.version ?? "",
            "profiles": profiles,
            "tabs": tabs,
        ]
    }

    private func willdeepChatPayload(params: [String: Any]) async throws -> [String: Any] {
        let message = (params["message"] as? String) ?? ""
        let profile = (params["profile"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = (params["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sessionID = (params["sessionID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawRequestedTab = (params["tabID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetTab: TerminalSession? = {
            if let raw = rawRequestedTab, !raw.isEmpty {
                if let uuid = UUID(uuidString: raw),
                   let exact = workspace?.tabs.first(where: { $0.id == uuid }) {
                    return exact
                }
                if let shortID = TabShortID.normalizedCandidate(raw) {
                    let matches = (workspace?.tabs ?? []).filter { $0.shortID == shortID }
                    if matches.count == 1 { return matches.first }
                }
            }
            return workspace?.selectedTab
        }()
        let cwd = targetTab?.currentDirectory
        var contextLines: [String] = []
        if let tab = targetTab {
            let kind: String
            switch tab.launchConfiguration {
            case .ssh: kind = "ssh"
            default: kind = "local"
            }
            contextLines.append("Target tab: \(TerminalSecretBoundary.redact(tab.tabTitle)) (shortID=\(tab.shortID), uuid=\(tab.id.uuidString), kind=\(kind), dir=\(TerminalSecretBoundary.redact(tab.currentDirectory ?? "")), agent=\(tab.agentStatus?.kind.rawValue ?? "none"))")
        }
        if let tabs = workspace?.tabs, !tabs.isEmpty {
            let summary = tabs.prefix(12).map {
                "\(TerminalSecretBoundary.redact($0.tabTitle))[shortID=\($0.shortID), uuid=\($0.id.uuidString)]"
            }.joined(separator: ", ")
            contextLines.append("Open MuseTerm tabs (\(tabs.count)): \(summary)")
        }

        let reply = try await PluginWillDeepChatService.shared.send(
            message: message,
            tabContextSummary: contextLines.joined(separator: "\n"),
            workingDirectory: cwd,
            profile: (profile?.isEmpty == false) ? profile : nil,
            model: (model?.isEmpty == false) ? model : nil,
            sessionID: (sessionID?.isEmpty == false) ? sessionID : nil
        )
        return [
            "text": reply.text,
            "sessionID": reply.sessionID ?? "",
            "profile": reply.profile ?? "",
            "model": reply.model ?? "",
        ]
    }
}
