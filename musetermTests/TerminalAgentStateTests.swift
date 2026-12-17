import XCTest
@testable import museterm

@MainActor
final class TerminalAgentStateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func report(_ grant: TerminalAgentGrant, sequence: UInt64 = 1,
                        activity: TerminalAgentActivity = .working,
                        block: TerminalAgentBlockReason? = nil,
                        result: TerminalAgentResult? = nil) -> TerminalAgentReport {
        TerminalAgentReport(instanceID: grant.instanceID, runID: grant.runID, token: grant.token,
            sequence: sequence, activity: activity, blockReason: block, result: result)
    }

    func testBindingStartsUnknownAndNeverTakesInputLease() throws {
        let session = TerminalSession(sequence: 1)
        _ = try session.bindAgent(kind: .codex, now: now)
        XCTAssertEqual(session.agentStatus?.activity, .unknown)
        XCTAssertEqual(session.agentStatus?.reason, .bound)
        XCTAssertNil(session.aiLease)
        XCTAssertFalse(session.aiRequiresTakeover)
    }

    func testMobileBindingPreservesExistingReporterAndItsState() throws {
        let registry = TerminalSessionRegistry()
        let session = TerminalSession(sequence: 1)
        registry.register(session)
        let fields = ["id": UUID().uuidString, "action": TerminalAgentToolService.mobileBindAction,
            "tab": session.id.uuidString, "clientID": TerminalToolAccess.mobileControlClientID, "agentKind": "willdeep"]
        let request = try JSONDecoder().decode(TerminalToolRequest.self, from: JSONEncoder().encode(fields))
        func bind(paired: Bool) -> TerminalToolResponse {
            TerminalAgentToolService.perform(request, registry: registry, snapshotSequence: 1, paired: { paired })
        }

        XCTAssertFalse(TerminalToolAccess.allowsAction(clientID: request.clientID, action: "bind_agent"))
        XCTAssertTrue(TerminalToolAccess.allowsAction(clientID: request.clientID, action: request.action))
        XCTAssertFalse(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.builtInClientID, action: request.action))
        XCTAssertFalse(bind(paired: false).ok)
        XCTAssertNil(session.agentStatus)

        let created = bind(paired: true)
        XCTAssertTrue(created.ok)
        let grant = try XCTUnwrap(created.agentGrant)
        XCTAssertEqual(created.agent?.instanceID, grant.instanceID)
        XCTAssertNil(session.aiLease)
        try session.reportAgent(report(grant, sequence: 4, activity: .idle, result: .completed))
        let snapshot = session.agentStatus
        let cursor = registry.events.cursor
        let rejected = bind(paired: true)
        XCTAssertFalse(rejected.ok)
        XCTAssertEqual(rejected.error, TerminalAgentReportError.alreadyBound.rawValue)
        XCTAssertNil(rejected.agentGrant)
        XCTAssertEqual(session.agentStatus, snapshot)
        XCTAssertEqual(registry.events.cursor, cursor)
        try session.reportAgent(report(grant, sequence: 5))
        XCTAssertEqual(session.agentStatus?.reportSequence, 5)
    }

    func testMobileBindingPreservesObservedAndExitedSnapshots() throws {
        var monitor = TerminalAgentMonitor()
        let runID = UUID()
        monitor.observe(kind: .codex, runID: runID, source: .shellCommand, screen: nil, now: now)
        for activity in [TerminalAgentActivity.unknown, .exited] {
            let snapshot = try XCTUnwrap(monitor.snapshot)
            XCTAssertEqual(snapshot.activity, activity)
            XCTAssertThrowsError(try monitor.bind(kind: .willdeep, onlyIfUnbound: true, now: now)) { error in
                XCTAssertEqual(error as? TerminalAgentReportError, .alreadyBound)
            }
            XCTAssertEqual(monitor.snapshot, snapshot)
            monitor.endObservedRun(runID, now: now)
        }
    }

    func testReportRepresentsQuestionAndCompletionSeparatelyFromIdle() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .claude, now: now)
        try monitor.report(report(grant, activity: .blocked, block: .question), now: now)
        XCTAssertEqual(monitor.snapshot?.blockReason, .question)
        try monitor.report(report(grant, sequence: 2, activity: .idle), now: now)
        XCTAssertNil(monitor.snapshot?.lastResult)
        XCTAssertNil(monitor.snapshot?.blockReason)
        try monitor.report(report(grant, sequence: 3, activity: .idle, result: .completed), now: now)
        XCTAssertEqual(monitor.snapshot?.lastResult, .completed)
    }

    func testOldBindingCannotOverwriteReplacement() throws {
        var monitor = TerminalAgentMonitor()
        let old = try monitor.bind(kind: .codex, now: now)
        let current = try monitor.bind(kind: .claude, now: now)
        XCTAssertThrowsError(try monitor.report(report(old), now: now))
        XCTAssertEqual(monitor.snapshot?.instanceID, current.instanceID)
        try monitor.report(report(current), now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .working)
    }

    func testOutOfOrderAndDuplicateReportsLeaveStateUnchanged() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .codex, now: now)
        try monitor.report(report(grant, sequence: 4), now: now)
        let expected = monitor.snapshot
        for sequence: UInt64 in [4, 3, 0] {
            XCTAssertThrowsError(try monitor.report(report(grant, sequence: sequence, activity: .idle), now: now))
            XCTAssertEqual(monitor.snapshot, expected)
        }
    }

    func testInvalidBlockAndResultCombinationsAreRejected() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .codex, now: now)
        let invalid = [report(grant, activity: .blocked), report(grant, block: .approval),
                       report(grant, result: .completed)]
        for value in invalid {
            XCTAssertThrowsError(try monitor.report(value, now: now))
            XCTAssertEqual(monitor.snapshot?.reportSequence, 0)
        }
    }

    func testExpirationBecomesUnknownAndFreshReportRecovers() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .codex, now: now)
        try monitor.report(report(grant, activity: .blocked, block: .approval), now: now)
        monitor.expire(now: now.addingTimeInterval(119))
        XCTAssertEqual(monitor.snapshot?.activity, .blocked)
        monitor.expire(now: now.addingTimeInterval(120))
        XCTAssertEqual(monitor.snapshot?.activity, .unknown)
        XCTAssertEqual(monitor.snapshot?.reason, .expired)
        XCTAssertNil(monitor.snapshot?.lastResult)
        XCTAssertNil(monitor.snapshot?.blockReason)
        try monitor.report(report(grant, sequence: 2), now: now.addingTimeInterval(121))
        XCTAssertEqual(monitor.snapshot?.activity, .working)
    }

    func testScreenCannotOverrideBoundIntegrationEvenAfterExpiry() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .codex, now: now)
        try monitor.report(report(grant), now: now)
        monitor.expire(now: now.addingTimeInterval(121))
        monitor.observe(kind: .claude, runID: UUID(), source: .foregroundProcess,
                        screen: approval, now: now.addingTimeInterval(122))
        XCTAssertEqual(monitor.snapshot?.kind, .codex)
        XCTAssertEqual(monitor.snapshot?.reason, .expired)
    }

    func testExitRevokesCapabilityAndDoesNotInventSuccessfulResult() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .codex, now: now)
        monitor.exit(now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .exited)
        XCTAssertEqual(monitor.snapshot?.lastResult, .unknown)
        XCTAssertThrowsError(try monitor.report(report(grant), now: now))
        monitor.exit(now: now, close: true)
        XCTAssertThrowsError(try monitor.bind(kind: .codex, now: now))
    }

    func testObservedCommandEndPreventsSameRunResurrection() {
        var monitor = TerminalAgentMonitor()
        let run = UUID()
        monitor.observe(kind: .codex, runID: run, source: .shellCommand, screen: nil, now: now)
        monitor.endObservedRun(run, now: now)
        monitor.observe(kind: .codex, runID: run, source: .foregroundProcess, screen: approval, now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .exited)
        monitor.observe(kind: .codex, runID: UUID(), source: .foregroundProcess, screen: approval, now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .blocked)
    }

    func testUnknownScreenAndLostForegroundNeverBecomeIdle() {
        var monitor = TerminalAgentMonitor()
        monitor.observe(kind: .claude, runID: UUID(), source: .foregroundProcess, screen: "Done!", now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .unknown)
        monitor.foregroundLost(now: now)
        XCTAssertNil(monitor.snapshot, "An observed CLI that leaves the foreground must clear its badge")
        XCTAssertNil(monitor.snapshot?.lastResult)
    }

    func testApprovalRuleRequiresCombinedLiveChoices() {
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .claude, screen: approval).activity, .blocked)
        for screen in ["Do you want to proceed?", "README: Do you want to proceed?\nYes\nNo", "thinking…", "done", "?"] {
            XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .claude, screen: screen).activity, .unknown)
        }
        let oldApproval = approval + String(repeating: "\nordinary output", count: 20)
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .claude, screen: oldApproval).activity, .unknown)
    }

    func testCommandIdentificationRejectsLogsPipelinesAndHelp() {
        XCTAssertEqual(TerminalAgentScreenRules.launchedKind(command: "/usr/local/bin/codex resume"), .codex)
        XCTAssertEqual(TerminalAgentScreenRules.launchedKind(command: "/Users/rocky/.local/bin/agy"), .agy)
        XCTAssertEqual(TerminalAgentScreenRules.launchedKind(command: "agy"), .agy)
        for command in ["echo codex", "cat README.md", "codex --help", "codex --version", "codex | tee log", "claude; echo done", "ssh host codex",
                        "echo agy", "agy --help", "agy --version", "agy | tee log", "agy; echo done", "ssh host agy"] {
            XCTAssertNil(TerminalAgentScreenRules.launchedKind(command: command))
        }
        XCTAssertEqual(TerminalAgentScreenRules.kind(executable: "/Users/rocky/.local/bin/agy"), .agy)
        XCTAssertEqual(TerminalAgentScreenRules.kind(executable: "agy"), .agy)
        XCTAssertNil(TerminalAgentScreenRules.kind(executable: "/usr/bin/agyx"))
        // No screen heuristic is claimed for a newly detected CLI; "done"/"?" stays unknown.
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: "Done! ?").activity, .unknown)
    }

    func testAgyForegroundLossClearsTheBadge() {
        var monitor = TerminalAgentMonitor()
        let runID = UUID()
        monitor.observe(kind: .agy, runID: runID, source: .foregroundProcess, screen: "working…", now: now)
        XCTAssertEqual(monitor.snapshot?.kind, .agy)
        monitor.foregroundLost(now: now)
        XCTAssertNil(monitor.snapshot)
    }

    func testAgyMCPToolApprovalMatchesScreenshotAndVariants() throws {
        let screenshot = """
        museterm/read_screen

        Allow calling this tool?
        > 1. Yes, allow tool call
          2. Yes, and always allow tool 'museterm/read_screen' in this conversation
          3. Yes, and always allow tool 'museterm/read_screen' (Persist to settings.json)
          4. No, deny tool call
          5. No, and always deny tool 'museterm/read_screen' in this conversation
          6. No, and always deny tool 'museterm/read_screen' (Persist to settings.json)

        ↑/↓ Navigate · tab Amend
        """
        func detection(_ screen: String) -> TerminalAgentScreenDetection {
            TerminalAgentScreenRules.detect(kind: .agy, screen: screen)
        }

        let exact = detection(screenshot)
        XCTAssertEqual(exact.activity, .blocked)
        XCTAssertEqual(exact.blockReason, .approval)
        XCTAssertEqual(exact.reason, .screenApproval)

        let differentTool = screenshot.replacingOccurrences(of: "museterm/read_screen", with: "filesystem/write_file")
        XCTAssertEqual(detection(differentTool).blockReason, .approval)

        let rephrasedOptions = """
        screenshot/capture

        Allow calling this tool?
        > 1. Yes, allow this call
          2. Yes, always allow this call in this conversation
          3. Yes, always allow this call (Persist to settings.json)
          4. No, deny this call
          5. No, deny this call in this conversation
        """
        XCTAssertEqual(detection(rephrasedOptions).blockReason, .approval)

        let borderedAndWrapped = """
        │ Allow calling this tool?                                                     │
        │ > 1. Yes, allow tool call                                                     │
        │   2. Yes, and always allow tool 'museterm/read_screen' in this                │
        │      conversation                                                             │
        │   3. Yes, and always allow tool 'museterm/read_screen'                        │
        │      (Persist to settings.json)                                               │
        │   4. No, deny tool call                                                       │
        """
        XCTAssertEqual(detection(borderedAndWrapped).blockReason, .approval)

        let asciiBorder = """
        | Allow calling this tool? |
        | > 1. Yes, allow tool call |
        |   2. Yes, and always allow tool 'museterm/read_screen' in this conversation |
        |   4. No, deny tool call |
        """
        XCTAssertEqual(detection(asciiBorder).blockReason, .approval)

        let movedCursor = """
        Allow calling this tool?
          1. Yes, allow tool call
        > 2. Yes, and always allow tool 'museterm/read_screen' in this conversation
          4. No, deny tool call
        """
        XCTAssertEqual(detection(movedCursor).blockReason, .approval)

        let negatives = [
            "Allow calling this tool?",
            "museterm/read_screen\nAllow calling this tool?\n1. Yes, allow tool call\n4. No, deny tool call",
            "museterm/read_screen\nAllow calling this tool?\n> 1. Yes, allow tool call",
            "museterm/read_screen\nAllow calling this tool?\n> 1. Yes, allow tool call\n> 4. No, deny tool call",
            "museterm/read_screen\nAllow calling this tool?\n> 1. Maybe\n4. No, deny tool call",
            screenshot + String(repeating: "\nordinary output", count: 20),
            "notes\n> 1. Yes, this tool is allowed\n2. No bug here\nordinary log"
        ]
        for screen in negatives {
            XCTAssertEqual(detection(screen).activity, .unknown, screen)
        }
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .willdeep, screen: screenshot).activity, .unknown)
    }

    func testAgyMCPToolApprovalSurvivesTrailingBlankRowsInLiveScreen() {
        var monitor = TerminalAgentMonitor()
        let runID = UUID()
        let screen = """
        Allow calling this tool?
        > 1. Yes, allow tool call
          2. Yes, and always allow tool 'museterm/read_screen' in this conversation
          4. No, deny tool call
        """
        let withBlankRows = screen + "\n\n\n\n\n\n"
        monitor.observe(kind: .agy, runID: runID, source: .foregroundProcess, screen: withBlankRows, now: now)
        XCTAssertEqual(monitor.snapshot?.activity, .blocked)
        XCTAssertEqual(monitor.snapshot?.blockReason, .approval)
    }

    func testSSHRequiresExplicitReportingInsteadOfLocalHeuristics() throws {
        let profile = SSHConnectionProfile(name: "fixture", host: "localhost", user: "fixture")
        let session = TerminalSession(sequence: 1, launchConfiguration: .ssh(profile))
        session.observeAgentLaunch(command: "codex", runID: UUID())
        session.observeAgentForeground(kind: .codex, processRunID: UUID(), screen: approval, now: now)
        XCTAssertNil(session.agentStatus)
        let grant = try session.bindAgent(kind: .codex, now: now)
        try session.reportAgent(report(grant), now: now)
        XCTAssertEqual(session.agentStatus?.activity, .working)
    }

    func testHeartbeatDoesNotFloodSemanticEventsOrLeakCapability() throws {
        let registry = TerminalSessionRegistry()
        let session = TerminalSession(sequence: 1)
        registry.register(session)
        let grant = try session.bindAgent(kind: .codex, now: now)
        try session.reportAgent(report(grant), now: now)
        let count = registry.events.events.count
        try session.reportAgent(report(grant, sequence: 2), now: now.addingTimeInterval(1))
        XCTAssertEqual(registry.events.events.count, count)
        XCTAssertEqual(session.agentStatus?.reportSequence, 2)
        let data = try JSONEncoder().encode(registry.events.events)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(grant.token))
    }

    func testBoundReporterIsRevokedWhenItsKnownCommandEnds() throws {
        let session = TerminalSession(sequence: 1)
        session.startShellIntegratedCommand(command: "codex", historySnapshot: "")
        let grant = try session.bindAgent(kind: .codex)
        try session.reportAgent(report(grant))
        session.finishActiveCommand(exitCode: 0, completionSource: .shellIntegration, historySnapshot: "")
        XCTAssertEqual(session.agentStatus?.activity, .exited)
        XCTAssertThrowsError(try session.reportAgent(report(grant, sequence: 2)))
    }

    func testBindingBeforeLaunchFollowsOnlyTheFirstKnownCommand() throws {
        let session = TerminalSession(sequence: 1)
        let grant = try session.bindAgent(kind: .codex)
        session.startShellIntegratedCommand(command: "codex", historySnapshot: "")
        try session.reportAgent(report(grant))
        session.startShellIntegratedCommand(command: "claude", historySnapshot: "")
        XCTAssertEqual(session.agentStatus?.kind, .claude)
        XCTAssertThrowsError(try session.reportAgent(report(grant, sequence: 2)))
    }

    func testReportedContextAcceptsPunctuatedUnicodeTitlesAndPreservesTitleAcrossHeartbeats() throws {
        let sessionID = UUID()
        let richTitles = [
            "修复 Cmd+W、钥匙串弹窗（1.273.0-rc4）",
            "Debug #89: WillDeep title (TUI), fix?",
            "feat(mobile): push live tabs [v1.273]"
        ]
        for title in richTitles {
            let ctx = TerminalAgentReportedContext(sessionID: sessionID, taskID: "task-1", title: title)
            XCTAssertTrue(ctx.isValid, "Expected valid title: \(title)")
        }

        // Control characters, newlines, and overly long titles remain rejected.
        XCTAssertFalse(TerminalAgentReportedContext(sessionID: sessionID, title: "bad\ntitle").isValid)
        XCTAssertFalse(TerminalAgentReportedContext(sessionID: sessionID, title: "bad\u{1B}[31mtitle").isValid)
        XCTAssertFalse(TerminalAgentReportedContext(sessionID: sessionID, title: "   ").isValid)
        XCTAssertFalse(TerminalAgentReportedContext(sessionID: sessionID, title: String(repeating: "a", count: 257)).isValid)
        // Identifiers stay strict.
        XCTAssertFalse(TerminalAgentReportedContext(sessionID: sessionID, taskID: "bad,id", title: "ok").isValid)

        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .willdeep, now: now)
        let firstTitle = "修复 #89：WillDeep 会话标题（协作增强）"
        var initial = report(grant, sequence: 1, activity: .working)
        initial.context = TerminalAgentReportedContext(sessionID: sessionID, taskID: "t-1", title: firstTitle)
        try monitor.report(initial, now: now)
        XCTAssertEqual(monitor.snapshot?.context?.title, firstTitle)

        // Follow-up heartbeat with same sessionID but nil title preserves previous title.
        var heartbeatSameSession = report(grant, sequence: 2, activity: .idle)
        heartbeatSameSession.context = TerminalAgentReportedContext(sessionID: sessionID, taskID: "t-2", title: nil)
        try monitor.report(heartbeatSameSession, now: now.addingTimeInterval(5))
        XCTAssertEqual(monitor.snapshot?.context?.title, firstTitle)
        XCTAssertEqual(monitor.snapshot?.context?.taskID, "t-2")

        // Follow-up heartbeat with nil context preserves existing context while active.
        let heartbeatNoContext = report(grant, sequence: 3, activity: .working)
        try monitor.report(heartbeatNoContext, now: now.addingTimeInterval(10))
        XCTAssertEqual(monitor.snapshot?.context?.title, firstTitle)

        // Explicit new title replaces old title.
        var renamed = report(grant, sequence: 4, activity: .idle)
        renamed.context = TerminalAgentReportedContext(sessionID: sessionID, taskID: "t-2", title: "新标题：已完成")
        try monitor.report(renamed, now: now.addingTimeInterval(15))
        XCTAssertEqual(monitor.snapshot?.context?.title, "新标题：已完成")
    }

    func testWillDeepSessionTitleLookupReadsAndRefreshesFromLocalSessionFile() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-willdeep-titles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sessionID = UUID()
        let fileURL = dir.appendingPathComponent("\(sessionID.uuidString.lowercased()).json")
        let initialJSON = """
        {
          "version": 1,
          "id": "\(sessionID.uuidString.lowercased())",
          "title": "排查 WillDeep 标题，修复 #89",
          "workspace": "/tmp/museterm",
          "messages": [{"role":"system","content":"\(String(repeating: "x", count: 8000))"}]
        }
        """
        try initialJSON.write(to: fileURL, atomically: true, encoding: .utf8)

        let session = TerminalSession(sequence: 1)
        let grant = try session.bindAgent(kind: .willdeep, now: now)
        var initial = report(grant, sequence: 1, activity: .working)
        initial.context = TerminalAgentReportedContext(sessionID: sessionID, taskID: "t-1", title: nil)
        try session.reportAgent(initial, now: now)

        session.refreshWillDeepSessionTitleIfNeeded(sessionsDirectory: dir)
        XCTAssertEqual(session.agentSessionTitle, "排查 WillDeep 标题，修复 #89")

        // Updating the session file (different size/mtime) updates the resolved title.
        let updatedJSON = """
        {
          "version": 1,
          "id": "\(sessionID.uuidString.lowercased())",
          "title": "已完成：Issue #89 & #90",
          "workspace": "/tmp/museterm",
          "messages": []
        }
        """
        try updatedJSON.write(to: fileURL, atomically: true, encoding: .utf8)
        session.refreshWillDeepSessionTitleIfNeeded(sessionsDirectory: dir)
        XCTAssertEqual(session.agentSessionTitle, "已完成：Issue #89 & #90")

        // Symlinked session files are rejected.
        let symlinkID = UUID()
        let symlinkURL = dir.appendingPathComponent("\(symlinkID.uuidString.lowercased()).json")
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: fileURL)
        XCTAssertNil(WillDeepSessionTitleLookup.title(for: symlinkID, sessionsDirectory: dir))
    }

    @MainActor
    func testExitingRuntimeWillDeepAllowsForegroundAgyToReplaceIconAndIgnoresStaleExitedHeartbeats() {
        let session = TerminalSession(sequence: 1)
        let generation = UUID()
        let controlEpoch = UUID()
        let runID = UUID()
        let activeWillDeep = TerminalAgentSnapshot(
            instanceID: runID,
            runID: runID,
            kind: .willdeep,
            activity: .working,
            blockReason: nil,
            lastResult: nil,
            source: .integration,
            confidence: .high,
            reason: .reported,
            updatedAt: now,
            expiresAt: now.addingTimeInterval(120),
            reportSequence: 1,
            ruleVersion: 1
        )
        let exitedWillDeep = TerminalAgentSnapshot(
            instanceID: runID,
            runID: runID,
            kind: .willdeep,
            activity: .exited,
            blockReason: nil,
            lastResult: .completed,
            source: .integration,
            confidence: .high,
            reason: .processExited,
            updatedAt: now.addingTimeInterval(10),
            expiresAt: nil,
            reportSequence: 2,
            ruleVersion: 1
        )

        func makeRuntimeInfo(revision: UInt64, agent: TerminalAgentSnapshot?) -> TerminalRuntimeSessionInfo {
            TerminalRuntimeSessionInfo(
                id: session.id,
                revision: revision,
                pid: 4242,
                generation: generation,
                controlEpoch: controlEpoch,
                directory: "/tmp",
                running: true,
                exitStatus: nil,
                columns: 80,
                rows: 24,
                outputOffset: 0,
                controlOwner: nil,
                nextInputSequence: 1,
                agent: agent
            )
        }

        // Runtime reports active WillDeep -> runtime owns active agent and blocks local override.
        session.applyRuntimeInfo(makeRuntimeInfo(revision: 1, agent: activeWillDeep))
        XCTAssertTrue(session.runtimeHasActiveAgent)
        XCTAssertEqual(session.agentStatus?.kind, .willdeep)
        XCTAssertEqual(session.sidebarRow.value.agent?.status.kind, .willdeep)

        session.observeAgentForeground(kind: .agy, processRunID: generation, screen: "", now: now.addingTimeInterval(2))
        XCTAssertEqual(session.agentStatus?.kind, .willdeep, "Active runtime WillDeep must not be overridden by foreground polling")

        // WillDeep exits in runtime -> runtimeHasActiveAgent becomes false, foreground agy takes over.
        session.applyRuntimeInfo(makeRuntimeInfo(revision: 2, agent: exitedWillDeep))
        XCTAssertFalse(session.runtimeHasActiveAgent)
        XCTAssertEqual(session.agentStatus?.activity, .exited)

        session.observeAgentForeground(kind: .agy, processRunID: generation, screen: "", now: now.addingTimeInterval(12))
        XCTAssertEqual(session.agentStatus?.kind, .agy)
        XCTAssertNotEqual(session.agentStatus?.activity, .exited)
        XCTAssertEqual(session.sidebarRow.value.agent?.status.kind, .agy)

        // Subsequent runtime heartbeat still carrying the stale exited WillDeep must not revert agy.
        session.applyRuntimeInfo(makeRuntimeInfo(revision: 3, agent: exitedWillDeep))
        XCTAssertEqual(session.agentStatus?.kind, .agy)
        XCTAssertEqual(session.sidebarRow.value.agent?.status.kind, .agy)

        // If a brand-new active WillDeep later binds in the same tab, runtime takes over again.
        let newRunID = UUID()
        let restartedWillDeep = TerminalAgentSnapshot(
            instanceID: newRunID,
            runID: newRunID,
            kind: .willdeep,
            activity: .working,
            blockReason: nil,
            lastResult: nil,
            source: .integration,
            confidence: .high,
            reason: .reported,
            updatedAt: now.addingTimeInterval(20),
            expiresAt: now.addingTimeInterval(140),
            reportSequence: 1,
            ruleVersion: 1
        )
        session.applyRuntimeInfo(makeRuntimeInfo(revision: 4, agent: restartedWillDeep))
        XCTAssertTrue(session.runtimeHasActiveAgent)
        XCTAssertEqual(session.agentStatus?.kind, .willdeep)
        XCTAssertEqual(session.sidebarRow.value.agent?.status.kind, .willdeep)
    }

    private var approval: String { "Do you want to proceed?\n❯ 1. Yes\n2. No, and tell Claude what to do differently" }
}
