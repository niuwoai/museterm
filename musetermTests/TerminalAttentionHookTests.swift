import XCTest
@testable import museterm

@MainActor
final class TerminalAttentionHookTests: XCTestCase {
    func testManifestValidatesAttentionHooksAndRequiresPermission() throws {
        let validPackage: [String: Any] = [
            "name": "@example/museterm-reminder-guard",
            "version": "1.0.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": ">=1.274.5"],
                "entry": "dist/index.js",
                "displayName": ["en": "Reminder Guard", "zh-Hans": "提醒守卫"],
                "permissions": ["attention.hook"],
                "preferences": [[
                    "name": "enable-hook",
                    "type": "boolean",
                    "title": ["en": "Enable Hook", "zh-Hans": "启用钩子"],
                    "default": true,
                ]],
                "attentionHooks": [[
                    "id": "delay-agy-approval",
                    "channels": ["notification", "pet"],
                    "kinds": ["agy"],
                    "attentionKinds": ["approval"],
                    "action": "delay",
                    "delayMs": 3000,
                    "when": "auto_respond_enabled",
                    "preference": "enable-hook",
                    "priority": 100,
                ]],
            ],
        ]
        let parsed = TerminalPluginManifest.read(package: validPackage, appVersion: "1.279.0")
        guard case .success(let draft) = parsed else {
            return XCTFail("Expected valid manifest, got: \(parsed)")
        }
        XCTAssertEqual(draft.attentionHooks.count, 1)
        XCTAssertEqual(draft.attentionHooks[0].id, "delay-agy-approval")
        XCTAssertEqual(draft.attentionHooks[0].channels, [.notification, .pet])
        XCTAssertEqual(draft.attentionHooks[0].kinds, [.agy])
        XCTAssertEqual(draft.attentionHooks[0].attentionKinds, [.approval])
        XCTAssertEqual(draft.attentionHooks[0].action, .delay)
        XCTAssertEqual(draft.attentionHooks[0].delayMilliseconds, 3000)
        XCTAssertEqual(draft.attentionHooks[0].when, .autoRespondEnabled)
        XCTAssertEqual(draft.attentionHooks[0].preferenceName, "enable-hook")

        // Missing permission must fail
        var missingPerm = validPackage
        var mt = missingPerm["museterm"] as! [String: Any]
        mt["permissions"] = ["palette"]
        missingPerm["museterm"] = mt
        if case .failure(let failure) = TerminalPluginManifest.read(package: missingPerm, appVersion: "1.279.0") {
            XCTAssertTrue(failure.issues.contains { $0.path == "/museterm/permissions" })
        } else {
            XCTFail("Expected missing attention.hook permission to fail")
        }

        // Invalid channel & out-of-range delayMs must fail
        var badHook = validPackage
        var mtBad = badHook["museterm"] as! [String: Any]
        mtBad["attentionHooks"] = [[
            "id": "bad-hook",
            "channels": ["sms"],
            "action": "delay",
            "delayMs": 99_999,
        ]]
        badHook["museterm"] = mtBad
        if case .failure(let failure) = TerminalPluginManifest.read(package: badHook, appVersion: "1.279.0") {
            XCTAssertTrue(failure.issues.contains { $0.path == "/museterm/attentionHooks/0/channels" })
            XCTAssertTrue(failure.issues.contains { $0.path == "/museterm/attentionHooks/0/delayMs" })
        } else {
            XCTFail("Expected invalid channel and delayMs to fail")
        }
    }

    func testAGYOptimizerUsesHostRemindersWithoutGainingPermission() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let packageURL = repoRoot.appendingPathComponent("examples/museterm-agy-optimizer/package.json")
        let data = try Data(contentsOf: packageURL)
        let parsed = TerminalPluginManifest.read(packageData: data)
        guard case .success(let draft) = parsed else {
            return XCTFail("Expected AGY Optimizer manifest to parse cleanly, got: \(parsed)")
        }
        XCTAssertEqual(Set(draft.permissions), ["palette", "agent.auto_respond", "agent.key_remap"])
        XCTAssertTrue(draft.attentionHooks.isEmpty)
        XCTAssertEqual(draft.preferences.first { $0.name == "approval-reminder-mode" }?.defaultString, "delay")
    }

    func testCoordinatorCombinesChannelDecisionsAndRespectsConditions() async {
        let delayPlugin = makePlugin(
            id: "@test/delay",
            hooks: [
                TerminalPluginAttentionHook(
                    id: "delay-both",
                    channels: [.notification, .pet],
                    kinds: [.agy],
                    attentionKinds: [.approval],
                    action: .delay,
                    delayMilliseconds: 2500,
                    exportName: nil,
                    when: .autoRespondEnabled,
                    preferenceName: nil,
                    priority: 50
                ),
            ]
        )
        let suppressPetPlugin = makePlugin(
            id: "@test/suppress-pet",
            hooks: [
                TerminalPluginAttentionHook(
                    id: "suppress-pet",
                    channels: [.pet],
                    kinds: [.agy],
                    attentionKinds: [.approval],
                    action: .suppress,
                    delayMilliseconds: 0,
                    exportName: nil,
                    when: .always,
                    preferenceName: nil,
                    priority: 100
                ),
            ]
        )

        let autoRespondOnContext = TerminalAttentionHookEventContext(
            tabID: UUID(),
            tabTitle: "agy",
            isAgent: true,
            agentKind: .agy,
            attentionKind: .approval,
            requiresAnswer: true,
            autoRespondEnabled: true,
            requestedChannels: [.notification, .pet]
        )
        let decisions = await TerminalAttentionHookCoordinator.evaluate(
            context: autoRespondOnContext,
            plugins: [delayPlugin, suppressPetPlugin]
        )
        XCTAssertEqual(decisions[.notification], .delay(milliseconds: 2500))
        XCTAssertEqual(decisions[.pet], .suppress)

        // When autoRespondEnabled is false, the auto_respond_enabled hook does not activate
        let autoRespondOffContext = TerminalAttentionHookEventContext(
            tabID: UUID(),
            tabTitle: "agy",
            isAgent: true,
            agentKind: .agy,
            attentionKind: .approval,
            requiresAnswer: true,
            autoRespondEnabled: false,
            requestedChannels: [.notification, .pet]
        )
        let offDecisions = await TerminalAttentionHookCoordinator.evaluate(
            context: autoRespondOffContext,
            plugins: [delayPlugin]
        )
        XCTAssertEqual(offDecisions[.notification], .allow)
        XCTAssertEqual(offDecisions[.pet], .allow)
    }

    func testDelayedNotificationAndPetAreCancelledWhenResolvedBeforeDelay() async throws {
        let suiteName = "attention-hook-cancel-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.notificationsEnabled = true
        preferences.notifyAgentAttention = true
        preferences.agentAutoRespondEnabled = true
        preferences.notificationCooldownSeconds = 0

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let session = try XCTUnwrap(workspace.selectedTab)
        let grant = try session.bindAgent(kind: .agy)

        let delayPlugin = makePlugin(
            id: "@test/agy-delay",
            hooks: [
                TerminalPluginAttentionHook(
                    id: "delay-agy",
                    channels: [.notification, .pet],
                    kinds: [.agy],
                    attentionKinds: [.approval],
                    action: .delay,
                    delayMilliseconds: 250,
                    exportName: nil,
                    when: .autoRespondEnabled,
                    preferenceName: nil,
                    priority: 100
                ),
            ]
        )

        var deliveredNotifications: [String] = []
        var deliveredPetEvents: [UUID] = []
        var resolvedPetEvents: [UUID] = []

        let coordinator = TerminalNotificationCoordinator.makeForTesting()
        coordinator.pluginProvider = { [delayPlugin] }
        coordinator.isAuthorizedOverride = true
        coordinator.isAppActiveOverride = false
        coordinator.notificationSink = { id, _, _, _ in deliveredNotifications.append(id) }
        coordinator.notificationRemovalSink = { _ in }
        coordinator.petAgentEventSink = { itemID, _, _, _, _ in deliveredPetEvents.append(itemID) }
        coordinator.petAgentResolvedSink = { _, itemID in resolvedPetEvents.append(itemID) }
        coordinator.attach(workspace: workspace, preferences: preferences)

        // Agent enters blocked/approval state
        try session.reportAgent(TerminalAgentReport(
            instanceID: grant.instanceID,
            runID: grant.runID,
            token: grant.token,
            sequence: 1,
            activity: .blocked,
            blockReason: .approval
        ))

        // Immediately after creation, neither notification nor pet has fired yet
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(deliveredNotifications.isEmpty)
        XCTAssertTrue(deliveredPetEvents.isEmpty)

        // Auto-respond approves it -> agent returns to working before the 250ms delay finishes
        try session.reportAgent(TerminalAgentReport(
            instanceID: grant.instanceID,
            runID: grant.runID,
            token: grant.token,
            sequence: 2,
            activity: .working
        ))

        // Wait past the 250ms delay window; cancelled reminders must NEVER fire
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertTrue(deliveredNotifications.isEmpty, "Notification should be cancelled when approval auto-resolves")
        XCTAssertTrue(deliveredPetEvents.isEmpty, "Pet reminder should be cancelled when approval auto-resolves")
        XCTAssertEqual(resolvedPetEvents.count, 1)
    }

    func testDelayedNotificationAndPetDeliverWhenApprovalRemainsUnresolved() async throws {
        let suiteName = "attention-hook-deliver-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.notificationsEnabled = true
        preferences.notifyAgentAttention = true
        preferences.agentAutoRespondEnabled = true
        preferences.notificationCooldownSeconds = 0

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let session = try XCTUnwrap(workspace.selectedTab)
        let grant = try session.bindAgent(kind: .agy)

        let delayPlugin = makePlugin(
            id: "@test/agy-delay",
            hooks: [
                TerminalPluginAttentionHook(
                    id: "delay-agy",
                    channels: [.notification, .pet],
                    kinds: [.agy],
                    attentionKinds: [.approval],
                    action: .delay,
                    delayMilliseconds: 120,
                    exportName: nil,
                    when: .autoRespondEnabled,
                    preferenceName: nil,
                    priority: 100
                ),
            ]
        )

        var deliveredNotifications: [String] = []
        var deliveredPetEvents: [UUID] = []

        let coordinator = TerminalNotificationCoordinator.makeForTesting()
        coordinator.pluginProvider = { [delayPlugin] }
        coordinator.isAuthorizedOverride = true
        coordinator.isAppActiveOverride = false
        coordinator.notificationSink = { id, _, _, _ in deliveredNotifications.append(id) }
        coordinator.notificationRemovalSink = { _ in }
        coordinator.petAgentEventSink = { itemID, _, _, _, _ in deliveredPetEvents.append(itemID) }
        coordinator.petAgentResolvedSink = { _, _ in }
        coordinator.attach(workspace: workspace, preferences: preferences)

        try session.reportAgent(TerminalAgentReport(
            instanceID: grant.instanceID,
            runID: grant.runID,
            token: grant.token,
            sequence: 1,
            activity: .blocked,
            blockReason: .approval
        ))

        try await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(deliveredNotifications.isEmpty)
        XCTAssertTrue(deliveredPetEvents.isEmpty)

        // Remains unresolved -> both channels deliver after delay
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(deliveredNotifications.count, 1)
        XCTAssertEqual(deliveredPetEvents.count, 1)
    }

    func testDynamicJSExportAttentionHookRoundTrip() async throws {
        guard let node = nodeExecutable else {
            throw XCTSkip("Node executable not found for dynamic hook test")
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pluginDir = repoRoot.appendingPathComponent("examples/museterm-agy-optimizer", isDirectory: true)
        let pkgData = try Data(contentsOf: pluginDir.appendingPathComponent("package.json"))
        guard case .success(let draft) = TerminalPluginManifest.read(packageData: pkgData) else {
            return XCTFail("Failed to parse AGY Optimizer manifest")
        }
        // A separate, explicitly authorized provider exercises the generic JS path.
        let hook = TerminalPluginAttentionHook(
            id: "test-reminder", channels: [.notification, .pet], kinds: [.agy],
            attentionKinds: [.approval], action: nil, delayMilliseconds: 0,
            exportName: "hookAttentionReminder", when: .autoRespondEnabled,
            preferenceName: nil, priority: 100
        )
        let plugin = TerminalPlugin(
            id: "@test/authorized-reminder",
            directory: pluginDir,
            displayName: draft.displayName,
            version: draft.version,
            permissions: ["attention.hook"],
            commands: draft.commands,
            preferences: draft.preferences,
            screenProviders: draft.screenProviders,
            autoRespondProviders: draft.autoRespondProviders,
            keyRemaps: draft.keyRemaps,
            attentionHooks: [hook],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: draft.entry
        )

        let context = TerminalAttentionHookEventContext(
            tabID: UUID(),
            tabTitle: "agy",
            isAgent: true,
            agentKind: .agy,
            attentionKind: .approval,
            requiresAnswer: true,
            autoRespondEnabled: true,
            requestedChannels: [.notification, .pet]
        )
        let decisions = await TerminalAttentionHookCoordinator.evaluate(
            context: context,
            plugins: [plugin],
            nodeExecutable: node,
            sandbox: false,
            preferenceLookup: { _, _ in true }
        )
        XCTAssertEqual(decisions[.notification], .delay(milliseconds: 3000))
        XCTAssertEqual(decisions[.pet], .delay(milliseconds: 3000))
    }

    private func makePlugin(id: String, hooks: [TerminalPluginAttentionHook]) -> TerminalPlugin {
        TerminalPlugin(
            id: id,
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: id,
            version: "1.0.0",
            permissions: ["attention.hook"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            keyRemaps: [],
            attentionHooks: hooks,
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: ""
        )
    }

    private var nodeExecutable: URL? {
        for candidate in ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
            where FileManager.default.isExecutableFile(atPath: candidate) {
            return URL(fileURLWithPath: candidate)
        }
        return nil
    }
}
