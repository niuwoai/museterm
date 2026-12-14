import Foundation
import XCTest
@testable import museterm

@MainActor
final class MobileAccessContinuityTests: XCTestCase {
    func testOptInAndPowerPreferenceSurviveQuitButDisableRevokesEpoch() {
        let suite = "MobileAccessContinuityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var assertions: [Bool] = []
        let manager = MobileLANGatewayManager(defaults: defaults, initialMode: .lan,
            listAddresses: { [] }, setIdleSleepAssertion: { assertions.append($0); return true })
        XCTAssertFalse(manager.accessRequested)
        XCTAssertFalse(manager.preventIdleSleep)
        manager.setPreventIdleSleep(true)
        XCTAssertEqual(assertions.last, false)
        manager.setEnabled(true)
        XCTAssertTrue(manager.accessRequested)
        XCTAssertEqual(assertions.last, true)
        XCTAssertEqual(manager.phase, .failed)
        defaults.set(UUID().uuidString, forKey: "mobileLAN.accessEpoch")
        manager.shutdown()
        XCTAssertTrue(defaults.bool(forKey: "mobileLAN.accessRequested"))
        XCTAssertNotNil(defaults.string(forKey: "mobileLAN.accessEpoch"))
        XCTAssertEqual(assertions.last, false)

        let next = MobileLANGatewayManager(defaults: defaults, initialMode: .lan,
            listAddresses: { [] }, setIdleSleepAssertion: { assertions.append($0); return true })
        defer { next.shutdown() }
        XCTAssertTrue(next.accessRequested)
        XCTAssertTrue(next.preventIdleSleep)
        next.restoreAccessAfterLaunch()
        XCTAssertEqual(assertions.last, true)
        next.setEnabled(false)
        XCTAssertFalse(next.accessRequested)
        XCTAssertFalse(defaults.bool(forKey: "mobileLAN.accessRequested"))
        XCTAssertNil(defaults.string(forKey: "mobileLAN.accessEpoch"))
        XCTAssertEqual(assertions.last, false)
        XCTAssertEqual(next.phase, .disabled)
    }

    func testSavedModeIsUsedAndPowerFailureIsVisible() {
        let suite = "MobileAccessContinuityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(MobileLANAccessMode.lan.rawValue, forKey: "mobileLAN.mode")
        let manager = MobileLANGatewayManager(defaults: defaults, listAddresses: { [] },
            setIdleSleepAssertion: { !$0 })
        defer { manager.shutdown() }
        XCTAssertEqual(manager.mode, .lan)
        manager.setPreventIdleSleep(true)
        manager.setEnabled(true)
        XCTAssertTrue(manager.idleSleepAssertionFailed)
        XCTAssertFalse(manager.canChangeMode)
        // Even a failed start remains cancellable and cannot silently reset consent.
        XCTAssertTrue(manager.canToggleAccess)
        manager.setEnabled(false)
        XCTAssertFalse(manager.idleSleepAssertionFailed)
        XCTAssertTrue(manager.canChangeMode)
    }

    func testRecoveryIsCancelledOnDisable() async throws {
        let suite = "MobileAccessContinuityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var addressReads = 0
        let manager = MobileLANGatewayManager(defaults: defaults, initialMode: .lan,
            listAddresses: { addressReads += 1; return [] }, setIdleSleepAssertion: { _ in true })
        defer { manager.shutdown() }
        manager.setEnabled(true)
        manager.setEnabled(false)
        let readsAfterDisable = addressReads
        try await Task.sleep(for: .milliseconds(2200))
        XCTAssertEqual(addressReads, readsAfterDisable)
        XCTAssertEqual(manager.phase, .disabled)
    }

    func testFailedStartRetriesWhileOptInRemainsEnabled() async throws {
        let suite = "MobileAccessContinuityTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var addressReads = 0
        let manager = MobileLANGatewayManager(defaults: defaults, initialMode: .lan,
            listAddresses: { addressReads += 1; return [] }, setIdleSleepAssertion: { _ in true })
        defer { manager.shutdown() }
        manager.setEnabled(true)
        let firstAttempt = addressReads
        try await Task.sleep(for: .milliseconds(2300))
        XCTAssertGreaterThan(addressReads, firstAttempt)
        XCTAssertTrue(manager.accessRequested)
        XCTAssertEqual(manager.phase, .failed)
    }

    func testAccessEpochArgumentIsOptInAndNeverAddedToLAN() {
        let epoch = UUID()
        let executable = URL(fileURLWithPath: "/usr/bin/true")
        let state = URL(fileURLWithPath: "/tmp/mobile-control-fixture")
        let legacy = MobileLANGatewayProcess.Configuration(executableURL: executable,
            bindAddress: "", port: 0, mode: .internet,
            controlStateDirectory: state, controlMCPHelper: executable)
        XCTAssertFalse(legacy.arguments.contains("--access-epoch"))
        let current = MobileLANGatewayProcess.Configuration(executableURL: executable,
            bindAddress: "", port: 0, mode: .internet,
            controlStateDirectory: state, controlMCPHelper: executable, accessEpoch: epoch)
        XCTAssertEqual(Array(current.arguments.suffix(2)), ["--access-epoch", epoch.uuidString])
        let lan = MobileLANGatewayProcess.Configuration(executableURL: executable,
            bindAddress: "192.168.1.5", port: 0, accessEpoch: epoch)
        XCTAssertFalse(lan.arguments.contains("--access-epoch"))
    }

    func testMobileTabUsesFixedShellAndStableIDWithoutChangingSelection() {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let selection = workspace.selectedID
        let layoutFocus = workspace.projectLayout.focusedTerminalID
        let selectedLayoutTab = workspace.projectLayout.selectedTab?.id
        let id = UUID()
        let tab = workspace.newMobileTab(id: id)
        let repeated = workspace.newMobileTab(id: id)
        XCTAssertTrue(tab === repeated)
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedID, selection)
        XCTAssertEqual(workspace.projectLayout.focusedTerminalID, layoutFocus)
        XCTAssertEqual(workspace.projectLayout.selectedTab?.id, selectedLayoutTab)
        XCTAssertEqual(tab.launchConfiguration,
            .localShell(startDirectory: FileManager.default.homeDirectoryForCurrentUser.path))
        XCTAssertNil(tab.aiLease)
    }

    func testFirstMobileTabEstablishesConsistentFocusInEmptyWorkspace() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false,
            profileStore: nil, deferInitialTab: true)
        XCTAssertNil(workspace.selectedID)
        let tab = workspace.newMobileTab(id: UUID())
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(workspace.selectedID, tab.id)
        XCTAssertEqual(workspace.projectLayout.focusedTerminalID, tab.id)
        try workspace.projectLayout.validate()
    }

    func testShortLivedReadyProcessesKeepIncreasingBackoff() {
        var backoff = MobileLANRecoveryBackoff()
        for (index, expected) in [2, 4, 8, 16, 32, 60, 60].enumerated() {
            let now = Double(index * 10)
            backoff.recordStarted(now: now)
            XCTAssertEqual(backoff.nextDelay(now: now + 1), expected)
        }
        backoff.recordStarted(now: 100)
        XCTAssertEqual(backoff.nextDelay(now: 100 + MobileLANRecoveryBackoff.stableRunInterval), 2)
        XCTAssertEqual(backoff.nextDelay(now: 200), 4)
    }

    func testAccessEpochProbeDistinguishesUnsupportedFromFailure() {
        for (output, expected) in [
            (MobileLANCommandOutput(status: 0, stdout: "Usage: mobile-control --access-epoch <UUID>", stderr: "", timedOut: false), Optional(true)),
            (MobileLANCommandOutput(status: 0, stdout: "Usage: mobile-control --state-dir <DIR>", stderr: "", timedOut: false), Optional(false)),
            (MobileLANCommandOutput(status: 0, stdout: "", stderr: "", timedOut: true), nil),
            (MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false), nil),
        ] {
            let runner = MobileLANCommandClosureRunner { _, arguments, _ in
                XCTAssertEqual(arguments, ["mobile-control", "--help"])
                return output
            }
            let service = MobileLANProbeService(runner: runner, searchPaths: [])
            XCTAssertEqual(service.supportsAccessEpoch(at: "/usr/bin/true"), expected)
        }
    }

    func testTerminalCreateAndControlCapabilitiesDefaultOffForOldGateway() throws {
        let old = try JSONDecoder().decode(MobileLANDevice.self, from: Data(
            #"{"id":"phone","name":"Test","grants":[]}"#.utf8))
        XCTAssertFalse(old.supportsTerminalCreate)
        XCTAssertFalse(old.canCreateTerminalTab)
        XCTAssertFalse(old.supportsTerminalControl)
        XCTAssertFalse(old.canControlTerminal)
        let current = try JSONDecoder().decode(MobileLANDevice.self, from: Data(
            #"{"id":"phone","name":"Test","grants":[],"can_create_terminal_tab":true,"can_control_terminal":true}"#.utf8))
        XCTAssertTrue(current.supportsTerminalCreate)
        XCTAssertTrue(current.canCreateTerminalTab)
        XCTAssertTrue(current.supportsTerminalControl)
        XCTAssertTrue(current.canControlTerminal)
    }

    func testMobileActionAllowlistAllowsBoundedControlAndBlocksUnsafeActions() {
        XCTAssertTrue(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.mobileControlClientID,
            action: "create_mobile_tab"))
        XCTAssertFalse(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.builtInClientID,
            action: "create_mobile_tab"))
        for action in ["get_agent_state", "takeover_tab", "renew_tab_control", "release_tab", "input", "send_text", "send_key"] {
            XCTAssertTrue(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.mobileControlClientID,
                action: action), "Expected mobile control client to allow \(action)")
        }
        for action in ["bind_agent", "create_tab", "open_ssh_profile", "play_shortcut", "save_shortcut",
                       "secret_generate", "secret_use", "secret_capture_kubernetes", "send_mouse"] {
            XCTAssertFalse(TerminalToolAccess.allowsAction(clientID: TerminalToolAccess.mobileControlClientID,
                action: action), "Expected mobile control client to block \(action)")
        }
    }

    func testPushTabsRequestEncodesCamelCaseTabSummariesForGateway() throws {
        let id = UUID().uuidString
        let request = MobileLANGatewayRequest(
            id: "push-1",
            action: .pushTabs,
            tabs: [
                MobileLANPushedTab(
                    id: id,
                    title: "museterm",
                    state: "running",
                    isSelected: true,
                    agentKind: "agy",
                    agentActivity: "working"
                )
            ]
        )
        let line = try request.encodedLine()
        XCTAssertEqual(line.last, 0x0A)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: line) as? [String: Any])
        XCTAssertEqual(object["id"] as? String, "push-1")
        XCTAssertEqual(object["action"] as? String, "push_tabs")
        let tabs = try XCTUnwrap(object["tabs"] as? [[String: Any]])
        XCTAssertEqual(tabs.count, 1)
        XCTAssertEqual(tabs[0]["id"] as? String, id)
        XCTAssertEqual(tabs[0]["title"] as? String, "museterm")
        XCTAssertEqual(tabs[0]["state"] as? String, "running")
        XCTAssertEqual(tabs[0]["isSelected"] as? Bool, true)
        XCTAssertEqual(tabs[0]["agentKind"] as? String, "agy")
        XCTAssertEqual(tabs[0]["agentActivity"] as? String, "working")
    }
}
