import Foundation
import XCTest
@testable import museterm

@MainActor
final class TerminalPluginScreenClassifierTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    // MARK: - Registry

    func testRegistrySelectsHighestPriorityEligibleProvider() {
        let low = screenProvider(id: "low", priority: 100)
        let high = screenProvider(id: "high", priority: 200)
        let lowPlugin = screenPlugin(id: "@example/low", providers: [low])
        let highPlugin = screenPlugin(id: "@example/high", providers: [high])

        XCTAssertEqual(
            TerminalPluginScreenRegistry.selection(for: .agy, plugins: [lowPlugin, highPlugin])?.provider.id,
            "high" as String?
        )

        var disabled = highPlugin
        disabled.enabled = false
        XCTAssertEqual(
            TerminalPluginScreenRegistry.selection(for: .agy, plugins: [lowPlugin, disabled])?.provider.id,
            "low" as String?
        )

        let withoutPermission = screenPlugin(id: "@example/high", providers: [high], permissions: ["palette"])
        XCTAssertEqual(
            TerminalPluginScreenRegistry.selection(for: .agy, plugins: [lowPlugin, withoutPermission])?.provider.id,
            "low" as String?
        )

        XCTAssertNil(TerminalPluginScreenRegistry.selection(for: .codex, plugins: [lowPlugin, highPlugin]))
    }

    func testRegistryMapsExecutableAliasOnlyForEligiblePlugins() {
        let provider = screenProvider(executables: ["agy-tui"])
        let plugin = screenPlugin(providers: [provider])
        XCTAssertEqual(
            TerminalPluginScreenRegistry.aliasKind(forExecutable: "/usr/local/bin/agy-tui", plugins: [plugin]),
            .agy
        )
        XCTAssertNil(TerminalPluginScreenRegistry.aliasKind(forExecutable: "/usr/local/bin/other", plugins: [plugin]))

        var disabled = plugin
        disabled.enabled = false
        XCTAssertNil(TerminalPluginScreenRegistry.aliasKind(forExecutable: "agy-tui", plugins: [disabled]))
    }

    // MARK: - Classifier

    func testClassifierThrottlesAndRunsOffTheMainThread() {
        let clock = LockedClock(0)
        let calls = LockedCounter()
        let detection = approvalDetection
        let classifier = TerminalPluginScreenClassifier(
            minimumInterval: 1.5,
            failureBackoff: 30,
            now: { clock.now },
            nodePath: { "/tmp/node" },
            runner: { _, _, _ in
                calls.increment()
                return .screen(detection)
            }
        )
        let selection = TerminalPluginScreenSelection(
            plugin: screenPlugin(providers: [screenProvider()]),
            provider: screenProvider()
        )
        let tab = tabContext()

        let first = expectation(description: "first")
        XCTAssertTrue(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { result in
            XCTAssertEqual(result, detection)
            first.fulfill()
        })
        wait(for: [first], timeout: 2)

        let dropped = expectation(description: "dropped")
        dropped.isInverted = true
        XCTAssertFalse(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in dropped.fulfill() })
        wait(for: [dropped], timeout: 0.2)
        XCTAssertEqual(calls.value, 1)

        clock.advance(2)
        let second = expectation(description: "second")
        XCTAssertTrue(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in second.fulfill() })
        wait(for: [second], timeout: 2)
        XCTAssertEqual(calls.value, 2)
    }

    func testClassifierAllowsOnlyOneInFlightClassification() {
        let clock = LockedClock(0)
        let detection = approvalDetection
        let first = expectation(description: "first")
        let classifier = TerminalPluginScreenClassifier(
            minimumInterval: 1.5,
            now: { clock.now },
            nodePath: { "/tmp/node" },
            runner: { _, _, _ in
                // Hold the work queue long enough for the second submission to observe
                // `inFlight` synchronously, without blocking the test's main thread.
                Thread.sleep(forTimeInterval: 0.3)
                return .screen(detection)
            }
        )
        let selection = TerminalPluginScreenSelection(
            plugin: screenPlugin(providers: [screenProvider()]),
            provider: screenProvider()
        )
        let tab = tabContext()

        XCTAssertTrue(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in first.fulfill() })

        XCTAssertFalse(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in })

        wait(for: [first], timeout: 2)
    }

    func testClassifierBacksOffAfterFailure() {
        let clock = LockedClock(0)
        let called = DispatchSemaphore(value: 0)
        let classifier = TerminalPluginScreenClassifier(
            minimumInterval: 0,
            failureBackoff: 30,
            now: { clock.now },
            nodePath: { "/tmp/node" },
            runner: { _, _, _ in
                called.signal()
                throw TerminalPluginError.timedOut
            }
        )
        let selection = TerminalPluginScreenSelection(
            plugin: screenPlugin(providers: [screenProvider()]),
            provider: screenProvider()
        )
        let tab = tabContext()

        XCTAssertTrue(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in })
        XCTAssertEqual(called.wait(timeout: .now() + 2), .success)
        let settled = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { settled.fulfill() }
        wait(for: [settled], timeout: 1)

        clock.advance(5)
        XCTAssertFalse(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in }, "failure backoff must suppress retries")

        clock.advance(31)
        XCTAssertTrue(classifier.classify(
            selection: selection, kind: .agy, screen: "approval", tab: tab, tabKey: "tab",
            sandboxContext: nil
        ) { _ in })
    }

    func testEvidenceRequiresSameRunKindScreenAndLifetime() {
        let runID = UUID()
        let evidence = TerminalPluginScreenEvidence(
            runID: runID, kind: .agy, screen: "approval",
            detection: approvalDetection, capturedAt: now
        )
        XCTAssertTrue(evidence.matches(runID: runID, kind: .agy, screen: "approval",
                                       now: now.addingTimeInterval(1)))
        XCTAssertFalse(evidence.matches(runID: UUID(), kind: .agy, screen: "approval",
                                        now: now.addingTimeInterval(1)))
        XCTAssertFalse(evidence.matches(runID: runID, kind: .codex, screen: "approval",
                                        now: now.addingTimeInterval(1)))
        XCTAssertFalse(evidence.matches(runID: runID, kind: .agy, screen: "other",
                                        now: now.addingTimeInterval(1)))
        XCTAssertFalse(evidence.matches(runID: runID, kind: .agy, screen: "approval",
                                        now: now.addingTimeInterval(16)))
    }

    // MARK: - Runner

    func testScreenRequestCarriesBoundedTailAndProviderExport() throws {
        let provider = screenProvider(executables: ["agy-tui"])
        let plugin = screenPlugin(providers: [provider])
        let call = TerminalPluginRunner.Call.screen(
            plugin: plugin, provider: provider, kind: .agy,
            screen: String(repeating: "x", count: TerminalAgentScreenRules.maximumCharacters + 10),
            tab: tabContext()
        )
        let request = try TerminalPluginRunner.requestObject(call)
        XCTAssertEqual(request["method"] as? String, "screen")
        let params = try XCTUnwrap(request["params"] as? [String: Any])
        XCTAssertEqual(params["export"] as? String, "classifyScreen")
        XCTAssertEqual(params["kind"] as? String, "agy")
        XCTAssertEqual(params["hostRulesVersion"] as? Int, TerminalAgentScreenRules.version)
        let screen = try XCTUnwrap(params["screen"] as? String)
        XCTAssertLessThanOrEqual(screen.count, TerminalAgentScreenRules.maximumCharacters)
        let bounds = try XCTUnwrap(params["bounds"] as? [String: Any])
        XCTAssertEqual(bounds["lines"] as? Int, TerminalAgentScreenRules.maximumLines)
        XCTAssertEqual(bounds["characters"] as? Int, TerminalAgentScreenRules.maximumCharacters)
    }

    func testScreenResultWhitelist() throws {
        let call = TerminalPluginRunner.Call.screen(
            plugin: screenPlugin(providers: [screenProvider()]),
            provider: screenProvider(), kind: .agy, screen: "approval", tab: tabContext()
        )
        func decode(_ result: [String: Any]) throws -> TerminalPluginResult {
            let data = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "result": result])
            return try TerminalPluginRunner.decode(data, expected: call)
        }

        XCTAssertEqual(
            try decode(["activity": "blocked", "blockReason": "approval", "confidence": "low"]),
            .screen(TerminalAgentScreenDetection(
                activity: .blocked, blockReason: .approval, reason: .pluginScreen
            ))
        )
        XCTAssertEqual(
            try decode(["activity": "unknown", "confidence": "low"]),
            .screen(TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen))
        )

        for invalid in [
            ["activity": "working", "confidence": "low"],
            ["activity": "idle", "confidence": "low"],
            ["activity": "exited", "confidence": "low"],
            ["activity": "blocked", "confidence": "low"],
            ["activity": "unknown", "blockReason": "approval", "confidence": "low"],
            ["activity": "blocked", "blockReason": "other", "confidence": "high"],
            ["activity": "blocked", "blockReason": "approval", "confidence": "low", "extra": true],
        ] {
            XCTAssertThrowsError(try decode(invalid), "\(invalid)")
        }
    }

    func testScreenCallRequiresPermissionBeforeStartingNode() {
        let plugin = screenPlugin(
            providers: [screenProvider()],
            permissions: ["palette"]
        )
        XCTAssertThrowsError(try TerminalPluginRunner.run(
            .screen(plugin: plugin, provider: screenProvider(), kind: .agy,
                    screen: "approval", tab: tabContext()),
            nodeExecutable: URL(fileURLWithPath: "/usr/bin/false")
        )) { error in
            XCTAssertEqual(error as? TerminalPluginError, .missingPermission("agent.screen.read"))
        }
    }

    func testScreenRoundTripThroughNodeWithoutSandbox() throws {
        let node = nodeExecutable
        try XCTSkipIf(node == "/usr/bin/false", "Node 22 is not installed")
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-screen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("dist"), withIntermediateDirectories: true)
        let script = """
        export async function classifyScreen(input) {
          return { activity: "blocked", blockReason: "approval", confidence: "low" }
        }
        """
        try Data(script.utf8).write(to: root.appendingPathComponent("dist/index.js"))
        let provider = screenProvider()
        let plugin = screenPlugin(providers: [provider], directory: root)
        let result = try TerminalPluginRunner.run(
            .screen(plugin: plugin, provider: provider, kind: .agy,
                    screen: "Allow calling this tool?", tab: tabContext()),
            nodeExecutable: URL(fileURLWithPath: node),
            sandbox: false
        )
        XCTAssertEqual(result, .screen(TerminalAgentScreenDetection(
            activity: .blocked, blockReason: .approval, reason: .pluginScreen
        )))
    }

    // MARK: - State machine

    func testMonitorAppliesPluginDetectionAsLowConfidence() {
        var monitor = TerminalAgentMonitor()
        let runID = UUID()
        monitor.observe(kind: .agy, runID: runID, source: .foregroundProcess,
                        screen: "approval", now: now) { _, _ in approvalDetection }
        XCTAssertEqual(monitor.snapshot?.activity, .blocked)
        XCTAssertEqual(monitor.snapshot?.blockReason, .approval)
        XCTAssertEqual(monitor.snapshot?.reason, .pluginScreen)
        XCTAssertEqual(monitor.snapshot?.confidence, .low)
    }

    func testPluginDetectionCannotOverrideIntegrationReporter() throws {
        var monitor = TerminalAgentMonitor()
        let grant = try monitor.bind(kind: .agy, now: now)
        try monitor.report(TerminalAgentReport(
            instanceID: grant.instanceID, runID: grant.runID, token: grant.token,
            sequence: 1, activity: .working
        ), now: now)
        monitor.observe(kind: .agy, runID: UUID(), source: .foregroundProcess,
                        screen: "approval", now: now) { _, _ in approvalDetection }
        XCTAssertEqual(monitor.snapshot?.activity, .working)
        XCTAssertEqual(monitor.snapshot?.source, .integration)
        XCTAssertNotEqual(monitor.snapshot?.reason, .pluginScreen)
    }

    func testToolRequestDecodesPluginIDForDebugCLI() throws {
        let data = try JSONSerialization.data(withJSONObject: [
            "id": UUID().uuidString,
            "action": "plugin_screen_test",
            "tab": "selected",
            "plugin": "@example/screen",
        ])
        let request = try JSONDecoder().decode(TerminalToolRequest.self, from: data)
        XCTAssertEqual(request.action, "plugin_screen_test")
        XCTAssertEqual(request.plugin, "@example/screen")
    }

    func testInstalledCLIScriptIsValidRubyAndContainsPluginCommand() throws {
        let script = MuseTermCLIInstaller.script
        XCTAssertTrue(script.contains("def command_plugin"))
        XCTAssertTrue(script.contains("when \"plugin\" then command_plugin(ARGV)"))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-cli-\(UUID().uuidString).rb")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(script.utf8).write(to: url)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = ["-c", url.path]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, message)
    }



    func testScreenDebugProducesSanitizedJSONWithoutScreenText() {
        let context = debugContext()
        let detection = approvalDetection
        let outcome = TerminalPluginScreenDebug.run(context) { _, _, _ in
            .screen(detection)
        }
        XCTAssertTrue(outcome.ok)
        XCTAssertTrue(outcome.message.contains("\"activity\":\"blocked\""))
        XCTAssertTrue(outcome.message.contains("\"blockReason\":\"approval\""))
        XCTAssertFalse(outcome.message.contains("SENTINEL_SECRET_SCREEN"))
        XCTAssertTrue(outcome.logSummary.contains("plugin=@example/screen"))
        XCTAssertTrue(outcome.logSummary.contains("kind=agy"))
        XCTAssertTrue(outcome.logSummary.contains("result=blocked/approval"))
        XCTAssertFalse(outcome.logSummary.contains("SENTINEL_SECRET_SCREEN"))
    }

    func testScreenDebugFailureIsSanitized() {
        let context = debugContext()
        let outcome = TerminalPluginScreenDebug.run(context) { _, _, _ in
            throw TerminalPluginError.timedOut
        }
        XCTAssertFalse(outcome.ok)
        XCTAssertTrue(outcome.message.contains("timeout"))
        XCTAssertFalse(outcome.message.contains("SENTINEL_SECRET_SCREEN"))
        XCTAssertTrue(outcome.logSummary.contains("result=failed"))
        XCTAssertTrue(outcome.logSummary.contains("error=timeout"))
    }

    // MARK: - Resident session

    func testResidentScreenSessionReusesProcess() throws {
        let node = nodeExecutable
        try XCTSkipIf(node == "/usr/bin/false", "Node 22 is not installed")
        let fixture = try residentFixture(script: """
        export async function classifyScreen() { return { activity: "unknown", confidence: "low" } }
        """)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let pool = TerminalPluginScreenSessionPool(requestTimeout: 2, startupTimeout: 3, idleInterval: 5)
        defer { pool.shutdown() }
        let call = TerminalPluginRunner.Call.screen(
            plugin: fixture.plugin, provider: fixture.provider, kind: .agy,
            screen: "approval", tab: tabContext()
        )
        let first = try pool.run(call, nodeExecutable: URL(fileURLWithPath: node),
                                 sandboxContext: sandboxContextForTests)
        let second = try pool.run(call, nodeExecutable: URL(fileURLWithPath: node),
                                  sandboxContext: sandboxContextForTests)
        XCTAssertEqual(first, .screen(TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen)))
        XCTAssertEqual(second, first)
        XCTAssertEqual(pool.sessionCount, 1, "the second call must reuse the resident process")
    }

    func testResidentScreenSessionTimesOutAndRemovesSession() throws {
        let node = nodeExecutable
        try XCTSkipIf(node == "/usr/bin/false", "Node 22 is not installed")
        let fixture = try residentFixture(script: """
        export async function classifyScreen() { await new Promise(() => {}) }
        """)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let pool = TerminalPluginScreenSessionPool(requestTimeout: 0.2, startupTimeout: 3, idleInterval: 5)
        defer { pool.shutdown() }
        let call = TerminalPluginRunner.Call.screen(
            plugin: fixture.plugin, provider: fixture.provider, kind: .agy,
            screen: "approval", tab: tabContext()
        )
        XCTAssertThrowsError(try pool.run(call, nodeExecutable: URL(fileURLWithPath: node),
                                          sandboxContext: sandboxContextForTests)) { error in
            XCTAssertEqual(error as? TerminalPluginError, .timedOut)
        }
        XCTAssertEqual(pool.sessionCount, 0)
    }

    func testResidentScreenSessionExitsWhenIdle() throws {
        let node = nodeExecutable
        try XCTSkipIf(node == "/usr/bin/false", "Node 22 is not installed")
        let fixture = try residentFixture(script: """
        export async function classifyScreen() { return { activity: "unknown", confidence: "low" } }
        """)
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let pool = TerminalPluginScreenSessionPool(requestTimeout: 2, startupTimeout: 3, idleInterval: 0.2)
        defer { pool.shutdown() }
        let call = TerminalPluginRunner.Call.screen(
            plugin: fixture.plugin, provider: fixture.provider, kind: .agy,
            screen: "approval", tab: tabContext()
        )
        _ = try pool.run(call, nodeExecutable: URL(fileURLWithPath: node),
                         sandboxContext: sandboxContextForTests)
        XCTAssertEqual(pool.sessionCount, 1)
        let waited = expectation(description: "idle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { waited.fulfill() }
        wait(for: [waited], timeout: 2)
        pool.pruneStopped()
        XCTAssertEqual(pool.sessionCount, 0)
    }

    // MARK: - Helpers

    private var sandboxContextForTests: TerminalPluginSandbox.Context {
        TerminalPluginSandbox.Context(
            shortcutDirectory: "/tmp/shortcuts",
            secretDirectory: "/tmp/secrets",
            toolBridgeDirectory: "/tmp/tools",
            homeDirectory: "/tmp/home"
        )
    }

    private func residentFixture(script: String) throws -> (root: URL, plugin: TerminalPlugin,
                                                            provider: TerminalPluginScreenProvider) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-resident-\(UUID().uuidString)", isDirectory: true)
        let dist = root.appendingPathComponent("dist", isDirectory: true)
        try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
        try Data(script.utf8).write(to: dist.appendingPathComponent("index.js"))
        let provider = screenProvider()
        return (root, screenPlugin(providers: [provider], directory: root), provider)
    }

    private func debugContext() -> TerminalPluginScreenDebugContext {
        let provider = screenProvider()
        return TerminalPluginScreenDebugContext(
            plugin: screenPlugin(providers: [provider]),
            provider: provider,
            kind: .agy,
            screen: "SENTINEL_SECRET_SCREEN",
            tab: tabContext(),
            nodePath: "/tmp/node",
            sandboxContext: TerminalPluginSandbox.Context(
                shortcutDirectory: "/tmp/shortcuts",
                secretDirectory: "/tmp/secrets",
                toolBridgeDirectory: "/tmp/tools",
                homeDirectory: "/tmp/home"
            )
        )
    }

    private var approvalDetection: TerminalAgentScreenDetection {
        TerminalAgentScreenDetection(activity: .blocked, blockReason: .approval, reason: .pluginScreen)
    }

    private func screenProvider(id: String = "agy-mcp",
                                kinds: [TerminalAgentKind] = [.agy],
                                executables: [String] = [],
                                export: String = "classifyScreen",
                                ruleVersion: Int = 1,
                                priority: Int = 100) -> TerminalPluginScreenProvider {
        TerminalPluginScreenProvider(
            id: id, kinds: kinds, executables: executables,
            exportName: export, ruleVersion: ruleVersion, priority: priority
        )
    }

    private func screenPlugin(id: String = "@example/screen",
                              providers: [TerminalPluginScreenProvider],
                              permissions: [String] = ["palette", "agent.screen.read"],
                              directory: URL = URL(fileURLWithPath: "/tmp"),
                              enabled: Bool = true) -> TerminalPlugin {
        TerminalPlugin(
            id: id, directory: directory, displayName: "Screen", version: "0.1.0",
            permissions: permissions, commands: [], preferences: [], screenProviders: providers,
            autoRespondProviders: [], suggestExport: nil, recordingExport: nil, enabled: enabled,
            source: "local", entry: "dist/index.js"
        )
    }

    private func tabContext() -> TerminalPluginTabContext {
        TerminalPluginTabContext(
            id: "tab", targetKind: "local", environment: "local", targetName: "",
            user: nil, host: nil, workingDirectory: nil, shell: nil
        )
    }

    private var nodeExecutable: String {
        if let override = ProcessInfo.processInfo.environment["MUSETERM_TEST_NODE"], !override.isEmpty {
            return override
        }
        for candidate in ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
            where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return "/usr/bin/false"
    }
}

private final class LockedClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval

    init(_ value: TimeInterval) {
        self.value = value
    }

    var now: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func advance(_ delta: TimeInterval) {
        lock.lock()
        value += delta
        lock.unlock()
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}
