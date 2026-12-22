import XCTest
@testable import museterm

final class TerminalSecretTabRunnerTests: XCTestCase {
    override func tearDown() {
        TerminalSecretBoundary.resetDynamicSecretsForTesting()
        super.tearDown()
    }

    func testDynamicRedactionMasksRawEncodedAndFoldedSecretVariants() {
        let secret = "sec_724d9812ab34cd56ef78901234565eec"
        let beforeVersion = TerminalSecretBoundary.dynamicSecretVersion
        TerminalSecretBoundary.registerDynamicSecret(secret)
        XCTAssertGreaterThan(TerminalSecretBoundary.dynamicSecretVersion, beforeVersion)

        // Raw occurrence in terminal echo
        let echoed = "kubectl -n tbcompat patch secret tbcompat-sso -p '{\"stringData\":{\"SSO_CLIENT_SECRET\":\"\(secret)\"}}'"
        let redactedEcho = TerminalSecretBoundary.redact(echoed)
        XCTAssertFalse(redactedEcho.contains(secret))
        XCTAssertTrue(redactedEcho.contains(TerminalSecretBoundary.marker))

        // Base64 occurrence
        let b64 = Data(secret.utf8).base64EncodedString()
        XCTAssertFalse(TerminalSecretBoundary.redact("data: \(b64)").contains(b64))
        XCTAssertTrue(TerminalSecretBoundary.redact("data: \(b64)").contains(TerminalSecretBoundary.marker))

        // Folded across an 80-column terminal line break
        let splitIndex = secret.index(secret.startIndex, offsetBy: 15)
        let folded = "value=" + secret[..<splitIndex] + "\n" + secret[splitIndex...]
        let redactedFolded = TerminalSecretBoundary.redact(folded)
        XCTAssertFalse(redactedFolded.contains(String(secret[..<splitIndex])))
        XCTAssertFalse(redactedFolded.contains(String(secret[splitIndex...])))
        XCTAssertTrue(redactedFolded.contains(TerminalSecretBoundary.marker))
    }

    func testKubectlPatchSecretTemplatePassesValidationWhileSneakedPlaintextFails() throws {
        let ref = "muse-secret-ref:\(UUID().uuidString.lowercased())"
        let cmd = #"kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"}}'"#
        let spec = try TerminalSecretTabCommandSpec(
            command: cmd,
            rawBindings: ["SSO_CLIENT_SECRET": ref],
            rawEncodings: ["SSO_CLIENT_SECRET": "json_string"],
            submit: true,
            purpose: "Update SSO_CLIENT_SECRET on tbcompat-sso"
        )
        XCTAssertEqual(spec.bindings.count, 1)
        XCTAssertEqual(spec.bindings[0].encoding, .jsonString)
        XCTAssertTrue(spec.riskWarnings.isEmpty)

        // Sneaking a real secret alongside a declared slot MUST still be rejected.
        let sneaked = #"kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}","OTHER_SECRET":"real_leaked_value_12345"}}'"#
        XCTAssertThrowsError(
            try TerminalSecretTabCommandSpec(command: sneaked, rawBindings: ["SSO_CLIENT_SECRET": ref])
        ) { error in
            XCTAssertEqual(error as? TerminalSecretTabError, .plaintextRejected)
        }
    }

    func testRequestJSONRejectsPlaintextButAllowsDeclaredSlotsInSecretRunInTab() throws {
        let ref = "muse-secret-ref:\(UUID().uuidString.lowercased())"
        let validPayload: [String: Any] = [
            "id": UUID().uuidString,
            "action": "secret_run_in_tab",
            "tab": UUID().uuidString,
            "secretCommand": #"kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"}}'"#,
            "secretBindings": ["SSO_CLIENT_SECRET": ref],
            "submit": true
        ]
        let validData = try JSONSerialization.data(withJSONObject: validPayload)
        XCTAssertFalse(try TerminalSecretBoundary.rejectsRequestJSON(validData, bytes: nil))

        var leakedPayload = validPayload
        leakedPayload["secretCommand"] = #"kubectl -n tbcompat patch secret tbcompat-sso -p '{"stringData":{"SSO_CLIENT_SECRET":"sec_724d_real_secret"}}'"#
        let leakedData = try JSONSerialization.data(withJSONObject: leakedPayload)
        XCTAssertTrue(try TerminalSecretBoundary.rejectsRequestJSON(leakedData, bytes: nil))
    }

    func testExpansionSupportsEncodingsHistoryHygieneAndBarePrompts() throws {
        let ref = "muse-secret-ref:\(UUID().uuidString.lowercased())"
        let secret = #"p@ss"word'with\slash"#

        let jsonSpec = try TerminalSecretTabCommandSpec(
            command: #"kubectl patch secret s -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO}}"}}'"#,
            rawBindings: ["SSO": ref],
            rawEncodings: ["SSO": "json_string"],
            submit: true
        )
        let jsonExpanded = try jsonSpec.expand(
            secretsBySlot: ["SSO": secret],
            secretNamesBySlot: ["SSO": "SSO_CLIENT_SECRET"]
        )
        let expandedText = String(decoding: jsonExpanded.expandedBytes, as: UTF8.self)
        let redactedText = String(decoding: jsonExpanded.redactedBytes, as: UTF8.self)
        XCTAssertTrue(expandedText.hasPrefix(" kubectl patch secret "))
        XCTAssertTrue(expandedText.hasSuffix("\r"))
        XCTAssertTrue(expandedText.contains(#"p@ss\"word'with\\slash"#))
        XCTAssertFalse(redactedText.contains("p@ss"))
        XCTAssertTrue(redactedText.contains("[REDACTED:SSO_CLIENT_SECRET]"))
        XCTAssertTrue(jsonExpanded.valuesToRedact.contains(secret))

        // Base64 encoding for K8s `.data` field
        let b64Spec = try TerminalSecretTabCommandSpec(
            command: #"kubectl patch secret s -p '{"data":{"SSO_CLIENT_SECRET":"{{SSO}}"}}'"#,
            rawBindings: ["SSO": ref],
            rawEncodings: ["SSO": "base64"],
            submit: true
        )
        let b64Expanded = try b64Spec.expand(
            secretsBySlot: ["SSO": "hello-secret"],
            secretNamesBySlot: ["SSO": "SSO"]
        )
        XCTAssertTrue(String(decoding: b64Expanded.expandedBytes, as: UTF8.self).contains(Data("hello-secret".utf8).base64EncodedString()))

        // Bare interactive prompt should NOT get a leading space prepended.
        let promptSpec = try TerminalSecretTabCommandSpec(
            command: "{{PASS}}",
            rawBindings: ["PASS": ref],
            submit: true
        )
        let promptExpanded = try promptSpec.expand(
            secretsBySlot: ["PASS": "my-pass-123"],
            secretNamesBySlot: ["PASS": "DB_PASS"]
        )
        XCTAssertEqual(String(decoding: promptExpanded.expandedBytes, as: UTF8.self), "my-pass-123\r")
    }

    func testRiskWarningsFlagExfiltrationAndRedirectionCommands() {
        XCTAssertFalse(TerminalSecretTabCommandSpec.riskWarnings(for: "echo {{SECRET}}").isEmpty)
        XCTAssertFalse(TerminalSecretTabCommandSpec.riskWarnings(for: "curl -H 'Authorization: Bearer {{TOK}}' https://example.com").isEmpty)
        XCTAssertFalse(TerminalSecretTabCommandSpec.riskWarnings(for: "printf '%s' '{{SEC}}' > .env").isEmpty)
        XCTAssertTrue(
            TerminalSecretTabCommandSpec.riskWarnings(
                for: #"kubectl -n tbcompat patch secret tbcompat-sso --type=merge -p '{"stringData":{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"}}'"#
            ).isEmpty
        )
    }
}
