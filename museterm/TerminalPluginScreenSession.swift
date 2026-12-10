import Foundation

/// One long-lived, sandboxed Node process per plugin. It accepts only the `screen` method and
/// answers newline-delimited JSON-RPC requests. The process exits after an idle period.
nonisolated final class TerminalPluginScreenSession: @unchecked Sendable {
    private let plugin: TerminalPlugin
    private let nodeExecutable: URL
    private let sandboxContext: TerminalPluginSandbox.Context
    private let requestTimeout: TimeInterval
    private let startupTimeout: TimeInterval
    private let idleInterval: TimeInterval

    private let lock = NSLock()
    private let requestLock = NSLock()
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var temporaryDirectory: URL?
    private var nextID = 1
    private var pendingID: Int?
    private var pendingLine: String?
    private var pendingError: Error?
    private var pendingSemaphore: DispatchSemaphore?
    private var idleWorkItem: DispatchWorkItem?
    private var outputBuffer = Data()
    private var startedCount = 0

    init(plugin: TerminalPlugin, nodeExecutable: URL,
         sandboxContext: TerminalPluginSandbox.Context,
         requestTimeout: TimeInterval, startupTimeout: TimeInterval,
         idleInterval: TimeInterval) {
        self.plugin = plugin
        self.nodeExecutable = nodeExecutable
        self.sandboxContext = sandboxContext
        self.requestTimeout = requestTimeout
        self.startupTimeout = startupTimeout
        self.idleInterval = idleInterval
    }

    var hasStarted: Bool {
        lock.lock(); defer { lock.unlock() }
        return process != nil
    }

    var startCount: Int {
        lock.lock(); defer { lock.unlock() }
        return startedCount
    }

    func request(_ call: TerminalPluginRunner.Call) throws -> TerminalPluginResult {
        guard case .screen = call else {
            throw TerminalPluginError.invalidResponse("resident session only accepts screen")
        }
        requestLock.lock()
        defer { requestLock.unlock() }

        lock.lock()
        defer { lock.unlock() }
        let isFirstRequest = process == nil
        try ensureStartedLocked()
        cancelIdleLocked()

        guard let input else {
            throw TerminalPluginError.failed("plugin screen session is unavailable")
        }
        let id = nextID
        nextID += 1
        let semaphore = DispatchSemaphore(value: 0)
        pendingID = id
        pendingLine = nil
        pendingError = nil
        pendingSemaphore = semaphore

        let request = try TerminalPluginRunner.requestObject(call)
        var object = request
        object["id"] = id
        let data = try JSONSerialization.data(withJSONObject: object)
        input.fileHandleForWriting.write(data)
        input.fileHandleForWriting.write(Data([0x0A]))

        lock.unlock()
        let wait = semaphore.wait(timeout: .now() + (isFirstRequest ? startupTimeout : requestTimeout))
        lock.lock()

        let line = pendingLine
        let error = pendingError
        pendingID = nil
        pendingLine = nil
        pendingError = nil
        pendingSemaphore = nil
        if wait == .timedOut {
            terminateLocked()
            throw TerminalPluginError.timedOut
        }
        if let error {
            terminateLocked()
            throw error
        }
        guard let line else {
            terminateLocked()
            throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
        }
        scheduleIdleLocked()
        return try TerminalPluginRunner.decode(Data(line.utf8), expected: call)
    }

    func shutdown() {
        lock.lock()
        terminateLocked()
        lock.unlock()
    }

    private func ensureStartedLocked() throws {
        guard process == nil else { return }
        guard plugin.enabled else { throw TerminalPluginError.disabled(plugin.displayName) }
        guard plugin.permissions.contains("agent.screen.read") else {
            throw TerminalPluginError.missingPermission("agent.screen.read")
        }
        guard FileManager.default.isExecutableFile(atPath: nodeExecutable.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.node"))
        }
        guard FileManager.default.fileExists(atPath: plugin.entryURL.path) else {
            throw TerminalPluginError.missingExport(plugin.entry)
        }

        let temporary = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-screen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        let profile = temporary.appendingPathComponent("plugin.sb")
        let paths = TerminalPluginSandbox.paths(
            pluginDirectory: plugin.directory, temporaryDirectory: temporary, context: sandboxContext
        )
        try TerminalPluginSandbox.profile(for: paths).write(to: profile, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-f", profile.path, nodeExecutable.path,
                             "--input-type=module", "-e", Self.bootstrap]
        process.currentDirectoryURL = plugin.directory
        process.environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": temporary.path,
            "TMPDIR": temporary.path,
            "MUSETERM_PLUGIN_ENTRY": plugin.entryURL.path,
        ]
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        // A resident plugin must never block on an unread stderr pipe. Diagnostics are not part of
        // the protocol, and the host logs its own metadata separately.
        process.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading
        reader.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let self else { return }
            self.receive(data)
        }
        process.terminationHandler = { [weak self] _ in
            self?.processExited()
        }
        try process.run()
        self.process = process
        self.input = input
        self.output = output
        self.temporaryDirectory = temporary
        startedCount += 1
        scheduleIdleLocked()
    }

    private func receive(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        outputBuffer.append(data)
        while let newline = outputBuffer.firstIndex(of: 0x0A) {
            let line = outputBuffer[..<newline]
            outputBuffer.removeSubrange(outputBuffer.startIndex...newline)
            handleLine(Data(line))
        }
    }

    private func handleLine(_ data: Data) {
        guard let response = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = response["id"] as? Int,
              id == pendingID,
              let semaphore = pendingSemaphore else { return }
        pendingLine = String(decoding: data, as: UTF8.self)
        semaphore.signal()
    }

    private func processExited() {
        lock.lock()
        defer { lock.unlock() }
        if pendingSemaphore != nil {
            pendingError = TerminalPluginError.failed("plugin screen session exited")
            pendingSemaphore?.signal()
        }
        cleanupLocked()
    }

    private func scheduleIdleLocked() {
        idleWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.terminateLocked()
            self.lock.unlock()
        }
        idleWorkItem = workItem
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + idleInterval, execute: workItem)
    }

    private func cancelIdleLocked() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
    }

    private func terminateLocked() {
        cancelIdleLocked()
        if let input {
            try? input.fileHandleForWriting.close()
        }
        if let process, process.isRunning {
            process.terminate()
        }
        cleanupLocked()
    }

    private func cleanupLocked() {
        process = nil
        input = nil
        output?.fileHandleForReading.readabilityHandler = nil
        output = nil
        outputBuffer.removeAll()
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    private static let bootstrap = """
    import * as readline from "node:readline"
    const entry = process.env.MUSETERM_PLUGIN_ENTRY
    let loaded
    try {
      loaded = await import(entry)
    } catch {
      process.exit(1)
    }
    const reply = (payload) => process.stdout.write(JSON.stringify(payload) + "\\n")
    const rl = readline.createInterface({ input: process.stdin })
    for await (const line of rl) {
      let request
      try { request = JSON.parse(line) } catch { continue }
      if (request.method !== "screen") {
        reply({ jsonrpc: "2.0", id: request.id, error: { code: -32601, message: "method" } })
        continue
      }
      try {
        const params = request.params ?? {}
        const exported = loaded[params.export]
        if (typeof exported !== "function") throw new Error("missing")
        const result = await exported({ kind: params.kind, screen: params.screen,
                                        bounds: params.bounds, tab: params.tab })
        reply({ jsonrpc: "2.0", id: request.id, result })
      } catch {
        reply({ jsonrpc: "2.0", id: request.id, error: { code: -32000, message: "failed" } })
      }
    }
    """
}

/// Reuses one resident session per plugin/node/sandbox tuple. Non-screen calls keep using the
/// short-lived runner.
nonisolated final class TerminalPluginScreenSessionPool: @unchecked Sendable {
    static let shared = TerminalPluginScreenSessionPool()

    private let lock = NSLock()
    private var sessions: [String: TerminalPluginScreenSession] = [:]
    private let requestTimeout: TimeInterval
    private let startupTimeout: TimeInterval
    private let idleInterval: TimeInterval

    init(requestTimeout: TimeInterval = 0.75, startupTimeout: TimeInterval = 2,
         idleInterval: TimeInterval = 30) {
        self.requestTimeout = requestTimeout
        self.startupTimeout = startupTimeout
        self.idleInterval = idleInterval
    }

    var sessionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return sessions.count
    }

    func pruneStopped() {
        lock.lock()
        sessions = sessions.filter { $0.value.hasStarted }
        lock.unlock()
    }

    func run(_ call: TerminalPluginRunner.Call, nodeExecutable: URL,
             sandboxContext: TerminalPluginSandbox.Context?) throws -> TerminalPluginResult {
        pruneStopped()
        guard case .screen = call else {
            return try TerminalPluginRunner.run(call, nodeExecutable: nodeExecutable,
                                                sandbox: sandboxContext != nil,
                                                sandboxContext: sandboxContext)
        }
        guard let sandboxContext else {
            return try TerminalPluginRunner.run(call, nodeExecutable: nodeExecutable,
                                                sandbox: false, sandboxContext: nil)
        }
        let plugin = call.plugin
        let key = "\(plugin.id)|\(plugin.version)|\(nodeExecutable.path)|\(sandboxKey(sandboxContext))"
        lock.lock()
        let session: TerminalPluginScreenSession
        if let existing = sessions[key] {
            session = existing
        } else {
            session = TerminalPluginScreenSession(
                plugin: plugin, nodeExecutable: nodeExecutable, sandboxContext: sandboxContext,
                requestTimeout: requestTimeout, startupTimeout: startupTimeout,
                idleInterval: idleInterval
            )
            sessions[key] = session
        }
        lock.unlock()
        do {
            return try session.request(call)
        } catch {
            lock.lock()
            if sessions[key] === session { sessions.removeValue(forKey: key) }
            lock.unlock()
            session.shutdown()
            throw error
        }
    }

    func shutdown() {
        lock.lock()
        let values = Array(sessions.values)
        sessions.removeAll()
        lock.unlock()
        values.forEach { $0.shutdown() }
    }

    private func sandboxKey(_ context: TerminalPluginSandbox.Context) -> String {
        "\(context.shortcutDirectory)|\(context.secretDirectory)|\(context.toolBridgeDirectory)|\(context.homeDirectory)"
    }
}
