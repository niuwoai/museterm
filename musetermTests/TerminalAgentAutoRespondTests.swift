import XCTest
@testable import museterm

final class TerminalAgentAutoRespondTests: XCTestCase {
    func testParseAgyCommandApprovalSubjectAndChoice() throws {
        let sample = try XCTUnwrap(TerminalAgentScreenRules.agyApprovalReferenceSamples.first)
        let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: sample))
        XCTAssertEqual(prompt.kind, .command)
        XCTAssertTrue(prompt.selectedIsAffirmative)
        XCTAssertEqual(prompt.selectedNumber, 1)
        XCTAssertTrue(prompt.subject.contains("git worktree"), prompt.subject)
    }

    func testParseAgyToolApprovalSubjectAndChoice() throws {
        let sample = try XCTUnwrap(TerminalAgentScreenRules.agyApprovalReferenceSamples.dropFirst().first)
        let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: sample))
        XCTAssertEqual(prompt.kind, .tool)
        XCTAssertTrue(prompt.selectedIsAffirmative)
        XCTAssertEqual(prompt.selectedNumber, 1)
        XCTAssertEqual(prompt.subject, "museterm/read_screen")
    }

    @MainActor
    func testParseAndAutoRespondAgyFileEditAndCreateFilePrompts() throws {
        let editScreen = """
        Pending edit
        ───────────────────────────────────────────────────────────────────────
        /tmp/example/references/storyboard_and_qa.md  +3 -1
          1   ## 3. Common macOS / Pipeline Issues & Fixes
          4 - | --- | --- | --- |
          5 + | Avoid running rm -rf blindly in build scripts |

        Accept this file edit?
        > 1. Yes, accept this change
          2. No, reject this change
        """
        let editDetection = TerminalAgentScreenRules.detect(kind: .agy, screen: editScreen)
        XCTAssertEqual(editDetection.activity, .blocked)
        XCTAssertEqual(editDetection.blockReason, .approval)

        let editPrompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: editScreen))
        XCTAssertEqual(editPrompt.kind, .file)
        XCTAssertEqual(
            editPrompt.subject,
            "/tmp/example/references/storyboard_and_qa.md"
        )
        XCTAssertTrue(editPrompt.selectedIsAffirmative)
        XCTAssertEqual(editPrompt.selectedNumber, 1)
        XCTAssertNil(
            TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: editPrompt,
                customDangerousCommandRules: "",
                customDeniedTools: ""
            )
        )

        let preferences = TerminalPreferences()
        preferences.agentAutoRespondEnabled = true
        let session = TerminalSession(sequence: 10, launchConfiguration: .localShell())
        let editAction = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: UUID(),
            screen: editScreen,
            detection: editDetection,
            preferences: preferences
        )
        guard case .send(let choice, let sentPrompt, _, _) = editAction else {
            return XCTFail("expected send for agy file edit approval, got \(editAction)")
        }
        XCTAssertEqual(choice, 1)
        XCTAssertEqual(sentPrompt.kind, .file)

        let createScreen = """
        Create file: /tmp/demo/new_notes.md (new file)
          1 + # Notes
          2 + Hello

        Create this file?
        > 1. Yes, create file
          2. No, cancel
        """
        let createDetection = TerminalAgentScreenRules.detect(kind: .agy, screen: createScreen)
        XCTAssertEqual(createDetection.blockReason, .approval)
        let createPrompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: createScreen))
        XCTAssertEqual(createPrompt.kind, .file)
        XCTAssertEqual(createPrompt.subject, "/tmp/demo/new_notes.md")
        XCTAssertEqual(createPrompt.selectedNumber, 1)

        let tallDiffLines = (1...20).map { "  \($0) + line \($0)" }.joined(separator: "\n")
        let tallDiffScreen = """
        \(tallDiffLines)
        Accept this file edit?
        > 1. Yes, accept this change
          2. No, reject this change
        """
        let tallPrompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: tallDiffScreen))
        XCTAssertEqual(tallPrompt.kind, .file)
        XCTAssertEqual(tallPrompt.subject, "Accept this file edit?")
        XCTAssertEqual(tallPrompt.selectedNumber, 1)
    }

    func testCommandMenuCannotInheritFileOrToolPolicy() throws {
        for stale in ["Accept this file edit?", "Allow calling this tool?"] {
            let screen = """
            \(stale)
            Requesting permission for:
              release_mac_apps --help
            Run this command?
            > 1. Yes, run command
              2. No, cancel
            """
            XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: screen).blockReason, .approval)
            let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: screen))
            XCTAssertEqual(prompt.kind, .command)
            XCTAssertEqual(prompt.subject, "release_mac_apps --help")
            XCTAssertEqual(TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: prompt, customDangerousCommandRules: "", customDeniedTools: ""
            ), "builtin_denylist")
        }
    }

    func testFileMenuUsesItsOwnTitleAfterNumberedDiffAndOlderToolPrompt() throws {
        let screen = """
        Allow calling this tool?
        Pending edit
        /tmp/example.md +3 -1
        1. A numbered list, not a choice
        2. Another example
        Accept this file edit?
        > 1. Yes, accept this change
          2. No, reject this change
        """
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: screen).blockReason, .approval)
        let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: screen))
        XCTAssertEqual(prompt.kind, .file)
        XCTAssertEqual(prompt.subject, "/tmp/example.md")
    }

    func testOrdinaryQuestionsDeletionAndConflictingMenusStayManual() {
        let questions = [
            "Would you like a new file format for reports?",
            "Choosing a color\nWould you accept an alternative?",
            "Accept this change?", "Accept this file deletion?", "Delete this file?", "接受此文件删除？",
            "Pending deletion\n/tmp/demo.md\nAccept this file?",
            "Accept this file edit?\nPick a language?"
        ]
        let screens = questions.map { $0 + "\n> 1. Yes\n2. No" } + [
            "Accept this file edit?\n> 1. Yes, run command\n2. No, cancel",
            "Accept this file?\n> 1. Yes, delete file\n2. No",
            "Accept this file edit?\n> 1. Yes\nOther question?\n2. No",
            "Accept this file edit?\n> 1. Yes\n> 2. No"
        ]
        for screen in screens {
            XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: screen).activity, .unknown, screen)
            XCTAssertNil(TerminalAgentScreenRules.parseApprovalPrompt(screen: screen), screen)
        }
    }

    func testLocalizedAndBorderedFileMenus() throws {
        let menus = [
            "文件：/tmp/demo.md\n允许编辑此文件？\n> 1. 是，编辑\n2. 否",
            "接受此文件修改？\n> 1. 接受此修改\n2. 拒绝此修改",
            "允许创建此文件？\n> 1. 是，创建文件\n2. 否",
            "│ Create file: /tmp/a.md (new file) │\n│ Create this file? │\n│ > 1. Yes, create file │\n│ 2. No, cancel │",
            "/tmp/demo.md +3 -1\nAccept this change?\n> 1. Yes\n2. No"
        ]
        for screen in menus {
            XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: screen).blockReason, .approval, screen)
            let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: screen), screen)
            XCTAssertEqual(prompt.kind, .file)
            XCTAssertTrue(prompt.selectedIsAffirmative)
        }
    }

    @MainActor
    func testFileRecheckComparesVisibleDiffHeaderAndChoiceWhenPathScrolledAway() throws {
        let lines = (1...20).map { "\($0) + value" }.joined(separator: "\n")
        let screen = "/tmp/a.md\n\(lines)\n1. Example\nAccept this file edit?\n> 1. Yes, accept this change\n2. No"
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: screen).blockReason, .approval)
        let prompt = try XCTUnwrap(TerminalAgentScreenRules.parseApprovalPrompt(screen: screen))
        XCTAssertEqual(prompt.subject, "Accept this file edit?")
        let coordinator = TerminalAgentAutoRespondCoordinator.shared
        XCTAssertTrue(coordinator.confirmStillSendable(kind: .agy, liveScreen: screen, prompt: prompt))
        for (old, new) in [("value", "different"), ("Yes, accept this change", "Yes"), ("file edit?", "new file?")] {
            let next = screen.replacingOccurrences(of: old, with: new)
            XCTAssertFalse(coordinator.confirmStillSendable(kind: .agy, liveScreen: next, prompt: prompt))
        }
    }

    func testHostDenylistSkipsReleaseAndForcePush() {
        let release = TerminalAgentApprovalPrompt(
            kind: .command,
            subject: "ruby /Users/rocky/Sites/new83d/scripts/release_mac_apps.rb --only musemate",
            selectedNumber: 1,
            selectedLabel: "Yes, run command",
            selectedIsAffirmative: true
        )
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: release,
                customDangerousCommandRules: "",
                customDeniedTools: ""
            ),
            "builtin_denylist"
        )

        let forcePush = TerminalAgentApprovalPrompt(
            kind: .command,
            subject: "git push --force origin main",
            selectedNumber: 1,
            selectedLabel: "Yes, run command",
            selectedIsAffirmative: true
        )
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: forcePush,
                customDangerousCommandRules: "",
                customDeniedTools: ""
            ),
            "builtin_denylist"
        )
    }

    func testHostAllowsOrdinaryGitWorktreeAndDeniesConfiguredTool() {
        let worktree = TerminalAgentApprovalPrompt(
            kind: .command,
            subject: "git worktree add -b feat/demo .worktrees/feat-demo origin/develop",
            selectedNumber: 1,
            selectedLabel: "Yes, run command",
            selectedIsAffirmative: true
        )
        XCTAssertNil(
            TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: worktree,
                customDangerousCommandRules: "",
                customDeniedTools: ""
            )
        )

        let secretTool = TerminalAgentApprovalPrompt(
            kind: .tool,
            subject: "museterm/secret_use",
            selectedNumber: 1,
            selectedLabel: "Yes, allow tool call",
            selectedIsAffirmative: true
        )
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.hostDenyReason(
                prompt: secretTool,
                customDangerousCommandRules: "",
                customDeniedTools: ["secret_", "museterm/secret_"].joined(separator: "\n")
            ),
            "denied_tool"
        )
    }

    @MainActor
    func testEvaluateIgnoresWhenMasterSwitchOff() {
        let preferences = TerminalPreferences()
        preferences.agentAutoRespondEnabled = false
        let session = TerminalSession(sequence: 1, launchConfiguration: .localShell())
        let sample = TerminalAgentScreenRules.agyApprovalReferenceSamples[0]
        let detection = TerminalAgentScreenRules.detect(kind: .agy, screen: sample)
        let action = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: UUID(),
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .ignore(let reason) = action else {
            return XCTFail("expected ignore, got \(action)")
        }
        XCTAssertEqual(reason, "disabled")
    }

    @MainActor
    func testEvaluateIgnoresAttachOnlyButAllowsLocalRuntimeInfo() {
        let preferences = TerminalPreferences()
        preferences.agentAutoRespondEnabled = true
        let sample = TerminalAgentScreenRules.agyApprovalReferenceSamples[0]
        let detection = TerminalAgentScreenRules.detect(kind: .agy, screen: sample)
        let runID = UUID()

        let attachOnly = TerminalSession(sequence: 1, launchConfiguration: .localShell())
        attachOnly.runtimeAttachOnly = true
        let attachAction = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: attachOnly,
            kind: .agy,
            runID: runID,
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .ignore(let attachReason) = attachAction else {
            return XCTFail("expected attach_only ignore, got \(attachAction)")
        }
        XCTAssertEqual(attachReason, "attach_only")

        let localRuntime = TerminalSession(sequence: 2, launchConfiguration: .localShell())
        localRuntime.applyRuntimeInfo(
            TerminalRuntimeSessionInfo(
                id: localRuntime.id,
                revision: 1,
                pid: 42,
                generation: UUID(),
                controlEpoch: UUID(),
                directory: "/tmp",
                running: true,
                exitStatus: nil,
                columns: 80,
                rows: 24,
                outputOffset: 0,
                controlOwner: nil,
                nextInputSequence: 1,
                agent: nil
            )
        )
        let runtimeAction = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: localRuntime,
            kind: .agy,
            runID: UUID(),
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .send(let choice, _, _, _) = runtimeAction else {
            return XCTFail("local runtimeInfo should still be sendable, got \(runtimeAction)")
        }
        XCTAssertEqual(choice, 1)
    }

    @MainActor
    func testEvaluateIgnoresSSHEvenWithApprovalScreen() {
        let preferences = TerminalPreferences()
        preferences.agentAutoRespondEnabled = true
        let profile = SSHConnectionProfile(
            name: "demo",
            host: "example.com",
            user: "rocky",
            port: 22
        )
        let session = TerminalSession(sequence: 3, launchConfiguration: .ssh(profile))
        let sample = TerminalAgentScreenRules.agyApprovalReferenceSamples[0]
        let detection = TerminalAgentScreenRules.detect(kind: .agy, screen: sample)
        let action = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: UUID(),
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .ignore(let reason) = action else {
            return XCTFail("expected not_local ignore, got \(action)")
        }
        XCTAssertEqual(reason, "not_local")
    }

    @MainActor
    func testEvaluateReservesFingerprintAndAbortClearsWithoutFailedMark() {
        let preferences = TerminalPreferences()
        preferences.agentAutoRespondEnabled = true
        let session = TerminalSession(sequence: 4, launchConfiguration: .localShell())
        let sample = TerminalAgentScreenRules.agyApprovalReferenceSamples[0]
        let detection = TerminalAgentScreenRules.detect(kind: .agy, screen: sample)
        let runID = UUID()
        let first = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: runID,
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .send(_, _, _, let tabKey) = first else {
            return XCTFail("expected send, got \(first)")
        }
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.shared.lastDecisionSummary(for: tabKey),
            "pending:command"
        )

        let second = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: runID,
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .ignore(let dedupeReason) = second else {
            return XCTFail("reserved fingerprint should dedupe, got \(second)")
        }
        XCTAssertEqual(dedupeReason, "deduped")

        TerminalAgentAutoRespondCoordinator.shared.abortPendingSend(tabKey: tabKey)
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.shared.lastDecisionSummary(for: tabKey),
            "aborted"
        )

        let third = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: .agy,
            runID: runID,
            screen: sample,
            detection: detection,
            preferences: preferences
        )
        guard case .send = third else {
            return XCTFail("abort should clear reservation for a retry, got \(third)")
        }
        TerminalAgentAutoRespondCoordinator.shared.clearPendingSend(tabKey: tabKey)
        XCTAssertEqual(
            TerminalAgentAutoRespondCoordinator.shared.lastDecisionSummary(for: tabKey),
            "failed"
        )
    }
}
