import XCTest
@testable import museterm

final class MCPTransportFramingTests: XCTestCase {
    func testMCPAnswersNewlineDelimitedJSON() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let raw = try runMCPRaw(
            scriptURL: fixture.scriptURL,
            home: fixture.root,
            input: newlineFramed(initializeMessage)
        )

        XCTAssertFalse(
            raw.contains("Content-Length"),
            "a newline-delimited client must not be answered with LSP framing"
        )
        let response = try firstNewlineFramedResponse(raw)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2024-11-05")
        let serverInfo = try XCTUnwrap(result["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo["name"] as? String, "museterm")
    }

    func testMCPStillAnswersContentLengthFraming() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let raw = try runMCPRaw(
            scriptURL: fixture.scriptURL,
            home: fixture.root,
            input: contentLengthFramed(initializeMessage)
        )

        XCTAssertTrue(
            raw.hasPrefix("Content-Length:"),
            "a Content-Length client must keep getting Content-Length replies"
        )
        let response = try contentLengthResponse(raw)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2024-11-05")
    }

    func testMCPHandlesNonASCIIWithoutLocaleEnvironment() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        var input = newlineFramed(initializeMessage)
        input += newlineFramed([
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": ["name": "list_tabs", "arguments": [:] as [String: Any]]
        ])

        // The spawn environment deliberately omits LANG, which is how MCP hosts launch us.
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input)
        let responses = try newlineFramedResponses(raw)
        XCTAssertEqual(responses.count, 2, "expected replies to both initialize and tools/call")

        let result = try XCTUnwrap(responses[1]["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        XCTAssertTrue(
            text.contains(Self.nonASCIITabTitle),
            "non-ASCII tab titles must survive a locale-less spawn, got: \(text)"
        )
    }

    // MARK: - Helpers

    func testMCPHelpExplainsLeaseLifecycleAndListsControlTools() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let input = newlineFramed([
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": "help", "arguments": [:] as [String: Any]]
        ])
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input)
        let response = try firstNewlineFramedResponse(raw)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let help = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertEqual(help["version"] as? String, AppVersion.value)
        let tools = try XCTUnwrap(help["tools"] as? [[String: Any]])
        let names = tools.compactMap { $0["name"] as? String }
        for name in ["help", "takeover_tab", "renew_tab_control", "release_tab"] {
            XCTAssertTrue(names.contains(name))
        }
        XCTAssertTrue(text.contains("120 seconds"))
        XCTAssertTrue(text.contains("Human unlock"))
        XCTAssertTrue(text.contains("does not select"))
    }

    func testMCPKeepsOwnerIdentityAndReleasesOnEOF() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let tabID = UUID().uuidString
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [fixture.scriptURL.path, "mcp"]
        process.environment = ["HOME": fixture.root.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        for (index, name) in ["takeover_tab", "renew_tab_control", "send_text"].enumerated() {
            input.fileHandleForWriting.write(newlineFramed([
                "jsonrpc": "2.0", "id": index + 1, "method": "tools/call",
                "params": ["name": name, "arguments": ["tab": tabID, "text": "pwd\r"]]
            ]))
        }
        try input.fileHandleForWriting.close()
        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        let requests = root.appendingPathComponent("requests")
        let responses = root.appendingPathComponent("responses")
        var actions: [String] = []
        var owners = Set<String>()
        let deadline = Date().addingTimeInterval(15)
        while process.isRunning && Date() < deadline {
            let files = (try? FileManager.default.contentsOfDirectory(at: requests,
                includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "json" {
                let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
                actions.append(try XCTUnwrap(request["action"] as? String))
                owners.insert(try XCTUnwrap(request["controlID"] as? String))
                let id = try XCTUnwrap(request["id"] as? String)
                try JSONSerialization.data(withJSONObject: ["id": id, "ok": true, "tabID": tabID])
                    .write(to: responses.appendingPathComponent("\(id).json"), options: .atomic)
                try FileManager.default.removeItem(at: file)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertFalse(process.isRunning)
        XCTAssertEqual(actions, ["takeover_tab", "renew_tab_control", "input", "release_tab"])
        XCTAssertEqual(owners.count, 1)
        XCTAssertNotNil(owners.first.flatMap(UUID.init(uuidString:)))
        if !process.isRunning {
            let raw = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let replies = try newlineFramedResponses(raw)
            XCTAssertEqual(replies.count, 3)
            XCTAssertTrue(replies.allSatisfy { $0["error"] == nil })
        }
    }

    func testMobileControlHelperExposesOnlyViewAndBindingTools() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm")
        let control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
        let attributes = try FileManager.default.attributesOfItem(atPath: control.helper.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let fakeSecurity = testBin.appendingPathComponent("security")
        try "#!/bin/sh\nprintf '%s\\n' fixture-authorization\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeSecurity.path)

        func call(_ id: Int, _ name: String, _ arguments: [String: Any]) -> [String: Any] {
            [
                "jsonrpc": "2.0", "id": id, "method": "tools/call",
                "params": ["name": name, "arguments": arguments]
            ]
        }
        var input = newlineFramed(initializeMessage)
        input += newlineFramed(["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:] as [String: Any]])
        input += newlineFramed(call(3, "list_tabs", ["metadata": true]))
        input += newlineFramed(call(4, "send_text", ["tab": "selected", "text": "pwd\r"]))
        input += newlineFramed(call(5, "bind_agent", ["tab": "../../secret", "kind": "claude"]))
        let newTab = UUID().uuidString
        let existingTab = UUID().uuidString
        let legacyTab = UUID().uuidString
        let createdTab = UUID().uuidString
        input += newlineFramed(call(6, "bind_agent", ["tab": newTab, "kind": "claude"]))
        input += newlineFramed(call(7, "bind_agent", ["tab": existingTab, "kind": "claude"]))
        input += newlineFramed(call(8, "bind_agent", ["tab": legacyTab, "kind": "claude"]))
        input += newlineFramed(call(9, "get_agent_state", ["tab": existingTab]))
        input += newlineFramed(call(10, "secret_generate", ["name": "desktop only"]))
        input += newlineFramed(call(11, "create_mobile_tab", ["tab": createdTab]))
        input += newlineFramed(call(12, "open_ssh_profile", ["profile": "prod"]))
        input += newlineFramed(call(13, "takeover_tab", ["tab": existingTab]))
        input += newlineFramed(call(14, "send_text", ["tab": existingTab, "text": "pwd\r"]))
        input += newlineFramed(call(15, "release_tab", ["tab": existingTab]))
        let privateValue = UUID().uuidString
        let sessionID = UUID().uuidString
        var actions: [String] = []
        let raw = try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: input, controlOnly: true) { request in
            let action = try XCTUnwrap(request["action"] as? String)
            if action == "refresh_state" {
                return ["ok": true, "action": action]
            }
            let tab = try XCTUnwrap(request["tab"] as? String)
            actions.append(action)
            XCTAssertEqual(request["clientID"] as? String, TerminalToolAccess.mobileControlClientID)
            switch (action, tab) {
            case (TerminalAgentToolService.mobileBindAction, newTab):
                return ["ok": true, "action": action, "tabID": tab,
                    "agent": ["kind": "claude", "activity": "unknown"],
                    "agentGrant": ["token": privateValue, "runID": UUID().uuidString], "agentReportRoot": "/private/report-fixture"]
            case (TerminalAgentToolService.mobileBindAction, existingTab):
                return ["ok": false, "error": TerminalAgentReportError.alreadyBound.rawValue]
            case (TerminalAgentToolService.mobileBindAction, legacyTab):
                return ["ok": false, "error": "unsupported_feature"]
            case ("get_agent_state", existingTab):
                return ["ok": true, "action": action, "tabID": tab,
                    "agent": ["kind": "claude", "activity": "idle", "lastResult": "completed", "instanceID": privateValue,
                        "context": ["sessionID": sessionID, "title": privateValue]]]
            case ("create_mobile_tab", createdTab):
                return ["ok": true, "action": action, "tabID": tab]
            case ("takeover_tab", existingTab):
                return ["ok": true, "action": action, "tabID": tab, "aiControlled": true]
            case ("input", existingTab):
                return ["ok": true, "action": action, "tabID": tab, "message": "sent"]
            case ("release_tab", existingTab):
                return ["ok": true, "action": action, "tabID": tab, "aiControlled": false, "aiLastLeaseReleaseReason": "released"]
            default:
                XCTFail("Unexpected mobile tool action: \(action)")
                return ["ok": false]
            }
        }
        let replies = try newlineFramedResponses(raw)
        guard replies.count == 15 else { return XCTFail("Expected 15 MCP replies, received \(replies.count)") }
        let errors = replies.compactMap { ($0["error"] as? [String: Any])?["message"] as? String }
        XCTAssertEqual(
            actions,
            Array(repeating: TerminalAgentToolService.mobileBindAction, count: 3)
                + ["get_agent_state", "create_mobile_tab", "takeover_tab", "input", "release_tab"],
            errors.joined(separator: " | ")
        )
        XCTAssertFalse(raw.contains(privateValue))
        XCTAssertFalse(raw.contains("bindingFile"))
        XCTAssertFalse(raw.contains("report-fixture"))
        XCTAssertFalse(raw.contains(TerminalAgentToolService.mobileBindAction))
        let bindings = root.appendingPathComponent("Tools/agent-bindings")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bindings.path).count, 1)
        let bound = try mobileToolPayload(replies[5])
        XCTAssertEqual(bound["action"] as? String, "bind_agent")
        XCTAssertEqual(bound["tabID"] as? String, newTab)
        XCTAssertEqual((replies[6]["error"] as? [String: Any])?["message"] as? String,
            "This terminal already has Agent state. Use get_agent_state to inspect it.")
        XCTAssertEqual((replies[7]["error"] as? [String: Any])?["message"] as? String,
            "The running terminal service does not support mobile Agent binding.")
        let status = try mobileToolPayload(replies[8])
        XCTAssertEqual(status["agent"] as? [String: String],
            ["kind": "claude", "activity": "idle", "lastResult": "completed", "sessionID": sessionID])

        let initialized = try XCTUnwrap(replies[0]["result"] as? [String: Any])
        let caps = try XCTUnwrap(initialized["capabilities"] as? [String: Any])
        let experimental = try XCTUnwrap(caps["experimental"] as? [String: Any])
        XCTAssertEqual(experimental["museterm_terminal_tabs"] as? Bool, true)
        XCTAssertEqual(experimental["museterm_terminal_control"] as? Bool, true)

        let listed = try XCTUnwrap(replies[1]["result"] as? [String: Any])
        let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
        XCTAssertEqual(
            Set(tools.compactMap { $0["name"] as? String }),
            [
                "list_tabs", "read_screen", "read_history", "read_commands", "wait_tab",
                "get_agent_state", "bind_agent",
                "takeover_tab", "renew_tab_control", "release_tab", "send_text", "send_key"
            ]
        )

        let tabResult = try XCTUnwrap(replies[2]["result"] as? [String: Any])
        let tabContent = try XCTUnwrap(tabResult["content"] as? [[String: Any]])
        let tabText = try XCTUnwrap(tabContent.first?["text"] as? String)
        XCTAssertTrue(tabText.contains(Self.nonASCIITabTitle))
        XCTAssertNotNil(replies[3]["error"], "send_text must reject non-UUID tab selectors")
        XCTAssertNotNil(replies[4]["error"], "bind_agent must reject non-UUID selectors")
        XCTAssertNotNil(replies[9]["error"], "mobile tools must not be able to generate vault secrets")
        let created = try mobileToolPayload(replies[10])
        XCTAssertEqual(created["tabID"] as? String, createdTab)
        XCTAssertNotNil(replies[11]["error"], "mobile tools must not expose SSH profile launching")
        let taken = try mobileToolPayload(replies[12])
        XCTAssertEqual(taken["aiControlled"] as? Bool, true)
        let sent = try mobileToolPayload(replies[13])
        XCTAssertEqual(sent["ok"] as? Bool, true)
        let released = try mobileToolPayload(replies[14])
        XCTAssertEqual(released["aiControlled"] as? Bool, false)
    }

    func testMobileReadToolsMatchUppercaseStateTabIDWithLowercaseUUIDAndOmitUnsupportedMetadata() throws {
        let uppercaseTabID = UUID().uuidString.uppercased()
        let lowercaseTabID = uppercaseTabID.lowercased()
        let fixture = try makeFixture(
            tabID: uppercaseTabID,
            screen: "hello from museterm screen\n$ ",
            history: "earlier scrollback line\nhello from museterm screen\n$ ",
            commandBlocks: [[
                "id": UUID().uuidString,
                "command": "echo hi",
                "output": "hi\n",
                "exitCode": 0,
                "state": "completed",
                "risk": "normal"
            ]]
        )
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm")
        let control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let fakeSecurity = testBin.appendingPathComponent("security")
        try "#!/bin/sh\nprintf '%s\\n' fixture-authorization\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeSecurity.path)

        func call(_ id: Int, _ name: String, _ arguments: [String: Any]) -> [String: Any] {
            [
                "jsonrpc": "2.0", "id": id, "method": "tools/call",
                "params": ["name": name, "arguments": arguments]
            ]
        }

        var input = newlineFramed(initializeMessage)
        input += newlineFramed(["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:] as [String: Any]])
        input += newlineFramed(call(3, "read_screen", ["tab": lowercaseTabID, "chars": 3500]))
        input += newlineFramed(call(4, "read_history", ["tab": lowercaseTabID, "chars": 3500]))
        input += newlineFramed(call(5, "read_commands", ["tab": lowercaseTabID, "chars": 300]))
        input += newlineFramed(call(6, "wait_tab", ["tab": lowercaseTabID, "seconds": 0.5, "expect_change": false]))

        let raw = try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: input, controlOnly: true) { request in
            let action = try XCTUnwrap(request["action"] as? String)
            if action == "refresh_state" {
                return ["ok": true, "action": action]
            }
            XCTFail("Unexpected request action: \(action)")
            return ["ok": false]
        }
        let replies = try newlineFramedResponses(raw)
        guard replies.count == 6 else { return XCTFail("Expected 6 MCP replies, received \(replies.count)") }

        let listed = try XCTUnwrap(replies[1]["result"] as? [String: Any])
        let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
        for toolName in ["read_screen", "read_history", "send_text", "send_key"] {
            let tool = try XCTUnwrap(tools.first { ($0["name"] as? String) == toolName })
            let schema = try XCTUnwrap(tool["inputSchema"] as? [String: Any])
            let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
            XCTAssertNil(properties["metadata"], "\(toolName) mobile schema must not advertise unsupported metadata")
            let required = try XCTUnwrap(schema["required"] as? [String])
            XCTAssertTrue(required.contains("tab"), "\(toolName) mobile schema must require tab")
        }

        let screenResult = try XCTUnwrap(replies[2]["result"] as? [String: Any])
        let screenContent = try XCTUnwrap(screenResult["content"] as? [[String: Any]])
        XCTAssertEqual(screenContent.first?["text"] as? String, "hello from museterm screen\n$ ")

        let historyResult = try XCTUnwrap(replies[3]["result"] as? [String: Any])
        let historyContent = try XCTUnwrap(historyResult["content"] as? [[String: Any]])
        XCTAssertEqual(historyContent.first?["text"] as? String, "earlier scrollback line\nhello from museterm screen\n$ ")

        let commandsPayload = try mobileToolPayload(replies[4])
        XCTAssertEqual(commandsPayload["tabID"] as? String, uppercaseTabID)

        let waitPayload = try mobileToolPayload(replies[5])
        XCTAssertEqual(waitPayload["tabID"] as? String, uppercaseTabID)
        XCTAssertEqual(waitPayload["screen"] as? String, "hello from museterm screen\n$ ")
    }

    func testMCPTimeoutRemovesPendingWriteRequestFileSoItCannotReplay() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let tabID = UUID().uuidString
        var input = newlineFramed(initializeMessage)
        input += newlineFramed([
            "jsonrpc": "2.0",
            "id": 2,
            "method": "tools/call",
            "params": [
                "name": "send_text",
                "arguments": ["tab": tabID, "text": "echo should_not_replay\r", "timeout": 0.2]
            ]
        ])
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input)
        let replies = try newlineFramedResponses(raw)
        XCTAssertEqual(replies.count, 2)
        let error = try XCTUnwrap(replies[1]["error"] as? [String: Any])
        XCTAssertEqual(error["message"] as? String, "MuseTerm did not answer the tool request in time.")
        let requestsDir = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools/requests")
        let remaining = (try? FileManager.default.contentsOfDirectory(at: requestsDir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(remaining.isEmpty, "Timed-out write request must be unlinked, found: \(remaining)")
    }

    func testMCPSendTextAndSendKeyRejectPositionalIndexAndSelected() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        var input = newlineFramed(initializeMessage)
        input += newlineFramed([
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "send_text", "arguments": ["tab": "7", "text": "pwd\r"]]
        ])
        input += newlineFramed([
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "send_key", "arguments": ["tab": "selected", "key": "enter"]]
        ])
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input)
        let replies = try newlineFramedResponses(raw)
        XCTAssertEqual(replies.count, 3)
        XCTAssertNotNil(replies[1]["error"])
        XCTAssertNotNil(replies[2]["error"])
        let requestsDir = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools/requests")
        let written = (try? FileManager.default.contentsOfDirectory(at: requestsDir, includingPropertiesForKeys: nil)) ?? []
        XCTAssertTrue(written.isEmpty)
    }

    func testMCPSendTextSubmitAndIdempotencyForwardingAndDisconnectedReadScreenError() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let tabID = UUID().uuidString
        let toolsDir = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        let state: [String: Any] = [
            "schemaVersion": 1,
            "app": "MuseTerm",
            "version": "test",
            "snapshotSequence": 9,
            "selectedTabID": tabID,
            "tabs": [[
                "id": tabID,
                "index": 1,
                "title": "root@k8s-master-01",
                "isSelected": true,
                "state": "running",
                "screen": "",
                "history": "",
                "runtime": ["connected": false, "errorCode": "unavailable"],
                "commandDiagnostics": ["schemaVersion": 1, "failedCommandCount": 0],
                "commandBlocks": []
            ]]
        ]
        try JSONSerialization.data(withJSONObject: state).write(to: toolsDir.appendingPathComponent("state.json"))

        var input = newlineFramed(initializeMessage)
        input += newlineFramed(["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:] as [String: Any]])
        input += newlineFramed(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "help", "arguments": [:] as [String: Any]]])
        input += newlineFramed([
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": [
                "name": "send_text",
                "arguments": [
                    "tab": tabID,
                    "text": "kubectl get pods",
                    "submit": true,
                    "idempotency_key": "deploy-step-1",
                    "metadata": true
                ]
            ]
        ])
        input += newlineFramed([
            "jsonrpc": "2.0", "id": 5, "method": "tools/call",
            "params": [
                "name": "send_key",
                "arguments": [
                    "tab": tabID,
                    "key": "enter",
                    "idempotency_key": "enter-step-1",
                    "metadata": true
                ]
            ]
        ])
        input += newlineFramed([
            "jsonrpc": "2.0", "id": 6, "method": "tools/call",
            "params": ["name": "read_screen", "arguments": ["tab": tabID]]
        ])

        var capturedRequests: [[String: Any]] = []
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input) { request in
            capturedRequests.append(request)
            return [
                "schemaVersion": 1,
                "app": "MuseTerm",
                "version": "test",
                "id": request["id"] as? String ?? "",
                "ok": true,
                "snapshotSequence": 9,
                "action": request["action"] as? String ?? "",
                "tabID": tabID,
                "submitted": (request["submit"] as? Bool) == true,
                "deduplicated": false,
                "message": "Sent input"
            ]
        }

        let replies = try newlineFramedResponses(raw)
        XCTAssertEqual(replies.count, 6)

        let listed = try XCTUnwrap(replies[1]["result"] as? [String: Any])
        let tools = try XCTUnwrap(listed["tools"] as? [[String: Any]])
        let sendTextSchema = try XCTUnwrap(tools.first { ($0["name"] as? String) == "send_text" }?["inputSchema"] as? [String: Any])
        let sendTextProps = try XCTUnwrap(sendTextSchema["properties"] as? [String: Any])
        XCTAssertNotNil(sendTextProps["submit"])
        XCTAssertNotNil(sendTextProps["idempotency_key"])
        let sendKeySchema = try XCTUnwrap(tools.first { ($0["name"] as? String) == "send_key" }?["inputSchema"] as? [String: Any])
        let sendKeyProps = try XCTUnwrap(sendKeySchema["properties"] as? [String: Any])
        XCTAssertNotNil(sendKeyProps["idempotency_key"])

        let helpPayload = try mobileToolPayload(replies[2])
        let workflow = try XCTUnwrap(helpPayload["workflow"] as? [String])
        XCTAssertTrue(workflow.joined(separator: "\n").contains("submit: true"))
        XCTAssertTrue(workflow.joined(separator: "\n").contains("idempotency_key"))

        XCTAssertEqual(capturedRequests.count, 2)
        XCTAssertEqual(capturedRequests[0]["action"] as? String, "input")
        XCTAssertEqual(capturedRequests[0]["submit"] as? Bool, true)
        XCTAssertEqual(capturedRequests[0]["idempotencyKey"] as? String, "deploy-step-1")
        XCTAssertEqual(capturedRequests[1]["action"] as? String, "send_key")
        XCTAssertEqual(capturedRequests[1]["idempotencyKey"] as? String, "enter-step-1")

        let sendTextReply = try mobileToolPayload(replies[3])
        XCTAssertEqual(sendTextReply["submitted"] as? Bool, true)

        let readScreenError = try XCTUnwrap(replies[5]["error"] as? [String: Any])
        let readScreenMessage = try XCTUnwrap(readScreenError["message"] as? String)
        XCTAssertTrue(readScreenMessage.contains("screen_unavailable"), "Expected screen_unavailable, got: \(readScreenMessage)")
        XCTAssertTrue(readScreenMessage.contains("unavailable"), "Expected runtime errorCode, got: \(readScreenMessage)")
    }

    private static let nonASCIITabTitle = "生产服务器 · 巡检"

    private var initializeMessage: [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": ["name": "framing-test", "version": "1.0"]
            ]
        ]
    }

    private func makeFixture(
        tabID: String = "tab-1",
        screen: String = "",
        history: String = "",
        commandBlocks: [[String: Any]] = []
    ) throws -> (root: URL, scriptURL: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-framing-\(UUID().uuidString)", isDirectory: true)
        let tools = root.appendingPathComponent(
            "Library/Application Support/MuseTerm/Tools",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let scriptURL = root.appendingPathComponent("museterm")
        try MuseTermCLIInstaller.script.write(to: scriptURL, atomically: true, encoding: .utf8)
        let state: [String: Any] = [
            "schemaVersion": 1,
            "app": "MuseTerm",
            "version": "test",
            "snapshotSequence": 7,
            "selectedTabID": tabID,
            "tabs": [[
                "id": tabID,
                "index": 1,
                "title": Self.nonASCIITabTitle,
                "currentDirectory": "/tmp/巡检",
                "isSelected": true,
                "state": "running",
                "screen": screen,
                "history": history,
                "commandDiagnostics": ["schemaVersion": 1, "failedCommandCount": 0],
                "commandBlocks": commandBlocks
            ]]
        ]
        try JSONSerialization.data(withJSONObject: state).write(
            to: tools.appendingPathComponent("state.json")
        )
        return (root, scriptURL)
    }

    private func newlineFramed(_ message: [String: Any]) -> Data {
        let data = try! JSONSerialization.data(withJSONObject: message)
        return data + Data("\n".utf8)
    }

    private func contentLengthFramed(_ message: [String: Any]) -> Data {
        let data = try! JSONSerialization.data(withJSONObject: message)
        return Data("Content-Length: \(data.count)\r\n\r\n".utf8) + data
    }

    private func mobileToolPayload(_ reply: [String: Any]) throws -> [String: Any] {
        let result = try XCTUnwrap(reply["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    private func runMCPRaw(scriptURL: URL, home: URL, input: Data, controlOnly: Bool = false,
                           answer: (([String: Any]) throws -> [String: Any])? = nil) throws -> String {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = controlOnly ? [scriptURL.path] : [scriptURL.path, "mcp"]
        let defaultPath = "/usr/bin:/bin:/usr/sbin:/sbin"
        let path = controlOnly ? home.appendingPathComponent("test-bin").path + ":" + defaultPath : defaultPath
        process.environment = ["HOME": home.path, "PATH": path]
        process.standardInput = stdin
        process.standardOutput = stdout
        try process.run()
        stdin.fileHandleForWriting.write(input)
        try stdin.fileHandleForWriting.close()
        if let answer {
            defer { if process.isRunning { process.terminate() } }
            let tools = home.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
            let requests = tools.appendingPathComponent("requests")
            let responses = tools.appendingPathComponent("responses")
            let deadline = Date().addingTimeInterval(10)
            while process.isRunning && Date() < deadline {
                let files = (try? FileManager.default.contentsOfDirectory(at: requests, includingPropertiesForKeys: nil)) ?? []
                for file in files where file.pathExtension == "json" {
                    let request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
                    let response = try answer(request)
                    try FileManager.default.removeItem(at: file)
                    try JSONSerialization.data(withJSONObject: response).write(to: responses.appendingPathComponent(file.lastPathComponent), options: .atomic)
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            XCTAssertFalse(process.isRunning, "Mobile helper finished the fixture requests")
            if process.isRunning { return "" }
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    private func newlineFramedResponses(_ raw: String) throws -> [[String: Any]] {
        try raw
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                try XCTUnwrap(
                    JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                    "not JSON: \(line)"
                )
            }
    }

    private func firstNewlineFramedResponse(_ raw: String) throws -> [String: Any] {
        try XCTUnwrap(newlineFramedResponses(raw).first, "no response on stdout")
    }

    private func contentLengthResponse(_ raw: String) throws -> [String: Any] {
        let separator = "\r\n\r\n"
        let range = try XCTUnwrap(raw.range(of: separator), "no LSP header separator")
        let body = String(raw[range.upperBound...])
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]
        )
    }
}
