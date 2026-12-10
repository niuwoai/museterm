import XCTest

final class TerminalCLIInstallerUITests: XCTestCase {
    @MainActor
    func testInstallCLIWritesExecutableAndUpdatesStatus() throws {
        continueAfterFailure = false
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-cli-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let installURL = root.appendingPathComponent("museterm")

        let app = XCUIApplication()
        defer {
            app.terminate()
            try? FileManager.default.removeItem(at: root)
        }
        app.launchEnvironment["MUSETERM_CLI_TEST_ROOT"] = root.path
        app.launchArguments = [
            "-AppleLanguages", "(en)",
            "-notifications.enabled", "NO",
            "-SUEnableAutomaticChecks", "NO",
        ]
        app.launch()

        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        app.buttons["Settings"].click()
        XCTAssertTrue(app.buttons["MCP & Tools"].waitForExistence(timeout: 5))
        app.buttons["MCP & Tools"].click()

        let installButton = app.buttons["Install CLI"]
        for _ in 0..<8 where !installButton.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(installButton.waitForExistence(timeout: 5))
        XCTAssertTrue(installButton.isHittable)

        installButton.click()

        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: installURL.path))
        let installed = try String(contentsOf: installURL, encoding: .utf8)
        XCTAssertTrue(installed.contains("VERSION = \""))
        XCTAssertTrue(app.buttons["Reinstall CLI"].waitForExistence(timeout: 5))
    }
}
