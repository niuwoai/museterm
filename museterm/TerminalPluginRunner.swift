import Foundation

/// One short-lived Node process for one declared export. Stdout is newline-delimited JSON-RPC 2.0.
/// Stderr is discarded as a log and never parsed as a result.
nonisolated enum TerminalPluginRunner {
    static let protocolVersion = 1
    static let commandTimeout: TimeInterval = 5
    static let suggestionTimeout: TimeInterval = 2
    static let recordingTimeout: TimeInterval = 1
    static let screenTimeout: TimeInterval = 2
    static let autoRespondTimeout: TimeInterval = 1
    static let attentionHookTimeout: TimeInterval = 1
    private static let responseLimit = 64 * 1024

    enum Call: Equatable {
        case command(plugin: TerminalPlugin, exportName: String, commandID: String, tab: TerminalPluginTabContext)
        case suggest(plugin: TerminalPlugin, request: String, context: TerminalPluginTabContext)
        case recording(plugin: TerminalPlugin, event: TerminalPluginRecordingEvent)
        case screen(plugin: TerminalPlugin, provider: TerminalPluginScreenProvider,
                    kind: TerminalAgentKind, screen: String, tab: TerminalPluginTabContext)
        case autoRespond(
            plugin: TerminalPlugin,
            provider: TerminalPluginAutoRespondProvider,
            kind: TerminalAgentKind,
            approvalKind: TerminalAgentApprovalKind,
            subject: String,
            riskLevel: String,
            selectedNumber: Int
        )
        case attentionHook(
            plugin: TerminalPlugin,
            hook: TerminalPluginAttentionHook,
            context: TerminalAttentionHookEventContext,
            channels: [TerminalAttentionReminderChannel]
        )

        var plugin: TerminalPlugin {
            switch self {
            case .command(let plugin, _, _, _), .suggest(let plugin, _, _), .recording(let plugin, _),
                 .screen(let plugin, _, _, _, _), .autoRespond(let plugin, _, _, _, _, _, _),
                 .attentionHook(let plugin, _, _, _):
                return plugin
            }
        }

        var timeout: TimeInterval {
            switch self {
            case .command: return TerminalPluginRunner.commandTimeout
            case .suggest: return TerminalPluginRunner.suggestionTimeout
            case .recording: return TerminalPluginRunner.recordingTimeout
            case .screen: return TerminalPluginRunner.screenTimeout
            case .autoRespond: return TerminalPluginRunner.autoRespondTimeout
            case .attentionHook: return TerminalPluginRunner.attentionHookTimeout
            }
        }

        var method: String {
            switch self {
            case .command: return "command"
            case .suggest: return "suggest"
            case .recording: return "recording"
            case .screen: return "screen"
            case .autoRespond: return "autoRespond"
            case .attentionHook: return "attentionHook"
            }
        }
    }

    /// Main-actor convenience: existing callers already run on the main thread and can read the
    /// host-owned sandbox paths safely.
    @MainActor
    static func run(_ call: Call, nodeExecutable: URL, sandbox: Bool = true) throws -> TerminalPluginResult {
        try run(call, nodeExecutable: nodeExecutable, sandbox: sandbox,
                sandboxContext: sandbox ? TerminalPluginSandbox.context() : nil)
    }

    /// Background implementation. The caller must supply the host-owned sandbox paths captured on
    /// the main actor; this method never reads UI or test-overridable globals itself.
    nonisolated static func run(_ call: Call, nodeExecutable: URL, sandbox: Bool,
                                sandboxContext: TerminalPluginSandbox.Context?) throws -> TerminalPluginResult {
        let plugin = call.plugin
        guard plugin.enabled else { throw TerminalPluginError.disabled(plugin.displayName) }
        if case .screen = call, !plugin.permissions.contains("agent.screen.read") {
            throw TerminalPluginError.missingPermission("agent.screen.read")
        }
        if case .autoRespond = call, !plugin.permissions.contains("agent.auto_respond") {
            throw TerminalPluginError.missingPermission("agent.auto_respond")
        }
        if case .attentionHook = call, !plugin.permissions.contains("attention.hook") {
            throw TerminalPluginError.missingPermission("attention.hook")
        }
        guard FileManager.default.isExecutableFile(atPath: nodeExecutable.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.node"))
        }
        guard FileManager.default.fileExists(atPath: plugin.entryURL.path) else {
            throw TerminalPluginError.missingExport(plugin.entry)
        }
        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }

        let runtimeKind = TerminalPluginRuntime.kind(for: nodeExecutable)
        let profile = temporary.appendingPathComponent("plugin.sb")
        if sandbox {
            guard let sandboxContext else {
                throw TerminalPluginError.failed(L10n.string("plugin.error.node"))
            }
            let paths = TerminalPluginSandbox.paths(
                pluginDirectory: plugin.directory,
                temporaryDirectory: temporary,
                context: sandboxContext,
                runtimeExecutable: nodeExecutable
            )
            try TerminalPluginSandbox.profile(for: paths).write(to: profile, atomically: true, encoding: .utf8)
        }

        let runtimeArgs = TerminalPluginRuntime.inlineArguments(kind: runtimeKind, script: bootstrap)
        let process = Process()
        process.executableURL = sandbox ? URL(fileURLWithPath: "/usr/bin/sandbox-exec") : nodeExecutable
        process.arguments = sandbox
            ? ["-f", profile.path, nodeExecutable.path] + runtimeArgs
            : runtimeArgs
        process.currentDirectoryURL = plugin.directory
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": temporary.path,
            "TMPDIR": temporary.path,
            "MUSETERM_PLUGIN_ENTRY": plugin.entryURL.path,
        ]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        let received = LockedData()
        let reader = output.fileHandleForReading
        reader.readabilityHandler = { handle in
            let chunk = handle.availableData
            if !chunk.isEmpty { received.append(chunk) }
        }
        try process.run()

        let request = try JSONSerialization.data(withJSONObject: requestObject(call))
        input.fileHandleForWriting.write(request)
        input.fileHandleForWriting.write(Data([0x0A]))
        try input.fileHandleForWriting.close()

        let deadline = Date().addingTimeInterval(call.timeout)
        while !received.containsNewline, received.count < responseLimit, Date() < deadline, process.isRunning {
            Thread.sleep(forTimeInterval: 0.02)
        }
        reader.readabilityHandler = nil
        if !received.containsNewline, process.isRunning {
            process.terminate()
            process.waitUntilExit()
            throw TerminalPluginError.timedOut
        }
        if process.isRunning { process.waitUntilExit() }
        _ = errors.fileHandleForReading.readDataToEndOfFile()
        let line = received.prefix(upToNewline: responseLimit)
        guard !line.isEmpty else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        return try decode(line, expected: call)
    }

    static func requestObject(_ call: Call) throws -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": 1,
            "method": call.method,
            "params": try params(call),
        ]
    }

    static func decode(_ line: Data, expected: Call) throws -> TerminalPluginResult {
        guard let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        if object["error"] != nil {
            throw TerminalPluginError.failed(L10n.string("plugin.error.export_rejected"))
        }
        guard let result = object["result"] as? [String: Any] else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        switch expected {
        case .command:
            return try commandResult(result, plugin: expected.plugin)
        case .suggest:
            return .suggestions(suggestions(result))
        case .recording:
            return .message(title: "", body: nil)
        case .screen:
            return .screen(try screenDetection(result))
        case .autoRespond:
            return .autoRespond(try autoRespondDecision(result))
        case .attentionHook:
            return .attentionHook(try attentionHookResult(result))
        }
    }

    private static func params(_ call: Call) throws -> [String: Any] {
        switch call {
        case let .command(_, exportName, commandID, tab):
            return [
                "protocol": protocolVersion,
                "export": exportName,
                "commandID": commandID,
                "preferences": preferenceValues(call.plugin),
                "tab": [
                    "id": tab.id,
                    "targetKind": tab.targetKind,
                    "environment": tab.environment,
                ],
            ]
        case let .suggest(_, request, context):
            return [
                "protocol": protocolVersion,
                "export": call.plugin.suggestExport ?? "",
                "request": request,
                "context": [
                    "targetKind": context.targetKind,
                    "targetName": context.targetName,
                    "user": context.user as Any,
                    "host": context.host as Any,
                    "workingDirectory": context.workingDirectory as Any,
                    "shell": context.shell as Any,
                    "environment": context.environment,
                ],
            ]
        case let .recording(_, event):
            return [
                "protocol": protocolVersion,
                "export": call.plugin.recordingExport ?? "",
                "event": [
                    "type": "capture.finished",
                    "shortcut": [
                        "id": event.id,
                        "title": event.title,
                        "eventCount": event.eventCount,
                        "durationMilliseconds": event.durationMilliseconds,
                        "hasProtectedInput": event.hasProtectedInput,
                        "requiresUserAuthentication": event.requiresUserAuthentication,
                        "allowsAutomationPlayback": event.allowsAutomationPlayback,
                    ],
                ],
            ]
        case let .screen(_, provider, kind, screen, tab):
            return [
                "protocol": protocolVersion,
                "export": provider.exportName,
                "kind": kind.rawValue,
                "screen": String(screen.prefix(TerminalAgentScreenRules.maximumCharacters)),
                "bounds": [
                    "lines": TerminalAgentScreenRules.maximumLines,
                    "characters": TerminalAgentScreenRules.maximumCharacters,
                ],
                "hostRulesVersion": TerminalAgentScreenRules.version,
                "tab": [
                    "id": tab.id,
                    "targetKind": tab.targetKind,
                    "environment": tab.environment,
                ],
            ]
        case let .autoRespond(_, provider, kind, approvalKind, subject, riskLevel, selectedNumber):
            return [
                "protocol": protocolVersion,
                "export": provider.exportName,
                "kind": kind.rawValue,
                "approvalKind": approvalKind.rawValue,
                "subject": String(subject.prefix(2_000)),
                "riskLevel": riskLevel,
                "selectedNumber": selectedNumber,
                "preferences": preferenceValues(call.plugin),
            ]
        case let .attentionHook(_, hook, context, channels):
            var payload: [String: Any] = [
                "protocol": protocolVersion,
                "export": hook.exportName ?? "",
                "hookID": hook.id,
                "tabID": context.tabID.uuidString,
                "tabTitle": TerminalSecretBoundary.redact(String(context.tabTitle.prefix(200))),
                "isAgent": context.isAgent,
                "attentionKind": context.attentionKind.rawValue,
                "requiresAnswer": context.requiresAnswer,
                "channels": channels.map(\.rawValue),
                "autoRespondEnabled": context.autoRespondEnabled,
                "preferences": preferenceValues(call.plugin),
            ]
            if let agentKind = context.agentKind {
                payload["agentKind"] = agentKind.rawValue
            }
            return payload
        }
    }

    private static func attentionHookResult(_ result: [String: Any]) throws -> TerminalPluginAttentionHookResult {
        let allowed = Set(["decision", "delayMs", "channels", "reason"])
        guard result.keys.allSatisfy(allowed.contains) else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        guard let decisionText = result["decision"] as? String else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        let decision: TerminalPluginAttentionHookDecision
        switch decisionText {
        case "allow":
            decision = .allow
        case "suppress":
            decision = .suppress
        case "delay":
            let rawDelay: Int
            if let value = result["delayMs"] as? Int {
                rawDelay = value
            } else if let number = result["delayMs"] as? Double, number.isFinite {
                rawDelay = Int(number.rounded())
            } else if result["delayMs"] == nil {
                rawDelay = TerminalPluginAttentionHook.defaultDelayMilliseconds
            } else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            guard (0...TerminalPluginAttentionHook.maximumDelayMilliseconds).contains(rawDelay) else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            decision = rawDelay > 0 ? .delay(milliseconds: rawDelay) : .allow
        default:
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }

        let channels: [TerminalAttentionReminderChannel]?
        if let rawChannels = result["channels"] {
            guard let strings = rawChannels as? [String], !strings.isEmpty else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            let parsed = strings.compactMap(TerminalAttentionReminderChannel.init(rawValue:))
            guard parsed.count == strings.count else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            channels = parsed
        } else {
            channels = nil
        }

        let reason: String?
        if let rawReason = result["reason"] {
            guard let text = rawReason as? String else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            reason = String(text.prefix(120))
        } else {
            reason = nil
        }

        return TerminalPluginAttentionHookResult(decision: decision, channels: channels, reason: reason)
    }

    private static func autoRespondDecision(_ result: [String: Any]) throws -> TerminalPluginAutoRespondDecision {
        let allowed = Set(["decision", "reason"])
        guard result.keys.allSatisfy(allowed.contains) else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        guard let text = result["decision"] as? String,
              let decision = TerminalPluginAutoRespondDecision(rawValue: text) else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        if let reason = result["reason"] {
            guard reason is String else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
        }
        return decision
    }

    private static func screenDetection(_ result: [String: Any]) throws -> TerminalAgentScreenDetection {
        let allowed = Set(["activity", "blockReason", "confidence"])
        guard result.keys.allSatisfy(allowed.contains) else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        guard let activityText = result["activity"] as? String,
              let confidenceText = result["confidence"] as? String,
              ["low", "medium"].contains(confidenceText) else {
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        switch activityText {
        case "unknown":
            guard result["blockReason"] == nil else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            return TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen)
        case "blocked":
            guard let reasonText = result["blockReason"] as? String,
                  let blockReason = TerminalAgentBlockReason(rawValue: reasonText) else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            return TerminalAgentScreenDetection(activity: .blocked, blockReason: blockReason, reason: .pluginScreen)
        default:
            // A screen classifier may only add an approval/question gate. Work/idle guesses and
            // process lifecycle are host-owned.
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
    }

    private static func commandResult(_ result: [String: Any], plugin: TerminalPlugin) throws -> TerminalPluginResult {
        switch result["type"] as? String {
        case "message":
            let title = trimmed(result["title"], limit: 200)
            guard !title.isEmpty else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            let body = optionalTrimmed(result["body"], limit: 2000)
            return .message(title: title, body: body)
        case "fill":
            guard plugin.permissions.contains("terminal.fill") else {
                throw TerminalPluginError.missingPermission("terminal.fill")
            }
            let command = singleLine(result["command"])
            guard !command.isEmpty else {
                throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
            }
            return .fill(command: command)
        case "openSidecar":
            guard plugin.permissions.contains("sidecar.panel") else {
                throw TerminalPluginError.missingPermission("sidecar.panel")
            }
            let foreignPlugin = trimmed(result["pluginId"] ?? result["pluginID"], limit: 128)
            if !foreignPlugin.isEmpty && foreignPlugin != plugin.id {
                throw TerminalPluginError.missingPermission("sidecar.panel")
            }
            let requestedID = trimmed(result["panelId"] ?? result["panelID"], limit: 64)
            let resolvedID: String
            if requestedID.isEmpty {
                guard plugin.sidecarPanels.count == 1, let only = plugin.sidecarPanels.first else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                resolvedID = only.id
            } else {
                guard plugin.sidecarPanels.contains(where: { $0.id == requestedID }) else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                resolvedID = requestedID
            }
            var requestedWidth: Double?
            if let rawWidth = result["width"], !(rawWidth is NSNull) {
                guard let number = rawWidth as? NSNumber,
                      CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue.isFinite,
                      number.doubleValue > 0 else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                requestedWidth = number.doubleValue
            }
            return .openSidecar(panelID: resolvedID, width: requestedWidth)
        case "closeSidecar":
            guard plugin.permissions.contains("sidecar.panel") else {
                throw TerminalPluginError.missingPermission("sidecar.panel")
            }
            let foreignPlugin = trimmed(result["pluginId"] ?? result["pluginID"], limit: 128)
            if !foreignPlugin.isEmpty && foreignPlugin != plugin.id {
                throw TerminalPluginError.missingPermission("sidecar.panel")
            }
            let requestedID = trimmed(result["panelId"] ?? result["panelID"], limit: 64)
            let resolvedID: String
            if requestedID.isEmpty {
                guard plugin.sidecarPanels.count == 1, let only = plugin.sidecarPanels.first else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                resolvedID = only.id
            } else {
                guard plugin.sidecarPanels.contains(where: { $0.id == requestedID }) else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                resolvedID = requestedID
            }
            return .closeSidecar(panelID: resolvedID)
        default:
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
    }

    private static func suggestions(_ result: [String: Any]) -> [(command: String, explanation: String)] {
        let candidates = result["candidates"] as? [[String: Any]] ?? []
        var seen = Set<String>()
        return candidates.compactMap { candidate in
            let command = singleLine(candidate["command"])
            guard !command.isEmpty, seen.insert(command).inserted else { return nil }
            let explanation = trimmed(candidate["explanation"], limit: 600)
            return (command, explanation)
        }.prefix(2).map { $0 }
    }

    static func preferenceValues(_ plugin: TerminalPlugin) -> [String: Any] {
        let stored = UserDefaults.standard.dictionary(forKey: "plugin.preferences.\(plugin.id)") ?? [:]
        var values: [String: Any] = [:]
        for preference in plugin.preferences {
            switch preference.kind {
            case .boolean:
                values[preference.name] = stored[preference.name] as? Bool ?? preference.defaultBool ?? false
            case .text:
                values[preference.name] = stored[preference.name] as? String ?? preference.defaultString ?? ""
            case .dropdown:
                values[preference.name] = stored[preference.name] as? String
                    ?? preference.defaultString
                    ?? preference.choices.first?.value
                    ?? ""
            }
        }
        return values
    }

    private static func singleLine(_ value: Any?) -> String {
        let text = trimmed(value, limit: 4000)
        guard !text.contains("\n"), !text.contains("\r") else { return "" }
        return text
    }

    private static func optionalTrimmed(_ value: Any?, limit: Int) -> String? {
        let text = trimmed(value, limit: limit)
        return text.isEmpty ? nil : text
    }

    private static func trimmed(_ value: Any?, limit: Int) -> String {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return String(text.prefix(limit))
    }

    /// Bytes arriving on the readability callback. `Pipe.availableData` would block until the process exits,
    /// so the timeout has to be checked against data that was already copied off the pipe.
    private final class LockedData: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        var count: Int {
            lock.lock(); defer { lock.unlock() }
            return data.count
        }

        var containsNewline: Bool {
            lock.lock(); defer { lock.unlock() }
            return data.contains(0x0A)
        }

        func append(_ chunk: Data) {
            lock.lock(); defer { lock.unlock() }
            data.append(chunk)
        }

        func prefix(upToNewline limit: Int) -> Data {
            lock.lock(); defer { lock.unlock() }
            let bounded = data.prefix(limit)
            guard let newline = bounded.firstIndex(of: 0x0A) else { return Data() }
            return Data(bounded[..<newline])
        }
    }

    /// Loads the declared entry and answers one request. Unknown methods are rejected.
    static let bootstrap = """
    const entry = process.env.MUSETERM_PLUGIN_ENTRY
    const input = await new Promise((resolve) => {
      let data = ""
      process.stdin.setEncoding("utf8")
      process.stdin.on("data", (chunk) => { data += chunk })
      process.stdin.on("end", () => resolve(data))
    })
    const line = input.split("\\n").find((item) => item.trim().length > 0) ?? ""
    const reply = (payload) => {
      process.stdout.write(JSON.stringify(payload) + "\\n")
    }
    let request
    try { request = JSON.parse(line) } catch { reply({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "parse" } }); process.exit(0) }
    try {
      const loaded = await import(entry)
      const params = request.params ?? {}
      const exported = loaded[params.export]
      if (typeof exported !== "function") throw new Error("missing")
      if (request.method === "command") {
        reply({ jsonrpc: "2.0", id: request.id, result: await exported({ commandID: params.commandID, preferences: params.preferences ?? {}, tab: params.tab }) })
      } else if (request.method === "suggest") {
        reply({ jsonrpc: "2.0", id: request.id, result: await exported({ request: params.request, context: params.context }) })
      } else if (request.method === "recording") {
        await exported(params.event)
        reply({ jsonrpc: "2.0", id: request.id, result: { type: "message", title: "ok" } })
      } else if (request.method === "screen") {
        reply({ jsonrpc: "2.0", id: request.id, result: await exported({ kind: params.kind, screen: params.screen, bounds: params.bounds, tab: params.tab }) })
      } else if (request.method === "autoRespond") {
        reply({ jsonrpc: "2.0", id: request.id, result: await exported({
          kind: params.kind,
          approvalKind: params.approvalKind,
          subject: params.subject,
          riskLevel: params.riskLevel,
          selectedNumber: params.selectedNumber,
          preferences: params.preferences ?? {},
        }) })
      } else if (request.method === "attentionHook") {
        reply({ jsonrpc: "2.0", id: request.id, result: await exported({
          hookID: params.hookID,
          tabID: params.tabID,
          tabTitle: params.tabTitle,
          isAgent: params.isAgent,
          agentKind: params.agentKind,
          attentionKind: params.attentionKind,
          requiresAnswer: params.requiresAnswer,
          channels: params.channels ?? [],
          autoRespondEnabled: params.autoRespondEnabled === true,
          preferences: params.preferences ?? {},
        }) })
      } else {
        reply({ jsonrpc: "2.0", id: request.id, error: { code: -32601, message: "method" } })
      }
    } catch {
      reply({ jsonrpc: "2.0", id: request?.id ?? null, error: { code: -32000, message: "failed" } })
    }
    """
}
