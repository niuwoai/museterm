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

    func testMobileAccessAllowsRefreshStateAction() {
        XCTAssertTrue(
            TerminalToolAccess.allowsAction(
                clientID: TerminalToolAccess.mobileControlClientID,
                action: "refresh_state"
            )
        )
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
