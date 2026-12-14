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
