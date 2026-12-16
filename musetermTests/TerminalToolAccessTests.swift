import XCTest
@testable import museterm

final class TerminalToolAccessTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MuseTermKeychain._useTestStorage(true)
    }

    override func tearDown() {
        TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID)
        MuseTermKeychain._useTestStorage(false)
        super.tearDown()
    }

    func testClientTokenMustMatchKeychainGrant() {
        XCTAssertNoThrow(try MuseTermKeychain.save(
            "expected-token",
            account: "test-client",
            serviceName: TerminalToolAccess.keychainServiceName
        ))

        XCTAssertTrue(
            TerminalToolAccess.authorizes(
                clientID: "test-client",
                token: "expected-token"
            )
        )
        XCTAssertFalse(
            TerminalToolAccess.authorizes(
                clientID: "test-client",
                token: "wrong-token"
            )
        )
        XCTAssertFalse(
            TerminalToolAccess.authorizes(
                clientID: "../test-client",
                token: "expected-token"
            )
        )
    }

    func testRevokingClientRemovesGrant() throws {
        let token = try TerminalToolAccess.pair(clientID: "test-client")
        XCTAssertEqual(token.count, 64)
        XCTAssertTrue(TerminalToolAccess.isPaired(clientID: "test-client"))

        TerminalToolAccess.revoke(clientID: "test-client")

        XCTAssertFalse(TerminalToolAccess.isPaired(clientID: "test-client"))
    }

    func testRenamedClientCanUseExistingGrantUntilRevoked() {
        let legacy = MuseTermLegacyCompatibility.legacyClientID
        XCTAssertNoThrow(try MuseTermKeychain.save("legacy-test-token", account: legacy,
            serviceName: TerminalToolAccess.keychainServiceName))
        XCTAssertTrue(TerminalToolAccess.isPaired())
        XCTAssertTrue(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.builtInClientID,
            token: "legacy-test-token"))
        TerminalToolAccess.revoke()
        XCTAssertFalse(TerminalToolAccess.isPaired())
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: legacy, token: "legacy-test-token"))
    }

    func testPairingRenamedClientInvalidatesLegacyGrant() throws {
        let legacy = MuseTermLegacyCompatibility.legacyClientID
        XCTAssertNoThrow(try MuseTermKeychain.save("legacy-test-token", account: legacy,
            serviceName: TerminalToolAccess.keychainServiceName))
        XCTAssertNoThrow(try TerminalToolAccess.pair())
        XCTAssertTrue(TerminalToolAccess.isPaired())
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.builtInClientID,
            token: "legacy-test-token"))
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: legacy, token: "legacy-test-token"))
    }

    func testPairingFailureKeepsTheKeychainStatus() {
        MuseTermKeychain._failNextTestSave(MuseTermKeychainError(status: errSecMissingEntitlement))

        XCTAssertThrowsError(try TerminalToolAccess.pair()) { error in
            let keychainError = error as? MuseTermKeychainError
            XCTAssertEqual(keychainError?.status, errSecMissingEntitlement)
            XCTAssertFalse(keychainError?.localizedDescription.isEmpty ?? true)
        }
        XCTAssertFalse(TerminalToolAccess.isPaired())
    }

    @MainActor
    func testToolBridgeWritesAreDisabledByDefault() {
        let suiteName = "TerminalToolAccessTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = TerminalPreferences(defaults: defaults)

        XCTAssertFalse(preferences.toolBridgeWritesEnabled)
    }

    func testStateWriteThrottleCoalescesRapidContentChanges() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var throttle = TerminalToolStateWriteThrottle(minimumInterval: 2)

        XCTAssertTrue(throttle.shouldWrite(signature: 1, force: false, now: start))
        XCTAssertFalse(
            throttle.shouldWrite(
                signature: 2,
                force: false,
                now: start.addingTimeInterval(0.35)
            )
        )
        XCTAssertTrue(
            throttle.shouldWrite(
                signature: 3,
                force: false,
                now: start.addingTimeInterval(2)
            )
        )
    }

    func testStateWriteThrottleLetsRequestsForceImmediateRefresh() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var throttle = TerminalToolStateWriteThrottle(minimumInterval: 2)

        XCTAssertTrue(throttle.shouldWrite(signature: 1, force: false, now: start))
        XCTAssertTrue(
            throttle.shouldWrite(
                signature: 1,
                force: true,
                now: start.addingTimeInterval(0.1)
            )
        )
    }

    func testStateWriteThrottleSupportsRealtimeIntervalOverride() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var throttle = TerminalToolStateWriteThrottle(minimumInterval: 2)

        XCTAssertTrue(throttle.shouldWrite(signature: 1, force: false, now: start, minimumIntervalOverride: 0.35))
        XCTAssertFalse(throttle.shouldWrite(signature: 2, force: false, now: start.addingTimeInterval(0.2), minimumIntervalOverride: 0.35))
        XCTAssertTrue(throttle.shouldWrite(signature: 3, force: false, now: start.addingTimeInterval(0.36), minimumIntervalOverride: 0.35))
    }

    func testRealtimeActivityWindowExpiresAndResets() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        var window = TerminalToolRealtimeActivityWindow(activeDuration: 60)
        XCTAssertFalse(window.isActive(at: start))

        window.recordActivity(at: start)
        XCTAssertTrue(window.isActive(at: start))
        XCTAssertTrue(window.isActive(at: start.addingTimeInterval(59.9)))
        XCTAssertFalse(window.isActive(at: start.addingTimeInterval(60)))

        window.recordActivity(at: start.addingTimeInterval(70))
        XCTAssertTrue(window.isActive(at: start.addingTimeInterval(100)))
        window.reset()
        XCTAssertFalse(window.isActive(at: start.addingTimeInterval(100)))
    }

    @MainActor
    func testMobileAccessOnlyEnablesRealtimeIntervalAfterAuthorizedMobileRequest() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-mobile-window-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let bridge = TerminalToolBridge(rootDirectory: root)
        var mobileEnabled = true
        bridge.isMobileAccessRequested = { mobileEnabled }
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }

        let token = try TerminalToolAccess.pairMobileControl(at: root)
        defer { TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID) }

        // Mobile toggle is ON, but no phone has sent a request yet -> low-frequency 2s interval.
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace), 2, accuracy: 0.001)

        func sendRefresh(authToken: String) async throws -> [String: Any] {
            let id = UUID().uuidString
            let request: [String: Any] = [
                "id": id,
                "action": "refresh_state",
                "clientID": TerminalToolAccess.mobileControlClientID,
                "authToken": authToken
            ]
            try TerminalToolPrivateWriter.write(
                JSONSerialization.data(withJSONObject: request),
                to: root.appendingPathComponent("requests/\(id).json")
            )
            let responseFile = root.appendingPathComponent("responses/\(id).json")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: responseFile.path) {
                try await Task.sleep(for: .milliseconds(20))
            }
            let data = try Data(contentsOf: responseFile)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        // An unauthorized mobile request must NOT activate the realtime window.
        let denied = try await sendRefresh(authToken: "wrong-token")
        XCTAssertEqual(denied["ok"] as? Bool, false)
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace), 2, accuracy: 0.001)

        // An authorized mobile request activates 0.35s realtime mode for 60s.
        let allowed = try await sendRefresh(authToken: token)
        XCTAssertEqual(allowed["ok"] as? Bool, true)
        let now = Date()
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace, now: now), 0.35, accuracy: 0.001)
        XCTAssertEqual(
            bridge.currentMinimumStateWriteInterval(workspace: workspace, now: now.addingTimeInterval(61)),
            2,
            accuracy: 0.001
        )

        // Turning off mobile access clears the active window immediately.
        mobileEnabled = false
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace, now: now), 2, accuracy: 0.001)
        mobileEnabled = true
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace, now: now), 2, accuracy: 0.001)
    }

    @MainActor
    func testRepeatedRefreshUpdatesFreshnessWithoutRebuildingUnchangedState() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-refresh-dedup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let bridge = TerminalToolBridge(rootDirectory: root)
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }
        let token = try TerminalToolAccess.pairMobileControl(at: root)
        let stateFile = root.appendingPathComponent("state.json")
        func state() -> [String: Any]? {
            guard let data = try? Data(contentsOf: stateFile) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        for _ in 0..<100 where state() == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        func refresh() async throws -> [String: Any] {
            let id = UUID().uuidString
            let request: [String: Any] = ["id": id, "action": "refresh_state",
                "clientID": TerminalToolAccess.mobileControlClientID, "authToken": token]
            try TerminalToolPrivateWriter.write(JSONSerialization.data(withJSONObject: request),
                to: root.appendingPathComponent("requests/\(id).json"))
            let responseFile = root.appendingPathComponent("responses/\(id).json")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: responseFile.path) {
                try await Task.sleep(for: .milliseconds(20))
            }
            let responseData = try Data(contentsOf: responseFile)
            let response = try XCTUnwrap(JSONSerialization.jsonObject(with: responseData) as? [String: Any])
            XCTAssertEqual(response["ok"] as? Bool, true)
            XCTAssertEqual(response["snapshotSequence"] as? Int, state()?["snapshotSequence"] as? Int)
            return response
        }
        // Initial snapshot construction can advance contentRevision; settle it first.
        _ = try await refresh()
        // Wait until the bridge's 0.35 s tick stops publishing transient startup changes.
        // The window exceeds the 2 s content throttle, so a pending throttled write cannot
        // land between the baseline and the assertions below.
        var quietSequence: Int?
        var stableSince = Date()
        for _ in 0..<240 {
            let current = state()?["snapshotSequence"] as? Int
            if current != quietSequence {
                quietSequence = current
                stableSince = Date()
            } else if Date().timeIntervalSince(stableSince) >= 2.2 {
                break
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let originalSequence = try XCTUnwrap(quietSequence)
        XCTAssertEqual(state()?["snapshotSequence"] as? Int, originalSequence)
        let originalDate = Date().addingTimeInterval(-10)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: stateFile.path)
        let response = try await refresh()
        XCTAssertEqual(response["snapshotSequence"] as? Int, originalSequence)
        XCTAssertEqual(state()?["snapshotSequence"] as? Int, originalSequence)
        let refreshedDate = try XCTUnwrap(stateFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        XCTAssertGreaterThan(refreshedDate, originalDate)

        // A tunnel status change must rebuild even without terminal output.
        let beforeTunnel = try XCTUnwrap(state()?["snapshotSequence"] as? Int)
        let tunnel = SessionTunnelStatus.starting(configuration: .init(
            name: "test", targetHost: "127.0.0.1", targetPort: 8_080, localPort: 9_090
        ))
        workspace.selectedTab?.updateSessionTunnelStatus(tunnel)
        let tunnelRefresh = try await refresh()
        XCTAssertGreaterThan(try XCTUnwrap(tunnelRefresh["snapshotSequence"] as? Int), beforeTunnel)
        workspace.selectedTab?.updateSessionTunnelStatus(nil)

        // A widened file must be rebuilt through the private writer, not merely re-chmodded.
        let beforeWidened = try XCTUnwrap(state()?["snapshotSequence"] as? Int)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: stateFile.path)
        let widened = try await refresh()
        XCTAssertGreaterThan(try XCTUnwrap(widened["snapshotSequence"] as? Int), beforeWidened)
        let permissions = try FileManager.default.attributesOfItem(atPath: stateFile.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)

        // A symlink must be replaced by a private regular file rather than followed.
        let target = root.appendingPathComponent("state-target.json")
        try FileManager.default.copyItem(at: stateFile, to: target)
        try FileManager.default.removeItem(at: stateFile)
        try FileManager.default.createSymbolicLink(at: stateFile, withDestinationURL: target)
        let beforeSymlink = try XCTUnwrap(state()?["snapshotSequence"] as? Int)
        let unlinked = try await refresh()
        XCTAssertGreaterThan(try XCTUnwrap(unlinked["snapshotSequence"] as? Int), beforeSymlink)
        let isLink = try stateFile.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        XCTAssertNotEqual(isLink, true)

        // A missing file must be regenerated even when the in-memory signature is unchanged.
        let repairedSequence = try XCTUnwrap(state()?["snapshotSequence"] as? Int)
        try FileManager.default.removeItem(at: stateFile)
        let rebuilt = try await refresh()
        XCTAssertGreaterThan(try XCTUnwrap(rebuilt["snapshotSequence"] as? Int), repairedSequence)
        XCTAssertTrue(FileManager.default.fileExists(atPath: stateFile.path))

        // A refresh queued behind an asynchronous structural write must still return the
        // snapshot it persisted, not an earlier in-memory sequence.
        workspace.newTab()
        let queued = try await refresh()
        XCTAssertEqual(queued["snapshotSequence"] as? Int, state()?["snapshotSequence"] as? Int)
    }

    func testMobileAccessAllowsRefreshStateAction() {
        XCTAssertTrue(
            TerminalToolAccess.allowsAction(
                clientID: TerminalToolAccess.mobileControlClientID,
                action: "refresh_state"
            )
        )
        XCTAssertTrue(
            TerminalToolAccess.allowsAction(
                clientID: TerminalToolAccess.mobileControlClientID,
                action: "read_history"
            )
        )
    }

    @MainActor
    func testStateSnapshotOmitsHistoryAndReadHistoryFetchesOnDemand() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-ondemand-history-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let tab = try XCTUnwrap(workspace.selectedTab)
        let bridge = TerminalToolBridge(rootDirectory: root)
        var mobileEnabled = true
        bridge.isMobileAccessRequested = { mobileEnabled }
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }

        let token = try TerminalToolAccess.pairMobileControl(at: root)
        defer { TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID) }

        let stateFile = root.appendingPathComponent("state.json")
        func readState() -> [String: Any]? {
            guard let data = try? Data(contentsOf: stateFile) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        for _ in 0..<100 where readState() == nil {
            try await Task.sleep(for: .milliseconds(20))
        }

        let state = try XCTUnwrap(readState())
        let capabilities = try XCTUnwrap(state["capabilities"] as? [String])
        XCTAssertTrue(capabilities.contains("on-demand-history-v1"))
        let tabs = try XCTUnwrap(state["tabs"] as? [[String: Any]])
        XCTAssertEqual(tabs.first?["history"] as? String, "")
        let initialSequence = try XCTUnwrap(state["snapshotSequence"] as? Int)

        func send(_ payload: [String: Any]) async throws -> [String: Any] {
            let id = UUID().uuidString
            var request = payload
            request["id"] = id
            try TerminalToolPrivateWriter.write(
                JSONSerialization.data(withJSONObject: request),
                to: root.appendingPathComponent("requests/\(id).json")
            )
            let responseFile = root.appendingPathComponent("responses/\(id).json")
            for _ in 0..<100 where !FileManager.default.fileExists(atPath: responseFile.path) {
                try await Task.sleep(for: .milliseconds(20))
            }
            let data = try Data(contentsOf: responseFile)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        // Unauthorized mobile read_history is denied and does not activate realtime mode.
        let deniedMobile = try await send([
            "action": "read_history",
            "tab": tab.id.uuidString,
            "chars": 200,
            "clientID": TerminalToolAccess.mobileControlClientID,
            "authToken": "wrong-token"
        ])
        XCTAssertEqual(deniedMobile["ok"] as? Bool, false)
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace), 2, accuracy: 0.001)

        // Mobile read_history with non-UUID selector is denied.
        let nonUUIDMobile = try await send([
            "action": "read_history",
            "tab": "1",
            "chars": 200,
            "clientID": TerminalToolAccess.mobileControlClientID,
            "authToken": token
        ])
        XCTAssertEqual(nonUUIDMobile["ok"] as? Bool, false)

        // Authorized mobile read_history succeeds, activates realtime window, and does not rewrite state.json.
        let allowedMobile = try await send([
            "action": "read_history",
            "tab": tab.id.uuidString,
            "chars": 200,
            "clientID": TerminalToolAccess.mobileControlClientID,
            "authToken": token
        ])
        XCTAssertEqual(allowedMobile["ok"] as? Bool, true)
        XCTAssertEqual(allowedMobile["tabID"] as? String, tab.id.uuidString)
        XCTAssertNotNil(allowedMobile["message"] as? String)
        XCTAssertEqual(bridge.currentMinimumStateWriteInterval(workspace: workspace), 0.35, accuracy: 0.001)
        XCTAssertEqual(readState()?["snapshotSequence"] as? Int, initialSequence)

        // Local built-in CLI/MCP read_history succeeds without authToken.
        mobileEnabled = false
        let localRead = try await send([
            "action": "read_history",
            "tab": tab.id.uuidString,
            "chars": 200,
            "clientID": TerminalToolAccess.builtInClientID
        ])
        XCTAssertEqual(localRead["ok"] as? Bool, true)
        XCTAssertEqual(localRead["tabID"] as? String, tab.id.uuidString)
        XCTAssertNotNil(localRead["message"] as? String)
    }

    func testMobileControlPairingUsesPrivateTokenFileAndNeverStoresInKeychain() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-mobile-token-\(UUID().uuidString)", isDirectory: true)
        defer {
            TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID)
            try? FileManager.default.removeItem(at: root)
        }

        // Seed a legacy Keychain item to verify migration cleans it up.
        try MuseTermKeychain.save(
            "legacy-mobile-keychain-token",
            account: TerminalToolAccess.mobileControlClientID,
            serviceName: TerminalToolAccess.keychainServiceName
        )

        let token = try TerminalToolAccess.pairMobileControl(at: root)
        XCTAssertEqual(token.count, 64)
        XCTAssertTrue(TerminalToolAccess.isPaired(clientID: TerminalToolAccess.mobileControlClientID))
        XCTAssertTrue(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.mobileControlClientID, token: token))
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.mobileControlClientID, token: "legacy-mobile-keychain-token"))

        // Legacy Keychain item must be cleared and never re-populated.
        XCTAssertEqual(
            MuseTermKeychain.load(
                account: TerminalToolAccess.mobileControlClientID,
                serviceName: TerminalToolAccess.keychainServiceName
            ),
            ""
        )

        let tokenFile = TerminalToolAccess.mobileControlTokenURL(at: root)
        let attrs = try FileManager.default.attributesOfItem(atPath: tokenFile.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try String(contentsOf: tokenFile, encoding: .utf8), token)

        TerminalToolAccess.revoke(clientID: TerminalToolAccess.mobileControlClientID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenFile.path))
        XCTAssertFalse(TerminalToolAccess.isPaired(clientID: TerminalToolAccess.mobileControlClientID))
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.mobileControlClientID, token: token))
    }

    @MainActor
    func testToolBridgeRefreshesStateImmediatelyWhenTabsClose() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-tool-bridge-refresh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        workspace.newTab()
        workspace.newTab()
        XCTAssertEqual(workspace.tabs.count, 3)

        let bridge = TerminalToolBridge(rootDirectory: root)
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }

        let stateURL = root.appendingPathComponent("state.json")
        func readTabCount() -> Int? {
            guard let data = try? Data(contentsOf: stateURL),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tabs = object["tabs"] as? [[String: Any]] else { return nil }
            return tabs.count
        }

        let initialDeadline = Date().addingTimeInterval(2)
        while readTabCount() != 3 && Date() < initialDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(readTabCount(), 3)

        XCTAssertTrue(workspace.closeSelectedTab())
        XCTAssertTrue(workspace.closeSelectedTab())
        XCTAssertEqual(workspace.tabs.count, 1)

        let updatedDeadline = Date().addingTimeInterval(1.0)
        while readTabCount() != 1 && Date() < updatedDeadline {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertEqual(readTabCount(), 1)
    }
}
