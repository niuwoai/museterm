import Combine
import Foundation

/// Action button attached to a Sidecar chat message (e.g. fill command into terminal,
/// submit playbook draft, or trigger custom plugin callback).
nonisolated struct SidecarChatAction: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let kind: String // "fill" | "playbook" | "custom"
    let command: String?
    let payloadJSON: String?
}

/// One message rendered inside the native SwiftUI Sidecar chat UI.
nonisolated struct SidecarChatMessage: Identifiable, Equatable, Sendable {
    let id: String
    let role: String // "user" | "assistant" | "system"
    var text: String
    var isStreaming: Bool
    var actions: [SidecarChatAction]
    let timestamp: Date
}

/// Bidirectional NDJSON JSON-RPC 2.0 session hosting a long-lived sandboxed Bun (or Node)
/// worker process for one plugin Sidecar panel (`chat` or `webview`).
@MainActor
final class TerminalPluginSidecarSession: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var messages: [SidecarChatMessage] = []
    @Published private(set) var statusText: String?
    @Published private(set) var lastError: String?
    @Published private(set) var logs: [String] = []

    let plugin: TerminalPlugin
    let panel: TerminalPluginSidecarPanel
    private weak var hostBridge: TerminalPluginHostBridge?
    var onWebMessageFromPlugin: ((String) -> Void)?

    private var process: Process?
    private var stdinHandle: FileHandle?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private var tempDirectory: URL?
    private var stdoutBuffer = Data()
    private var nextHostID = 1
    private var pendingHostReplies: [String: CheckedContinuation<[String: Any], Error>] = [:]
    private let maxLogLines = 200
    private let sandboxEnabled: Bool
    private let runtimeOverride: URL?

    init(
        plugin: TerminalPlugin,
        panel: TerminalPluginSidecarPanel,
        hostBridge: TerminalPluginHostBridge,
        sandboxEnabled: Bool = true,
        runtimeOverride: URL? = nil
    ) {
        self.plugin = plugin
        self.panel = panel
        self.hostBridge = hostBridge
        self.sandboxEnabled = sandboxEnabled
        self.runtimeOverride = runtimeOverride
    }

    func start() async throws {
        guard !isRunning else { return }
        if panel.isPureWebView {
            // Pure-WebView sidecar panels (e.g. classic games) run directly in the sandboxed WebView
            // without spawning any Bun/Node worker process.
            isRunning = true
            lastError = nil
            return
        }
        guard plugin.enabled else { throw TerminalPluginError.disabled(plugin.displayName) }
        guard plugin.permissions.contains("sidecar.panel") else {
            throw TerminalPluginError.missingPermission("sidecar.panel")
        }
        let resolved: TerminalPluginRuntime.ResolvedRuntime
        if let override = runtimeOverride {
            resolved = .init(kind: TerminalPluginRuntime.kind(for: override), executableURL: override)
        } else if let auto = TerminalPluginRuntime.resolve(for: plugin) {
            resolved = auto
        } else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.bun_or_node_missing"))
        }
        guard FileManager.default.isExecutableFile(atPath: resolved.executableURL.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.bun_or_node_missing"))
        }
        guard FileManager.default.fileExists(atPath: plugin.entryURL.path) else {
            throw TerminalPluginError.missingExport(plugin.entry)
        }

        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-sidecar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        tempDirectory = temp

        let storageDir: URL? = plugin.permissions.contains("storage")
            ? TerminalPluginStore.shared.pluginDataDirectory(for: plugin.id)
            : nil
        let pasteHistoryDir: URL? = plugin.permissions.contains("paste.history")
            ? hostBridge?.pasteHistory.directory
            : nil

        let runtimeArgs = TerminalPluginRuntime.inlineArguments(kind: resolved.kind, script: Self.sidecarBootstrap)
        let proc = Process()
        if sandboxEnabled {
            let profileURL = temp.appendingPathComponent("sidecar.sb")
            let context = TerminalPluginSandbox.context()
            let paths = TerminalPluginSandbox.paths(
                pluginDirectory: plugin.directory,
                temporaryDirectory: temp,
                context: context,
                runtimeExecutable: resolved.executableURL,
                storageDirectory: storageDir,
                pasteHistoryDirectory: pasteHistoryDir
            )
            try TerminalPluginSandbox.profile(for: paths).write(to: profileURL, atomically: true, encoding: .utf8)
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            proc.arguments = ["-f", profileURL.path, resolved.executableURL.path] + runtimeArgs
        } else {
            proc.executableURL = resolved.executableURL
            proc.arguments = runtimeArgs
        }
        proc.currentDirectoryURL = plugin.directory
        let prefsJSON = (try? JSONSerialization.data(withJSONObject: TerminalPluginRunner.preferenceValues(plugin)))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        proc.environment = [
            "PATH": "\(resolved.executableURL.deletingLastPathComponent().path):/usr/bin:/bin",
            "HOME": temp.path,
            "TMPDIR": temp.path,
            "MUSETERM_PLUGIN_ENTRY": plugin.entryURL.path,
            "MUSETERM_SIDECAR_EXPORT": panel.exportName,
            "MUSETERM_SIDECAR_PANEL_ID": panel.id,
            "MUSETERM_SIDECAR_PREFS": prefsJSON,
        ]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        stderrHandle = errPipe.fileHandleForReading
        process = proc
        lastError = nil

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor [weak self] in
                self?.consumeStdout(chunk)
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: chunk, as: UTF8.self)
            Task { @MainActor [weak self] in
                self?.appendStderr(text)
            }
        }
        proc.terminationHandler = { [weak self] terminated in
            let code = terminated.terminationStatus
            Task { @MainActor [weak self] in
                self?.handleProcessTerminated(status: code)
            }
        }

        try proc.run()
        isRunning = true

        do {
            _ = try await sendHostRequest(method: "sidecar.init", params: ["panelId": panel.id])
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        stdoutHandle?.readabilityHandler = nil
        stderrHandle?.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            writeJSONLine(["jsonrpc": "2.0", "method": "sidecar.dispose", "params": [:]])
            proc.terminate()
        }
        try? stdinHandle?.close()
        process = nil
        stdinHandle = nil
        stdoutHandle = nil
        stderrHandle = nil
        isRunning = false
        statusText = nil
        let pending = pendingHostReplies
        pendingHostReplies.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: TerminalPluginError.failed("Sidecar session stopped"))
        }
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
            self.tempDirectory = nil
        }
    }

    func sendUserMessage(
        _ text: String,
        includeTerminalContext: Bool,
        provider: String?,
        model: String?
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lastError = nil
        messages.append(SidecarChatMessage(
            id: "u-\(UUID().uuidString)",
            role: "user",
            text: trimmed,
            isStreaming: false,
            actions: [],
            timestamp: Date()
        ))
        do {
            if !isRunning { try await start() }
            var params: [String: Any] = [
                "text": trimmed,
                "includeTerminalContext": includeTerminalContext,
            ]
            if let provider, !provider.isEmpty { params["provider"] = provider }
            if let model, !model.isEmpty { params["model"] = model }
            _ = try await sendHostRequest(method: "sidecar.message", params: params)
        } catch {
            lastError = error.localizedDescription
            statusText = nil
        }
    }

    func sendAction(_ action: SidecarChatAction) async {
        if action.kind == "fill", let cmd = action.command, !cmd.isEmpty {
            do {
                try hostBridge?.fillTerminal(command: cmd, plugin: plugin)
            } catch {
                lastError = error.localizedDescription
            }
            return
        }
        do {
            if !isRunning { try await start() }
            var params: [String: Any] = ["actionId": action.id]
            if let command = action.command { params["command"] = command }
            if let payloadJSON = action.payloadJSON,
               let data = payloadJSON.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) {
                params["payload"] = obj
            }
            _ = try await sendHostRequest(method: "sidecar.action", params: params)
        } catch {
            lastError = error.localizedDescription
        }
    }

    func sendWebMessageFromView(_ payloadJSON: String) async {
        do {
            if !isRunning { try await start() }
            let payload: Any
            if let data = payloadJSON.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data) {
                payload = decoded
            } else {
                payload = payloadJSON
            }
            _ = try await sendHostRequest(method: "sidecar.webMessage", params: ["payload": payload])
        } catch {
            lastError = error.localizedDescription
        }
    }

    func cancelActiveWork() {
        guard isRunning else { return }
        writeJSONLine(["jsonrpc": "2.0", "method": "sidecar.cancel", "params": [:]])
        statusText = nil
        for index in messages.indices where messages[index].isStreaming {
            messages[index].isStreaming = false
        }
    }

    func clearMessages() {
        messages.removeAll()
        lastError = nil
        statusText = nil
    }

    /// Sends a streaming AI chunk notification down to the Bun plugin worker.
    func deliverAIStreamChunk(streamID: String, delta: String) {
        guard isRunning else { return }
        writeJSONLine([
            "jsonrpc": "2.0",
            "method": "host.ai.chunk",
            "params": ["streamId": streamID, "delta": delta],
        ])
    }

    // MARK: - Wire framing

    private func sendHostRequest(method: String, params: [String: Any]) async throws -> [String: Any] {
        guard isRunning else { throw TerminalPluginError.failed("Sidecar runtime is not running") }
        let id = "h-\(nextHostID)"
        nextHostID += 1
        return try await withCheckedThrowingContinuation { continuation in
            pendingHostReplies[id] = continuation
            writeJSONLine([
                "jsonrpc": "2.0",
                "id": id,
                "method": method,
                "params": params,
            ])
        }
    }

    private func writeJSONLine(_ object: [String: Any]) {
        guard let stdinHandle,
              let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        var line = data
        line.append(0x0A)
        try? stdinHandle.write(contentsOf: line)
    }

    private func consumeStdout(_ chunk: Data) {
        stdoutBuffer.append(chunk)
        while let newline = stdoutBuffer.firstIndex(of: 0x0A) {
            let lineData = Data(stdoutBuffer[..<newline])
            stdoutBuffer.removeSubrange(...newline)
            guard !lineData.isEmpty else { continue }
            handleIncomingLine(lineData)
        }
    }

    private func handleIncomingLine(_ data: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        // 1. Response to a host-initiated request (id starts with "h-")
        if let id = object["id"] as? String, object["method"] == nil,
           let continuation = pendingHostReplies.removeValue(forKey: id) {
            if let errorObj = object["error"] as? [String: Any] {
                let message = (errorObj["message"] as? String) ?? "Plugin error"
                continuation.resume(throwing: TerminalPluginError.failed(message))
            } else {
                continuation.resume(returning: (object["result"] as? [String: Any]) ?? [:])
            }
            return
        }
        guard let method = object["method"] as? String else { return }
        let params = (object["params"] as? [String: Any]) ?? [:]
        // 2. Notification from plugin -> UI
        if object["id"] == nil {
            handlePluginNotification(method: method, params: params)
            return
        }
        // 3. Reverse RPC request from plugin -> Host Capabilities Bridge
        let requestID = object["id"]!
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard let bridge = self.hostBridge else {
                    throw TerminalPluginError.failed("Host bridge unavailable")
                }
                let result = try await bridge.handleRPC(
                    method: method,
                    params: params,
                    plugin: self.plugin,
                    session: self
                )
                self.writeJSONLine(["jsonrpc": "2.0", "id": requestID, "result": result])
            } catch {
                self.writeJSONLine([
                    "jsonrpc": "2.0",
                    "id": requestID,
                    "error": ["code": -32000, "message": error.localizedDescription],
                ])
            }
        }
    }

    private func handlePluginNotification(method: String, params: [String: Any]) {
        switch method {
        case "ui.postMessage":
            let id = (params["id"] as? String) ?? "m-\(UUID().uuidString)"
            let role = (params["role"] as? String) ?? "assistant"
            let text = TerminalSecretBoundary.redact((params["text"] as? String) ?? "")
            let streaming = (params["streaming"] as? Bool) ?? false
            let actions = Self.parseActions(params["actions"])
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].text = text
                messages[idx].isStreaming = streaming
                if !actions.isEmpty { messages[idx].actions = actions }
            } else {
                messages.append(SidecarChatMessage(
                    id: id,
                    role: role,
                    text: text,
                    isStreaming: streaming,
                    actions: actions,
                    timestamp: Date()
                ))
            }
        case "ui.appendDelta":
            guard let id = params["messageId"] as? String,
                  let delta = params["delta"] as? String else { return }
            let safeDelta = TerminalSecretBoundary.redact(delta)
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].text += safeDelta
                messages[idx].isStreaming = true
            } else {
                messages.append(SidecarChatMessage(
                    id: id,
                    role: "assistant",
                    text: safeDelta,
                    isStreaming: true,
                    actions: [],
                    timestamp: Date()
                ))
            }
        case "ui.finishMessage":
            guard let id = params["messageId"] as? String else { return }
            let actions = Self.parseActions(params["actions"])
            if let idx = messages.firstIndex(where: { $0.id == id }) {
                messages[idx].isStreaming = false
                if !actions.isEmpty { messages[idx].actions = actions }
            }
        case "ui.setStatus":
            let text = (params["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            statusText = (text?.isEmpty == false) ? text : nil
        case "ui.postWebMessage":
            guard let payload = params["payload"],
                  let data = try? JSONSerialization.data(withJSONObject: payload),
                  let json = String(data: data, encoding: .utf8) else { return }
            onWebMessageFromPlugin?(json)
        default:
            break
        }
    }

    private static func parseActions(_ raw: Any?) -> [SidecarChatAction] {
        guard let list = raw as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty,
                  let label = item["label"] as? String, !label.isEmpty else { return nil }
            let kind = (item["kind"] as? String) ?? "custom"
            let command = item["command"] as? String
            var payloadJSON: String?
            if let payload = item["payload"],
               let data = try? JSONSerialization.data(withJSONObject: payload),
               let text = String(data: data, encoding: .utf8) {
                payloadJSON = text
            }
            return SidecarChatAction(id: id, label: label, kind: kind, command: command, payloadJSON: payloadJSON)
        }
    }

    private func appendStderr(_ text: String) {
        let lines = text.split(whereSeparator: \.isNewline).map { TerminalSecretBoundary.redact(String($0)) }
        logs.append(contentsOf: lines)
        if logs.count > maxLogLines {
            logs.removeFirst(logs.count - maxLogLines)
        }
    }

    private func handleProcessTerminated(status: Int32) {
        guard process != nil else { return }
        isRunning = false
        statusText = nil
        let pending = pendingHostReplies
        pendingHostReplies.removeAll()
        for (_, cont) in pending {
            cont.resume(throwing: TerminalPluginError.failed("Sidecar plugin exited with status \(status)"))
        }
        if status != 0 {
            lastError = L10n.format("plugin.sidecar.exited", Int(status))
        }
    }

    /// Bun/Node ESM bootstrap for long-lived bidirectional Sidecar panels.
    static let sidecarBootstrap = #"""
    import { createInterface } from "node:readline";
    const entry = process.env.MUSETERM_PLUGIN_ENTRY;
    const exportName = process.env.MUSETERM_SIDECAR_EXPORT;
    const preferences = JSON.parse(process.env.MUSETERM_SIDECAR_PREFS || "{}");

    let nextPluginId = 1;
    const pendingHostCalls = new Map();
    const aiStreamListeners = new Map();

    const send = (obj) => {
      process.stdout.write(JSON.stringify(obj) + "\n");
    };

    const callHost = (method, params = {}) => new Promise((resolve, reject) => {
      const id = `p-${nextPluginId++}`;
      pendingHostCalls.set(id, { resolve, reject });
      send({ jsonrpc: "2.0", id, method, params });
    });

    const hostAPI = {
      preferences,
      ai: {
        listProviders: () => callHost("host.ai.listProviders", {}),
        streamChat: async (req, onChunk) => {
          const streamId = `s-${nextPluginId++}`;
          if (typeof onChunk === "function") {
            aiStreamListeners.set(streamId, onChunk);
          }
          try {
            return await callHost("host.ai.streamChat", { ...req, streamId });
          } finally {
            aiStreamListeners.delete(streamId);
          }
        },
      },
      terminal: {
        getContext: () => callHost("host.terminal.getContext", {}),
        fill: (command) => callHost("host.terminal.fill", { command }),
      },
      playbook: {
        submitDraft: (draft) => callHost("host.playbook.submitDraft", { draft }),
      },
      storage: {
        get: (key) => callHost("host.storage.get", { key }).then((r) => r?.value ?? null),
        set: (key, value) => callHost("host.storage.set", { key, value }).then(() => undefined),
        delete: (key) => callHost("host.storage.delete", { key }).then(() => undefined),
      },
      pasteHistory: {
        list: (options = {}) => callHost("host.pasteHistory.list", options),
        getText: (id) => callHost("host.pasteHistory.getText", { id }),
        getImage: (id) => callHost("host.pasteHistory.getImage", { id }),
        copyImage: (id) => callHost("host.pasteHistory.copyImage", { id }),
        clear: () => callHost("host.pasteHistory.clear", {}).then(() => undefined),
      },
      ui: {
        postMessage: (msg) => send({ jsonrpc: "2.0", method: "ui.postMessage", params: msg }),
        appendDelta: (messageId, delta) => send({ jsonrpc: "2.0", method: "ui.appendDelta", params: { messageId, delta } }),
        finishMessage: (messageId, actions = []) => send({ jsonrpc: "2.0", method: "ui.finishMessage", params: { messageId, actions } }),
        setStatus: (status) => send({ jsonrpc: "2.0", method: "ui.setStatus", params: { status } }),
        postWebMessage: (payload) => send({ jsonrpc: "2.0", method: "ui.postWebMessage", params: { payload } }),
      },
    };

    const mod = await import(entry);
    const factory = mod[exportName] ?? mod.default;
    if (typeof factory !== "function") {
      throw new Error(`Missing sidecar export: ${exportName}`);
    }
    const controller = await factory(hostAPI);

    const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
    rl.on("line", async (line) => {
      if (!line.trim()) return;
      let msg;
      try { msg = JSON.parse(line); } catch { return; }
      if (msg.id && !msg.method && pendingHostCalls.has(msg.id)) {
        const pending = pendingHostCalls.get(msg.id);
        pendingHostCalls.delete(msg.id);
        if (msg.error) pending.reject(new Error(msg.error.message || "Host RPC error"));
        else pending.resolve(msg.result);
        return;
      }
      if (msg.method === "host.ai.chunk") {
        const cb = aiStreamListeners.get(msg.params?.streamId);
        if (cb) {
          try { cb(msg.params?.delta || ""); } catch {}
        }
        return;
      }
      if (msg.method === "sidecar.dispose") {
        try { await controller?.onDispose?.(); } catch {}
        process.exit(0);
      }
      if (msg.method === "sidecar.cancel") {
        try { await controller?.onCancel?.(); } catch {}
        return;
      }
      const respond = (result, error) => {
        if (!msg.id) return;
        if (error) send({ jsonrpc: "2.0", id: msg.id, error: { code: -32000, message: String(error.message || error) } });
        else send({ jsonrpc: "2.0", id: msg.id, result: result ?? {} });
      };
      try {
        if (msg.method === "sidecar.init") {
          await controller?.onInit?.();
          respond({ ok: true });
        } else if (msg.method === "sidecar.message") {
          await controller?.onMessage?.(msg.params ?? {});
          respond({ ok: true });
        } else if (msg.method === "sidecar.action") {
          await controller?.onAction?.(msg.params ?? {});
          respond({ ok: true });
        } else if (msg.method === "sidecar.webMessage") {
          await controller?.onWebMessage?.(msg.params?.payload);
          respond({ ok: true });
        } else {
          respond(null, new Error(`Unsupported method: ${msg.method}`));
        }
      } catch (err) {
        respond(null, err);
      }
    });
    """#
}
