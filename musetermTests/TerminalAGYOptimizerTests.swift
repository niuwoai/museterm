import XCTest
@testable import museterm

@MainActor
final class TerminalAGYOptimizerTests: XCTestCase {
    private let id = "@niuwoai/museterm-agy-optimizer"
    private let approved = ["palette", "agent.auto_respond", "agent.key_remap"]
    private let examples = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("examples")

    private func makeRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func writePreviousManifest(root: URL, hadHook: Bool) throws -> URL {
        let bundled = root.appendingPathComponent("old")
        let directory = bundled.appendingPathComponent("optimizer")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = examples.appendingPathComponent("museterm-agy-optimizer/package.json")
        let data = try Data(contentsOf: url)
        var package = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var manifest = try XCTUnwrap(package["museterm"] as? [String: Any])
        let remaps = try XCTUnwrap(manifest["keyRemaps"] as? [[String: Any]])
        manifest["keyRemaps"] = remaps.map { $0.filter { $0.key != "galleryUploadPreview" } }
        manifest["engines"] = ["museterm": ">=1.274.5"]
        manifest["permissions"] = hadHook ? approved + ["attention.hook"] : approved
        package["version"] = hadHook ? "0.5.0" : "0.3.0"
        package["museterm"] = manifest
        try JSONSerialization.data(withJSONObject: package).write(to: directory.appendingPathComponent("package.json"))
        return bundled
    }

    private func upgrade(hadHook: Bool = false, enabled: Bool = true) throws -> TerminalPlugin {
        let root = try makeRoot()
        let user = root.appendingPathComponent("user")
        let previous = try writePreviousManifest(root: root, hadHook: hadHook)
        let oldStore = TerminalPluginStore(directory: user, bundledDirectory: previous)
        let old = try XCTUnwrap(oldStore.plugins.first { $0.id == id })
        XCTAssertEqual(old.permissions.count, hadHook ? 4 : 3)
        oldStore.setEnabled(true, id: id)
        if !enabled { oldStore.setEnabled(false, id: id) }
        let store = TerminalPluginStore(directory: user, bundledDirectory: examples)
        for _ in 0..<2 {
            let current = try XCTUnwrap(store.plugins.first { $0.id == id })
            XCTAssertEqual(Set(current.permissions), Set(approved))
            XCTAssertEqual(current.enabled, enabled)
            XCTAssertFalse(current.requiresPermissionReview)
            XCTAssertTrue(current.attentionHooks.isEmpty)
            store.reload()
        }
        return try XCTUnwrap(store.plugins.first { $0.id == id })
    }

    func testApprovedThreePermissionsSurviveBundledUpgrade() throws {
        _ = try upgrade()
    }

    func testDroppingFourthPermissionDoesNotAskAgain() throws {
        _ = try upgrade(hadHook: true)
    }

    func testDisabledUserStaysDisabled() throws {
        _ = try upgrade(enabled: false)
    }

    func testExplicitPermissionGrowthStillRequiresReview() throws {
        let root = try makeRoot()
        let user = root.appendingPathComponent("user")
        let store = TerminalPluginStore(directory: user, bundledDirectory: examples)
        store.setEnabled(true, id: id)
        let more = try writePreviousManifest(root: root, hadHook: true)
        let changed = TerminalPluginStore(directory: user, bundledDirectory: more)
        let plugin = try XCTUnwrap(changed.plugins.first { $0.id == id })
        XCTAssertFalse(plugin.enabled)
        XCTAssertTrue(plugin.requiresPermissionReview)
    }

    func testMissingRuntimeCannotBypassSelectedProvider() throws {
        let plugin = try upgrade()
        let suite = "AGYProvider-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.agentAutoRespondEnabled = true
        let screen = "Accept this file edit?\n> 1. Yes\n2. No"
        let coordinator = TerminalAgentAutoRespondCoordinator(providers: { [plugin] }, executable: { _ in nil })
        let result = coordinator.evaluate(
            session: TerminalSession(sequence: 1), kind: .agy, runID: UUID(), screen: screen,
            detection: TerminalAgentScreenRules.detect(kind: .agy, screen: screen), preferences: preferences
        )
        XCTAssertEqual(result, .skip(reason: "plugin_skip"))
    }

    func testNativeDelayRechecksScreenForBothChannels() async throws {
        let plugin = try upgrade()
        let suite = "AGYScreen-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.notificationsEnabled = true
        preferences.notifyAgentAttention = true
        preferences.agentAutoRespondEnabled = true
        preferences.notificationCooldownSeconds = 0
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let session = try XCTUnwrap(workspace.selectedTab)
        let coordinator = TerminalNotificationCoordinator.makeForTesting()
        coordinator.pluginProvider = { [plugin] }
        coordinator.agyReminderDefaults = defaults
        coordinator.isAuthorizedOverride = true
        coordinator.isAppActiveOverride = false
        var delivered: [String] = []
        var petEvents: [UUID] = []
        coordinator.notificationSink = { id, _, _, _ in delivered.append(id) }
        coordinator.notificationRemovalSink = { _ in }
        coordinator.petAgentEventSink = { id, _, _, _, _ in petEvents.append(id) }
        coordinator.petAgentResolvedSink = { _, _ in }
        coordinator.attach(workspace: workspace, preferences: preferences)

        let run = UUID()
        let menu = "Create this file?\n> 1. Yes\n2. No"
        session.observeAgentForeground(kind: .agy, processRunID: run, screen: menu, now: Date())
        XCTAssertEqual(session.agentStatus?.blockReason, .approval)
        try await Task.sleep(for: .milliseconds(100))
        session.observeAgentForeground(kind: .agy, processRunID: run, screen: "Continuing...", now: Date())
        XCTAssertTrue(try XCTUnwrap(workspace.sessionRegistry.attention.activeItems.first).isStale)
        try await Task.sleep(for: .milliseconds(3200))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(petEvents.isEmpty)

        session.observeAgentForeground(kind: .agy, processRunID: UUID(), screen: menu, now: Date())
        let active = try XCTUnwrap(workspace.sessionRegistry.attention.activeItems.first)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(delivered.isEmpty)
        XCTAssertTrue(petEvents.isEmpty)
        try await Task.sleep(for: .milliseconds(3200))
        XCTAssertEqual(delivered, ["agent-\(active.id)"])
        XCTAssertEqual(petEvents, [active.id])
    }

    func testHostRemindersRespectExistingPreferencesAndScope() throws {
        let plugin = try upgrade()
        let disabled = try upgrade(enabled: false)
        let suite = "AGYReminder-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "plugin.preferences.\(id)"
        func decision(_ provider: TerminalPlugin, kind: TerminalAgentKind = .agy,
                      attention: TerminalAttentionKind = .approval, enabled: Bool = true)
            -> TerminalPluginAttentionHookDecision {
            let context = TerminalAttentionHookEventContext(
                tabID: UUID(), tabTitle: "test", isAgent: true, agentKind: kind,
                attentionKind: attention, requiresAnswer: true, autoRespondEnabled: enabled,
                requestedChannels: [.notification, .pet]
            )
            return TerminalAGYReminderPolicy.decision(context: context, plugins: [provider], defaults: defaults)
        }
        XCTAssertEqual(decision(plugin), .delay(milliseconds: 3000))
        defaults.set(["approval-reminder-mode": "suppress"], forKey: key)
        XCTAssertEqual(decision(plugin), .suppress)
        XCTAssertEqual(decision(disabled), .allow)
        XCTAssertEqual(decision(plugin, kind: .codex), .allow)
        XCTAssertEqual(decision(plugin, attention: .question), .allow)
        XCTAssertEqual(decision(plugin, enabled: false), .allow)
        defaults.set(["approval-reminder-mode": "suppress", "enable-auto-respond": false], forKey: key)
        XCTAssertEqual(decision(plugin), .allow)
        defaults.set(["approval-reminder-mode": "off"], forKey: key)
        XCTAssertEqual(decision(plugin), .allow)
    }
}
