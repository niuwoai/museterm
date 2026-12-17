import Foundation
import Network

enum SessionTunnelPhase: String, Equatable {
    case starting
    case running
    case stopping
    case failed

    var occupiesTerminal: Bool {
        switch self {
        case .starting, .running, .stopping:
            return true
        case .failed:
            return false
        }
    }
}

struct SessionTunnelConfiguration: Equatable, Hashable {
    static let minimumPort = 1
    static let maximumPort = 65_535

    var name: String
    var targetHost: String
    var targetPort: Int
    var localPort: Int

    var normalized: Self {
        Self(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            targetHost: targetHost.trimmingCharacters(in: .whitespacesAndNewlines),
            targetPort: targetPort,
            localPort: localPort
        )
    }

    var displayName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? L10n.string("session_tunnel.default_name") : clean
    }

    var localEndpoint: String {
        "127.0.0.1:\(localPort)"
    }

    var remoteEndpoint: String {
        Self.renderEndpoint(host: targetHost, port: targetPort)
    }

    func validated() throws -> Self {
        let clean = normalized
        guard !clean.targetHost.isEmpty else {
            throw SessionTunnelConfigurationError.missingTargetHost
        }
        guard Self.validPort(clean.targetPort) else {
            throw SessionTunnelConfigurationError.invalidTargetPort
        }
        guard Self.validPort(clean.localPort) else {
            throw SessionTunnelConfigurationError.invalidLocalPort
        }
        return clean
    }

    private static func validPort(_ port: Int) -> Bool {
        (minimumPort...maximumPort).contains(port)
    }

    private static func renderEndpoint(host: String, port: Int) -> String {
        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanHost.contains(":"), !cleanHost.hasPrefix("[") {
            return "[\(cleanHost)]:\(port)"
        }
        return "\(cleanHost):\(port)"
    }
}

enum SessionTunnelConfigurationError: LocalizedError, Equatable {
    case missingTargetHost
    case invalidTargetPort
    case invalidLocalPort

    var errorDescription: String? {
        switch self {
        case .missingTargetHost:
            return L10n.string("session_tunnel.error.missing_target_host")
        case .invalidTargetPort:
            return L10n.string("session_tunnel.error.invalid_target_port")
        case .invalidLocalPort:
            return L10n.string("session_tunnel.error.invalid_local_port")
        }
    }
}

enum SessionTunnelStartError: LocalizedError, Equatable {
    case processUnavailable
    case tunnelAlreadyActive
    case fileTransferActive

    var errorDescription: String? {
        switch self {
        case .processUnavailable:
            return L10n.string("session_tunnel.error.process_unavailable")
        case .tunnelAlreadyActive:
            return L10n.string("session_tunnel.error.already_active")
        case .fileTransferActive:
            return L10n.string("session_tunnel.error.file_transfer_active")
        }
    }
}

struct SessionTunnelClientSnapshot: Identifiable, Equatable, Hashable {
    let id: UInt32
    let endpoint: String
    let connectedAt: Date
    var uploadedBytes: Int64
    var downloadedBytes: Int64
}

struct SessionTunnelStatus: Equatable, Hashable {
    var phase: SessionTunnelPhase
    var configuration: SessionTunnelConfiguration
    var startedAt: Date?
    var uploadedBytes: Int64
    var downloadedBytes: Int64
    var clients: [SessionTunnelClientSnapshot]
    var errorMessage: String?

    var occupiesTerminal: Bool {
        phase.occupiesTerminal
    }

    var totalTransferredBytes: Int64 {
        uploadedBytes + downloadedBytes
    }

    static func starting(configuration: SessionTunnelConfiguration) -> Self {
        Self(
            phase: .starting,
            configuration: configuration,
            startedAt: nil,
            uploadedBytes: 0,
            downloadedBytes: 0,
            clients: [],
            errorMessage: nil
        )
    }
}

struct SessionTunnelProtocolMessage: Codable, Equatable {
    let version: Int
    let token: String
    let type: String
    let channel: UInt32?
    let data: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case version = "v"
        case token
        case type
        case channel
        case data
        case message
    }

    init(
        version: Int = 1,
        token: String,
        type: String,
        channel: UInt32? = nil,
        data: String? = nil,
        message: String? = nil
    ) {
        self.version = version
        self.token = token
        self.type = type
        self.channel = channel
        self.data = data
        self.message = message
    }
}

enum SessionTunnelFrameCodec {
    static let maximumBufferedBytes = 256 * 1024
    static let dataChunkBytes = 12 * 1024

    static func encode(_ message: SessionTunnelProtocolMessage) -> [UInt8]? {
        guard var data = try? JSONEncoder().encode(message) else { return nil }
        data.append(0x0A)
        return Array(data)
    }

    struct Decoder {
        private(set) var buffer: [UInt8] = []

        mutating func append(_ bytes: [UInt8]) -> [SessionTunnelProtocolMessage] {
            guard !bytes.isEmpty else { return [] }
            buffer.append(contentsOf: bytes)
            if buffer.count > SessionTunnelFrameCodec.maximumBufferedBytes {
                buffer.removeAll(keepingCapacity: true)
                return []
            }

            var messages: [SessionTunnelProtocolMessage] = []
            while let newlineIndex = buffer.firstIndex(of: 0x0A) {
                var line = Array(buffer[..<newlineIndex])
                buffer.removeFirst(newlineIndex + 1)
                if line.last == 0x0D {
                    line.removeLast()
                }
                guard !line.isEmpty,
                      let message = try? JSONDecoder().decode(
                        SessionTunnelProtocolMessage.self,
                        from: Data(line)
                      ) else {
                    continue
                }
                messages.append(message)
            }
            return messages
        }
    }
}

enum SessionTunnelUpload {
    // A runtime JSON request wraps these bytes in another layer of Base64.
    static let chunkBytes = 32 * 1024
    // VTIME must fit in an unsigned terminal control byte (0...255).
    static let idleDeciseconds = 200
    static let responseTimeout: TimeInterval = 15
    static let startupTimeout: TimeInterval = 180
}

enum SessionTunnelInputResult {
    case accepted, rejected, shortWrite
}

enum SessionTunnelRemoteHelper {
    static let missingPythonMarker = "__MST_NO_PY__"

    static func bootstrapCommand(token: String, payloadByteCount: Int) -> String {
        // Fish treats backslashes in single quotes differently from sh.
        // Send printable source with a line separator that needs no escaping.
        let source = loaderSource.replacingOccurrences(of: "\n", with: "#")
        let launcher = "exec('\(source)'.replace(chr(35),chr(10)))"
        let arguments = [
            launcher, token, String(payloadByteCount), String(SessionTunnelUpload.chunkBytes),
            String(SessionTunnelUpload.idleDeciseconds)
        ].map(shellQuoted).joined(separator: " ")
        let script = #"command -v python3 >/dev/null&&exec python3 -c "$@";echo \#(missingPythonMarker)"$2""#
        return "/bin/sh -c \(shellQuoted(script)) sh \(arguments)\n"
    }

    static func bootstrapInputBytes(token: String, payloadByteCount: Int) -> [UInt8] {
        SessionTunnelBundledHelper.terminalInputBytes(bootstrapCommand(token: token, payloadByteCount: payloadByteCount))
    }

    static func helperPayload(configuration: SessionTunnelConfiguration) -> [UInt8] {
        // Carry the host in the upload so even a long hostname cannot truncate
        // the bootstrap command in the remote shell's canonical PTY mode.
        let host = Data(configuration.targetHost.utf8).base64EncodedString()
        let arguments = "import base64,sys\nsys.argv[1:1]=[base64.b64decode('\(host)').decode(),'\(configuration.targetPort)']\n"
        return SessionTunnelBundledHelper.helperPayload(Data((arguments + pythonSource).utf8))
    }

    static func shellQuoted(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    // Keep the command on one canonical PTY line. The loader enables VINTR
    // during the transfer and leaves it enabled for the ASCII-only helper.
    private static let loaderSource = #"""
import atexit,base64,json as j,os,signal as g,sys,termios as t,tty
s=t.tcgetattr(0) if os.isatty(0) else None;c=1
u=sys.argv[1];n,k,w=map(int,sys.argv[2:]);d=b""
def m(y,x):print(chr(10)+j.dumps(dict(v=1,token=u,type=y,data=str(x)),separators=(",",":")),flush=True)
@atexit.register
def end():
 if s:t.tcsetattr(0,t.TCSAFLUSH,s)
 m("shell_ready",c)
g.signal(g.SIGTERM,lambda *_:sys.exit(1))
try:
 if s:
  tty.setraw(0);a=t.tcgetattr(0);a[3]=(a[3]|t.ISIG)&~t.NOFLSH;a[6][t.VINTR]=bytes([3]);a[6][t.VMIN]=0;a[6][t.VTIME]=w;t.tcsetattr(0,0,a)
 m("loader_ready","")
 while len(d)<n:
  r=min(k,n-len(d));b=sys.stdin.buffer.read(r)
  if len(b)!=r:c=74;sys.exit(1)
  d+=b;m("loader_ack",len(d))
 exec(base64.b64decode(d,validate=True),{"MUSETERM_ORIGINAL_TTY":s});c=0
except (OSError,ValueError,KeyboardInterrupt):sys.exit(1)
"""#

    // 远端助手通过当前 PTY 运行，不落盘。raw 模式关闭 tty echo，JSONL + Base64
    // 让控制字符和任意 TCP 字节都能安全穿过多层交互式 SSH。
    static let pythonSource = #"""
import base64
import json
import os
import socket
import sys
import threading
import termios
import tty

HOST = sys.argv[1]
PORT = int(sys.argv[2])
TOKEN = sys.argv[3]
VERSION = 1
CHUNK = 12288
write_lock = threading.Lock()
sockets_lock = threading.Lock()
sockets = {}

def emit(kind, channel=None, data=None, message=None):
    payload = {"v": VERSION, "token": TOKEN, "type": kind}
    if channel is not None:
        payload["channel"] = channel
    if data is not None:
        payload["data"] = data
    if message is not None:
        payload["message"] = message
    encoded = (json.dumps(payload, separators=(",", ":")) + "\n").encode("utf-8")
    with write_lock:
        sys.stdout.buffer.write(encoded)
        sys.stdout.buffer.flush()

def remove_socket(channel):
    with sockets_lock:
        return sockets.pop(channel, None)

def close_channel(channel, notify=False):
    sock = remove_socket(channel)
    if sock is not None:
        try:
            sock.shutdown(socket.SHUT_RDWR)
        except OSError:
            pass
        try:
            sock.close()
        except OSError:
            pass
    if notify:
        emit("close", channel=channel)

def close_all():
    with sockets_lock:
        channels = list(sockets.keys())
    for channel in channels:
        close_channel(channel)

def pump_remote(channel, sock):
    try:
        while True:
            chunk = sock.recv(CHUNK)
            if not chunk:
                break
            emit("data", channel=channel, data=base64.b64encode(chunk).decode("ascii"))
    except OSError as error:
        emit("close", channel=channel, message=str(error))
    finally:
        close_channel(channel, notify=True)

def open_channel(channel):
    try:
        sock = socket.create_connection((HOST, PORT), timeout=10)
        sock.settimeout(None)
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        with sockets_lock:
            sockets[channel] = sock
        emit("opened", channel=channel)
        threading.Thread(target=pump_remote, args=(channel, sock), daemon=True).start()
    except OSError as error:
        emit("open_failed", channel=channel, message=str(error))

fd = sys.stdin.fileno()
saved_tty = globals().get("MUSETERM_ORIGINAL_TTY")
if saved_tty:
    active_tty = termios.tcgetattr(fd)
    active_tty[6][termios.VMIN] = 1
    active_tty[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, active_tty)
elif os.isatty(fd):
    saved_tty = termios.tcgetattr(fd)
    tty.setraw(fd, termios.TCSANOW)
try:
    emit("ready")
    while True:
        raw = sys.stdin.buffer.readline()
        if not raw:
            break
        try:
            frame = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            continue
        if frame.get("v") != VERSION or frame.get("token") != TOKEN:
            continue
        kind = frame.get("type")
        channel = frame.get("channel")
        if kind == "open" and isinstance(channel, int):
            open_channel(channel)
        elif kind == "data" and isinstance(channel, int):
            with sockets_lock:
                sock = sockets.get(channel)
            if sock is not None:
                try:
                    sock.sendall(base64.b64decode(frame.get("data", ""), validate=True))
                except (OSError, ValueError) as error:
                    emit("close", channel=channel, message=str(error))
                    close_channel(channel)
        elif kind == "close" and isinstance(channel, int):
            close_channel(channel)
        elif kind == "ping":
            emit("pong")
        elif kind == "shutdown":
            break
finally:
    close_all()
    emit("stopped")
    if saved_tty is not None:
        termios.tcsetattr(fd, termios.TCSANOW, saved_tty)
"""#
}

final class SessionTunnelBridge {
    private final class Client {
        let channel: UInt32
        let connection: NWConnection
        var snapshot: SessionTunnelClientSnapshot
        var pendingLocalSends = 0
        var shouldCloseAfterLocalSends = false

        init(channel: UInt32, connection: NWConnection, endpoint: String) {
            self.channel = channel
            self.connection = connection
            snapshot = SessionTunnelClientSnapshot(
                id: channel,
                endpoint: endpoint,
                connectedAt: Date(),
                uploadedBytes: 0,
                downloadedBytes: 0
            )
        }
    }

    private let configuration: SessionTunnelConfiguration
    private let token: String
    private let queue = DispatchQueue(label: "im.some.museterm.session-tunnel")
    typealias Send = ([UInt8], ((SessionTunnelInputResult) -> Void)?) -> Void

    private struct UploadBlock {
        let end: Int
        var accepted = false
        var acknowledged = false
    }

    private let sendToRemote: Send
    private let onStatus: (SessionTunnelStatus) -> Void
    private let onFinished: (String?) -> Void
    private let shouldSendBootstrapCommand: Bool
    private let bundledHelperArtifact: (SessionTunnelHelperPlatform) -> SessionTunnelBundledHelper.Artifact?
    private var decoder = SessionTunnelFrameCodec.Decoder()
    private var missingMarkerBuffer = ""
    private var listener: NWListener?
    private var clients: [UInt32: Client] = [:]
    private var nextChannel: UInt32 = 1
    private var status: SessionTunnelStatus
    private var didFinish = false
    private var didLaunchLoader = false
    private var pendingHelperPayload: [UInt8]?
    private var uploadedOffset = 0
    private var uploadBlock: UploadBlock?
    private var helperReady = false
    private var responseTimeout: DispatchWorkItem?
    private let heartbeatInterval: TimeInterval
    private let heartbeatTimeout: TimeInterval
    private let monitorNetworkPath: Bool
    private var heartbeatTimer: DispatchSourceTimer?
    private var lastRemoteActivityUptime: TimeInterval = 0
    private var pathMonitor: NWPathMonitor?
    private var networkLossWorkItem: DispatchWorkItem?

    init(
        configuration: SessionTunnelConfiguration,
        token: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        shouldSendBootstrapCommand: Bool = true,
        heartbeatInterval: TimeInterval = 5,
        heartbeatTimeout: TimeInterval = 15,
        monitorNetworkPath: Bool = true,
        bundledHelperArtifact: @escaping (SessionTunnelHelperPlatform) -> SessionTunnelBundledHelper.Artifact? = {
            SessionTunnelBundledHelper.artifact(for: $0)
        },
        sendToRemote: @escaping Send,
        onStatus: @escaping (SessionTunnelStatus) -> Void,
        onFinished: @escaping (String?) -> Void
    ) {
        self.configuration = configuration
        self.token = token
        self.shouldSendBootstrapCommand = shouldSendBootstrapCommand
        self.heartbeatInterval = heartbeatInterval
        self.heartbeatTimeout = heartbeatTimeout
        self.monitorNetworkPath = monitorNetworkPath
        self.bundledHelperArtifact = bundledHelperArtifact
        self.sendToRemote = sendToRemote
        self.onStatus = onStatus
        self.onFinished = onFinished
        status = .starting(configuration: configuration)
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.didFinish else { return }
            self.publish(self.status)
            self.awaitResponse(errorKey: "session_tunnel.error.start_timeout")
            self.queue.asyncAfter(deadline: .now() + SessionTunnelUpload.startupTimeout) { [weak self] in
                guard let self, self.isStarting else { return }
                self.interruptLoader(error: L10n.string("session_tunnel.error.start_timeout"))
            }
            if self.shouldSendBootstrapCommand {
                // Clear unsubmitted shell input before probing the deepest SSH hop.
                self.sendStartupInput([0x03, 0x0D])
                self.queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, self.isStarting, !self.didLaunchLoader else { return }
                    self.sendStartupInput(SessionTunnelBundledHelper.platformProbeInputBytes(token: self.token))
                }
            }
        }
    }

    private var isStarting: Bool { !didFinish && status.phase == .starting }

    private func awaitResponse(errorKey: String) {
        responseTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.isStarting else { return }
            self.interruptLoader(error: L10n.string(errorKey))
        }
        responseTimeout = timeout
        queue.asyncAfter(deadline: .now() + SessionTunnelUpload.responseTimeout, execute: timeout)
    }

    private func sendStartupInput(_ bytes: [UInt8], blockEnd: Int? = nil) {
        sendToRemote(bytes) { [weak self] result in
            guard let self else { return }
            self.queue.async {
                guard self.isStarting else { return }
                switch result {
                case .rejected:
                    self.interruptLoader(error: L10n.string("session_tunnel.error.input_rejected"))
                case .shortWrite:
                    self.interruptLoader(error: L10n.string("session_tunnel.error.upload_incomplete"))
                case .accepted:
                    if let blockEnd, self.uploadBlock?.end == blockEnd {
                        self.uploadBlock?.accepted = true
                        self.advanceUpload()
                    }
                }
            }
        }
    }

    private func sendNextBlock() {
        guard let payload = pendingHelperPayload, uploadBlock == nil, uploadedOffset < payload.count else { return }
        let end = min(uploadedOffset + SessionTunnelUpload.chunkBytes, payload.count)
        uploadBlock = UploadBlock(end: end)
        awaitResponse(errorKey: "session_tunnel.error.upload_timeout")
        sendStartupInput(Array(payload[uploadedOffset..<end]), blockEnd: end)
    }

    private func advanceUpload() {
        guard let block = uploadBlock, block.accepted, block.acknowledged else { return }
        uploadedOffset = block.end
        uploadBlock = nil
        if uploadedOffset == pendingHelperPayload?.count {
            pendingHelperPayload = nil
            awaitResponse(errorKey: "session_tunnel.error.start_timeout")
            if helperReady { startListener() }
        } else {
            sendNextBlock()
        }
    }

    private func interruptLoader(error: String?) {
        guard didLaunchLoader else { finish(error: error); return }
        pendingHelperPayload = nil
        uploadBlock = nil
        responseTimeout?.cancel()
        listener?.cancel()
        listener = nil
        status.phase = .stopping
        status.errorMessage = error
        publish(status)
        // The upload TTY has VINTR enabled. A shutdown frame here would be
        // mistaken for payload. If the write is rejected, the loader's idle
        // timeout still restores the TTY before we release it to the user.
        sendToRemote([0x03], nil)
        queue.asyncAfter(deadline: .now() + SessionTunnelUpload.responseTimeout) { [weak self] in
            guard let self, !self.didFinish else { return }
            self.finish(error: error ?? L10n.string("session_tunnel.error.restore_timeout"))
        }
    }

    func acceptRemoteData(_ bytes: [UInt8]) {
        queue.async { [weak self] in
            guard let self, !self.didFinish else { return }
            if let text = String(bytes: bytes, encoding: .utf8) {
                self.missingMarkerBuffer.append(text)
                self.missingMarkerBuffer = String(self.missingMarkerBuffer.suffix(512))
            }
            if self.missingMarkerBuffer.contains(
                SessionTunnelRemoteHelper.missingPythonMarker + self.token
            ) {
                self.finish(error: L10n.string("session_tunnel.error.helper_unavailable"))
                return
            }
            let messages = self.decoder.append(bytes)
            for message in messages where message.version == 1 && message.token == self.token {
                self.handle(message)
            }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self, !self.didFinish, self.status.phase != .stopping else { return }
            if self.isStarting, self.listener == nil {
                self.interruptLoader(error: nil)
                return
            }
            self.status.phase = .stopping
            self.stopLivenessMonitoring()
            self.publish(self.status)
            self.listener?.cancel()
            self.listener = nil
            self.cancelAllClients(notifyRemote: true)
            self.send(type: "shutdown")
            self.queue.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !self.didFinish else { return }
                self.interruptLoader(error: nil)
            }
        }
    }

    func forceCancel(error: String?) {
        queue.async { [weak self] in
            self?.finish(error: error)
        }
    }

    private func handle(_ message: SessionTunnelProtocolMessage) {
        lastRemoteActivityUptime = ProcessInfo.processInfo.systemUptime
        switch message.type {
        case "platform":
            handlePlatformProbe(message)
        case "loader_ready":
            guard isStarting, uploadedOffset == 0 else { return }
            sendNextBlock()
        case "loader_ack":
            guard isStarting, let data = message.data, let end = Int(data),
                  uploadBlock?.end == end else { return }
            uploadBlock?.acknowledged = true
            advanceUpload()
        case "ready":
            guard isStarting else { return }
            if let payload = pendingHelperPayload, uploadBlock?.end != payload.count { return }
            helperReady = true
            if pendingHelperPayload == nil { startListener() }
        case "opened":
            publishCurrentStatus()
        case "data":
            handleRemoteData(message)
        case "close":
            guard let channel = message.channel else { return }
            handleRemoteClose(channel: channel)
        case "open_failed":
            guard let channel = message.channel else { return }
            closeClient(channel: channel, notifyRemote: false)
        case "stopped":
            // Bootstrapped helpers confirm restoration separately.
            if !didLaunchLoader { finish(error: nil) }
        case "shell_ready":
            guard didLaunchLoader else { return }
            if status.phase == .stopping {
                finish(error: status.errorMessage)
            } else if message.data == "74" {
                finish(error: L10n.string("session_tunnel.error.upload_incomplete"))
            } else {
                let cleanExit = !isStarting && message.data == "0"
                finish(error: cleanExit ? nil : L10n.string("session_tunnel.error.remote_helper"))
            }
        case "error":
            if isStarting {
                interruptLoader(error: L10n.string("session_tunnel.error.remote_helper"))
            } else if status.phase == .running {
                finish(error: message.message ?? L10n.string("session_tunnel.error.remote_helper"))
            }
        case "pong":
            break
        default:
            break
        }
    }

    private func handlePlatformProbe(_ message: SessionTunnelProtocolMessage) {
        guard isStarting, !didLaunchLoader, let probeData = message.data else { return }
        awaitResponse(errorKey: "session_tunnel.error.loader_timeout")
        didLaunchLoader = true

        if let platform = SessionTunnelHelperPlatform.detect(probeData: probeData),
           let artifact = bundledHelperArtifact(platform),
           !artifact.data.isEmpty {
            let encodedPayload = SessionTunnelBundledHelper.helperPayload(artifact.data)
            pendingHelperPayload = encodedPayload
            sendStartupInput(
                SessionTunnelBundledHelper.loaderInputBytes(
                    configuration: configuration,
                    token: token,
                    payloadByteCount: encodedPayload.count,
                    isGzipCompressed: artifact.isGzipCompressed
                )
            )
            return
        }

        let payload = SessionTunnelRemoteHelper.helperPayload(configuration: configuration)
        pendingHelperPayload = payload
        sendStartupInput(SessionTunnelRemoteHelper.bootstrapInputBytes(token: token, payloadByteCount: payload.count))
    }

    private func startListener() {
        guard listener == nil else { return }
        awaitResponse(errorKey: "session_tunnel.error.local_listener_timeout")
        do {
            guard let port = NWEndpoint.Port(rawValue: UInt16(configuration.localPort)) else {
                interruptLoader(error: L10n.string("session_tunnel.error.invalid_local_port"))
                return
            }
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = false
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                self?.queue.async {
                    self?.handleListenerState(state)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.queue.async {
                    self?.accept(connection)
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            interruptLoader(error: L10n.format("session_tunnel.error.local_listener", error.localizedDescription))
        }
    }

    private func handleListenerState(_ listenerState: NWListener.State) {
        switch listenerState {
        case .ready:
            guard isStarting else { return }
            responseTimeout?.cancel()
            status.phase = .running
            status.startedAt = Date()
            lastRemoteActivityUptime = ProcessInfo.processInfo.systemUptime
            startLivenessMonitoring()
            publish(status)
        case .failed(let error):
            guard status.phase != .stopping, !didFinish else { return }
            interruptLoader(error: L10n.format("session_tunnel.error.local_listener", error.localizedDescription))
        case .cancelled:
            break
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        guard status.phase == .running else {
            connection.cancel()
            return
        }
        let channel = nextChannel
        nextChannel = nextChannel == UInt32.max ? 1 : nextChannel + 1
        let client = Client(
            channel: channel,
            connection: connection,
            endpoint: String(describing: connection.endpoint)
        )
        clients[channel] = client
        connection.stateUpdateHandler = { [weak self] connectionState in
            self?.queue.async {
                self?.handleConnectionState(connectionState, channel: channel)
            }
        }
        connection.start(queue: queue)
        publishCurrentStatus()
    }

    private func handleConnectionState(_ connectionState: NWConnection.State, channel: UInt32) {
        switch connectionState {
        case .ready:
            send(type: "open", channel: channel)
            receiveFromLocal(channel: channel)
        case .failed, .cancelled:
            closeClient(channel: channel, notifyRemote: true)
        default:
            break
        }
    }

    private func receiveFromLocal(channel: UInt32) {
        guard let client = clients[channel] else { return }
        client.connection.receive(
            minimumIncompleteLength: 1,
            maximumLength: SessionTunnelFrameCodec.dataChunkBytes
        ) { [weak self] data, _, isComplete, error in
            self?.queue.async {
                guard let self, let current = self.clients[channel] else { return }
                if let data, !data.isEmpty {
                    current.snapshot.uploadedBytes += Int64(data.count)
                    self.status.uploadedBytes += Int64(data.count)
                    self.send(
                        type: "data",
                        channel: channel,
                        data: data.base64EncodedString()
                    )
                    self.publishCurrentStatus()
                }
                if isComplete || error != nil {
                    self.closeClient(channel: channel, notifyRemote: true)
                } else {
                    self.receiveFromLocal(channel: channel)
                }
            }
        }
    }

    private func handleRemoteData(_ message: SessionTunnelProtocolMessage) {
        guard let channel = message.channel,
              let encoded = message.data,
              let data = Data(base64Encoded: encoded),
              let client = clients[channel] else {
            return
        }
        client.snapshot.downloadedBytes += Int64(data.count)
        status.downloadedBytes += Int64(data.count)
        client.pendingLocalSends += 1
        client.connection.send(content: data, completion: .contentProcessed { [weak self] error in
            self?.queue.async {
                guard let self, let current = self.clients[channel] else { return }
                current.pendingLocalSends = max(0, current.pendingLocalSends - 1)
                if error != nil {
                    self.closeClient(channel: channel, notifyRemote: true)
                    return
                }
                if current.shouldCloseAfterLocalSends, current.pendingLocalSends == 0 {
                    self.closeClient(channel: channel, notifyRemote: false)
                }
            }
        })
        publishCurrentStatus()
    }

    private func handleRemoteClose(channel: UInt32) {
        guard let client = clients[channel] else { return }
        if client.pendingLocalSends > 0 {
            client.shouldCloseAfterLocalSends = true
            publishCurrentStatus()
            return
        }
        closeClient(channel: channel, notifyRemote: false)
    }

    private func closeClient(channel: UInt32, notifyRemote: Bool) {
        guard let client = clients.removeValue(forKey: channel) else { return }
        client.connection.cancel()
        if notifyRemote {
            send(type: "close", channel: channel)
        }
        publishCurrentStatus()
    }

    private func cancelAllClients(notifyRemote: Bool) {
        let channels = Array(clients.keys)
        for channel in channels {
            closeClient(channel: channel, notifyRemote: notifyRemote)
        }
    }

    private func send(
        type: String,
        channel: UInt32? = nil,
        data: String? = nil,
        message: String? = nil
    ) {
        let frame = SessionTunnelProtocolMessage(
            token: token,
            type: type,
            channel: channel,
            data: data,
            message: message
        )
        guard let bytes = SessionTunnelFrameCodec.encode(frame) else { return }
        sendToRemote(bytes, nil)
    }

    private func publishCurrentStatus() {
        status.clients = clients.values
            .map(\.snapshot)
            .sorted { $0.connectedAt < $1.connectedAt }
        publish(status)
    }

    private func publish(_ status: SessionTunnelStatus) {
        DispatchQueue.main.async { [onStatus] in
            onStatus(status)
        }
    }

    private func startLivenessMonitoring() {
        stopLivenessMonitoring()
        if heartbeatInterval > 0, heartbeatTimeout > 0 {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + heartbeatInterval, repeating: heartbeatInterval)
            timer.setEventHandler { [weak self] in
                guard let self, !self.didFinish, self.status.phase == .running else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - self.lastRemoteActivityUptime
                if elapsed >= self.heartbeatTimeout {
                    self.abortOnLinkLoss(error: L10n.string("session_tunnel.error.connection_lost"))
                    return
                }
                self.send(type: "ping")
            }
            heartbeatTimer = timer
            timer.resume()
        }
        if monitorNetworkPath {
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self, !self.didFinish, self.status.phase == .running else { return }
                if path.status == .satisfied {
                    self.networkLossWorkItem?.cancel()
                    self.networkLossWorkItem = nil
                } else if self.networkLossWorkItem == nil {
                    let work = DispatchWorkItem { [weak self] in
                        guard let self, !self.didFinish, self.status.phase == .running else { return }
                        self.abortOnLinkLoss(error: L10n.string("session_tunnel.error.network_lost"))
                    }
                    self.networkLossWorkItem = work
                    self.queue.asyncAfter(deadline: .now() + 2, execute: work)
                }
            }
            pathMonitor = monitor
            monitor.start(queue: queue)
        }
    }

    private func stopLivenessMonitoring() {
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        networkLossWorkItem?.cancel()
        networkLossWorkItem = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func abortOnLinkLoss(error: String) {
        stopLivenessMonitoring()
        // Best-effort interrupt in case the remote PTY is still reachable; do not block
        // teardown waiting for a dead network link to answer.
        sendToRemote([0x03], nil)
        finish(error: error)
    }

    private func finish(error: String?) {
        guard !didFinish else { return }
        didFinish = true
        stopLivenessMonitoring()
        responseTimeout?.cancel()
        pendingHelperPayload = nil
        uploadBlock = nil
        listener?.cancel()
        listener = nil
        cancelAllClients(notifyRemote: false)
        DispatchQueue.main.async { [onFinished] in
            onFinished(error)
        }
    }
}
