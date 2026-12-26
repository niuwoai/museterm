import Foundation

/// Transport-owned JSON types keep this component independent of App business models.
nonisolated public enum MCPHTTPJSON: Codable, Sendable, Equatable {
    case object([String: MCPHTTPJSON]), array([MCPHTTPJSON]), string(String)
    case number(Double), bool(Bool), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Double.self), v.isFinite { self = .number(v) }
        else if let v = try? c.decode([String: MCPHTTPJSON].self) { self = .object(v) }
        else { self = .array(try c.decode([MCPHTTPJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    public subscript(_ key: String) -> MCPHTTPJSON? {
        guard case .object(let values) = self else { return nil }
        return values[key]
    }
    public var string: String? { if case .string(let v) = self { return v }; return nil }
    var isObject: Bool { if case .object = self { return true }; return false }
}

/// The authenticator is called for every HTTP request. It must return a stable snapshot for a token
/// (same id, policy version, and expiry) rather than recomputing a rolling expiry each call.
nonisolated public struct MCPHTTPIdentity: Sendable, Equatable {
    public let id: UUID
    public let policyVersion: UInt64
    public let expiresAt: Date
    public init(id: UUID, policyVersion: UInt64, expiresAt: Date) {
        self.id = id; self.policyVersion = policyVersion; self.expiresAt = expiresAt
    }
}

/// The dispatcher must check authorization again at approval/step boundaries and honor cancellation.
/// It must return MCP tool results (including isError for business failures), never secret material.
nonisolated public struct MCPHTTPDispatchContext: Sendable {
    public let identity: MCPHTTPIdentity
    public let sessionID: String
    public let requestID: MCPHTTPJSON
}

nonisolated public struct MCPHTTPResponse: Sendable {
    public let status: Int
    public var headers: [String: String] = [:]
    public var body: Data = Data()
    static func empty(_ status: Int) -> Self { Self(status: status) }
    static func rpc(id: MCPHTTPJSON, result: MCPHTTPJSON) -> Self {
        json(.object(["jsonrpc": .string("2.0"), "id": id, "result": result]))
    }
    static func error(id: MCPHTTPJSON = .null, code: Int, message: String) -> Self {
        json(.object(["jsonrpc": .string("2.0"), "id": id,
                      "error": .object(["code": .number(Double(code)), "message": .string(message)])]))
    }
    private static func json(_ value: MCPHTTPJSON) -> Self {
        // All JSON values produced by the transport are finite and encodable.
        do { return Self(status: 200, headers: ["Content-Type": "application/json"], body: try JSONEncoder().encode(value)) }
        catch { return .empty(500) }
    }
}

nonisolated struct MCPHTTPRequest: Sendable {
    let method: String
    let target: String
    let headers: [String: String]
    let body: Data
}

/// Actor serializes session ownership and request admission, not tool execution.
actor MCPHTTPProtocol {
    static let version = "2025-11-25"
    typealias Authenticate = @Sendable (String) async -> MCPHTTPIdentity?
    typealias Catalog = @Sendable (MCPHTTPIdentity) async throws -> MCPHTTPJSON
    typealias Dispatch = @Sendable (String, MCPHTTPJSON, MCPHTTPDispatchContext) async throws -> MCPHTTPJSON

    nonisolated struct Session {
        let identity: MCPHTTPIdentity
        var touched: Date
        var initialized = false
        // IDs are never evicted within a live session: a full ledger rejects new calls.
        var requests: [String: Operation] = [:]
    }
    nonisolated struct Operation {
        let nonce: UUID
        var task: Task<MCPHTTPJSON, Error>?
        var cancelled = false
    }
    let authenticate: Authenticate
    let catalog: Catalog
    let dispatch: Dispatch
    let limits: MCPStreamableHTTPServer.Configuration
    var sessions: [String: Session] = [:]
    var enabled = false
    var inFlightRequests = 0
    private var cleanupTask: Task<Void, Never>?

    init(configuration: MCPStreamableHTTPServer.Configuration, authenticate: @escaping Authenticate,
         catalog: @escaping Catalog, dispatch: @escaping Dispatch) {
        limits = configuration; self.authenticate = authenticate; self.catalog = catalog; self.dispatch = dispatch
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        cleanupTask?.cancel()
        cleanupTask = nil
        if !value {
            for key in Array(sessions.keys) { remove(key) }
            return
        }
        let interval = limits.cleanupInterval
        // Weak capture avoids a server lifetime cycle. stop cancels the sleeping task.
        cleanupTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { return }
                guard !Task.isCancelled else { return }
                await self?.prune()
            }
        }
    }

    deinit { cleanupTask?.cancel() }
    private func remove(_ id: String) {
        if let session = sessions.removeValue(forKey: id) {
            for operation in session.requests.values { operation.task?.cancel() }
        }
    }
    func invalidate(principalID: UUID) {
        for (id, session) in sessions where session.identity.id == principalID { remove(id) }
    }
    private func prune() {
        let now = Date()
        for (id, session) in sessions where session.identity.expiresAt <= now
            || now.timeIntervalSince(session.touched) >= limits.sessionIdleTimeout { remove(id) }
    }
    private func credential(_ request: MCPHTTPRequest) -> String? {
        guard let value = request.headers["authorization"], value.hasPrefix("Bearer ") else { return nil }
        let token = String(value.dropFirst(7))
        return !token.isEmpty && !token.contains(where: { $0.isWhitespace }) ? token : nil
    }
    private func current(_ token: String, identity: MCPHTTPIdentity) async -> Bool {
        guard enabled, let fresh = await authenticate(token), enabled else { return false }
        return fresh == identity && fresh.expiresAt > Date()
    }
    private func key(_ id: MCPHTTPJSON) -> String? {
        switch id {
        case .string(let value): return "s:" + value
        case .number(let value) where value.isFinite && value.rounded() == value && abs(value) <= 9_007_199_254_740_991:
            return "n:" + String(format: "%.0f", value == 0 ? 0 : value)
        default: return nil
        }
    }

    func handle(_ request: MCPHTTPRequest, port: UInt16) async -> MCPHTTPResponse {
        var response = await process(request, port: port)
        // Finite POST SSE: one standard message event containing the final JSON-RPC response.
        // No event IDs, replay, unsolicited events, or heartbeats; JSON is preferred when both are accepted.
        let accepted = acceptedTypes(request)
        if request.method == "POST", accepted.contains("text/event-stream"),
           !accepted.contains("application/json"), response.headers["Content-Type"] == "application/json" {
            var event = Data("event: message\ndata: ".utf8)
            event.append(response.body)
            event.append(Data("\n\n".utf8))
            response.body = event
            response.headers["Content-Type"] = "text/event-stream"
        }
        return response
    }

    private func acceptedTypes(_ request: MCPHTTPRequest) -> [String] {
        (request.headers["accept"] ?? "").split(separator: ",").compactMap { item in
            let parts = item.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            guard let type = parts.first else { return nil }
            for parameter in parts.dropFirst() where parameter.hasPrefix("q=") {
                guard let quality = Double(parameter.dropFirst(2)), quality > 0, quality <= 1 else { return nil }
            }
            return type
        }
    }

    private func process(_ request: MCPHTTPRequest, port: UInt16) async -> MCPHTTPResponse {
        guard enabled else { return .empty(503) }
        guard request.target == "/mcp" else { return .empty(404) }
        guard request.headers["host"] == "127.0.0.1:\(port)" else { return .empty(403) }
        if let origin = request.headers["origin"], origin != "http://127.0.0.1:\(port)" { return .empty(403) }
        guard let token = credential(request), let identity = await authenticate(token),
              identity.expiresAt > Date(), enabled else { return .empty(401) }
        prune()
        let sid = request.headers["mcp-session-id"]
        if let sid {
            guard let session = sessions[sid], session.identity.id == identity.id else { return .empty(404) }
            guard session.identity == identity else { remove(sid); return .empty(404) }
            sessions[sid]?.touched = Date()
        }
        // This transport never offers replay: do not silently reinterpret a resume as a new call.
        if request.headers["last-event-id"] != nil { return .empty(400) }
        if request.method == "GET" { return MCPHTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"]) }
        guard request.method == "POST" || request.method == "DELETE" else {
            return MCPHTTPResponse(status: 405, headers: ["Allow": "POST, DELETE"])
        }
        if sid != nil && request.headers["mcp-protocol-version"] != Self.version { return .empty(400) }
        if request.method == "DELETE" {
            guard let sid else { return .empty(400) }
            remove(sid); return .empty(200)
        }
        guard request.headers["content-type"]?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "application/json" else { return .empty(415) }
        let accepted = acceptedTypes(request)
        guard accepted.contains("application/json") || accepted.contains("text/event-stream") else { return .empty(406) }
        guard let message = try? JSONDecoder().decode(MCPHTTPJSON.self, from: request.body) else {
            return .error(code: -32700, message: "Parse error")
        }
        guard case .object(let fields) = message, fields["jsonrpc"] == .string("2.0") else {
            return .error(code: -32600, message: "Invalid Request")
        }
        if let params = fields["params"], !params.isObject {
            return .error(id: fields["id"] ?? .null, code: -32602, message: "Invalid params")
        }
        let id = fields["id"]
        if let id, key(id) == nil { return .error(code: -32600, message: "Invalid request ID") }
        guard let method = fields["method"]?.string else {
            // No server-initiated requests are emitted by this transport.
            guard let sid, sessions[sid] != nil, id != nil,
                  (fields["result"] != nil) != (fields["error"] != nil) else {
                return .error(code: -32600, message: "Invalid Request")
            }
            return .empty(202)
        }
        if method == "initialize" {
            guard let id, sid == nil, message["params"]?["protocolVersion"]?.string != nil else { return .empty(400) }
            guard sessions.count < limits.maximumSessions else { return .empty(503) }
            // Unsupported client versions negotiate the sole supported version, per MCP initialization.
            let newID = UUID().uuidString
            sessions[newID] = Session(identity: identity, touched: Date())
            var initResult: [String: MCPHTTPJSON] = [
                "protocolVersion": .string(Self.version),
                "capabilities": .object(["tools": .object([:])]),
                "serverInfo": .object(["name": .string("museterm-http"), "version": .string(limits.serverVersion)])
            ]
            if let instructions = limits.instructions, !instructions.isEmpty {
                initResult["instructions"] = .string(instructions)
            }
            var reply = MCPHTTPResponse.rpc(id: id, result: .object(initResult))
            reply.headers["MCP-Session-Id"] = newID
            return reply
        }
        guard let sid, let session = sessions[sid] else { return .empty(404) }
        if id == nil {
            switch method {
            case "notifications/initialized": sessions[sid]?.initialized = true
            case "notifications/cancelled":
                if let requestID = message["params"]?["requestId"], let requestKey = key(requestID),
                   let operation = sessions[sid]?.requests[requestKey] {
                    sessions[sid]?.requests[requestKey]?.cancelled = true
                    operation.task?.cancel()
                }
            default: break
            }
            return .empty(202)
        }
        guard let id, let requestKey = key(id) else { return .empty(400) }
        guard session.initialized else { return .error(id: id, code: -32000, message: "Session not initialized") }
        guard session.requests[requestKey] == nil else {
            return .error(id: id, code: -32600, message: "Duplicate request ID")
        }
        guard session.requests.count < limits.maximumRequestsPerSession,
              inFlightRequests < limits.maximumInFlightRequests else { return .empty(429) }
        inFlightRequests += 1
        defer { inFlightRequests -= 1 }
        let nonce = UUID()
        let context = MCPHTTPDispatchContext(identity: identity, sessionID: sid, requestID: id)
        let catalog = self.catalog, dispatch = self.dispatch
        let params = fields["params"] ?? .object([:])
        let task = Task<MCPHTTPJSON, Error> {
            try Task.checkCancellation()
            switch method {
            case "ping": return .object([:])
            case "tools/list": return try await catalog(identity)
            case "tools/call":
                guard let name = params["name"]?.string, !name.isEmpty,
                      params["arguments"] == nil || params["arguments"]!.isObject else { throw Fault.invalidParams }
                return try await dispatch(name, params["arguments"] ?? .object([:]), context)
            default: throw Fault.methodNotFound
            }
        }
        sessions[sid]?.requests[requestKey] = Operation(nonce: nonce, task: task)
        let result = await task.result
        if sessions[sid]?.requests[requestKey]?.nonce == nonce { sessions[sid]?.requests[requestKey]?.task = nil }
        // Authentication may suspend: re-check the session and operation AFTER it returns.
        let authorized = await current(token, identity: identity)
        guard authorized else { remove(sid); return .empty(401) }
        // Enforce deadlines even if completion races the next background sweep.
        prune()
        guard let live = sessions[sid], live.identity == identity,
              let operation = live.requests[requestKey], operation.nonce == nonce else { return .empty(404) }
        if operation.cancelled { return .error(id: id, code: -32800, message: "Request cancelled") }
        switch result {
        case .success(let value): return .rpc(id: id, result: value)
        case .failure(let error):
            if error is CancellationError { return .error(id: id, code: -32800, message: "Request cancelled") }
            if let fault = error as? Fault {
                return .error(id: id, code: fault == .invalidParams ? -32602 : -32601,
                              message: fault == .invalidParams ? "Invalid params" : "Method not found")
            }
            // Never reflect arbitrary dispatcher error descriptions (may contain secrets).
            return .error(id: id, code: -32603, message: "Dispatcher failed")
        }
    }
    nonisolated enum Fault: Error { case invalidParams, methodNotFound }
}
