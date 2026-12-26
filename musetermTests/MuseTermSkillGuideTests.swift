import XCTest
@testable import museterm

@MainActor
final class MuseTermSkillGuideTests: XCTestCase {
    func testSkillGuideRendersFullAndTopicMarkdown() {
        let full = MuseTermSkillGuide.renderSkillMarkdown()
        XCTAssertTrue(full.contains("name: museterm"))
        XCTAssertTrue(full.contains("# MuseTerm Complete AI Usage Guide"))
        XCTAssertTrue(full.contains("takeover_tab"))
        XCTAssertTrue(full.contains("${SECRET:<name>}"))
        XCTAssertTrue(full.contains("wait_session"))
        XCTAssertTrue(full.contains("start_session_tunnel"))
        XCTAssertTrue(full.contains("submit_playbook_draft"))
        XCTAssertTrue(full.contains("project_layout"))
        XCTAssertTrue(full.contains("attention.hook"))

        let secretsOnly = MuseTermSkillGuide.renderSkillMarkdown(topic: "secrets")
        XCTAssertTrue(secretsOnly.contains("${SECRET:<name>}"))
        XCTAssertTrue(secretsOnly.contains("secret_run_in_tab"))
        XCTAssertFalse(secretsOnly.contains("start_session_tunnel"))

        let mobile = MuseTermSkillGuide.renderSkillMarkdown(mode: .mobileControl)
        XCTAssertTrue(mobile.contains("Mobile Control MCP"))
        XCTAssertTrue(mobile.contains("wait_tab"))
        XCTAssertFalse(mobile.contains("submit_playbook_draft"))
    }

    func testCLISkillAndHelpFullCommandsWork() throws {
        let fixture = try makeCLIFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let skillOutput = try runCLI(scriptURL: fixture.scriptURL, home: fixture.root, args: ["skill"])
        XCTAssertTrue(skillOutput.contains("name: museterm"))
        XCTAssertTrue(skillOutput.contains("## Secrets Vault & Zero-Plaintext Injection"))
        XCTAssertTrue(skillOutput.contains("## MuseTerm CLI Reference"))

        let topicOutput = try runCLI(scriptURL: fixture.scriptURL, home: fixture.root, args: ["skill", "--topic", "tunnels"])
        XCTAssertTrue(topicOutput.contains("## Session Tunnels"))
        XCTAssertFalse(topicOutput.contains("## Recorded Shortcuts"))

        let helpFull = try runCLI(scriptURL: fixture.scriptURL, home: fixture.root, args: ["help", "--full"])
        XCTAssertEqual(helpFull, skillOutput)

        let helpJSON = try runCLI(scriptURL: fixture.scriptURL, home: fixture.root, args: ["help", "--json"])
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(helpJSON.utf8)) as? [String: Any])
        XCTAssertEqual(parsed["version"] as? String, AppVersion.value)
        XCTAssertNotNil(parsed["skill"] as? String)
        XCTAssertNotNil(parsed["guides"] as? [[String: Any]])
    }

    func testStdioMCPExposesInstructionsSkillAndEnhancedHelp() throws {
        let fixture = try makeCLIFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }

        let messages: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05"]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:]],
            ["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "skill", "arguments": [:] as [String: Any]]],
            ["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "help", "arguments": ["topic": "secrets", "format": "skill"]]],
        ]
        let responses = try runMCPBatch(scriptURL: fixture.scriptURL, home: fixture.root, messages: messages)
        guard responses.count == 4 else { return XCTFail("Expected 4 MCP responses") }

        let initResult = try XCTUnwrap(responses[0]["result"] as? [String: Any])
        let instructions = try XCTUnwrap(initResult["instructions"] as? String)
        XCTAssertTrue(instructions.contains("skill"))

        let listResult = try XCTUnwrap(responses[1]["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(toolNames.contains("help"))
        XCTAssertTrue(toolNames.contains("skill"))

        let skillText = try XCTUnwrap(((responses[2]["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(skillText.contains("name: museterm"))
        XCTAssertTrue(skillText.contains("takeover_tab"))

        let topicText = try XCTUnwrap(((responses[3]["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(topicText.contains("${SECRET:<name>}"))
        XCTAssertFalse(topicText.contains("## Session Tunnels"))
    }

    func testGuidePreservesStaticExamplesAndDoesNotEchoUnknownTopics() throws {
        let fixture = try makeCLIFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let unknown = "not-a-guide-topic"
        let messages: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 1, "method": "tools/call",
             "params": ["name": "help", "arguments": ["topic": "secrets", "format": "json"]]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/call",
             "params": ["name": "skill", "arguments": ["topic": unknown]]],
        ]
        let replies = try runMCPBatch(scriptURL: fixture.scriptURL, home: fixture.root, messages: messages)
        guard replies.count == 2 else { return XCTFail("Expected two MCP responses") }
        let result = try XCTUnwrap(replies[0]["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let guide = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        XCTAssertTrue(try XCTUnwrap(guide["skill"] as? String).contains("${SECRET:<name>}"))
        let error = try XCTUnwrap(replies[1]["error"] as? [String: Any])
        XCTAssertFalse(try XCTUnwrap(error["message"] as? String).contains(unknown))
    }

    func testMobileControlMCPExposesHelpAndSkill() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-mobile-skill-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let scriptURL = root.appendingPathComponent("museterm-control-mcp")
        try Data(MuseTermCLIInstaller.mobileControlScript.utf8).write(to: scriptURL)

        let messages: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2024-11-05"]],
            ["jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": [:]],
            ["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "skill", "arguments": [:] as [String: Any]]],
        ]
        let responses = try runMCPBatch(
            scriptURL: scriptURL,
            home: root,
            messages: messages
        )
        guard responses.count == 3 else { return XCTFail("Expected 3 MCP responses") }

        let listResult = try XCTUnwrap(responses[1]["result"] as? [String: Any])
        let tools = try XCTUnwrap(listResult["tools"] as? [[String: Any]])
        let names = Set(tools.compactMap { $0["name"] as? String })
        XCTAssertTrue(names.contains("help"))
        XCTAssertTrue(names.contains("skill"))

        let skillText = try XCTUnwrap(((responses[2]["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String)
        XCTAssertTrue(skillText.contains("Mobile Control MCP"))
    }

    func testHTTPMCPPrincipalAllowsHelpAndSkillWithoutElevatedPermissions() {
        XCTAssertEqual(MCPToolPermission.required(forAction: "help"), [])
        XCTAssertEqual(MCPToolPermission.required(forAction: "skill"), [])

        let record = MCPTokenRecord(
            id: UUID(),
            name: "Minimal Token",
            digest: String(repeating: "a", count: 64),
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(3600),
            revokedAt: nil,
            transports: [.http],
            permissions: [],
            recordings: MCPRecordingPolicy(),
            policyVersion: 1,
            lastUsedAt: nil
        )
        let principal = MCPPrincipal.token(record)
        XCTAssertFalse(principal.denies(action: "help"))
        XCTAssertFalse(principal.denies(action: "skill"))
        XCTAssertTrue(principal.denies(action: "send_text"))
    }

    // MARK: - Helpers

    private func makeCLIFixture() throws -> (root: URL, scriptURL: URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-skill-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let scriptURL = root.appendingPathComponent("museterm")
        try MuseTermCLIInstaller.install(at: scriptURL)
        return (root, scriptURL)
    }

    // The complete CLI guide and batched MCP responses exceed a pipe buffer.
    // Drain stdout while the child runs. Inherit stderr so it cannot block a second pipe.
    private func completedOutput(_ process: Process, from output: Pipe) throws -> String {
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self)
    }

    private func runCLI(scriptURL: URL, home: URL, args: [String]) throws -> String {
        let process = Process()
        let out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [scriptURL.path] + args
        process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        process.standardOutput = out
        try process.run()
        let stdout = try completedOutput(process, from: out)
        return stdout
    }

    private func runMCPBatch(
        scriptURL: URL,
        home: URL,
        messages: [[String: Any]],
        extraEnv: [String: String] = [:]
    ) throws -> [[String: Any]] {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [scriptURL.path, "mcp"]
        var env = ["HOME": home.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        for (k, v) in extraEnv { env[k] = v }
        process.environment = env
        process.standardInput = input
        process.standardOutput = output
        try process.run()

        for msg in messages {
            let data = try JSONSerialization.data(withJSONObject: msg)
            input.fileHandleForWriting.write(data)
            input.fileHandleForWriting.write(Data([0x0A]))
        }
        try input.fileHandleForWriting.close()
        let raw = try completedOutput(process, from: output)
        return try raw
            .split(separator: "\n")
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { line in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
            }
    }
}
