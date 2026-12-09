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
    private var store: MCPPrincipalStore { TerminalToolBridge.shared.principalRegistry }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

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

    func start() async {
        guard server == nil else { return }
        var configuration = MCPStreamableHTTPServer.Configuration()
        configuration.port = UInt16(configuredPort)
        do {
            let server = try MCPStreamableHTTPServer(configuration: configuration,
                authenticate: { [weak self] token in
                    await MainActor.run { self?.identity(for: token) ?? nil }
                }, tools: { [weak self] identity in
                    await MainActor.run { self?.catalog(for: identity) ?? .object(["tools": .array([])]) }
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
        let tools: [(String, String)] = [
            ("list_tabs", "List tab metadata visible to this token."),
            ("read_screen", "Read the visible screen of one tab."),
            ("read_history", "Read terminal history of one tab."),
            ("send_text", "Send text to a tab under an owned lease."),
            ("send_key", "Send a named key to a tab under an owned lease."),
            ("list_shortcuts", "List recordings this token may discover."),
            ("play_shortcut", "Play a permitted recording in a tab."),
            ("takeover_tab", "Take the AI lease of a tab."),
            ("renew_tab_control", "Renew the AI lease."),
            ("release_tab", "Release the AI lease."),
            ("secret_use", "Run a registered operation template with secret references."),
            ("secret_capture_kubernetes", "Request one named Kubernetes Secret field as a local reference.")
        ]
        let entries = tools.compactMap { name, description -> MCPHTTPJSON? in
            guard !principal.denies(action: name) else { return nil }
            return .object(["name": .string(name), "description": .string(description),
                            "inputSchema": .object(["type": .string("object")])])
        }
        return .object(["tools": .array(entries)])
    }

    private func dispatch(_ name: String, arguments: MCPHTTPJSON,
                          context: MCPHTTPDispatchContext) async throws -> MCPHTTPJSON {
        guard let principal = principal(context.identity), !principal.denies(action: name),
              let record = store.record(id: context.identity.id) else {
            throw MCPHTTPDispatchFailure.denied
        }
        let bridge = TerminalToolBridge.shared
        let requestID = UUID()
        var body: [String: Any] = ["id": requestID.uuidString, "action": name,
            "scopedTokenID": record.id.uuidString, "transport": "http"]
        func string(_ key: String) -> String? { arguments[key]?.string }
        body["tab"] = string("tab")
        body["text"] = string("text")
        body["key"] = string("key")
        body["shortcut"] = string("shortcut")
        body["controlID"] = string("controlID") ?? record.id.uuidString
        if ["input", "send_text", "send_key", "send_mouse", "takeover_tab", "renew_tab_control", "release_tab"].contains(name) {
            body["expiresAt"] = Date().addingTimeInterval(30).timeIntervalSince1970
        }
        let requestFile = bridge.rootDirectory.appendingPathComponent("requests/\(requestID.uuidString).json")
        let responseFile = bridge.rootDirectory.appendingPathComponent("responses/\(requestID.uuidString).json")
        do {
            try TerminalToolPrivateWriter.write(JSONSerialization.data(withJSONObject: body), to: requestFile)
        } catch { throw MCPHTTPDispatchFailure.unavailable }
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            if Task.isCancelled { try? FileManager.default.removeItem(at: requestFile); throw CancellationError() }
            if let data = try? Data(contentsOf: responseFile) {
                let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
                if let response = try? decoder.decode(TerminalToolResponse.self, from: data) {
                    try? FileManager.default.removeItem(at: responseFile)
                    var payload: [String: MCPHTTPJSON] = ["action": .string(name), "ok": .bool(response.ok)]
                    if let message = response.message { payload["text"] = .string(message) }
                    if let error = response.error { payload["error"] = .string(error) }
                    if let aiControlled = response.aiControlled { payload["aiControlled"] = .bool(aiControlled) }
                    if let expiresAt = response.aiLeaseExpiresAt {
                        let formatter = ISO8601DateFormatter()
                        payload["aiLeaseExpiresAt"] = .string(formatter.string(from: expiresAt))
                    }
                    if let releaseReason = response.aiLastLeaseReleaseReason {
                        payload["aiLastLeaseReleaseReason"] = .string(releaseReason)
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
        try? FileManager.default.removeItem(at: requestFile)
        throw MCPHTTPDispatchFailure.timedOut
    }
}

enum MCPHTTPDispatchFailure: Error { case denied, unavailable, timedOut }
