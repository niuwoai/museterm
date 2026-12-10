import XCTest

final class TerminalPluginUITests: XCTestCase {
    @MainActor
    func testPluginScreenDebugButtonRunsFixtureClassifier() throws {
        continueAfterFailure = false
        guard let node = nodeExecutable else {
            throw XCTSkip("Node 22 is not installed")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-ui-\(UUID().uuidString)", isDirectory: true)
        try createFixturePlugin(at: root)

        let app = XCUIApplication()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: root)
        }
        app.launchEnvironment["MUSETERM_PLUGIN_TEST_ROOT"] = root.path
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-notifications.enabled", "NO",
            "-SUEnableAutomaticChecks", "NO",
            "-agent.monitoringEnabled", "YES",
            "-ui-testing-agent-state",
            "-plugin.node.path", node,
        ]
        app.launch()

        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Settings"].click()
        XCTAssertTrue(app.buttons["Plugins"].waitForExistence(timeout: 5))
        app.buttons["Plugins"].click()
        XCTAssertTrue(app.staticTexts["UI Screen Fixture"].waitForExistence(timeout: 5))

        let testButton = app.buttons["Test on current screen"]
        XCTAssertTrue(testButton.waitForExistence(timeout: 5))
        for _ in 0..<3 where !testButton.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(testButton.isHittable)
        testButton.click()
        for _ in 0..<2 {
            testButton.swipeUp()
        }

        let result = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", "\"activity\"", "\"activity\"")
        ).firstMatch
        if !result.waitForExistence(timeout: 10) {
            testButton.swipeUp()
            let diagnostic = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@ OR label CONTAINS %@ OR value CONTAINS %@",
                            "plugin_screen_test", "plugin_screen_test", "Select a local tab", "Select a local tab")
            ).firstMatch
            print(app.debugDescription)
            XCTFail("Expected the fixture classifier's JSON; status="
                + (diagnostic.exists ? (diagnostic.label.isEmpty ? diagnostic.value as? String ?? "" : diagnostic.label) : "none"))
        }
    }

    private func createFixturePlugin(at root: URL) throws {
        let pluginDirectory = root.appendingPathComponent("@example__ui-screen", isDirectory: true)
        let dist = pluginDirectory.appendingPathComponent("dist", isDirectory: true)
        try FileManager.default.createDirectory(at: dist, withIntermediateDirectories: true)
        let package: [String: Any] = [
            "name": "@example/ui-screen",
            "version": "0.1.0",
            "type": "module",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": "*"],
                "entry": "dist/index.js",
                "displayName": ["en": "UI Screen Fixture", "zh-Hans": "UI 屏幕夹具"],
                "permissions": ["palette", "agent.screen.read"],
                "commands": [[
                    "id": "status",
                    "title": ["en": "Status", "zh-Hans": "状态"],
                    "export": "status",
                ]],
                "screenProviders": [[
                    "id": "fixture",
                    "kinds": ["codex"],
                    "export": "classifyScreen",
                    "ruleVersion": 1,
                    "priority": 100,
                ]],
            ] as [String: Any],
        ]
        try JSONSerialization.data(withJSONObject: package)
            .write(to: pluginDirectory.appendingPathComponent("package.json"))
        let script = """
        export async function status() {
          return { type: "message", title: "ok" }
        }
        export async function classifyScreen(input) {
          return { activity: "unknown", confidence: "low" }
        }
        """
        try Data(script.utf8).write(to: dist.appendingPathComponent("index.js"))
        let state: [String: Any] = [
            "@example/ui-screen": [
                "enabled": true,
                "source": "local",
                "confirmedPermissions": ["palette", "agent.screen.read"],
            ],
        ]
        try JSONSerialization.data(withJSONObject: state)
            .write(to: root.appendingPathComponent("state.json"))
    }

    private var nodeExecutable: String? {
        if let override = ProcessInfo.processInfo.environment["MUSETERM_TEST_NODE"], !override.isEmpty {
            return override
        }
        for candidate in ["/opt/homebrew/bin/node", "/usr/local/bin/node", "/usr/bin/node"]
            where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }
}
