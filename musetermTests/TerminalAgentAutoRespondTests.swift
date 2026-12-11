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
}
