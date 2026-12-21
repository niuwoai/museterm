import Foundation
import XCTest
@testable import museterm

@MainActor
final class PlaybookMCPTests: XCTestCase {
    private let action = "submit_playbook_draft"
    private let payload: [String: Any] = [
        "title": "Disk checks", "summary": "Inspect space", "tags": ["inspection"], "variables": ["path": "/"],
        "targets": [["kind": "selected_tab"], ["kind": "ssh_profile_name", "value": "web-a"]],
        "steps": [["command": "uname -sr"], ["name": "Disk", "command": "df -h '{{path}}'", "delayMilliseconds": 100,
                                          "continueOnError": true]]
    ]

    func testStdioAndHTTPDeliverForReviewOnly() async throws {
        XCTAssertFalse(TerminalRuntimeService.isEnabled)
        let suite = "PlaybookMCPTests.\(UUID())"
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let root = home.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let previous = TerminalAutomationPlaybookStore._setTestDirectoryOverride(home.appendingPathComponent("draft-store"))
        defer {
            _ = TerminalAutomationPlaybookStore._setTestDirectoryOverride(previous)
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: home)
        }
        let bridge = TerminalToolBridge(rootDirectory: root)
        let preferences = TerminalPreferences(defaults: defaults)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        workspace.preferences = preferences
        let originalTab = workspace.selectedTab?.id
        let allowed = try bridge.principalRegistry.create(name: "Draft", expiresAt: Date().addingTimeInterval(120),
                                                         permissions: [.playbookDraft], recordings: .init())
        let readOnly = try bridge.principalRegistry.create(name: "Read", expiresAt: Date().addingTimeInterval(120),
                                                          permissions: [.tabMetadata, .recordingEdit], recordings: .init())
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }
        let script = home.appendingPathComponent("museterm")
        try MuseTermCLIInstaller.script.write(to: script, atomically: true, encoding: .utf8)
        preferences.toolBridgeWritesEnabled = false
        let disabled = try await stdio(home, script, token: allowed.token, arguments: payload)
        XCTAssertNotNil(disabled["error"])
        preferences.toolBridgeWritesEnabled = true
        let denied = try await stdio(home, script, token: readOnly.token, arguments: payload)
        XCTAssertNotNil(denied["error"])
        for key in ["api_key", "ACCESS_TOKEN", "refresh_token", "authToken"] {
            var sensitive = payload
            sensitive["variables"] = [key: UUID().uuidString]
            let rejection = try await stdio(home, script, token: allowed.token, arguments: sensitive)
            XCTAssertNotNil(rejection["error"])
        }
        XCTAssertTrue(bridge.playbookInbox.drafts.isEmpty)
        let success = try await stdio(home, script, token: allowed.token, arguments: payload)
        XCTAssertNotNil(success["result"])
        XCTAssertFalse(String(describing: success).contains("uname"))
        let draft = try XCTUnwrap(bridge.playbookInbox.drafts.first)
        XCTAssertEqual(draft.title, "Disk checks")
        XCTAssertEqual(draft.tags, ["inspection"])
        XCTAssertEqual(draft.targets, [.selectedTab, .sshProfileName("web-a")])
        XCTAssertEqual(draft.steps.last?.delayMilliseconds, 100)
        XCTAssertEqual(draft.steps.last?.continueOnError, true)
        XCTAssertEqual(draft.renderedCommand(draft.steps[1].command), "df -h '/'")
        let manager = MCPHTTPManager(defaults: defaults, bridge: bridge)
        await manager.start(port: 0)
        do {
            let port = try XCTUnwrap(manager.boundPort)
            try await verifyHTTP(port, token: readOnly.token, permitted: false)
            try await verifyHTTP(port, token: allowed.token, permitted: true)
            await manager.stop()
        } catch {
            await manager.stop()
            throw error
        }
        XCTAssertEqual(bridge.playbookInbox.drafts.count, 2)
        XCTAssertEqual(bridge.playbookInbox.drafts.first, draft)
        XCTAssertNotEqual(bridge.playbookInbox.drafts.last?.id, draft.id)
        XCTAssertEqual(bridge.playbookInbox.drafts.last?.steps.map(\.command), draft.steps.map(\.command))
        try bridge.principalRegistry.revoke(id: allowed.record.id)
        let revoked = try await stdio(home, script, token: allowed.token, arguments: payload)
        XCTAssertNotNil(revoked["error"])
        XCTAssertEqual(bridge.playbookInbox.drafts.count, 2)
        XCTAssertEqual(workspace.selectedTab?.id, originalTab)
        XCTAssertTrue(try TerminalAutomationPlaybookStore.loadOrThrow().isEmpty)
    }

    func testInboxLimitsExpiryAndRejectedFields() throws {
        let inbox = PlaybookDraftInbox()
        func submit(_ body: [String: Any], lifetime: TimeInterval = 20) throws -> TerminalToolResponse {
            let fields: [String: Any] = ["id": UUID().uuidString, "action": action, "playbookRequest": body,
                                         "expiresAt": Date().addingTimeInterval(lifetime).timeIntervalSince1970]
            let request = try JSONDecoder().decode(TerminalToolRequest.self, from: JSONSerialization.data(withJSONObject: fields))
            return inbox.submit(request, snapshotSequence: 1)
        }
        XCTAssertFalse(try submit(payload, lifetime: -1).ok)
        var invalid = payload
        invalid["replace"] = "Existing"
        XCTAssertFalse(try submit(invalid).ok)
        invalid = payload
        invalid["variables"] = ["api_key": UUID().uuidString]
        XCTAssertEqual(try submit(invalid).error, TerminalSecretBoundary.rejectionCode)
        XCTAssertTrue(inbox.drafts.isEmpty)
        for _ in 0..<PlaybookDraftInbox.capacity { XCTAssertTrue(try submit(payload).ok) }
        let original = inbox.drafts
        XCTAssertFalse(try submit(payload).ok)
        XCTAssertEqual(inbox.drafts, original)
        inbox.remove(try XCTUnwrap(original.first?.id))
        XCTAssertTrue(try submit(payload).ok)
        XCTAssertFalse(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.mobileControlClientID, action: action))
    }

    private func stdio(_ home: URL, _ script: URL, token: String, arguments: [String: Any]) async throws -> [String: Any] {
        let message: [String: Any] = ["jsonrpc": "2.0", "method": "tools/call", "id": 1,
                                      "params": ["name": action, "arguments": arguments]]
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [script.path, "mcp"]
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "MUSETERM_MCP_TOKEN": token]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try input.fileHandleForWriting.write(contentsOf: JSONSerialization.data(withJSONObject: message) + Data([10]))
        try input.fileHandleForWriting.close()
        for _ in 0..<500 where process.isRunning { try await Task.sleep(for: .milliseconds(25)) }
        guard !process.isRunning else { throw TerminalRuntimeConnectionError.timedOut }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testStdioRejectsNestedFieldsBeforeFileTransport() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("PlaybookStdio.\(UUID())")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let script = home.appendingPathComponent("museterm")
        try MuseTermCLIInstaller.script.write(to: script, atomically: true, encoding: .utf8)
        let root = home.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        let bridge = TerminalToolBridge(rootDirectory: root)
        let grant = try bridge.principalRegistry.create(name: "Review", expiresAt: Date().addingTimeInterval(120),
            permissions: [.playbookDraft], recordings: .init())
        // No consumer is attached, so only the CLI can produce these rejections.
        let invalidFields = "Invalid playbook fields."
        let cases: [([String: Any], String)] = [
            (["targets": [["kind": "ssh_profile_name", "value": "web-a", "authToken": UUID().uuidString]]], invalidFields),
            (["steps": [["command": "pwd", "unexpected": UUID().uuidString]]], invalidFields),
            (["steps": [["command": ["text": "pwd"]]]], invalidFields),
            (["variables": ["path": ["value": "/"]]], invalidFields),
            (["variables": ["bad-key": "text"]], "Invalid playbook variable."),
            (["variables": ["ACCESS_TOKEN": UUID().uuidString]], TerminalSecretBoundary.rejectionCode)
        ]
        for (change, expected) in cases {
            let arguments = payload.merging(change) { _, new in new }
            let reply = try await stdio(home, script, token: grant.token, arguments: arguments)
            let error = try XCTUnwrap(reply["error"] as? [String: Any])
            XCTAssertEqual(error["message"] as? String, expected)
        }
        let requests = root.appendingPathComponent("requests")
        if FileManager.default.fileExists(atPath: requests.path) {
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: requests.path).isEmpty)
        }
    }

    func testHTTPPreflightAndCancellationLeaveNoPendingRequest() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PlaybookQueue.\(UUID())")
        let requests = root.appendingPathComponent("requests")
        try FileManager.default.createDirectory(at: requests, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        // Keep the consumer detached. A request written before validation would time out here.
        let bridge = TerminalToolBridge(rootDirectory: root)
        let grant = try bridge.principalRegistry.create(name: "Review", expiresAt: Date().addingTimeInterval(120),
            permissions: [.playbookDraft], recordings: .init())
        let manager = MCPHTTPManager(bridge: bridge)
        await manager.start(port: 0)
        do {
            try await verifyHTTP(XCTUnwrap(manager.boundPort), token: grant.token, permitted: true, pausedQueue: requests)
        } catch {
            await manager.stop()
            throw error
        }
        await manager.stop()
        XCTAssertTrue(bridge.playbookInbox.drafts.isEmpty)
    }

    private func verifyHTTP(_ port: UInt16, token: String, permitted: Bool, pausedQueue: URL? = nil) async throws {
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp"))
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.timeoutIntervalForRequest = 5
        let client = URLSession(configuration: config)
        defer { client.invalidateAndCancel() }
        var session: String?
        func send(_ method: String, id: Int?, params: [String: Any] = [:]) async throws -> MCPHTTPJSON {
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue(session, forHTTPHeaderField: "MCP-Session-Id")
            request.setValue("2025-11-25", forHTTPHeaderField: "MCP-Protocol-Version")
            var fields: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
            fields["id"] = id
            request.httpBody = try JSONSerialization.data(withJSONObject: fields)
            let (data, response) = try await client.data(for: request)
            let http = try XCTUnwrap(response as? HTTPURLResponse)
            session = http.value(forHTTPHeaderField: "MCP-Session-Id") ?? session
            if id == nil { XCTAssertEqual(http.statusCode, 202); return .null }
            return try JSONDecoder().decode(MCPHTTPJSON.self, from: data)
        }
        _ = try await send("initialize", id: 1, params: ["protocolVersion": "2025-11-25"])
        _ = try await send("notifications/initialized", id: nil)
        let catalog = try await send("tools/list", id: 2)
        guard case .array(let tools) = catalog["result"]?["tools"] else { return XCTFail("No HTTP catalog") }
        let tool = tools.first { $0["name"]?.string == action }
        XCTAssertEqual(tool?["inputSchema"], permitted ? PlaybookDraftTool.schema : nil)
        if let pausedQueue {
            let cases: [([String: Any], String)] = [
                (["authToken": UUID().uuidString], "invalid_playbook_draft"),
                (["variables": ["enabled": false]], "invalid_playbook_draft"),
                (["variables": ["access_token": UUID().uuidString]], TerminalSecretBoundary.rejectionCode),
                (["variables": ["REFRESH_TOKEN": UUID().uuidString]], TerminalSecretBoundary.rejectionCode),
                (["summary": String(repeating: "a", count: PlaybookDraft.maxBytes)], "playbook_too_large")
            ]
            for (offset, item) in cases.enumerated() {
                let arguments = payload.merging(item.0) { _, replacement in replacement }
                let failed = try await send("tools/call", id: 10 + offset, params: ["name": action, "arguments": arguments])
                XCTAssertEqual(failed["result"]?["isError"], .bool(true))
                XCTAssertEqual(failed["result"]?["content"], .array([.object(["type": .string("text"), "text": .string(item.1)])]))
                XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: pausedQueue.path).isEmpty)
            }
            let call = Task { @MainActor in
                try await send("tools/call", id: 3, params: ["name": self.action, "arguments": self.payload])
            }
            defer { call.cancel() }
            for _ in 0..<200 {
                if try FileManager.default.contentsOfDirectory(atPath: pausedQueue.path).contains(where: { $0.hasSuffix(".json") }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: pausedQueue.path).isEmpty)
            _ = try await send("notifications/cancelled", id: nil, params: ["requestId": 3])
            let cancelled = try await call.value
            XCTAssertEqual(cancelled["error"]?["code"], .number(-32800))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: pausedQueue.path).isEmpty)
            return
        }
        let reply = try await send("tools/call", id: 3, params: ["name": action, "arguments": payload])
        XCTAssertEqual(reply["result"]?["isError"] == .bool(false), permitted)
    }
}
