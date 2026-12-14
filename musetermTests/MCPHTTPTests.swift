import Foundation
import Network
#if !MCP_HTTP_STANDALONE
import XCTest
@testable import museterm
#endif

nonisolated private struct HTTPTestFailure: Error, CustomStringConvertible {
    let description: String
}

nonisolated private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw HTTPTestFailure(description: message) }
}

/// Synthetic credentials only. Never consults environment, Keychain, or App state.
private actor HTTPTestState {
    let a = UUID(), b = UUID()
    var version: UInt64 = 1
    var expired = false
    var revoked = false
    var calls: [String: Int] = [:]
    var released: Set<String> = []
    var cancelled: Set<String> = []
    func wasCancelled(_ name: String) -> Bool { cancelled.contains(name) }
    func setLifetime(_ seconds: TimeInterval) { validExpiry = Date().addingTimeInterval(seconds) }
    func authenticate(_ token: String) -> MCPHTTPIdentity? {
        if token == "synthetic-A", !revoked {
            return MCPHTTPIdentity(id: a, policyVersion: version, expiresAt: expiryA)
        }
        if token == "synthetic-B" { return MCPHTTPIdentity(id: b, policyVersion: 1, expiresAt: expiryB) }
        return nil
    }
    // Stable timestamps are important: a snapshot must not change on every authentication.
    var validExpiry = Date().addingTimeInterval(3600)
    var expiryA: Date { expired ? Date(timeIntervalSince1970: 0) : validExpiry }
    var expiryB: Date { validExpiry }
    func changePolicy() { version += 1 }
    func expire() { expired = true }
    func revoke() { revoked = true }
    func release(_ name: String) { released.insert(name) }
    func count(_ name: String) -> Int { calls[name, default: 0] }
    func invoke(_ name: String, context: MCPHTTPDispatchContext) async throws -> MCPHTTPJSON {
        calls[name, default: 0] += 1
        if name.hasPrefix("wait") {
            do {
                while !released.contains(name) { try await Task.sleep(for: .milliseconds(5)) }
            } catch {
                if error is CancellationError { cancelled.insert(name) }
                throw error
            }
        }
        if name.hasPrefix("stubborn") {
            // Deliberately ignore cancellation: transport must still suppress a stale success.
            while !released.contains(name) {
                try? await Task.sleep(for: .milliseconds(5))
                if Task.isCancelled { await Task.yield() }
            }
        }
        if name == "business-error" {
            return .object(["isError": .bool(true), "content": .array([])])
        }
        return .object(["principal": .string(context.identity.id.uuidString), "tool": .string(name)])
    }
}

nonisolated private struct HTTPTestReply {
    let status: Int
    let body: Data
    let session: String?
    let allow: String?
    let contentType: String?
    var json: MCPHTTPJSON? { try? JSONDecoder().decode(MCPHTTPJSON.self, from: body) }
    var sseResult: MCPHTTPJSON? {
        let text = String(decoding: body, as: UTF8.self)
        guard text.hasPrefix("event: message\ndata: "), text.hasSuffix("\n\n") else { return nil }
        let payload = text.dropFirst("event: message\ndata: ".count).dropLast(2)
        return try? JSONDecoder().decode(MCPHTTPJSON.self, from: Data(payload.utf8))
    }
}

nonisolated private final class HTTPFixture: Sendable {
    let state: HTTPTestState
    let server: MCPStreamableHTTPServer
    let port: UInt16
    let client: URLSession
    private init(state: HTTPTestState, server: MCPStreamableHTTPServer, port: UInt16) {
        self.state = state; self.server = server; self.port = port
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.connectionProxyDictionary = [:]
        client = URLSession(configuration: configuration)
    }
    nonisolated static func make(_ configuration: MCPStreamableHTTPServer.Configuration = .init(),
                                 lifetime: TimeInterval = 3600) async throws -> HTTPFixture {
        let state = HTTPTestState()
        await state.setLifetime(lifetime)
        let server = try MCPStreamableHTTPServer(configuration: configuration,
            authenticate: { await state.authenticate($0) },
            tools: { identity in .object(["tools": .array([.object(["name": .string(identity.id.uuidString)])])]) },
            dispatch: { name, _, context in try await state.invoke(name, context: context) })
        let port = try await server.start()
        return HTTPFixture(state: state, server: server, port: port)
    }
    func stop() async { client.invalidateAndCancel(); await server.stop() }
    func request(_ message: MCPHTTPJSON? = nil, method: String = "POST", token: String? = "synthetic-A",
                 session: String? = nil, version: String? = "2025-11-25",
                 headers: [String: String] = [:], path: String = "/mcp") async throws -> HTTPTestReply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = method
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let session { request.setValue(session, forHTTPHeaderField: "MCP-Session-Id") }
        if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let message { request.httpBody = try JSONEncoder().encode(message) }
        let (data, response) = try await client.data(for: request)
        let http = response as! HTTPURLResponse
        return HTTPTestReply(status: http.statusCode, body: data, session: http.value(forHTTPHeaderField: "MCP-Session-Id"),
                             allow: http.value(forHTTPHeaderField: "Allow"),
                             contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }
    func initialize(token: String = "synthetic-A", version: String = "2025-11-25") async throws -> String {
        let reply = try await request(rpc("initialize", id: .number(1), params: .object(["protocolVersion": .string(version)])), token: token)
        try check(reply.status == 200, "initialize HTTP status \(reply.status)")
        try check(reply.json?["result"]?["protocolVersion"] == .string("2025-11-25"), "negotiated version")
        guard let session = reply.session else { throw HTTPTestFailure(description: "missing session") }
        let accepted = try await request(rpc("notifications/initialized"), token: token, session: session)
        try check(accepted.status == 202 && accepted.body.isEmpty, "notification must be empty 202")
        return session
    }
    func waitForCall(_ name: String) async throws {
        for _ in 0..<400 {
            if await state.count(name) > 0 { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw HTTPTestFailure(description: "dispatcher never entered \(name)")
    }
}

nonisolated private func rpc(_ method: String, id: MCPHTTPJSON? = nil, params: MCPHTTPJSON = .object([:])) -> MCPHTTPJSON {
    var fields: [String: MCPHTTPJSON] = ["jsonrpc": .string("2.0"), "method": .string(method), "params": params]
    if let id { fields["id"] = id }
    return .object(fields)
}
nonisolated private func call(_ name: String, id: MCPHTTPJSON = .number(2)) -> MCPHTTPJSON {
    rpc("tools/call", id: id, params: .object(["name": .string(name), "arguments": .object([:])]))
}

nonisolated private enum MCPHTTPCases {
    nonisolated static func lifecycle() async throws {
        let f = try await HTTPFixture.make()
        do {
            let session = try await f.initialize(version: "2024-11-05")
            let list = try await f.request(rpc("tools/list", id: .number(2)), session: session)
            try check(list.json?["result"]?["tools"] != nil, "catalog result")
            let result = try await f.request(call("echo", id: .string("call")), session: session)
            try check(result.json?["result"]?["principal"] == .string(f.state.a.uuidString), "dispatcher identity")
            let duplicate = try await f.request(call("echo", id: .string("call")), session: session)
            try check(duplicate.json?["error"]?["code"] == .number(-32600), "completed duplicate rejected")
            try check(await f.state.count("echo") == 1, "duplicate re-executed")
            let business = try await f.request(call("business-error", id: .number(3)), session: session)
            try check(business.json?["result"]?["isError"] == .bool(true), "tool business error must remain result")
            let get = try await f.request(method: "GET", session: session)
            try check(get.status == 405 && get.allow == "POST, DELETE", "GET SSE must explicitly be unsupported")
            let sse = try await f.request(call("echo", id: .number(4)), session: session, headers: ["Accept": "text/event-stream"])
            try check(sse.status == 200 && sse.contentType == "text/event-stream"
                      && sse.sseResult?["result"]?["tool"] == .string("echo"), "SSE-only POST result")
            let delete = try await f.request(method: "DELETE", session: session)
            try check(delete.status == 200, "DELETE session")
            try check(try await f.request(call("echo"), session: session).status == 404, "deleted session reused")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func authenticationAndIsolation() async throws {
        let f = try await HTTPFixture.make()
        do {
            let session = try await f.initialize()
            for method in ["POST", "GET", "DELETE"] {
                let body: MCPHTTPJSON? = method == "POST" ? call("echo") : nil
                let reply = try await f.request(body, method: method, token: nil, session: session)
                try check(reply.status == 401, "\(method) missed authentication")
                let other = try await f.request(body, method: method, token: "synthetic-B", session: session)
                try check(other.status == 404, "\(method) crossed principal")
            }
            let origin = try await f.request(call("echo"), session: session, headers: ["Origin": "https://evil.invalid"])
            try check(origin.status == 403, "Origin accepted")
            let host = try await f.request(call("echo"), session: session, headers: ["Host": "localhost:\(f.port)"])
            try check(host.status == 403, "Host accepted")
            let good = try await f.request(call("echo"), session: session, headers: ["Origin": "http://127.0.0.1:\(f.port)"])
            try check(good.status == 200, "exact origin rejected")
            let version = try await f.request(call("echo", id: .number(3)), session: session, version: nil)
            try check(version.status == 400, "missing version accepted")
            let badVersion = try await f.request(call("echo", id: .number(3)), session: session, version: "2024-11-05")
            try check(badVersion.status == 400, "wrong version accepted")
            await f.state.changePolicy()
            try check(try await f.request(call("echo", id: .number(3)), session: session).status == 404, "stale policy session accepted")
            let newSession = try await f.initialize()
            await f.state.expire()
            try check(try await f.request(call("echo"), session: newSession).status == 401, "expired identity accepted")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func cancellationAndDuplicates() async throws {
        let f = try await HTTPFixture.make()
        do {
            let a = try await f.initialize()
            let a2 = try await f.initialize()
            let b = try await f.initialize(token: "synthetic-B")
            let pendingA = Task { try await f.request(call("wait-A", id: .number(7)), session: a) }
            let pendingB = Task { try await f.request(call("wait-B", id: .number(7)), token: "synthetic-B", session: b) }
            let pendingA2 = Task { try await f.request(call("wait-A2", id: .number(7)), session: a2) }
            let pendingA3 = Task { try await f.request(call("wait-A3", id: .number(9)), session: a) }
            try await f.waitForCall("wait-A"); try await f.waitForCall("wait-B"); try await f.waitForCall("wait-A2")
            try await f.waitForCall("wait-A3")
            let duplicate = try await f.request(call("wait-A", id: .number(7)), session: a)
            try check(duplicate.json?["error"]?["code"] == .number(-32600), "in-flight duplicate accepted")
            let cancel = rpc("notifications/cancelled", params: .object(["requestId": .number(7)]))
            let forged = try await f.request(cancel, token: "synthetic-B", session: a)
            try check(forged.status == 404, "forged cancellation accepted")
            let accepted = try await f.request(cancel, session: a)
            try check(accepted.status == 202 && accepted.body.isEmpty, "cancel notification acknowledgement")
            let cancelled = try await pendingA.value
            try check(cancelled.json?["error"]?["code"] == .number(-32800), "operation not cancelled")
            await f.state.release("wait-B"); await f.state.release("wait-A2"); await f.state.release("wait-A3")
            let other = try await pendingB.value
            let samePrincipalOtherSession = try await pendingA2.value
            let sameSessionOtherID = try await pendingA3.value
            try check(other.json?["result"]?["principal"] == .string(f.state.b.uuidString), "B operation cancelled or receipt crossed")
            try check(samePrincipalOtherSession.json?["result"] != nil, "cancellation crossed session")
            try check(sameSessionOtherID.json?["result"]?["tool"] == .string("wait-A3"), "cancellation crossed request ID")
            try check(await f.state.count("wait-A") == 1, "in-flight duplicate dispatched twice")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func staleAsyncReceipts() async throws {
        let f = try await HTTPFixture.make()
        do {
            let session = try await f.initialize()
            let pending = Task { try await f.request(call("wait-policy"), session: session) }
            try await f.waitForCall("wait-policy")
            await f.state.changePolicy(); await f.state.release("wait-policy")
            let stale = try await pending.value
            try check(stale.status == 401 && stale.body.isEmpty, "stale async success leaked")
            let newSession = try await f.initialize()
            let stubborn = Task { try await f.request(call("stubborn-revoked"), session: newSession) }
            try await f.waitForCall("stubborn-revoked")
            await f.state.revoke()
            await f.server.invalidateSessions(principalID: f.state.a)
            await f.state.release("stubborn-revoked")
            let revoked = try await stubborn.value
            try check(revoked.status == 401 && revoked.body.isEmpty, "revoked callback revived permission")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func protocolValidation() async throws {
        let f = try await HTTPFixture.make()
        do {
            let session = try await f.initialize()
            let batch = try await f.request(.array([call("echo")]), session: session)
            try check(batch.json?["error"]?["code"] == .number(-32600), "batch accepted")
            let invalid = try await f.request(call("echo", id: .bool(true)), session: session)
            try check(invalid.json?["error"]?["code"] == .number(-32600), "invalid ID accepted")
            let unknown = try await f.request(rpc("unknown", id: .number(2)), session: session)
            try check(unknown.json?["error"]?["code"] == .number(-32601), "unknown method code")
            let badParams = try await f.request(rpc("tools/call", id: .number(3), params: .object([:])), session: session)
            try check(badParams.json?["error"]?["code"] == .number(-32602), "invalid params code")
            let response = try await f.request(.object(["jsonrpc": .string("2.0"), "id": .number(8), "result": .object([:])]), session: session)
            try check(response.status == 202 && response.body.isEmpty, "client response must be empty 202")
            let query = try await f.request(call("echo"), session: session, path: "/mcp?token=synthetic-A")
            try check(query.status == 404, "query-bearing endpoint accepted")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func wireLimits() async throws {
        var config = MCPStreamableHTTPServer.Configuration()
        config.maximumHeaderBytes = 512; config.maximumBodyBytes = 128; config.requestTimeout = 0.25
        let f = try await HTTPFixture.make(config)
        do {
            let prefix = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(f.port)\r\n"
            let oversized = try await rawHTTP(port: f.port, text: prefix + "Content-Length: 129\r\n\r\n")
            try check(oversized.hasPrefix("HTTP/1.1 413"), "oversized body not rejected before reading")
            let headers = try await rawHTTP(port: f.port, text: prefix + "X-Large: " + String(repeating: "x", count: 600) + "\r\n\r\n")
            try check(headers.hasPrefix("HTTP/1.1 431"), "oversized header accepted")
            for suffix in ["Content-Length: 0\r\nContent-Length: 0", "Transfer-Encoding: chunked", "Content-Length: -1", "Host: evil.invalid"] {
                let malformed = try await rawHTTP(port: f.port, text: prefix + suffix + "\r\n\r\n")
                try check(malformed.hasPrefix("HTTP/1.1 400"), "ambiguous HTTP accepted")
            }
            let timeout = try await rawHTTP(port: f.port, text: "POST /mcp HTTP/1.1\r\n")
            try check(timeout.isEmpty, "partial header did not time out")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func postSSE() async throws {
        let f = try await HTTPFixture.make()
        let sseHeaders = ["Accept": "text/event-stream"]
        do {
            let initialize = try await f.request(rpc("initialize", id: .number(1),
                params: .object(["protocolVersion": .string("2025-11-25")])), headers: sseHeaders)
            try check(initialize.contentType == "text/event-stream", "SSE initialize content type")
            try check(initialize.sseResult?["result"]?["protocolVersion"] == .string("2025-11-25"), "SSE initialize event")
            guard let session = initialize.session else { throw HTTPTestFailure(description: "SSE session header missing") }
            let notification = try await f.request(rpc("notifications/initialized"), session: session, headers: sseHeaders)
            try check(notification.status == 202 && notification.body.isEmpty, "SSE notification must remain empty")
            let pending = Task { try await f.request(call("wait-SSE"), session: session, headers: sseHeaders) }
            try await f.waitForCall("wait-SSE")
            let foreign = try await f.request(call("wait-SSE"), token: "synthetic-B", session: session, headers: sseHeaders)
            try check(foreign.status == 404 && foreign.body.isEmpty, "SSE request crossed principal")
            let duplicate = try await f.request(call("wait-SSE"), session: session, headers: sseHeaders)
            try check(duplicate.sseResult?["error"]?["code"] == .number(-32600), "SSE duplicate must be an error event")
            let resume = try await f.request(call("wait-SSE"), session: session,
                headers: ["Accept": "text/event-stream", "Last-Event-ID": "old-event"])
            try check(resume.status == 400 && resume.body.isEmpty, "POST resume must be rejected")
            let getResume = try await f.request(method: "GET", session: session, headers: ["Last-Event-ID": "old-event"])
            try check(getResume.status == 400, "GET resume must be rejected")
            let get = try await f.request(method: "GET", session: session, headers: sseHeaders)
            try check(get.status == 405, "GET remains unsupported")
            await f.state.release("wait-SSE")
            let result = try await pending.value
            try check(result.contentType == "text/event-stream" && result.sseResult?["id"] == .number(2), "SSE response ID")
            try check(result.sseResult?["result"]?["principal"] == .string(f.state.a.uuidString), "SSE receipt identity")
            try check(await f.state.count("wait-SSE") == 1, "duplicate/resume re-executed operation")
            let rejected = try await f.request(call("echo", id: .number(3)), session: session,
                headers: ["Accept": "application/json;q=0, text/event-stream;q=0"])
            try check(rejected.status == 406, "zero quality representations accepted")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func backgroundExpiry() async throws {
        var config = MCPStreamableHTTPServer.Configuration()
        config.cleanupInterval = 0.02
        let f = try await HTTPFixture.make(config, lifetime: 0.6)
        do {
            let session = try await f.initialize()
            let pending = Task { try await f.request(call("wait-expiry"), session: session) }
            let stubborn = Task { try await f.request(call("stubborn-expiry", id: .number(3)), session: session,
                                                     headers: ["Accept": "text/event-stream"]) }
            try await f.waitForCall("wait-expiry"); try await f.waitForCall("stubborn-expiry")
            // No additional HTTP request: only the background sweep can cancel the dispatcher.
            try await observeCancellation(f, name: "wait-expiry")
            let response = try await pending.value
            try check(response.status == 401 && response.body.isEmpty, "expired operation response")
            await f.state.release("stubborn-expiry")
            let late = try await stubborn.value
            try check(late.status == 401 && late.body.isEmpty, "expired late SSE success leaked")
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated static func backgroundIdleAndStop() async throws {
        var config = MCPStreamableHTTPServer.Configuration()
        config.cleanupInterval = 0.02; config.sessionIdleTimeout = 0.3
        let f = try await HTTPFixture.make(config)
        do {
            let session = try await f.initialize()
            let pending = Task { try await f.request(call("wait-idle"), session: session) }
            try await f.waitForCall("wait-idle")
            try await observeCancellation(f, name: "wait-idle")
            let response = try await pending.value
            try check(response.status == 404 && response.body.isEmpty, "idle session returned a receipt")
            let active = try await f.initialize()
            let stopped = Task { try await f.request(call("wait-stop"), session: active) }
            try await f.waitForCall("wait-stop")
            await f.server.stop()
            try await observeCancellation(f, name: "wait-stop")
            let stoppedResult = await stopped.result
            if case .success(let reply) = stoppedResult {
                try check(reply.json?["result"] == nil, "stop returned a success receipt")
            }
            await f.stop()
        } catch { await f.stop(); throw error }
    }

    nonisolated private static func observeCancellation(_ fixture: HTTPFixture, name: String) async throws {
        for _ in 0..<400 {
            if await fixture.state.wasCancelled(name) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw HTTPTestFailure(description: "background cleanup did not cancel \(name)")
    }

    nonisolated static func quotasAndRestart() async throws {
        var config = MCPStreamableHTTPServer.Configuration()
        config.maximumSessions = 1; config.maximumRequestsPerSession = 1
        let f = try await HTTPFixture.make(config)
        do {
            let session = try await f.initialize()
            let full = try await f.request(rpc("initialize", id: .number(1), params: .object(["protocolVersion": .string("2025-11-25")])))
            try check(full.status == 503, "session quota")
            _ = try await f.request(call("echo"), session: session)
            try check(try await f.request(call("echo", id: .number(3)), session: session).status == 429, "request ledger quota")
            await f.server.stop()
            let newPort = try await f.server.start()
            let raw = try await rawHTTP(port: newPort, text: "GET /mcp HTTP/1.1\r\nHost: 127.0.0.1:\(newPort)\r\nAuthorization: Bearer synthetic-A\r\nMCP-Session-Id: \(session)\r\n\r\n")
            try check(raw.hasPrefix("HTTP/1.1 404"), "restart retained old session")
            await f.stop()
        } catch { await f.stop(); throw error }
    }
}

/// Raw TCP client exercises framing paths URLSession deliberately normalizes away.
nonisolated private func rawHTTP(port: UInt16, text: String) async throws -> String {
    try await withCheckedThrowingContinuation { continuation in
        let client = RawHTTPClient(port: port, text: text, continuation: continuation)
        client.start()
    }
}
nonisolated private final class RawHTTPClient: @unchecked Sendable {
    let connection: NWConnection
    let queue = DispatchQueue(label: "mcp.http.tests.raw")
    let text: String
    var continuation: CheckedContinuation<String, Error>?
    var received = Data()
    var timer: DispatchSourceTimer?
    init(port: UInt16, text: String, continuation: CheckedContinuation<String, Error>) {
        connection = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        self.text = text; self.continuation = continuation
    }
    func start() {
        // The connection handlers retain the fixture until finish clears them.
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                connection.send(content: Data(text.utf8), completion: .contentProcessed { [self] error in
                    if let error { finish(.failure(error)) } else { read() }
                })
            case .failed(let error): finish(.failure(error))
            default: break
            }
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5)
        timer.setEventHandler { [self] in finish(.failure(HTTPTestFailure(description: "raw HTTP timeout"))) }
        self.timer = timer; timer.resume()
        connection.start(queue: queue)
    }
    func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, complete, error in
            if let data { received.append(data) }
            if complete { finish(.success(String(decoding: received, as: UTF8.self))) }
            else if let error { finish(.failure(error)) }
            else { read() }
        }
    }
    func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }; self.continuation = nil
        timer?.cancel(); timer = nil
        connection.stateUpdateHandler = nil; connection.cancel()
        continuation.resume(with: result)
    }
}

#if MCP_HTTP_STANDALONE
/// Build directly with the two transport source files; no App process, bundle, or credentials.
@main enum MCPHTTPStandaloneTests {
    static func main() async {
        let cases = ["lifecycle", "authenticationAndIsolation", "cancellationAndDuplicates",
                     "staleAsyncReceipts", "protocolValidation", "wireLimits", "quotasAndRestart",
                     "postSSE", "backgroundExpiry", "backgroundIdleAndStop"]
        var failures = 0
        for name in cases {
            do {
                switch name {
                case "lifecycle": try await MCPHTTPCases.lifecycle()
                case "authenticationAndIsolation": try await MCPHTTPCases.authenticationAndIsolation()
                case "cancellationAndDuplicates": try await MCPHTTPCases.cancellationAndDuplicates()
                case "staleAsyncReceipts": try await MCPHTTPCases.staleAsyncReceipts()
                case "protocolValidation": try await MCPHTTPCases.protocolValidation()
                case "wireLimits": try await MCPHTTPCases.wireLimits()
                case "postSSE": try await MCPHTTPCases.postSSE()
                case "backgroundExpiry": try await MCPHTTPCases.backgroundExpiry()
                case "backgroundIdleAndStop": try await MCPHTTPCases.backgroundIdleAndStop()
                default: try await MCPHTTPCases.quotasAndRestart()
                }
                print("PASS \(name)")
            } catch {
                failures += 1; print("FAIL \(name): \(error)")
            }
        }
        print("RESULT \(cases.count - failures)/\(cases.count) passed")
        if failures > 0 { exit(1) }
    }
}
#else
final class MCPHTTPTests: XCTestCase {
    func testLifecycle() async throws { try await MCPHTTPCases.lifecycle() }
    func testAuthenticationAndIsolation() async throws { try await MCPHTTPCases.authenticationAndIsolation() }
    func testCancellationAndDuplicates() async throws { try await MCPHTTPCases.cancellationAndDuplicates() }
    func testStaleAsyncReceipts() async throws { try await MCPHTTPCases.staleAsyncReceipts() }
    func testProtocolValidation() async throws { try await MCPHTTPCases.protocolValidation() }
    func testWireLimits() async throws { try await MCPHTTPCases.wireLimits() }
    func testQuotasAndRestart() async throws { try await MCPHTTPCases.quotasAndRestart() }
    func testPostSSE() async throws { try await MCPHTTPCases.postSSE() }
    func testBackgroundExpiry() async throws { try await MCPHTTPCases.backgroundExpiry() }
    func testBackgroundIdleAndStop() async throws { try await MCPHTTPCases.backgroundIdleAndStop() }
}
#endif
