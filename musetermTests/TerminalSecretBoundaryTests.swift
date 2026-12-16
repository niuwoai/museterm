import Foundation
import XCTest
@testable import museterm

final class TerminalSecretBoundaryTests: XCTestCase {
    private let fixtureValue = "sk-museterm-" + String(repeating: "a", count: 43)

    func testGeneratedFormatUsesFixedLengthAndDistinctRandomValues() throws {
        let first = try MuseTermSecretFormat.value(nil)
        let second = try MuseTermSecretFormat.value(nil)
        XCTAssertEqual(first.count, MuseTermSecretFormat.prefix.utf8.count + 43)
        XCTAssertTrue(String(decoding: first, as: UTF8.self).hasPrefix(MuseTermSecretFormat.prefix))
        XCTAssertFalse(first == second)
    }

    func testNamesCannotContainRecognizableValuesOrControlCharacters() throws {
        XCTAssertEqual(try MuseTermSecretFormat.name(" 测试服务 "), "测试服务")
        XCTAssertThrowsError(try MuseTermSecretFormat.name("service\nextra"))
        XCTAssertThrowsError(try MuseTermSecretFormat.name(fixtureValue))
        XCTAssertThrowsError(try MuseTermSecretFormat.value(""))
    }

    func testAuthorizationIsShortLivedAndSingleUse() throws {
        let expired = MuseTermSecretAuthorization(deadline: ContinuousClock.now - .seconds(1))
        XCTAssertThrowsError(try expired.consume()) { error in
            guard case MuseTermSecretError.expired = error else { return XCTFail("Expected an expired authorization") }
        }
        let grant = MuseTermSecretAuthorization(deadline: ContinuousClock.now + .seconds(5))
        try grant.consume()
        XCTAssertThrowsError(try grant.consume()) { error in
            guard case MuseTermSecretError.denied = error else { return XCTFail("Expected a used authorization to be denied") }
        }
    }

    func testProjectionRedactsFoldedAndIncompleteManagedValuesBeforeTruncation() {
        let folded = [fixtureValue.prefix(6), fixtureValue.dropFirst(6).prefix(12), fixtureValue.dropFirst(18)]
            .joined(separator: "\n")
        let projected = TerminalSecretBoundary.redact("before\n\(folded)\nafter")
        XCTAssertEqual(projected, "before\n[REDACTED]\nafter")
        XCTAssertEqual(TerminalSecretBoundary.redact(String(fixtureValue.prefix(16))), "[REDACTED]")
        XCTAssertEqual(TerminalSecretBoundary.redact(#"{"password":"fixture value with spaces"}"#),
                       #"{"password":"[REDACTED]"}"#)
        XCTAssertEqual(String(TerminalSecretBoundary.redact("\(fixtureValue)done").suffix(4)), "done")
    }

    func testJSONProjectionPreservesResponseTypesAndReferences() throws {
        let reference = MuseTermSecretEntry(id: UUID(), name: "Sample").reference
        let object: [String: Any] = ["ok": true, "commandCount": 2, "reference": reference,
            "items": [["output": "result='\(fixtureValue)'", "status": 0]]]
        let data = try TerminalSecretBoundary.redactJSON(JSONSerialization.data(withJSONObject: object))
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(result["ok"] as? Bool, true)
        XCTAssertEqual(result["commandCount"] as? Int, 2)
        XCTAssertEqual(result["reference"] as? String, reference)
        XCTAssertEqual((result["items"] as? [[String: Any]])?.first?["output"] as? String, "result='[REDACTED]'")
    }

    func testFastPathRedactionMatchesAllSecretPatternsWithoutFalseNegatives() {
        let cases: [(String, String)] = [
            ("muse_secret_abc123", "[REDACTED]"),
            ("MUSE_SECRET_XYZ", "[REDACTED]"),
            ("SK-\nMUSETERM-abcdef123456", "[REDACTED]"),
            ("-----BEGIN RSA PRIVATE KEY-----\nabc\n-----END RSA PRIVATE KEY-----", "[REDACTED]"),
            ("Authorization: Bearer secret-bearer-token-123", "Authorization: Bearer [REDACTED]"),
            ("API_KEY=plain123", "API_KEY=[REDACTED]"),
            ("cmd --password=mysecret", "cmd --password=[REDACTED]"),
            ("https://alice:topsecret@example.com/path", "https://alice:[REDACTED]@example.com/path"),
            ("AKIA1234567890ABCDEF", "[REDACTED]"),
            ("ASIA1234567890ABCDEF", "[REDACTED]"),
            ("ghp_" + String(repeating: "a", count: 24), "[REDACTED]"),
            ("github_pat_" + String(repeating: "b", count: 24), "[REDACTED]"),
            ("sk-" + String(repeating: "c", count: 24), "[REDACTED]"),
            ("sk_live_" + String(repeating: "d", count: 20), "[REDACTED]"),
            ("rk_test_" + String(repeating: "e", count: 20), "[REDACTED]"),
            ("AIza" + String(repeating: "f", count: 35), "[REDACTED]"),
            ("npm_" + String(repeating: "g", count: 36), "[REDACTED]"),
            ("XOXB-" + String(repeating: "h", count: 22), "[REDACTED]"),
            ("eyJ" + String(repeating: "a", count: 12) + "." + String(repeating: "b", count: 12) + "." + String(repeating: "c", count: 12), "[REDACTED]")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(TerminalSecretBoundary.redact(input), expected, "Failed redaction for \(input)")
        }
        let benign = "ordinary terminal output 12345 /Users/rocky/Sites/museterm fish idle"
        XCTAssertEqual(TerminalSecretBoundary.redact(benign), benign)
    }

    func testLargeTextSpanRedactionMatchesAllPatternsAndBoundaryCases() {
        let filler = String(
            repeating: "tokenhub: \"ok\" sortedKeys: 'v' Tests passed: true task-12345 disk-0 https://example.com/a user@host\n",
            count: 80
        )
        XCTAssertGreaterThan(filler.utf8.count, 4_096)
        XCTAssertEqual(TerminalSecretBoundary.redact(filler), filler)

        let foldedManaged = [
            fixtureValue.prefix(6),
            fixtureValue.dropFirst(6).prefix(12),
            fixtureValue.dropFirst(18)
        ].joined(separator: "\n")

        let largeWithSecrets = [
            filler,
            #"{"access_token":"secret access value"}"#,
            #"refresh_token: 'secret refresh value'"#,
            "token:\n  \"multiline quoted value\"",
            "Authorization:\n  Bearer bearer-secret-123",
            "cmd --password=\"flag secret value\"",
            "https://alice:urlpass@example.com/repo",
            "-----BEGIN PRIVATE KEY-----\nabcdef\n-----END PRIVATE KEY-----",
            foldedManaged,
            "AKIA1234567890ABCDEF",
            "ghp_" + String(repeating: "a", count: 24),
            "sk-" + String(repeating: "c", count: 24),
            filler,
            "token=\"unclosed-mid\nnext benign line",
            "access_token=\"unclosed mid\nstill benign",
            filler,
            "token=\"unclosed-at-eof"
        ].joined(separator: "\n")

        let redacted = TerminalSecretBoundary.redact(largeWithSecrets)
        XCTAssertTrue(redacted.contains(#"{"access_token":"[REDACTED]"}"#))
        XCTAssertTrue(redacted.contains(#"refresh_token: '[REDACTED]'"#))
        XCTAssertTrue(redacted.contains("token:\n  [REDACTED]"))
        XCTAssertTrue(redacted.contains("Authorization:\n  Bearer [REDACTED]"))
        XCTAssertTrue(redacted.contains("cmd --password=[REDACTED]"))
        XCTAssertTrue(redacted.contains("https://alice:[REDACTED]@example.com/repo"))
        XCTAssertFalse(redacted.contains("BEGIN PRIVATE KEY"))
        XCTAssertFalse(redacted.contains(MuseTermSecretFormat.prefix))
        XCTAssertFalse(redacted.contains("AKIA1234567890ABCDEF"))
        XCTAssertFalse(redacted.contains("ghp_" + String(repeating: "a", count: 24)))
        XCTAssertFalse(redacted.contains("sk-" + String(repeating: "c", count: 24)))
        // Unclosed quote mid-string: quotedAssignment does not match across newline; RunbookSensitiveRedactor
        // still redacts the token=... single-token value, leaving the next line untouched.
        XCTAssertTrue(redacted.contains("token=[REDACTED]\nnext benign line"))
        XCTAssertTrue(redacted.contains("access_token=\"unclosed mid\nstill benign"))
        // Unclosed quote at EOF is redacted cleanly without corrupting trailing text.
        XCTAssertTrue(redacted.hasSuffix("token=[REDACTED]"))
    }

    func testRedactJSONSkipKeysPreservesPreRedactedFieldsWhileRedactingOthers() throws {
        let object: [String: Any] = [
            "screen": "already-clean-\(fixtureValue)",
            "history": "already-clean-history",
            "title": "token=\(fixtureValue)",
            "commandBlocks": [["command": "export API_KEY=supersecret"]]
        ]
        let raw = try JSONSerialization.data(withJSONObject: object)
        let data = try TerminalSecretBoundary.redactJSON(raw, skipKeys: ["screen", "history"])
        let result = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(result["screen"] as? String, "already-clean-\(fixtureValue)")
        XCTAssertEqual(result["history"] as? String, "already-clean-history")
        XCTAssertEqual(result["title"] as? String, "token=[REDACTED]")
        XCTAssertEqual((result["commandBlocks"] as? [[String: Any]])?.first?["command"] as? String, "export API_KEY=[REDACTED]")
    }

    func testAppRejectsRawBytesAndNestedTextRatherThanRewritingCommands() throws {
        let benign = try JSONSerialization.data(withJSONObject: ["text": "pwd", "authToken": fixtureValue])
        XCTAssertFalse(try TerminalSecretBoundary.rejectsRequestJSON(benign, bytes: nil))
        XCTAssertTrue(try TerminalSecretBoundary.rejectsRequestJSON(benign, bytes: Array(fixtureValue.utf8)))
        let nested = try JSONSerialization.data(withJSONObject: ["steps": [["text": fixtureValue]]])
        XCTAssertTrue(try TerminalSecretBoundary.rejectsRequestJSON(nested, bytes: nil))
    }

    @MainActor
    func testCLIAndMCPDoNotPublishSyntheticValueFromLegacySnapshot() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let state: [String: Any] = ["tabs": [["id": UUID().uuidString, "index": 1, "isSelected": true,
            "screen": "before \(fixtureValue)", "history": "before\ntoken=\(fixtureValue)"]]]
        try JSONSerialization.data(withJSONObject: state).write(to: fixture.tools.appendingPathComponent("state.json"))

        let screen = try run(fixture, ["screen"])
        XCTAssertEqual(screen.exit, 0)
        XCTAssertTrue(screen.output.contains("before [REDACTED]"))
        XCTAssertFalse(screen.output.contains(MuseTermSecretFormat.prefix))

        let call: [String: Any] = ["jsonrpc": "2.0", "id": 4, "method": "tools/call",
            "params": ["name": "read_history", "arguments": ["metadata": true]]]
        let message = try JSONSerialization.data(withJSONObject: call)
        let result = try run(fixture, ["mcp"], stdin: message + Data([0x0A]))
        XCTAssertEqual(result.exit, 0)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(result.output.utf8)) as? [String: Any])
        let body = try XCTUnwrap(frame["result"] as? [String: Any])
        let content = try XCTUnwrap((body["content"] as? [[String: String]])?.first?["text"])
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        XCTAssertEqual(payload["text"] as? String, "before\ntoken=[REDACTED]")
        XCTAssertFalse(result.output.contains(MuseTermSecretFormat.prefix))

        let truncated = try run(fixture, ["history", "--chars", "10"])
        XCTAssertEqual(truncated.output.trimmingCharacters(in: .newlines), "[REDACTED]")
    }

    @MainActor
    func testCLIRejectsSecretBeforeCreatingRequestFile() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let result = try run(fixture, ["input", "--timeout", "0.5", fixtureValue])
        XCTAssertNotEqual(result.exit, 0)
        XCTAssertTrue(result.error.contains(TerminalSecretBoundary.rejectionCode))
        XCTAssertFalse(result.error.contains(MuseTermSecretFormat.prefix))
        let requests = fixture.tools.appendingPathComponent("requests")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: requests.path), [])
    }

    @MainActor
    func testRubySecretBridgeContractWithGeneratedCLI() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let harness = repository.appendingPathComponent("scripts/test/museterm_secret_bridge_test.rb")
        let result = try run(fixture, [fixture.script.path, fixture.root.path], launcher: harness, timeout: 55)
        XCTAssertEqual(result.exit, 0, result.error + result.output)
        for filename in ["secret-bridge.json", "secret-bridge.md"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent(filename).path))
        }
    }

    private struct Fixture { let root: URL; let tools: URL; let script: URL }

    @MainActor
    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("museterm-secret-test-\(UUID())")
        let tools = root.appendingPathComponent("Library/Application Support/MuseTerm/Tools")
        try FileManager.default.createDirectory(at: tools, withIntermediateDirectories: true)
        let script = root.appendingPathComponent("museterm.rb")
        try MuseTermCLIInstaller.script.write(to: script, atomically: true, encoding: .utf8)
        let fakeBin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: fakeBin, withIntermediateDirectories: true)
        let fakeSecurity = fakeBin.appendingPathComponent("security")
        try "#!/bin/sh\nexit 1\n".write(to: fakeSecurity, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fakeSecurity.path)
        return Fixture(root: root, tools: tools, script: script)
    }

    private func run(_ fixture: Fixture, _ arguments: [String], stdin: Data = Data(),
                     launcher: URL? = nil, timeout: TimeInterval = 8) throws -> (exit: Int32, output: String, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [(launcher ?? fixture.script).path] + arguments
        process.environment = ["HOME": fixture.root.path, "PATH": "\(fixture.root.path)/bin:/usr/bin:/bin"]
        let input = Pipe()
        let outputURL = fixture.root.appendingPathComponent("stdout-\(UUID())")
        let errorURL = fixture.root.appendingPathComponent("stderr-\(UUID())")
        try Data().write(to: outputURL, options: .withoutOverwriting)
        try Data().write(to: errorURL, options: .withoutOverwriting)
        let output = try FileHandle(forWritingTo: outputURL)
        let errors = try FileHandle(forWritingTo: errorURL)
        defer { try? output.close(); try? errors.close() }
        let didExit = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in didExit.signal() }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try input.fileHandleForWriting.write(contentsOf: stdin)
        try input.fileHandleForWriting.close()
        guard didExit.wait(timeout: .now() + timeout) == .success else { throw CocoaError(.fileReadUnknown) }
        return (process.terminationStatus,
                String(decoding: try Data(contentsOf: outputURL), as: UTF8.self),
                String(decoding: try Data(contentsOf: errorURL), as: UTF8.self))
    }
}
