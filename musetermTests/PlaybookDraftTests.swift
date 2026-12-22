import XCTest
@testable import museterm

@MainActor
final class PlaybookDraftTests: XCTestCase {
    func testAIHandlesFencesScalarsAndBracesWithoutChangingCommands() throws {
        let text = #"""
        Draft
        ```json
        {"variables":{"min":80,"enabled":false,"unit":"GB"},"steps":[
          {"command":"printf '%s' \"{{min}} }\"","delayMilliseconds":"100","continueOnError":"false"},
          {"command":"df -h","delay_milliseconds":300,"continue_on_error":"true"}]}
        ```
        """#
        let draft = try TerminalAutomationPlaybookAIResponseParser.parse(text)
        XCTAssertEqual(draft.variables, ["min": "80", "enabled": "false", "unit": "GB"])
        XCTAssertEqual(draft.steps[0].command, #"printf '%s' "{{min}} }""#)
        XCTAssertEqual(draft.steps.map(\.delayMilliseconds), [100, 300])
        XCTAssertEqual(draft.steps.map(\.continueOnError), [false, true])
        XCTAssertEqual(draft.steps[0].name, L10n.format("automation.playbook.test.step", 1))
        XCTAssertFalse(draft.title.isEmpty)
        XCTAssertEqual(draft.targets, [.selectedTab])
    }

    func testMarkdownLinkAndExactNumericIdentifiers() throws {
        let response = #"""
        参考 [说明](https://example.test)
        ```json
        {"variables":{"job_id":"9007199254740993"},"steps":["echo {{job_id}}"]}
        ```
        """#
        let draft = try TerminalAutomationPlaybookAIResponseParser.parse(response)
        XCTAssertEqual(draft.renderedCommand(draft.steps[0].command), "echo 9007199254740993")
        for value in ["9007199254740991", "-9007199254740991", "0.125"] {
            let numeric = response.replacingOccurrences(of: "\"9007199254740993\"", with: value)
            XCTAssertEqual(try TerminalAutomationPlaybookAIResponseParser.parse(numeric).variables["job_id"], value)
        }
        for value in ["9007199254740992", "9007199254740993", "-9007199254740993", "1e30"] {
            let numeric = response.replacingOccurrences(of: "\"9007199254740993\"", with: value)
            XCTAssertThrowsError(try TerminalAutomationPlaybookAIResponseParser.parse(numeric)) { error in
                XCTAssertEqual(error as? PlaybookDraftError, .field("variables"))
            }
        }
        XCTAssertThrowsError(try TerminalAutomationPlaybookAIResponseParser.parse(#"[null, {"steps":["pwd"]}]"#))
    }

    func testRegenerationOnlyUpdatesAutomaticTitleAndSummary() {
        var draft = TerminalAutomationPlaybook.blank()
        var metadata = PlaybookGeneratedMetadata(initial: draft)
        let first = TerminalAutomationPlaybook(title: "Disk", summary: "Space")
        let second = TerminalAutomationPlaybook(title: "Network", summary: "Interfaces")
        metadata.apply(first, to: &draft)
        metadata.apply(second, to: &draft)
        XCTAssertEqual(draft.title, second.title)
        XCTAssertEqual(draft.summary, second.summary)
        draft.title = "Manual title"
        metadata.apply(first, to: &draft)
        XCTAssertEqual(draft.title, "Manual title")
        XCTAssertEqual(draft.summary, first.summary)
        draft.summary = "Manual summary"
        metadata.apply(second, to: &draft)
        XCTAssertEqual(draft.title, "Manual title")
        XCTAssertEqual(draft.summary, "Manual summary")
        var existing = TerminalAutomationPlaybook(title: "Saved", summary: "Notes", steps: [.init(command: "pwd")])
        var existingMetadata = PlaybookGeneratedMetadata(initial: existing)
        existingMetadata.apply(first, to: &existing)
        XCTAssertEqual(existing.title, "Saved")
        XCTAssertEqual(existing.summary, "Notes")
        existing.title = ""
        existing.summary = ""
        existingMetadata.apply(second, to: &existing)
        XCTAssertEqual(existing.title, second.title)
        XCTAssertEqual(existing.summary, second.summary)
    }

    func testAIRejectsIncompleteAmbiguousAndMistypedCommands() {
        let cases: [(String, PlaybookDraftError)] = [
            (" ", .empty), (#"{"steps":[{"command":"pwd"}"#, .incomplete),
            (#"{"steps":[{"name":"bad"}]}"#, .field("steps[0].command")),
            (#"{"steps":[{"command":true}]}"#, .field("steps[0].command")),
            (#"{"steps":[{"command":"pwd","delayMilliseconds":-1}]}"#, .field("steps[0].delayMilliseconds")),
            (#"{"steps":[{"command":"pwd","continueOnError":"yes"}]}"#, .field("steps[0].continueOnError")),
            (#"{"steps":["pwd"],"variables":{"a":"line\nb=two"}}"#, .field("variables"))
        ]
        for (text, expected) in cases {
            XCTAssertThrowsError(try TerminalAutomationPlaybookAIResponseParser.parse(text)) { error in
                XCTAssertEqual(error as? PlaybookDraftError, expected)
            }
        }
        for response in [#"{"steps":["pwd"]} {"steps":["date"]}"#, #"[{"steps":["pwd"]}]"#, "plain text",
                         #"{"steps":[{"command":"  "}]}"#, #"{"steps":["\u001b[1m"]}"#] {
            XCTAssertThrowsError(try TerminalAutomationPlaybookAIResponseParser.parse(response))
        }
    }

    func testStreamTerminalEventsRejectTruncationBeforeConsumingContent() throws {
        for event in [#"{"choices":[{"finish_reason":"length"}]}"#, #"{"delta":{"stop_reason":"max_tokens"}}"#,
                      #"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#] {
            XCTAssertThrowsError(try AIExplainClient.checkPlaybookEvent(Data(event.utf8))) { error in
                XCTAssertEqual(error as? PlaybookDraftError, .incomplete)
            }
        }
        XCTAssertThrowsError(try AIExplainClient.checkPlaybookEvent(Data(#"{"error":{"message":"internal"}}"#.utf8)))
        try AIExplainClient.checkPlaybookEvent(Data(#"{"error":null,"choices":[{"finish_reason":"stop"}]}"#.utf8))
        try AIExplainClient.checkPlaybookEvent(Data(#"{"choices":[{"finish_reason":"stop"}]}"#.utf8))
        XCTAssertGreaterThan(AIExplainClient.Output.playbook.anthropicMaxTokens, AIExplainClient.Output.text.anthropicMaxTokens)
    }

    func testProviderStreamsProduceDraftsOffline() async throws {
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [PlaybookStreamFixture.self]
        let session = URLSession(configuration: options)
        defer { session.invalidateAndCancel() }
        for provider: AIProviderKind in [.openAI, .anthropic, .google] {
            let client = AIExplainClient(configuration: .init(provider: provider, providerName: "Fixture",
                model: "test", baseURL: "https://fixture.invalid", apiKey: ""), session: session)
            let response = try await client.stream(systemPrompt: L10n.string("automation.playbook.ai.system_prompt"),
                userPrompt: "Inspect space", output: .playbook) { _ in }
            let draft = try TerminalAutomationPlaybookAIResponseParser.parse(response)
            XCTAssertEqual(draft.title, "检查空间")
            XCTAssertEqual(draft.steps.first?.command, "df -h")
        }
    }

    func testCancelledRequestCannotOverwriteNewResult() async throws {
        let assistant = TerminalAutomationPlaybookAssistant()
        var pending: CheckedContinuation<String, Never>?
        assistant.generate(request: "old") { _ in
            await withCheckedContinuation { pending = $0 }
        }
        for _ in 0..<100 where pending == nil { await Task.yield() }
        let old = try XCTUnwrap(pending)
        assistant.cancel()
        XCTAssertFalse(assistant.isGenerating)
        assistant.generate(request: "new") { _ in #"{"title":"Current","steps":["pwd"]}"# }
        for _ in 0..<100 where assistant.isGenerating { await Task.yield() }
        old.resume(returning: "invalid")
        await Task.yield()
        XCTAssertTrue(assistant.errorMessage.isEmpty)
        XCTAssertEqual(assistant.generatedPlaybook?.title, "Current")
        XCTAssertFalse(assistant.isGenerating)
    }

    func testNumberingAndTargetResolutionNeverSubstituteSelectedTab() throws {
        let first = TerminalAutomationPlaybook.blank()
        let second = TerminalAutomationPlaybook.blank(existingTitles: [first.title])
        XCTAssertNotEqual(second.title, first.title)
        let generated = try TerminalAutomationPlaybookAIResponseParser.parse(#"{"steps":["pwd"]}"#, defaultTitle: second.title)
        XCTAssertEqual(generated.title, second.title)
        XCTAssertEqual(second.targets, [.selectedTab])
        XCTAssertEqual(second.steps.first?.command, "")
        let profile = SSHConnectionProfile(name: "web", host: "example.test")
        var draft = TerminalAutomationPlaybook(title: "Inspect", targets: [.sshProfileName("web")], steps: [.init(command: "pwd")])
        let missing = draft.resolvingTargets(in: [])
        XCTAssertEqual(missing.targets, [.sshProfileName("web")])
        XCTAssertFalse(TerminalAutomationPlaybookRunner.test(missing, sshProfiles: []).isValid)
        draft.targets.append(.sshProfile(profile.id))
        let resolved = draft.resolvingTargets(in: [profile])
        XCTAssertEqual(resolved.targets, [.sshProfile(profile.id)])
        XCTAssertFalse(TerminalAutomationPlaybookRunner.test(resolved, sshProfiles: []).isValid)
        XCTAssertTrue(TerminalAutomationPlaybookRunner.test(resolved, sshProfiles: [profile]).isValid)
    }

    func testOpeningSSHFirstKeepsOriginalSelectionAndDeduplicatesAliases() throws {
        XCTAssertFalse(TerminalRuntimeService.isEnabled)
        let profile = SSHConnectionProfile(name: "Web", host: "web.example.test")
        let draft = TerminalAutomationPlaybook(title: "Check",
            targets: [.sshProfile(profile.id), .selectedTab, .sshProfileName(profile.name)],
            steps: [.init(command: "pwd")])
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let original = try XCTUnwrap(workspace.selectedTab?.id)
        let (targets, failures) = TerminalAutomationPlaybookRunner.openTargets(
            for: draft, in: workspace, sshProfiles: [profile])
        let ssh = try XCTUnwrap(workspace.selectedTab?.id)
        XCTAssertNotEqual(ssh, original)
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(targets.map(\.id), [ssh, original])
        XCTAssertTrue(failures.isEmpty)
    }

    func testMultilineDraftNeedsConfirmationBeforePlayback() throws {
        for source in [PlaybookDraft.Source.assistant, .mcp] {
            let draft = try PlaybookDraft.make(.object([
                "title": .string("Inspect"), "steps": .array([.object(["command": .string("pwd\nmkdir reports")])])
            ]), source: source)
            let report = TerminalAutomationPlaybookRunner.test(draft, sshProfiles: [])
            XCTAssertTrue(report.isValid)
            XCTAssertEqual(report.risks.first?.level, .unknown)
            XCTAssertTrue(report.risks.first?.reasons.contains(.multiCommandSequence) == true)
            XCTAssertTrue(TerminalAutomationPlaybookRunner.requiresConfirmation(
                draft, report: report, sshProfiles: [], selectedTabEnvironment: .development))
        }
        for separator in ["\r", "\r\n", "\u{2028}"] {
            XCTAssertNotEqual(TerminalCommandRiskAnalyzer.profile(for: "pwd\(separator)mkdir reports").level, .readOnly)
        }
        XCTAssertEqual(TerminalCommandRiskAnalyzer.profile(for: "pwd\n").level, .readOnly)
    }

    func testVariableWhitespaceSurvivesReviewAndPlayback() throws {
        let value = " ERROR = "
        var draft = try PlaybookDraft.make(.object([
            "title": .string("Inspect"), "variables": .object(["needle": .string(value)]),
            "steps": .array([.object(["command": .string("grep -F '{{needle}}' app.log")])])
        ]), source: .mcp)
        XCTAssertEqual(draft.variables["needle"], value)
        draft.variables = try TerminalAutomationPlaybookEditor.parseVariables("needle=\(value)\n")
        XCTAssertEqual(draft.normalized.variables["needle"], value)
        let expected = "grep -F ' ERROR = ' app.log"
        XCTAssertEqual(TerminalAutomationPlaybookRunner.test(draft, sshProfiles: []).commands, [expected])
        XCTAssertEqual(try draft.terminalShortcut().events.first?.bytes, Array((expected + "\r").utf8))
        XCTAssertThrowsError(try TerminalAutomationPlaybookEditor.parseVariables("x=one\nx=two"))
    }

    func testVariablePreviewIsSinglePassAndBounded() throws {
        var draft = TerminalAutomationPlaybook(title: "Inspect", variables: ["a": "{{b}}", "b": "text"],
                                               steps: [.init(command: "printf '{{a}} {{ b }}'")])
        let command = draft.steps[0].command
        let rendered = draft.renderedCommand(command)
        XCTAssertEqual(rendered, "printf '{{b}} text'")
        XCTAssertEqual(draft.renderedByteCount(command), rendered.utf8.count)
        draft.variables["b"] = String(repeating: "字", count: 6000)
        XCTAssertThrowsError(try draft.terminalShortcut())
        let preview = TerminalAutomationPlaybookRunner.test(draft, sshProfiles: [])
        XCTAssertFalse(preview.isValid)
        XCTAssertTrue(preview.commands.isEmpty)
    }

    func testMCPRejectsUnknownFieldsWrongTypesAndOversizeDrafts() throws {
        let step: MCPHTTPJSON = .object(["command": .string("pwd")])
        let base: [String: MCPHTTPJSON] = ["title": .string("Test"), "steps": .array([step])]
        let invalid: [[String: MCPHTTPJSON]] = [
            ["id": .string(UUID().uuidString)], ["run": .bool(true)], ["steps": .array([])],
            ["title": .string(String(repeating: "x", count: 81))], ["steps": .array([.string("pwd")])],
            ["steps": .array(Array(repeating: step, count: 65))], ["variables": .object(["a": .number(7)])],
            ["steps": .array([.object(["command": .string("ls"), "delayMilliseconds": .string("5")])])],
            ["steps": .array([.object(["command": .string("ls"), "delayMilliseconds": .number(300001)])])],
            ["targets": .array([])], ["targets": .null], ["targets": .array([.object(["kind": .string("all")])])],
            ["targets": .array([.object(["kind": .string("ssh_profile"), "value": .string("missing")])])],
            ["steps": .array([.object(["command": .string(String(repeating: "x", count: 16385))])])],
            ["variables": .object(["x": .string(String(repeating: "a", count: 9000))]),
             "steps": .array([.object(["command": .string("{{x}}{{x}}")])])],
            ["variables": .object(["x": .string("{{x}}{{x}}")])]
        ]
        for change in invalid {
            let json = MCPHTTPJSON.object(base.merging(change) { _, new in new })
            XCTAssertThrowsError(try PlaybookDraft.make(json, source: .mcp))
        }
        XCTAssertEqual(try PlaybookDraft.make(.object(base), source: .mcp).targets, [.selectedTab])
    }

    func testSummaryParserCleansFormattingAndRejectsUnsafeResponses() throws {
        XCTAssertEqual(
            try TerminalAutomationPlaybookSummaryParser.parse("  “检查磁盘空间并列出使用率超过 80% 的挂载点。” \n "),
            "检查磁盘空间并列出使用率超过 80% 的挂载点。"
        )
        XCTAssertEqual(
            try TerminalAutomationPlaybookSummaryParser.parse("```text\nInspect service status\nand tail recent logs.\n```"),
            "Inspect service status and tail recent logs."
        )
        XCTAssertThrowsError(try TerminalAutomationPlaybookSummaryParser.parse("   \n  ")) { error in
            XCTAssertEqual(error as? PlaybookDraftError, .empty)
        }
        XCTAssertThrowsError(try TerminalAutomationPlaybookSummaryParser.parse("Use key sk-1234567890abcdef1234567890")) { error in
            XCTAssertEqual(error as? PlaybookDraftError, .sensitive)
        }
    }

    func testPlaybookAssistantGeneratesSummaryFromStepsAndSwitchesModels() async throws {
        let suite = "PlaybookAssistantTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.aiProvider = .ollama
        preferences.aiModel = "qwen2.5"

        let assistant = TerminalAutomationPlaybookAssistant()
        assistant.configureModel(preferences: preferences) { provider, _, _ in
            switch provider {
            case .ollama: return ["llama3.1", "qwen2.5"]
            case .magpie: return ["magpie-pro", "magpie-fast"]
            default: return []
            }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(assistant.modelChoice, AICommandModelChoice(provider: .ollama, model: "qwen2.5"))
        XCTAssertEqual(assistant.discoveredModels, ["llama3.1", "qwen2.5"])

        assistant.selectModel("llama3.1")
        XCTAssertEqual(assistant.modelChoice.model, "llama3.1")

        assistant.selectProvider(.magpie, preferences: preferences) { provider, _, _ in
            provider == .magpie ? ["magpie-pro", "magpie-fast"] : []
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(assistant.modelChoice, AICommandModelChoice(provider: .magpie, model: "magpie-pro"))

        assistant.selectProvider(.ollama, preferences: preferences) { _, _, _ in ["llama3.1", "qwen2.5"] }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(assistant.modelChoice, AICommandModelChoice(provider: .ollama, model: "llama3.1"))

        // Empty steps should report an error instead of invoking AI.
        assistant.generateSummary(title: "空剧本", steps: [.init(command: "   ")], variables: [:]) { _ in
            XCTFail("Should not invoke AI without step commands")
            return ""
        }
        XCTAssertFalse(assistant.errorMessage.isEmpty)

        // Valid steps should include commands in prompt and publish distinct summary events even for identical output.
        var capturedPrompts: [String] = []
        let steps = [
            TerminalAutomationPlaybookStep(name: "检查磁盘", command: "df -h '{{mount}}'"),
            TerminalAutomationPlaybookStep(name: "", command: "du -sh /var/log")
        ]
        assistant.generateSummary(title: "磁盘巡检", steps: steps, variables: ["mount": "/home"]) { prompt in
            capturedPrompts.append(prompt)
            return "\"检查目标主机 /home 磁盘空间及日志目录大小。\""
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let firstSummary = try XCTUnwrap(assistant.generatedSummary)
        XCTAssertEqual(firstSummary.text, "检查目标主机 /home 磁盘空间及日志目录大小。")
        XCTAssertTrue(capturedPrompts.first?.contains("df -h '{{mount}}'") == true)
        XCTAssertTrue(capturedPrompts.first?.contains("mount=/home") == true)

        assistant.generateSummary(title: "磁盘巡检", steps: steps, variables: ["mount": "/home"]) { _ in
            "检查目标主机 /home 磁盘空间及日志目录大小。"
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let secondSummary = try XCTUnwrap(assistant.generatedSummary)
        XCTAssertEqual(secondSummary.text, firstSummary.text)
        XCTAssertNotEqual(secondSummary.id, firstSummary.id)
    }
}

private final class PlaybookStreamFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for fragment in [#"{"title":"检查空间","steps":["#, #"{"command":"df -h"}]}"#] {
                let event: [String: Any]
                if url.path.hasSuffix("/v1/messages") {
                    event = ["type": "content_block_delta", "delta": ["text": fragment]]
                } else if url.path.hasSuffix(":streamGenerateContent") {
                    event = ["candidates": [["content": ["parts": [["text": fragment]]]]]]
                } else {
                    event = ["error": NSNull(), "choices": [["delta": ["content": fragment]]]]
                }
                let data = try JSONSerialization.data(withJSONObject: event)
                client?.urlProtocol(self, didLoad: Data("data: ".utf8) + data + Data("\n\n".utf8))
            }
            client?.urlProtocol(self, didLoad: Data("data: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
