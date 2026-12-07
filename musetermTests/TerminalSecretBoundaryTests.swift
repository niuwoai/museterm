import Foundation
import LocalAuthentication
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

    func testExpiredAuthorizationCannotReachKeychain() throws {
        let context = LAContext()
        let expired = MuseTermSecretAuthorization(context: context, deadline: ContinuousClock.now - .seconds(1))
        XCTAssertThrowsError(try expired.consume()) { error in
            guard case MuseTermSecretError.expired = error else { return XCTFail("Expected an expired authorization") }
        }
        let grant = MuseTermSecretAuthorization(context: context, deadline: ContinuousClock.now + .seconds(5))
        try grant.consume()
        XCTAssertThrowsError(try grant.consume())
    }

    func testSignedAppCanQueryAnEmptyIsolatedKeychainService() async throws {
        let profile = Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        let requiresProvisionedVault = ProcessInfo.processInfo.environment["MUSETERM_VALIDATE_SIGNED_VAULT"] == "1"
        if !requiresProvisionedVault && !FileManager.default.fileExists(atPath: profile.path) {
            throw XCTSkip("Requires a provisioned signed test host; unsigned and unprovisioned builds cannot use the vault")
        }
        XCTAssertNotNil(MuseTermSecretKeychain.signedAccessGroup)
        let keychain = MuseTermSecretKeychain(service: "im.some.museterm.vault-test.\(UUID().uuidString)")
        let entries = try await keychain.list()
        XCTAssertTrue(entries.isEmpty)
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
