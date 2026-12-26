import Foundation
import Network

/// Opt-in loopback Streamable HTTP transport. Construction does not open a socket.
/// POST supports JSON or a finite SSE message containing the final result, buffered until completion.
/// No heartbeats, GET event stream, event replay, OAuth discovery, or business authorization UI.
public actor MCPStreamableHTTPServer {
    nonisolated public struct Configuration: Sendable {
        public var port: UInt16 = 0
        public var maximumHeaderBytes = 16 * 1024
        public var maximumBodyBytes = 1024 * 1024
        public var maximumConnections = 32
        public var maximumInFlightRequests = 32
        public var maximumSessions = 64
        public var maximumRequestsPerSession = 1024
        public var requestTimeout: TimeInterval = 30
        public var sessionIdleTimeout: TimeInterval = 15 * 60
        /// Expired/idle sessions and their pending jobs are swept without waiting for HTTP traffic.
        public var cleanupInterval: TimeInterval = 0.25
        public var serverVersion: String = "1.0"
        public var instructions: String? = nil
        public init() {}
    }
    /// Each call must return a stable snapshot for a token (id, policyVersion, expiresAt), not a rolling expiry.
    public typealias Authenticator = @Sendable (String) async -> MCPHTTPIdentity?
    /// Returns an MCP tools/list result, already filtered for this principal.
    public typealias ToolCatalog = @Sendable (MCPHTTPIdentity) async throws -> MCPHTTPJSON
    public typealias ToolDispatcher = @Sendable (String, MCPHTTPJSON, MCPHTTPDispatchContext) async throws -> MCPHTTPJSON
    nonisolated public enum ServerError: Error { case invalidConfiguration, alreadyStarted, stopped }
    private let core: MCPHTTPProtocol
    private let wire: MCPHTTPWire
    private var generation: UUID?

    public init(configuration: Configuration = Configuration(), authenticate: @escaping Authenticator,
                tools: @escaping ToolCatalog, dispatch: @escaping ToolDispatcher) throws {
        guard configuration.maximumHeaderBytes >= 128, configuration.maximumBodyBytes > 0,
              configuration.maximumConnections > 0, configuration.maximumInFlightRequests > 0, configuration.maximumSessions > 0,
              configuration.maximumRequestsPerSession > 0, configuration.requestTimeout.isFinite,
              configuration.requestTimeout > 0, configuration.sessionIdleTimeout.isFinite,
              configuration.sessionIdleTimeout > 0, configuration.cleanupInterval.isFinite,
              configuration.cleanupInterval > 0 else { throw ServerError.invalidConfiguration }
        let core = MCPHTTPProtocol(configuration: configuration, authenticate: authenticate, catalog: tools, dispatch: dispatch)
        self.core = core
        wire = MCPHTTPWire(configuration: configuration, core: core)
    }

    /// Returns the actual port; port 0 requests an ephemeral listener for integration tests.
    @discardableResult public func start() async throws -> UInt16 {
        guard generation == nil else { throw ServerError.alreadyStarted }
        let stamp = UUID(); generation = stamp
        await core.setEnabled(true)
        guard generation == stamp else { throw ServerError.stopped }
        do {
            let port = try await wire.start()
            guard generation == stamp else { throw ServerError.stopped }
            return port
        } catch {
            if generation == stamp {
                generation = nil
                await core.setEnabled(false)
                await wire.stop()
            }
            throw error
        }
    }

    /// Call immediately after revocation/ACL edits to cancel pending work, even without a new request.
    /// ACL changes must also bump policyVersion (or call this) so subsequent requests fail authentication.
    public func invalidateSessions(principalID: UUID) async {
        await core.invalidate(principalID: principalID)
    }

    public func stop() async {
        generation = nil
        await core.setEnabled(false)
        await wire.stop()
    }
}

/// Mutable networking state is confined to queue. No HTTP content or credentials are logged.
nonisolated private final class MCPHTTPWire: @unchecked Sendable {
    let queue = DispatchQueue(label: "museterm.mcp.http")
    let configuration: MCPStreamableHTTPServer.Configuration
    let core: MCPHTTPProtocol
    var listener: NWListener?
    var connections: [UUID: MCPHTTPSocket] = [:]
    var pendingStart: CheckedContinuation<UInt16, Error>?
    var port: UInt16 = 0

    init(configuration: MCPStreamableHTTPServer.Configuration, core: MCPHTTPProtocol) {
        self.configuration = configuration; self.core = core
    }
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard listener == nil else {
                    continuation.resume(throwing: MCPStreamableHTTPServer.ServerError.alreadyStarted); return
                }
                do {
                    let parameters = NWParameters.tcp
                    // A required local endpoint prevents binding wildcard, IPv6, or LAN interfaces.
                    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: configuration.port)!)
                    let newListener = try NWListener(using: parameters)
                    listener = newListener; pendingStart = continuation
                    newListener.stateUpdateHandler = { [weak self, weak newListener] state in
                        guard let self, let newListener, self.listener === newListener else { return }
                        switch state {
                        case .ready:
                            guard let boundPort = newListener.port?.rawValue else { self.finishStart(.failure(MCPStreamableHTTPServer.ServerError.stopped)); return }
                            self.port = boundPort; self.finishStart(.success(boundPort))
                        case .failed(let error):
                            self.finishStart(.failure(error)); newListener.cancel()
                        case .cancelled: self.finishStart(.failure(MCPStreamableHTTPServer.ServerError.stopped))
                        default: break
                        }
                    }
                    newListener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
                    newListener.start(queue: queue)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    func finishStart(_ result: Result<UInt16, Error>) {
        pendingStart?.resume(with: result); pendingStart = nil
    }
    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                listener?.cancel(); listener = nil
                finishStart(.failure(MCPStreamableHTTPServer.ServerError.stopped))
                for socket in Array(connections.values) { socket.close() }
                connections.removeAll(); port = 0
                continuation.resume()
            }
        }
    }
    private func accept(_ connection: NWConnection) {
        guard connections.count < configuration.maximumConnections else { connection.cancel(); return }
        let id = UUID()
        let socket = MCPHTTPSocket(connection: connection, queue: queue, configuration: configuration,
                                   port: port, core: core) { [weak self] in self?.connections.removeValue(forKey: id) }
        connections[id] = socket; socket.start()
    }
}

nonisolated private final class MCPHTTPSocket: @unchecked Sendable {
    let connection: NWConnection
    let queue: DispatchQueue
    let configuration: MCPStreamableHTTPServer.Configuration
    let port: UInt16
    let core: MCPHTTPProtocol
    let onClose: @Sendable () -> Void
    var buffer = Data()
    var headerEnd: Int?
    var parsed: (String, String, [String: String], Int)?
    var timer: DispatchSourceTimer?
    var closed = false
    var responding = false

    init(connection: NWConnection, queue: DispatchQueue, configuration: MCPStreamableHTTPServer.Configuration,
         port: UInt16, core: MCPHTTPProtocol, onClose: @escaping @Sendable () -> Void) {
        self.connection = connection; self.queue = queue; self.configuration = configuration
        self.port = port; self.core = core; self.onClose = onClose
    }
    func start() {
        connection.start(queue: queue)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + configuration.requestTimeout)
        timer.setEventHandler { [weak self] in self?.close() }
        self.timer = timer; timer.resume()
        receive()
    }
    func close() {
        guard !closed else { return }; closed = true
        timer?.cancel(); timer = nil; connection.cancel(); onClose()
        // A disconnected HTTP socket does not cancel its dispatched operation.
    }
    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            if let data { self.buffer.append(data) }
            self.consume()
            guard !self.closed, !self.responding else { return }
            if complete || error != nil { self.close() } else { self.receive() }
        }
    }
    private func consume() {
        if headerEnd == nil {
            if let range = buffer.range(of: Data([13, 10, 13, 10])) {
                let end = range.upperBound
                guard end <= configuration.maximumHeaderBytes else { send(.empty(431)); return }
                headerEnd = end
                guard parseHeader(Data(buffer[..<range.lowerBound])) else { return }
            } else {
                if buffer.count >= configuration.maximumHeaderBytes { send(.empty(431)) }
                return
            }
        }
        guard let end = headerEnd, let (method, target, headers, length) = parsed else { return }
        guard buffer.count >= end + length else { return }
        // One HTTP message per connection. Reject pipelining/trailing bytes rather than reinterpret them.
        guard buffer.count == end + length else { send(.empty(400)); return }
        let request = MCPHTTPRequest(method: method, target: target, headers: headers, body: Data(buffer[end...]))
        buffer.removeAll(keepingCapacity: false)
        responding = true
        Task { [self] in
            let response = await core.handle(request, port: port)
            queue.async { [self] in send(response) }
        }
    }
    private func parseHeader(_ data: Data) -> Bool {
        guard let text = String(data: data, encoding: .ascii) else { send(.empty(400)); return false }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ", omittingEmptySubsequences: false)
        guard first.count == 3, first[2] == "HTTP/1.1", !first[0].isEmpty, !first[1].isEmpty else {
            send(.empty(400)); return false
        }
        var headers: [String: String] = [:]
        let tokenCharacters = Set("!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { send(.empty(400)); return false }
            let name = String(line[..<colon])
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, name.allSatisfy({ tokenCharacters.contains($0) }),
                  value.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value != 127 }),
                  headers[name.lowercased()] == nil else { send(.empty(400)); return false }
            headers[name.lowercased()] = value
        }
        guard headers["transfer-encoding"] == nil, headers["expect"] == nil else { send(.empty(400)); return false }
        let rawLength = headers["content-length"] ?? "0"
        guard !rawLength.isEmpty, rawLength.allSatisfy({ $0 >= "0" && $0 <= "9" }), let length = Int(rawLength) else {
            send(.empty(400)); return false
        }
        guard length <= configuration.maximumBodyBytes else { send(.empty(413)); return false }
        if first[0] == "POST", headers["content-length"] == nil { send(.empty(411)); return false }
        parsed = (String(first[0]), String(first[1]), headers, length)
        return true
    }
    private func send(_ response: MCPHTTPResponse) {
        guard !closed else { return }; responding = true
        // Fixed reason phrase avoids reflecting untrusted input into HTTP headers.
        var text = "HTTP/1.1 \(response.status) MCP\r\nConnection: close\r\nContent-Length: \(response.body.count)\r\nCache-Control: no-store\r\n"
        if response.status == 401 { text += "WWW-Authenticate: Bearer\r\n" }
        for (name, value) in response.headers { text += "\(name): \(value)\r\n" }
        text += "\r\n"
        var payload = Data(text.utf8); payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { [weak self] _ in self?.close() })
    }
}
