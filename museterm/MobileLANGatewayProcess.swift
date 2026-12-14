import Darwin
import Foundation

/// Serializes management requests over the gateway's stdin/stdout NDJSON
/// channel and matches replies strictly by request id. All methods are
/// confined to the process's private serial queue; callers must not use this
/// type from other threads directly.
nonisolated final class MobileLANGatewayConnection {
    private struct PendingRequest {
        let completion: (Result<Data, MobileLANGatewayError>) -> Void
        let timeout: DispatchWorkItem
    }

    private let writeHandle: FileHandle
    private let queue: DispatchQueue
    private let requestTimeout: TimeInterval
    private var pending: [String: PendingRequest] = [:]
    private var buffer = Data()
    private var closedError: MobileLANGatewayError?

    /// Called once when the channel closes. Executed on the gateway queue.
    var onClose: ((MobileLANGatewayError) -> Void)?

    init(writeHandle: FileHandle, queue: DispatchQueue, requestTimeout: TimeInterval = MobileLANProtocol.requestTimeout) {
        self.writeHandle = writeHandle
        self.queue = queue
        self.requestTimeout = requestTimeout
    }

    func send(
        _ request: MobileLANGatewayRequest,
        completion: @escaping (Result<Data, MobileLANGatewayError>) -> Void
    ) {
        if let closedError {
            completion(.failure(closedError))
            return
        }

        let timeout = DispatchWorkItem { [weak self] in
            self?.timeOut(requestID: request.id)
        }
        pending[request.id] = PendingRequest(completion: completion, timeout: timeout)
        queue.asyncAfter(deadline: .now() + requestTimeout, execute: timeout)

        do {
            try writeHandle.write(contentsOf: request.encodedLine())
        } catch {
            // Never include the underlying error text: it may contain payload
            // data from the transport layer.
            pending.removeValue(forKey: request.id)
            timeout.cancel()
            completion(.failure(.local(.launchFailed)))
        }
    }

    /// Appends stdout bytes. Lines are split on LF; malformed or unmatched
    /// lines are ignored so one bad line cannot poison other in-flight
    /// requests. A pending request still times out on its own.
    func ingest(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            handleLine(line)
        }
    }

    func close(_ error: MobileLANGatewayError) {
        guard closedError == nil else { return }
        closedError = error
        let requests = pending
        pending.removeAll()
        for (_, request) in requests {
            request.timeout.cancel()
            request.completion(.failure(error))
        }
        onClose?(error)
    }

    private func handleLine(_ line: Data) {
        guard !line.isEmpty,
              let parsed = try? JSONSerialization.jsonObject(with: line),
              let object = parsed as? [String: Any],
              let id = object["id"] as? String,
              let request = pending.removeValue(forKey: id) else {
            return
        }
        request.timeout.cancel()

        guard let ok = object["ok"] as? Bool else {
            request.completion(.failure(.malformedReply))
            return
        }

        if ok {
            let dataObject = object["data"] ?? [String: Any]()
            guard JSONSerialization.isValidJSONObject(dataObject),
                  let data = try? JSONSerialization.data(withJSONObject: dataObject) else {
                request.completion(.failure(.malformedReply))
                return
            }
            request.completion(.success(data))
        } else {
            let rawCode = (object["error"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let code = (rawCode?.isEmpty == false ? rawCode : nil) ?? "unknown"
            request.completion(.failure(.remote(code: code)))
        }
    }

    private func timeOut(requestID: String) {
        guard let request = pending.removeValue(forKey: requestID) else { return }
        request.completion(.failure(.timedOut))
    }
}

/// Owns one restricted WillDeep mobile gateway child, created after the user
/// explicitly enables mobile access. The gateway connects to a running Daemon.
nonisolated final class MobileLANGatewayProcess {
    nonisolated struct Configuration: Equatable {
        let executableURL: URL
        let bindAddress: String
        let port: Int
        let mode: MobileLANAccessMode
        let controlStateDirectory: URL?
        let controlMCPHelper: URL?
        let accessEpoch: UUID?

        init(
            executableURL: URL,
            bindAddress: String,
            port: Int,
            mode: MobileLANAccessMode = .lan,
            controlStateDirectory: URL? = nil,
            controlMCPHelper: URL? = nil,
            accessEpoch: UUID? = nil
        ) {
            self.executableURL = executableURL
            self.bindAddress = bindAddress
            self.port = port
            self.mode = mode
            self.controlStateDirectory = controlStateDirectory
            self.controlMCPHelper = controlMCPHelper
            self.accessEpoch = accessEpoch
        }

        var arguments: [String] {
            switch mode {
            case .lan:
                return [mode.rawValue, "--bind", MobileLANLaunchValidation.bindArgument(address: bindAddress, port: port)]
            case .internet:
                guard let controlStateDirectory, let controlMCPHelper else { return [] }
                var args = [mode.rawValue, "--state-dir", controlStateDirectory.path, "--mcp-helper", controlMCPHelper.path]
                if let accessEpoch { args += [MobileLANProtocol.accessEpochOption, accessEpoch.uuidString] }
                return args
            }
        }

        var validationError: MobileLANGatewayError? {
            if mode == .internet {
                guard let controlStateDirectory, let controlMCPHelper,
                      controlStateDirectory.isFileURL, controlMCPHelper.isFileURL,
                      FileManager.default.fileExists(atPath: controlStateDirectory.path),
                      FileManager.default.isExecutableFile(atPath: controlMCPHelper.path) else {
                    return .local(.invalidRequest)
                }
            }
            if mode == .lan, let error = MobileLANLaunchValidation.validationError(address: bindAddress, port: port) {
                return error
            }
            guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
                return .local(.executableMissing)
            }
            return nil
        }

        func readyBaseURL(_ ready: MobileLANGatewayReady) -> URL? {
            guard let url = ready.validatedBaseURL else { return nil }
            switch mode {
            case .lan:
                return url.host == bindAddress ? url : nil
            case .internet:
                return MobileLANAccessMode.internetGatewayURL(ready.baseURL)
            }
        }
    }

    private let configuration: Configuration
    private let readyTimeout: TimeInterval
    private let queue = DispatchQueue(label: "im.some.museterm.mobile-lan.gateway")
    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var connection: MobileLANGatewayConnection?
    private var startCompletion: ((Result<String, MobileLANGatewayError>) -> Void)?
    private var readyTimeoutItem: DispatchWorkItem?
    private var forcedStopItem: DispatchWorkItem?
    private var stopCompletion: (() -> Void)?
    private var buffer = Data()
    private var isReady = false
    private var isExiting = false

    /// Called on the gateway queue after the child exits.
    var onExit: ((Int32) -> Void)?

    init(configuration: Configuration, readyTimeout: TimeInterval? = nil) {
        self.configuration = configuration
        self.readyTimeout = readyTimeout ?? (configuration.mode == .internet
            ? MobileLANProtocol.controlReadyTimeout : MobileLANProtocol.readyTimeout)
    }

    var isRunning: Bool {
        queue.sync { process?.isRunning == true && !isExiting }
    }

    /// Starts the child and waits for the ready line. The completion is
    /// evaluated on the gateway queue.
    func start(completion: @escaping (Result<String, MobileLANGatewayError>) -> Void) {
        queue.async { [self] in
            guard process == nil else {
                completion(.failure(.local(.alreadyRunning)))
                return
            }
            if let error = configuration.validationError {
                completion(.failure(error))
                return
            }

            isReady = false
            isExiting = false
            startCompletion = completion

            let child = Process()
            child.executableURL = configuration.executableURL
            child.arguments = configuration.arguments
            child.environment = MobileLANChildEnvironment.filtered()
            child.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            child.standardInput = stdinPipe
            child.standardOutput = stdoutPipe
            child.standardError = stderrPipe

            _ = fcntl(stdinPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

            process = child
            stdinHandle = stdinPipe.fileHandleForWriting
            stdoutHandle = stdoutPipe.fileHandleForReading
            stderrHandle = stderrPipe.fileHandleForReading

            stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self, weak child] handle in
                let data = handle.availableData
                guard let self, let child else { return }
                self.queue.async {
                    guard self.process === child else { return }
                    self.consumeStdout(data)
                }
            }
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                // Drain but discard. Gateway stderr may contain pairing
                // material, so it must never reach logs or the UI.
                _ = handle.availableData
            }
            child.terminationHandler = { [weak self] proc in
                guard let self else { return }
                self.queue.async { self.handleExit(proc) }
            }

            do {
                try child.run()
            } catch {
                process = nil
                self.failStart(.local(.launchFailed))
                return
            }

            let timeout = DispatchWorkItem { [weak self, weak child] in
                guard let self, let child, self.process === child, !self.isExiting, !self.isReady else { return }
                self.failStart(.timedOut)
            }
            readyTimeoutItem = timeout
            queue.asyncAfter(deadline: .now() + readyTimeout, execute: timeout)
        }
    }

    /// Sends one request. The completion runs on the gateway queue.
    func request(
        _ request: MobileLANGatewayRequest,
        completion: @escaping (Result<Data, MobileLANGatewayError>) -> Void
    ) {
        queue.async { [self] in
            guard isReady, !isExiting, let connection else {
                completion(.failure(.local(.notRunning)))
                return
            }
            connection.send(request, completion: completion)
        }
    }

    /// Sends `action=stop`, then closes stdin (EOF) and escalates if the
    /// child does not exit. Completion runs on the gateway queue.
    func stop(completion: (() -> Void)? = nil) {
        queue.async { [self] in
            if let completion { stopCompletion = completion }
            if isExiting {
                if process == nil { finishStop() }
                return
            }
            isExiting = true
            readyTimeoutItem?.cancel()

            if let connection {
                connection.send(MobileLANGatewayRequest(action: .stop)) { _ in }
                connection.close(.local(.gatewayStopped))
                self.connection = nil
            }

            // stdin EOF is the documented stop signal, even if the stop
            // request could not be written.
            stdinHandle?.closeFile()
            stdinHandle = nil

            guard let child = process else {
                finishStop()
                return
            }
            scheduleStopSignal(SIGTERM, for: child)
        }
    }

    /// Synchronous teardown for application termination. Closing stdin makes
    /// the gateway drop every temporary pairing.
    func shutdown() {
        queue.sync {
            isExiting = true
            stdinHandle?.closeFile()
            stdinHandle = nil
            connection?.close(.local(.gatewayStopped))
            connection = nil
            readyTimeoutItem?.cancel()
            readyTimeoutItem = nil
            closeReadHandles()
            if let child = process, child.isRunning {
                if forcedStopItem != nil {
                    forceStop(child)
                } else {
                    child.terminate()
                }
            }
            process = nil
            let completion = startCompletion
            startCompletion = nil
            completion?(.failure(.local(.gatewayStopped)))
            finishStop()
        }
    }

    private func consumeStdout(_ data: Data) {
        guard !isExiting else { return }
        if data.isEmpty {
            // EOF: the child closed stdout. Stop requests and wait for the
            // termination handler; a pending start fails immediately.
            if !isReady {
                failStart(.local(.gatewayStopped))
            }
            connection?.close(.local(.gatewayStopped))
            return
        }

        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !line.isEmpty else { continue }

            if !isReady {
                guard let ready = try? JSONDecoder().decode(MobileLANGatewayReady.self, from: line),
                      let baseURL = configuration.readyBaseURL(ready) else {
                    failStart(.malformedReply)
                    return
                }
                guard let writeHandle = stdinHandle else {
                    failStart(.local(.launchFailed))
                    return
                }
                readyTimeoutItem?.cancel()
                readyTimeoutItem = nil
                isReady = true

                let channel = MobileLANGatewayConnection(writeHandle: writeHandle, queue: queue)
                channel.onClose = { [weak self] error in
                    self?.handleChannelClose(error)
                }
                connection = channel

                let completion = startCompletion
                startCompletion = nil
                completion?(.success(baseURL.absoluteString))
            } else {
                var framed = line
                framed.append(0x0A)
                connection?.ingest(framed)
            }
        }
    }

    private func handleChannelClose(_ error: MobileLANGatewayError) {
        // A channel close caused by the child exiting is reported through
        // handleExit. A close while the child still lives means the protocol
        // endpoint is gone; tear the child down so it cannot linger.
        guard !isExiting else { return }
        if !isReady {
            failStart(error)
            return
        }
        isExiting = true
        stdinHandle?.closeFile()
        stdinHandle = nil
        if let child = process { terminate(child) }
    }

    private func failStart(_ error: MobileLANGatewayError) {
        readyTimeoutItem?.cancel()
        readyTimeoutItem = nil
        let completion = startCompletion
        startCompletion = nil
        closeReadHandles()
        stdinHandle?.closeFile()
        stdinHandle = nil
        isExiting = true
        if let child = process { terminate(child) }
        completion?(.failure(error))
    }

    private func handleExit(_ child: Process) {
        guard process === child else { return }
        isExiting = true
        readyTimeoutItem?.cancel()
        readyTimeoutItem = nil
        forcedStopItem?.cancel()
        forcedStopItem = nil

        if !isReady {
            let completion = startCompletion
            startCompletion = nil
            completion?(.failure(.local(.gatewayStopped)))
        }

        connection?.close(.local(.gatewayStopped))
        connection = nil
        stdinHandle?.closeFile()
        stdinHandle = nil
        closeReadHandles()
        process = nil
        finishStop()
        onExit?(child.terminationStatus)
    }

    private func terminate(_ child: Process) {
        guard process === child, child.isRunning else { return }
        child.terminate()
        scheduleStopSignal(SIGKILL, for: child)
    }

    private func scheduleStopSignal(_ signal: Int32, for child: Process) {
        forcedStopItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak child] in
            guard let self, let child else { return }
            if signal == SIGTERM {
                self.terminate(child)
            } else {
                self.forceStop(child)
            }
        }
        forcedStopItem = work
        queue.asyncAfter(deadline: .now() + MobileLANProtocol.stopGracePeriod, execute: work)
    }

    private func forceStop(_ child: Process) {
        let pid = child.processIdentifier
        guard process === child, child.isRunning, pid > 0 else { return }
        if kill(pid, SIGKILL) == -1, errno != ESRCH {
            NSLog("MuseTerm could not terminate mobile gateway child %d (errno %d)", pid, errno)
        }
    }

    private func finishStop() {
        forcedStopItem?.cancel()
        forcedStopItem = nil
        let completion = stopCompletion
        stopCompletion = nil
        completion?()
    }

    private func closeReadHandles() {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        try? stdoutHandle?.close()
        try? stderrHandle?.close()
        stdoutHandle = nil
        stderrHandle = nil
        buffer.removeAll(keepingCapacity: false)
    }

}
