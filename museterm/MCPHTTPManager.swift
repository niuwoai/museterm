import Combine
import Foundation

/// App-side owner of the opt-in loopback HTTP transport. Defaults to off; the
/// bearer never reaches the tool request files or any log.
@MainActor
final class MCPHTTPManager: ObservableObject {
    static let shared = MCPHTTPManager()
    static let enabledKey = "mcp.http.enabled"
    static let portKey = "mcp.http.port"

    @Published private(set) var isRunning = false
    @Published private(set) var boundPort: UInt16?
    @Published private(set) var status = "MCP HTTP is off."

    private var server: MCPStreamableHTTPServer?
    private let defaults: UserDefaults
    private let bridge: TerminalToolBridge
    private var store: MCPPrincipalStore { bridge.principalRegistry }

    init(defaults: UserDefaults = .standard, bridge: TerminalToolBridge? = nil) {
        self.defaults = defaults
        self.bridge = bridge ?? .shared
    }

    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }
    var configuredPort: Int {
        let value = defaults.integer(forKey: Self.portKey)
        return (1...65_535).contains(value) ? value : 8765
    }

    func setEnabled(_ enabled: Bool) {
        defaults.set(enabled, forKey: Self.enabledKey)
        Task { enabled ? await start() : await stop() }
    }

    func setPort(_ port: Int) {
        guard (1...65_535).contains(port) else { return }
        defaults.set(port, forKey: Self.portKey)
        if isRunning { Task { await stop(); await start() } }
    }

    func start(port: UInt16? = nil) async {
        guard server == nil else { return }
        var configuration = MCPStreamableHTTPServer.Configuration()
        configuration.port = port ?? UInt16(configuredPort)
        configuration.serverVersion = AppVersion.value
        configuration.instructions = MuseTermSkillGuide.mcpInitializeInstructions
        do {
            let server = try MCPStreamableHTTPServer(configuration: configuration,
                authenticate: { [weak self] token in
                    await self?.identity(for: token)
                }, tools: { [weak self] identity in
                    await self?.catalog(for: identity) ?? .object(["tools": .array([])])
                }, dispatch: { [weak self] name, arguments, context in
                    guard let self else { throw MCPHTTPDispatchFailure.unavailable }
                    return try await self.dispatch(name, arguments: arguments, context: context)
                })
            let port = try await server.start()
            self.server = server
            boundPort = port
            isRunning = true
            status = "Listening on http://127.0.0.1:\(port)/mcp"
        } catch {
            isRunning = false
            status = "MCP HTTP could not start."
        }
    }

    func stop() async {
        await server?.stop()
        server = nil
        isRunning = false
        boundPort = nil
        status = "MCP HTTP is off."
    }

    /// Called after token revocation/ACL edits: cancels pending HTTP work now.
    func policyChanged() async {
        for record in (try? store.list()) ?? [] {
            await server?.invalidateSessions(principalID: record.id)
        }
    }

    private func identity(for token: String) -> MCPHTTPIdentity? {
        guard let record = store.record(forToken: token, transport: .http) else { return nil }
        return MCPHTTPIdentity(id: record.id, policyVersion: UInt64(record.policyVersion), expiresAt: record.expiresAt)
    }

    private func principal(_ identity: MCPHTTPIdentity) -> MCPPrincipal? {
        store.record(id: identity.id).map { MCPPrincipal.token($0) }
    }

    private func catalog(for identity: MCPHTTPIdentity) -> MCPHTTPJSON {
        guard let principal = principal(identity) else { return .object(["tools": .array([])]) }
        let entries = permittedToolDefinitions(for: principal).map { name, description in
            MCPHTTPJSON.object([
                "name": .string(name),
                "description": .string(description),
                "inputSchema": inputSchema(for: name)
            ])
        }
        return .object(["tools": .array(entries)])
    }

    private func permittedToolDefinitions(for principal: MCPPrincipal) -> [(String, String)] {
        let tools: [(String, String)] = [
            ("help", "Read MuseTerm's complete usage guide, workflows, and the tools permitted for this HTTP token (supports optional topic filter and format='json'|'skill'|'markdown')."),
            ("skill", "Return MuseTerm's complete AI SKILL.md usage guide covering workflows, leased control, zero-plaintext ${SECRET:<name>} injection, and CLI/MCP usage."),
            ("list_tabs", "List tab metadata visible to this token."),
            ("read_screen", "Read the visible screen of one tab."),
            ("read_history", "Read terminal history of one tab."),
            ("send_text", "Send text to a tab under an owned lease. Set submit=true to atomically append a single Enter (CR) in one PTY write; pass idempotency_key for retry deduplication. Supports ${SECRET:<name>} (or :json/:base64/:shell) vault placeholders resolved locally after approval with live terminal screen masking and output redaction."),
            ("send_key", "Send a named control or navigation key (e.g. ctrl-c, tab, escape, arrows, or standalone enter) to a tab under an owned lease. Prefer send_text(submit: true) for executing commands."),
            ("list_shortcuts", "List recordings this token may discover."),
            (PlaybookDraftTool.action, PlaybookDraftTool.description),
            ("play_shortcut", "Play a permitted recording in a tab."),
            ("takeover_tab", "Take the AI lease of a tab."),
            ("renew_tab_control", "Renew the AI lease."),
            ("resume_tab_control", "Atomically resume a naturally expired AI lease for the same MCP connection when no human unlocked or typed in the tab."),
            ("release_tab", "Release the AI lease."),
            ("secret_list", "List secret names and opaque references (muse-secret-ref:<uuid>) stored in MuseTerm's vault without returning plaintext."),
            ("secret_request", "Prompt the user inside MuseTerm to select, enter, or generate a secret and return only its reference."),
            ("secret_run_in_tab", "Run a command with {{PLACEHOLDER}} secret slots in an owned terminal tab after human approval and Touch ID, with dynamic output redaction."),
            ("secret_use", "Run a registered operation template with secret references."),
            ("secret_capture_kubernetes", "Request one named Kubernetes Secret field as a local reference.")
        ]
        return tools.filter { !principal.denies(action: $0.0) }
    }

    private func inputSchema(for name: String) -> MCPHTTPJSON {
        let topicEnum: MCPHTTPJSON = .array((["all"] + MuseTermSkillGuide.validTopicIDs).map { .string($0) })
        switch name {
        case "help":
            return .object([
                "type": .string("object"),
                "properties": .object([
                    "topic": .object([
                        "type": .string("string"),
                        "enum": topicEnum,
                        "description": .string("Optional topic section to return; defaults to all.")
                    ]),
                    "format": .object([
                        "type": .string("string"),
                        "enum": .array([.string("json"), .string("skill"), .string("markdown")]),
                        "description": .string("Output format: 'json' (default) or 'skill'/'markdown'.")
                    ])
                ])
            ])
        case "skill":
            return .object([
                "type": .string("object"),
                "properties": .object([
                    "topic": .object([
                        "type": .string("string"),
                        "enum": topicEnum,
                        "description": .string("Optional topic section; omit or pass 'all' for the complete SKILL.md guide.")
                    ])
                ])
            ])
        case PlaybookDraftTool.action: return PlaybookDraftTool.schema
        case "send_text":
            return .object([
                "type": .string("object"),
                "required": .array([.string("tab"), .string("text")]),
                "properties": .object([
                    "tab": .object(["type": .string("string"), "description": .string("Explicit tab UUID or 4-char shortID from list_tabs.")]),
                    "text": .object(["type": .string("string"), "description": .string("UTF-8 text to write to the terminal.")]),
                    "submit": .object(["type": .string("boolean"), "default": .bool(false), "description": .string("Atomically append a single Enter (CR) in the same PTY write.")]),
                    "idempotency_key": .object(["type": .string("string"), "description": .string("Optional retry key (1-128 printable ASCII chars) to prevent duplicate PTY writes.")])
                ])
            ])
        case "send_key":
            return .object([
                "type": .string("object"),
                "required": .array([.string("tab"), .string("key")]),
                "properties": .object([
                    "tab": .object(["type": .string("string"), "description": .string("Explicit tab UUID or 4-char shortID from list_tabs.")]),
                    "key": .object(["type": .string("string"), "description": .string("Named key such as ctrl-c, tab, escape, arrows, or standalone enter.")]),
                    "idempotency_key": .object(["type": .string("string"), "description": .string("Optional retry key (1-128 printable ASCII chars) to prevent duplicate key presses.")])
                ])
            ])
        case "secret_list":
            return .object([
                "type": .string("object"),
                "properties": .object([
                    "query": .object(["type": .string("string"), "description": .string("Optional case-insensitive substring filter on secret name.")])
                ])
            ])
        case "secret_request":
            return .object([
                "type": .string("object"),
                "required": .array([.string("name")]),
                "properties": .object([
                    "name": .object(["type": .string("string"), "description": .string("Suggested secret name, e.g. SSO_CLIENT_SECRET.")]),
                    "purpose": .object(["type": .string("string"), "description": .string("Short explanation shown to the user inside MuseTerm.")])
                ])
            ])
        case "secret_run_in_tab":
            return .object([
                "type": .string("object"),
                "required": .array([.string("tab"), .string("command"), .string("bindings")]),
                "properties": .object([
                    "tab": .object(["type": .string("string"), "description": .string("Explicit tab UUID or 4-char shortID from list_tabs.")]),
                    "command": .object(["type": .string("string"), "description": .string("Command template with {{SLOT}} placeholders.")]),
                    "bindings": .object(["type": .string("object"), "description": .string("Map each placeholder slot to a muse-secret-ref:<uuid> string or {reference, encoding}.")]),
                    "submit": .object(["type": .string("boolean"), "default": .bool(true)]),
                    "purpose": .object(["type": .string("string")])
                ])
            ])
        case "resume_tab_control":
            return .object([
                "type": .string("object"),
                "required": .array([.string("tab")]),
                "properties": .object([
                    "tab": .object(["type": .string("string"), "description": .string("Explicit tab UUID or 4-char shortID from list_tabs.")]),
                    "lease_id": .object(["type": .string("string"), "description": .string("Optional previous lease UUID to verify exact lease continuity.")])
                ])
            ])
        default:
            return .object(["type": .string("object")])
        }
    }

    private func dispatch(_ name: String, arguments: MCPHTTPJSON,
                          context: MCPHTTPDispatchContext) async throws -> MCPHTTPJSON {
        guard let principal = principal(context.identity), !principal.denies(action: name),
              let record = store.record(id: context.identity.id) else {
            throw MCPHTTPDispatchFailure.denied
        }
        if name == "help" || name == "skill" {
            return dispatchDocumentationTool(name: name, arguments: arguments, principal: principal)
        }
        let requestID = UUID()
        var body: [String: Any] = ["id": requestID.uuidString, "action": name,
            "scopedTokenID": record.id.uuidString, "transport": "http"]
        func string(_ key: String) -> String? { arguments[key]?.string }
        if name == PlaybookDraftTool.action {
            func rejected(_ code: String) -> MCPHTTPJSON {
                .object(["isError": .bool(true), "content": .array([
                    .object(["type": .string("text"), "text": .string(code)])
                ])])
            }
            let data = try JSONEncoder().encode(arguments)
            guard data.count <= PlaybookDraft.maxBytes else { return rejected("playbook_too_large") }
            // This object is external content. Never exempt an argument named authToken from validation.
            do {
                _ = try PlaybookDraft.make(arguments, source: .mcp)
            } catch PlaybookDraftError.sensitive {
                return rejected(TerminalSecretBoundary.rejectionCode)
            } catch {
                return rejected("invalid_playbook_draft")
            }
            body["playbookRequest"] = try JSONSerialization.jsonObject(with: data)
            body["expiresAt"] = Date().addingTimeInterval(30).timeIntervalSince1970
        }
        body["tab"] = string("tab")
        body["text"] = string("text")
        body["key"] = string("key")
        if case .bool(let submit) = arguments["submit"] {
            body["submit"] = submit
        }
        body["idempotencyKey"] = string("idempotency_key") ?? string("idempotencyKey")
        body["shortcut"] = string("shortcut")
        body["leaseID"] = string("lease_id") ?? string("leaseID")
        body["controlID"] = string("controlID") ?? record.id.uuidString
        if name == "secret_list" {
            body["secretQuery"] = string("query")
        } else if name == "secret_request" {
            body["secretName"] = string("name")
            body["secretPurpose"] = string("purpose")
            body["secretExpiresAt"] = Date().addingTimeInterval(120).timeIntervalSince1970
        } else if name == "secret_run_in_tab" {
            body["secretCommand"] = string("command")
            body["secretPurpose"] = string("purpose")
            if case .object(let rawBindings) = arguments["bindings"] {
                var refs: [String: String] = [:]
                var encodings: [String: String] = [:]
                for (slot, value) in rawBindings {
                    if let ref = value.string {
                        refs[slot] = ref
                    } else if case .object(let obj) = value, let ref = obj["reference"]?.string {
                        refs[slot] = ref
                        if let enc = obj["encoding"]?.string { encodings[slot] = enc }
                    }
                }
                body["secretBindings"] = refs
                if !encodings.isEmpty { body["secretSlotEncodings"] = encodings }
            }
            if body["submit"] == nil { body["submit"] = true }
            body["secretExpiresAt"] = Date().addingTimeInterval(120).timeIntervalSince1970
        }
        let isSecretPlaceholderSend = (name == "send_text" || name == "input")
            && (string("text")?.contains("${SECRET:") == true)
        if isSecretPlaceholderSend {
            body["secretExpiresAt"] = Date().addingTimeInterval(120).timeIntervalSince1970
        }
        if ["input", "send_text", "send_key", "send_mouse", "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab"].contains(name) {
            body["expiresAt"] = Date().addingTimeInterval(isSecretPlaceholderSend ? 125 : 30).timeIntervalSince1970
        }
        let requestFile = bridge.rootDirectory.appendingPathComponent("requests/\(requestID.uuidString).json")
        let responseFile = bridge.rootDirectory.appendingPathComponent("responses/\(requestID.uuidString).json")
        try Task.checkCancellation()
        do {
            try TerminalToolPrivateWriter.write(JSONSerialization.data(withJSONObject: body), to: requestFile)
        } catch { throw MCPHTTPDispatchFailure.unavailable }
        // Cancellation during the polling sleep must also withdraw any unconsumed request.
        defer {
            for file in [requestFile, responseFile] where FileManager.default.fileExists(atPath: file.path) {
                do { try FileManager.default.removeItem(at: file) }
                catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
                catch { NSLog("MuseTerm HTTP request cleanup failed (%ld)", (error as NSError).code) }
            }
        }
        let waitDuration: Duration = (["secret_request", "secret_run_in_tab", "secret_use"].contains(name) || isSecretPlaceholderSend)
            ? .seconds(125)
            : .seconds(30)
        let deadline = ContinuousClock.now + waitDuration
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            if let data = try? Data(contentsOf: responseFile) {
                let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                if let response = try? decoder.decode(TerminalToolResponse.self, from: data) {
                    var payload: [String: MCPHTTPJSON] = ["action": .string(name), "ok": .bool(response.ok)]
                    if let message = response.message { payload["text"] = .string(message) }
                    if let error = response.error { payload["error"] = .string(error) }
                    if let secretRef = response.secretReference { payload["reference"] = .string(secretRef) }
                    if let secretName = response.secretName { payload["name"] = .string(secretName) }
                    if let status = response.secretOperationStatus { payload["status"] = .string(status) }
                    if let redacted = response.secretRedactedCommand { payload["redactedCommand"] = .string(redacted) }
                    if let bindingsUsed = response.secretBindingsUsed {
                        payload["bindingsUsed"] = .array(bindingsUsed.map { .string($0) })
                    }
                    if let secrets = response.secrets {
                        payload["secrets"] = .array(secrets.map { item in
                            .object([
                                "id": .string(item.id),
                                "name": .string(item.name),
                                "reference": .string(item.reference),
                                "source": .string(item.source),
                                "valueType": .string(item.valueType)
                            ])
                        })
                    }
                    if let submitted = response.submitted { payload["submitted"] = .bool(submitted) }
                    if let deduplicated = response.deduplicated { payload["deduplicated"] = .bool(deduplicated) }
                    if let aiControlled = response.aiControlled { payload["aiControlled"] = .bool(aiControlled) }
                    if let aiLeaseID = response.aiLeaseID { payload["aiLeaseID"] = .string(aiLeaseID) }
                    if let expiresAt = response.aiLeaseExpiresAt {
                        let formatter = ISO8601DateFormatter()
                        payload["aiLeaseExpiresAt"] = .string(formatter.string(from: expiresAt))
                    }
                    if let releaseReason = response.aiLastLeaseReleaseReason {
                        payload["aiLastLeaseReleaseReason"] = .string(releaseReason)
                    }
                    if let releaseReason = response.releaseReason ?? response.aiLastLeaseReleaseReason {
                        payload["release_reason"] = .string(releaseReason)
                    }
                    if let matches = response.previousOwnerMatches {
                        payload["previous_owner_matches"] = .bool(matches)
                    }
                    if let intervened = response.humanIntervened {
                        payload["human_intervened"] = .bool(intervened)
                    }
                    if let canAuto = response.canAutoReacquire {
                        payload["can_auto_reacquire"] = .bool(canAuto)
                    }
                    if let denied = response.resumeDeniedReason {
                        payload["resume_denied_reason"] = .string(denied)
                    }
                    let isoEncoder = JSONEncoder()
                    isoEncoder.dateEncodingStrategy = .iso8601
                    isoEncoder.outputFormatting = [.sortedKeys]
                    if let tabs = response.tabs, let encoded = try? isoEncoder.encode(tabs),
                       let text = String(data: encoded, encoding: .utf8) { payload["tabs"] = .string(text) }
                    if let shortcuts = response.shortcuts, let encoded = try? isoEncoder.encode(shortcuts),
                       let text = String(data: encoded, encoding: .utf8) { payload["shortcuts"] = .string(text) }
                    return .object(["content": .array([.object(["type": .string("text"),
                        "text": .string(String(data: try JSONEncoder().encode(payload), encoding: .utf8) ?? "{}")])]),
                        "isError": .bool(!response.ok)])
                }
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw MCPHTTPDispatchFailure.timedOut
    }
    private func dispatchDocumentationTool(
        name: String,
        arguments: MCPHTTPJSON,
        principal: MCPPrincipal
    ) -> MCPHTTPJSON {
        let topic = arguments["topic"]?.string
        if let normalized = MuseTermSkillGuide.normalizedTopic(topic),
           !MuseTermSkillGuide.validTopicIDs.contains(normalized) {
            let allowed = (MuseTermSkillGuide.validTopicIDs + ["all"]).joined(separator: ", ")
            return .object([
                "isError": .bool(true),
                "content": .array([.object([
                    "type": .string("text"),
                    "text": .string("Unknown topic '\(normalized)'. Available topics: \(allowed).")
                ])])
            ])
        }
        let permitted = permittedToolDefinitions(for: principal).map(\.0)
        if name == "skill" {
            let markdown = MuseTermSkillGuide.renderSkillMarkdown(
                topic: topic,
                mode: .httpScoped,
                permittedTools: permitted
            )
            return .object([
                "content": .array([.object(["type": .string("text"), "text": .string(markdown)])]),
                "isError": .bool(false)
            ])
        }
        let format = (arguments["format"]?.string ?? "json").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard ["json", "skill", "markdown"].contains(format) else {
            return .object([
                "isError": .bool(true),
                "content": .array([.object([
                    "type": .string("text"),
                    "text": .string("Invalid format '\(format)'. Use json, skill, or markdown.")
                ])])
            ])
        }
        let text: String
        if format == "skill" || format == "markdown" {
            text = MuseTermSkillGuide.renderSkillMarkdown(
                topic: topic,
                mode: .httpScoped,
                permittedTools: permitted
            )
        } else {
            let payload = MuseTermSkillGuide.structuredPayload(
                topic: topic,
                mode: .httpScoped,
                permittedTools: permitted
            )
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let jsonString = String(data: data, encoding: .utf8) {
                text = jsonString
            } else {
                text = "{}"
            }
        }
        return .object([
            "content": .array([.object(["type": .string("text"), "text": .string(text)])]),
            "isError": .bool(false)
        ])
    }
}

enum MCPHTTPDispatchFailure: Error { case denied, unavailable, timedOut }
