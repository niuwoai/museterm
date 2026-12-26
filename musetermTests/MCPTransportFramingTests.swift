import Darwin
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

    func testMobileControlHelperExposesOnlyDocumentedControlAndGuideTools() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm")
        let control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
        let mobileToken = try TerminalToolAccess.pairMobileControl(at: root)
        defer { TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID) }
        let attributes = try FileManager.default.attributesOfItem(atPath: control.helper.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let securityCalledMarker = fixture.root.appendingPathComponent("security-called.log")
        let fakeSecurity = testBin.appendingPathComponent("security")
        try "#!/bin/sh\necho called >> '\(securityCalledMarker.path)'\nexit 128\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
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
                XCTAssertEqual(request["authToken"] as? String, mobileToken)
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
                "help", "skill",
                "list_tabs", "read_screen", "read_history", "read_commands", "wait_tab",
                "get_agent_state", "bind_agent",
                "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab", "send_text", "send_key"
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
        XCTAssertFalse(FileManager.default.fileExists(atPath: securityCalledMarker.path),
                       "Mobile control helper must never invoke /usr/bin/security")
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
        let mobileToken = try TerminalToolAccess.pairMobileControl(at: root)
        defer { TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID) }
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let securityCalledMarker = fixture.root.appendingPathComponent("security-called-read.log")
        let fakeSecurity = testBin.appendingPathComponent("security")
        try "#!/bin/sh\necho called >> '\(securityCalledMarker.path)'\nexit 128\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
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
                XCTAssertEqual(request["authToken"] as? String, mobileToken)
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
        XCTAssertFalse(FileManager.default.fileExists(atPath: securityCalledMarker.path),
                       "Mobile read tools must never invoke /usr/bin/security")
    }

    @MainActor
    func testMobileAndLocalMCPReadHistoryFetchOnDemandWhenStateAdvertisesCapability() throws {
        let tabID = UUID().uuidString
        let fixture = try makeFixture(tabID: tabID, history: "")
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let stateFile = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools/state.json")
        var stateObj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: stateFile)) as? [String: Any])
        stateObj["capabilities"] = ["on-demand-history-v1"]
        try JSONSerialization.data(withJSONObject: stateObj).write(to: stateFile)

        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm")
        let control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
        let mobileToken = try TerminalToolAccess.pairMobileControl(at: root)
        defer { TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID) }

        var mobileInput = newlineFramed(initializeMessage)
        mobileInput += newlineFramed([
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "read_history", "arguments": ["tab": tabID.lowercased(), "chars": 500]]
        ])

        var sawMobileReadHistory = false
        let mobileRaw = try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: mobileInput, controlOnly: true) { request in
            let action = try XCTUnwrap(request["action"] as? String)
            XCTAssertEqual(request["authToken"] as? String, mobileToken)
            if action == "refresh_state" {
                return ["ok": true, "action": action]
            }
            if action == "read_history" {
                sawMobileReadHistory = true
                XCTAssertEqual(request["tab"] as? String, tabID)
                XCTAssertEqual(request["chars"] as? Int, 500)
                return ["ok": true, "action": action, "tabID": tabID, "message": "on-demand mobile scrollback"]
            }
            XCTFail("Unexpected mobile action: \(action)")
            return ["ok": false]
        }
        XCTAssertTrue(sawMobileReadHistory)
        let mobileReplies = try newlineFramedResponses(mobileRaw)
        guard mobileReplies.count == 2 else { return XCTFail("Expected 2 mobile replies, received \(mobileReplies.count)") }
        let mobileContent = try XCTUnwrap((mobileReplies[1]["result"] as? [String: Any])?["content"] as? [[String: Any]])
        XCTAssertEqual(mobileContent.first?["text"] as? String, "on-demand mobile scrollback")

        // Local built-in MCP client fetches on-demand history without sending a Keychain authToken,
        // and omits `chars` when `metadata: true` so textCharacters/truncated remain exact.
        var localInput = newlineFramed(initializeMessage)
        localInput += newlineFramed([
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "read_history", "arguments": ["tab": tabID, "chars": 6, "metadata": true]]
        ])
        var sawLocalReadHistory = false
        let localRaw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: localInput) { request in
            let action = try XCTUnwrap(request["action"] as? String)
            if action == "read_history" {
                sawLocalReadHistory = true
                XCTAssertNil(request["authToken"])
                XCTAssertNil(request["chars"])
                return ["ok": true, "action": action, "tabID": tabID, "message": "0123456789"]
            }
            XCTFail("Unexpected local action: \(action)")
            return ["ok": false]
        }
        XCTAssertTrue(sawLocalReadHistory)
        let localReplies = try newlineFramedResponses(localRaw)
        guard localReplies.count == 2 else { return XCTFail("Expected 2 local replies, received \(localReplies.count)") }
        let localContent = try XCTUnwrap((localReplies[1]["result"] as? [String: Any])?["content"] as? [[String: Any]])
        let payloadText = try XCTUnwrap(localContent.first?["text"] as? String)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(payloadText.utf8)) as? [String: Any])
        XCTAssertEqual(payload["text"] as? String, "456789")
        XCTAssertEqual(payload["textCharacters"] as? Int, 10)
        XCTAssertEqual(payload["returnedCharacters"] as? Int, 6)
        XCTAssertEqual(payload["truncated"] as? Bool, true)
    }

    func testMobileControlHelperRejectsMissingSymlinkOrInsecureTokenFileWithoutCallingSecurity() throws {
        let fixture = try makeFixture()
        defer {
            TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID)
            try? FileManager.default.removeItem(at: fixture.root)
        }
        let root = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm")
        let control = try MuseTermCLIInstaller.prepareMobileControl(at: root)
        let tokenURL = TerminalToolAccess.mobileControlTokenURL(at: root)
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let securityLog = fixture.root.appendingPathComponent("mobile-security.log")
        let fakeSecurity = testBin.appendingPathComponent("security")
        try "#!/bin/sh\necho called >> '\(securityLog.path)'\nprintf 'should-never-be-used\\n'\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeSecurity.path)

        let listTabsInput = newlineFramed(initializeMessage) + newlineFramed([
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "list_tabs", "arguments": [:] as [String: Any]]
        ])

        // 1. Missing token file -> rejected immediately.
        let missingReplies = try newlineFramedResponses(
            try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: listTabsInput, controlOnly: true)
        )
        XCTAssertEqual((missingReplies[1]["error"] as? [String: Any])?["message"] as? String,
                       "MuseTerm mobile control is disabled on this Mac.")

        // 2. Group/world readable token file (0644) -> rejected.
        try "insecure-token-value".write(to: tokenURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tokenURL.path)
        let looseReplies = try newlineFramedResponses(
            try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: listTabsInput, controlOnly: true)
        )
        XCTAssertEqual((looseReplies[1]["error"] as? [String: Any])?["message"] as? String,
                       "MuseTerm mobile control is disabled on this Mac.")

        // 3. Symlink token file -> rejected.
        try FileManager.default.removeItem(at: tokenURL)
        let decoy = fixture.root.appendingPathComponent("decoy-token")
        try "symlinked-token".write(to: decoy, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: decoy.path)
        try FileManager.default.createSymbolicLink(at: tokenURL, withDestinationURL: decoy)
        let symlinkReplies = try newlineFramedResponses(
            try runMCPRaw(scriptURL: control.helper, home: fixture.root, input: listTabsInput, controlOnly: true)
        )
        XCTAssertEqual((symlinkReplies[1]["error"] as? [String: Any])?["message"] as? String,
                       "MuseTerm mobile control is disabled on this Mac.")

        // 4. Never invoked /usr/bin/security in any case.
        XCTAssertFalse(FileManager.default.fileExists(atPath: securityLog.path))
    }

    func testCLIMCPAccessTokenCachesAcrossCallsRefreshesOnRotationAndBacksOffOnDenial() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let testBin = fixture.root.appendingPathComponent("test-bin", isDirectory: true)
        try FileManager.default.createDirectory(at: testBin, withIntermediateDirectories: true)
        let logURL = fixture.root.appendingPathComponent("cli-security.log")
        let tokenSourceURL = fixture.root.appendingPathComponent("cli-security-token.txt")
        let modeURL = fixture.root.appendingPathComponent("cli-security-mode.txt")
        try "token-v1".write(to: tokenSourceURL, atomically: true, encoding: .utf8)
        try "ok".write(to: modeURL, atomically: true, encoding: .utf8)

        let fakeSecurity = testBin.appendingPathComponent("security")
        let securityScript = """
        #!/bin/sh
        echo "$@" >> '\(logURL.path)'
        mode=$(cat '\(modeURL.path)')
        if [ "$mode" = "deny" ]; then
          exit 128
        fi
        cat '\(tokenSourceURL.path)'
        echo ""
        """
        try securityScript.write(to: fakeSecurity, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeSecurity.path)

        func runCLI(_ input: Data, extraEnv: [String: String] = [:], answer: (([String: Any]) throws -> [String: Any])) throws -> [[String: Any]] {
            let process = Process()
            let stdin = Pipe()
            let stdout = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
            process.arguments = [fixture.scriptURL.path, "mcp"]
            var env = [
                "HOME": fixture.root.path,
                "PATH": testBin.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
            ]
            env.merge(extraEnv) { _, new in new }
            process.environment = env
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            stdin.fileHandleForWriting.write(input)
            try stdin.fileHandleForWriting.close()
            defer { if process.isRunning { process.terminate() } }

            let tools = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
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
            let data = stdout.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return try newlineFramedResponses(String(decoding: data, as: UTF8.self))
        }

        let tabID = UUID().uuidString
        func call(_ id: Int, _ name: String, _ args: [String: Any]) -> Data {
            newlineFramed(["jsonrpc": "2.0", "id": id, "method": "tools/call", "params": ["name": name, "arguments": args]])
        }

        // Part A + B: 3 calls in one MCP session: first 2 reuse cached token-v1 (1 security call),
        // third receives access_denied after token rotation -> refreshes once to token-v2 and succeeds.
        var seenTokens: [String] = []
        let inputAB = newlineFramed(initializeMessage)
            + call(2, "takeover_tab", ["tab": tabID])
            + call(3, "send_text", ["tab": tabID, "text": "echo 1"])
            + call(4, "send_text", ["tab": tabID, "text": "echo 2"])
        let repliesAB = try runCLI(inputAB) { request in
            let action = try XCTUnwrap(request["action"] as? String)
            let token = request["authToken"] as? String ?? ""
            if action == "release_tab" {
                return ["ok": true, "action": action, "tabID": tabID]
            }
            seenTokens.append(token)
            if request["text"] as? String == "echo 2" && token == "token-v1" {
                try "token-v2".write(to: tokenSourceURL, atomically: true, encoding: .utf8)
                return ["ok": false, "action": action, "error": "Tool write access is disabled or this client is not paired."]
            }
            return ["ok": true, "action": action, "tabID": tabID, "message": "ok"]
        }
        XCTAssertEqual(repliesAB.count, 4)
        XCTAssertNil(repliesAB[3]["error"])
        XCTAssertEqual(seenTokens, ["token-v1", "token-v1", "token-v1", "token-v2"])
        let logAB = try String(contentsOf: logURL, encoding: .utf8)
            .split(separator: "\n")
        XCTAssertEqual(logAB.count, 2, "Expected 1 initial Keychain read + 1 refresh after rotation, got \(logAB.count)")

        // Part C: User clicks Deny (exit 128) -> must NOT fall back to qterm-cli and must back off.
        try? FileManager.default.removeItem(at: logURL)
        try "deny".write(to: modeURL, atomically: true, encoding: .utf8)
        let inputC = newlineFramed(initializeMessage)
            + call(2, "takeover_tab", ["tab": tabID])
            + call(3, "takeover_tab", ["tab": tabID])
        _ = try runCLI(inputC, extraEnv: ["MUSETERM_KEYCHAIN_COOLDOWN_SECONDS": "30"]) { request in
            ["ok": false, "action": request["action"] as? String ?? "", "error": "denied"]
        }
        let logC = try String(contentsOf: logURL, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(logC.count, 1, "Denied prompt must stop immediately (no qterm-cli fallback, no repeat prompts during cooldown)")
        XCTAssertFalse(logC[0].contains("qterm-cli"))

        // Part D: Cross-process lock held -> second process must NOT spawn a concurrent security dialog.
        try? FileManager.default.removeItem(at: logURL)
        try "ok".write(to: modeURL, atomically: true, encoding: .utf8)
        let lockPath = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools/.keychain-lookup.lock")
        let fd = open(lockPath.path, O_RDWR | O_CREAT, S_IRUSR | S_IWUSR)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let inputD = newlineFramed(initializeMessage) + call(2, "takeover_tab", ["tab": tabID])
        _ = try runCLI(inputD, extraEnv: ["MUSETERM_KEYCHAIN_LOCK_TIMEOUT_SECONDS": "0.15"]) { request in
            XCTAssertNil(request["authToken"])
            return ["ok": false, "action": request["action"] as? String ?? "", "error": "denied"]
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: logURL.path),
                       "Contended Keychain lookup lock must prevent stacking a duplicate security prompt")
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
        let data = try XCTUnwrap(error["data"] as? [String: Any])
        XCTAssertEqual(data["errorCode"] as? String, "tool_app_not_responding")
        XCTAssertEqual(data["action"] as? String, "input")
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

    func testMCPListTabsReturnsShortIDAndToolsResolveShortID() throws {
        let tabUUID = UUID()
        let shortID = TabShortID.encode(tabUUID)
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let toolsDir = fixture.root.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        let state: [String: Any] = [
            "schemaVersion": 1,
            "app": "MuseTerm",
            "version": "test",
            "snapshotSequence": 11,
            "selectedTabID": tabUUID.uuidString,
            "tabs": [[
                "id": tabUUID.uuidString,
                "shortID": shortID,
                "index": 1,
                "title": "prod-api",
                "isSelected": true,
                "state": "running",
                "screen": "ready-from-\(shortID)\n",
                "history": "history-\(shortID)\n",
                "commandDiagnostics": ["schemaVersion": 1, "failedCommandCount": 0],
                "commandBlocks": []
            ]]
        ]
        try JSONSerialization.data(withJSONObject: state).write(to: toolsDir.appendingPathComponent("state.json"))

        let listCall: [String: Any] = [
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": ["name": "list_tabs", "arguments": [:] as [String: Any]]
        ]
        let screenCall: [String: Any] = [
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "read_screen", "arguments": ["tab": shortID.uppercased()]]
        ]
        let takeoverCall: [String: Any] = [
            "jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": ["name": "takeover_tab", "arguments": ["tab": "#\(shortID)"]]
        ]
        let sendTextCall: [String: Any] = [
            "jsonrpc": "2.0", "id": 5, "method": "tools/call",
            "params": ["name": "send_text", "arguments": ["tab": shortID, "text": "pwd", "submit": true] as [String: Any]]
        ]

        var input = newlineFramed(initializeMessage)
        input += newlineFramed(listCall)
        input += newlineFramed(screenCall)
        input += newlineFramed(takeoverCall)
        input += newlineFramed(sendTextCall)

        var capturedTabs: [String] = []
        let raw = try runMCPRaw(scriptURL: fixture.scriptURL, home: fixture.root, input: input) { request in
            if let tab = request["tab"] as? String { capturedTabs.append(tab) }
            return [
                "schemaVersion": 1,
                "app": "MuseTerm",
                "version": "test",
                "id": request["id"] as? String ?? "",
                "ok": true,
                "snapshotSequence": 11,
                "action": request["action"] as? String ?? "",
                "tabID": tabUUID.uuidString,
                "message": "ok"
            ]
        }

        let replies = try newlineFramedResponses(raw)
        XCTAssertEqual(replies.count, 5)

        let listResult = try XCTUnwrap(replies[1]["result"] as? [String: Any])
        let listContent = try XCTUnwrap(listResult["content"] as? [[String: Any]])
        let listText = try XCTUnwrap(listContent.first?["text"] as? String)
        let listedTabs = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(listText.utf8)) as? [[String: Any]])
        XCTAssertEqual(listedTabs.first?["shortID"] as? String, shortID)

        let screenResult = try XCTUnwrap(replies[2]["result"] as? [String: Any])
        let screenContent = try XCTUnwrap(screenResult["content"] as? [[String: Any]])
        XCTAssertEqual(screenContent.first?["text"] as? String, "ready-from-\(shortID)\n")

        XCTAssertNil(replies[3]["error"], "takeover_tab should resolve 4-char shortID to canonical UUID")
        XCTAssertNil(replies[4]["error"], "send_text should resolve 4-char shortID to canonical UUID")
        XCTAssertEqual(capturedTabs, [tabUUID.uuidString, tabUUID.uuidString, tabUUID.uuidString])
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
        var stdoutChunks = Data()
        let stdoutQueue = DispatchQueue(label: "museterm.test.mcp.stdout.\(UUID().uuidString)")
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stdoutQueue.sync { stdoutChunks.append(chunk) }
            }
        }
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
            if process.isRunning {
                stdout.fileHandleForReading.readabilityHandler = nil
                return ""
            }
        }
        process.waitUntilExit()
        stdout.fileHandleForReading.readabilityHandler = nil
        let remaining = stdout.fileHandleForReading.readDataToEndOfFile()
        let data = stdoutQueue.sync { () -> Data in
            stdoutChunks.append(remaining)
            return stdoutChunks
        }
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
