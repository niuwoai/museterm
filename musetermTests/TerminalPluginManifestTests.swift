import XCTest
@testable import museterm

@MainActor
final class TerminalPluginManifestTests: XCTestCase {
    func testRejectsMissingChineseIllegalPermissionAndWrongSchemaVersion() throws {
        let missing = try manifest(removing: "schemaVersion")
        XCTAssertTrue(issues(missing).contains { $0.path == "/museterm/schemaVersion" })

        var withoutChinese = example
        var museterm = withoutChinese["museterm"] as! [String: Any]
        museterm["displayName"] = ["en": "Deploy"]
        withoutChinese["museterm"] = museterm
        XCTAssertTrue(issues(withoutChinese).contains { $0.path == "/museterm/displayName" })

        var illegal = example
        var illegalManifest = illegal["museterm"] as! [String: Any]
        illegalManifest["permissions"] = ["palette", "pty.read"]
        illegal["museterm"] = illegalManifest
        XCTAssertTrue(issues(illegal).contains { $0.path == "/museterm/permissions/1" })

        var wrongVersion = example
        var versionManifest = wrongVersion["museterm"] as! [String: Any]
        versionManifest["schemaVersion"] = 2
        wrongVersion["museterm"] = versionManifest
        XCTAssertTrue(issues(wrongVersion).contains { $0.path == "/museterm/schemaVersion" })
    }

    func testReleaseDoesNotCoverItsOwnReleaseCandidate() {
        XCTAssertEqual(TerminalPluginManifest.versionRangeCovers(">=1.262.0", "1.262.0-rc2"), false)
        XCTAssertEqual(TerminalPluginManifest.versionRangeCovers(">=1.262.0-rc2", "1.262.0-rc2"), true)
        XCTAssertEqual(TerminalPluginManifest.versionRangeCovers("*", "1.262.0-rc2"), true)
    }

    func testVersionRangeCanExcludeAnOlderBuildWithTheSameReleaseNumber() {
        let range = ">=1.279.0-rc1 <1.279.0 || >=1.279.1-rc1"
        for (version, expected) in [
            ("1.278.9", false), ("1.279.0-rc0", false), ("1.279.0-rc1", true),
            ("1.279.0-rc2", true), ("1.279.0", false), ("1.279.1-rc0", false),
            ("1.279.1-rc1", true), ("1.279.1", true), ("1.280.0", true),
        ] {
            XCTAssertEqual(TerminalPluginManifest.versionRangeCovers(range, version), expected, version)
        }
    }

    func testInvalidVersionClauseRejectsEntireRangeEvenAfterAMatch() {
        for range in [
            ">1.0.0", ">=1.0.0 || >1.1.0", ">=1.0.0 ||", "|| >=1.0.0",
            ">=1.0.0 <=2.0.0", ">=1.0.0 <1.0.0", ">=1.0.0 <2.0.0 <3.0.0",
        ] {
            XCTAssertNil(TerminalPluginManifest.versionRangeCovers(range, "1.1.0"), range)
        }
    }

    func testDropdownDefaultMustBeOneOfTheChoices() {
        var package = example
        var manifest = package["museterm"] as! [String: Any]
        manifest["preferences"] = [[
            "name": "target",
            "type": "dropdown",
            "title": ["en": "Target", "zh-Hans": "目标"],
            "data": [[
                "title": ["en": "Staging", "zh-Hans": "预发"],
                "value": "staging",
            ]],
            "default": "production",
        ]]
        package["museterm"] = manifest
        XCTAssertTrue(issues(package).contains { $0.path == "/museterm/preferences/0/default" })
    }

    func testRecordingPayloadKeepsOnlyTheAllowlist() throws {
        let event = TerminalPluginRecordingEvent(
            id: "1", title: "Saved", eventCount: 2, durationMilliseconds: 10,
            hasProtectedInput: true, requiresUserAuthentication: false, allowsAutomationPlayback: true
        )
        let plugin = TerminalPlugin(
            id: "@example/ledger", directory: URL(fileURLWithPath: "/tmp"), displayName: "Ledger",
            version: "0.1.0", permissions: ["recording.observe"], commands: [], preferences: [],
            screenProviders: [], autoRespondProviders: [],
            suggestExport: nil, recordingExport: "onRecording", enabled: true, source: "local",
            entry: "dist/index.js"
        )
        let request = try TerminalPluginRunner.requestObject(.recording(plugin: plugin, event: event))
        let payload = ((request["params"] as! [String: Any])["event"] as! [String: Any])["shortcut"] as! [String: Any]
        XCTAssertEqual(Set(payload.keys), Set(TerminalPluginRecording.allowedFields))
        XCTAssertNil(payload["events"])
        XCTAssertNil(payload["protectedBytesReference"])
    }

    func testSandboxDeniesVaultToolsKeychainAndNetwork() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let root = home
            .appendingPathComponent("Library/Caches/MuseTermPluginSandboxTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertTrue(root.path.hasPrefix(home.path + "/"))
        let plugin = root.appendingPathComponent("plugin", isDirectory: true)
        let scratch = root.appendingPathComponent("tmp", isDirectory: true)
        try FileManager.default.createDirectory(at: plugin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try Data("owned".utf8).write(to: plugin.appendingPathComponent("owned.txt"))
        let profile = scratch.appendingPathComponent("plugin.sb")
        let paths = TerminalPluginSandbox.Paths(
            pluginDirectory: plugin.path,
            temporaryDirectory: scratch.path,
            shortcutDirectory: root.appendingPathComponent("shortcuts").path,
            secretDirectory: plugin.appendingPathComponent("protected-secrets").path,
            toolBridgeDirectory: root.appendingPathComponent("tools").path,
            homeDirectory: home.path
        )
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: paths.shortcutDirectory), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: URL(fileURLWithPath: paths.toolBridgeDirectory), withIntermediateDirectories: true)
        try Data("secret".utf8).write(to: URL(fileURLWithPath: paths.shortcutDirectory).appendingPathComponent("protected-vault.key"))
        let secretDirectory = URL(fileURLWithPath: paths.secretDirectory)
        try FileManager.default.createDirectory(at: secretDirectory, withIntermediateDirectories: true)
        for filename in ["vault.key", "vault.json"] {
            try Data("fixture".utf8).write(to: secretDirectory.appendingPathComponent(filename))
        }
        try Data("nope".utf8).write(to: root.appendingPathComponent("sibling.txt"))
        try TerminalPluginSandbox.profile(for: paths).write(to: profile, atomically: true, encoding: .utf8)

        XCTAssertEqual(try run(profile, ["/bin/cat", plugin.appendingPathComponent("owned.txt").path]).status, 0)
        XCTAssertNotEqual(try run(profile, ["/bin/cat", root.appendingPathComponent("sibling.txt").path]).status, 0)
        XCTAssertNotEqual(try run(profile, ["/bin/cat", paths.shortcutDirectory + "/protected-vault.key"]).status, 0)
        for filename in ["vault.key", "vault.json"] {
            let path = secretDirectory.appendingPathComponent(filename).path
            XCTAssertNotEqual(try run(profile, ["/bin/cat", path]).status, 0)
            XCTAssertNotEqual(try run(profile, ["/usr/bin/touch", path]).status, 0)
        }
        XCTAssertNotEqual(try run(profile, ["/bin/ls", paths.toolBridgeDirectory]).status, 0)
        XCTAssertNotEqual(try run(profile, ["/usr/bin/nc", "-z", "-G", "2", "example.com", "443"]).status, 0)
        let keychain = try run(profile, ["/usr/bin/security", "find-generic-password", "-s", "com.museterm.credentials"])
        XCTAssertNotEqual(keychain.status, 0)
    }

    func testPluginMessageRoundTripWithoutSandbox() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-run-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("dist"), withIntermediateDirectories: true)
        try Data(JSONSerialization.data(withJSONObject: example)).write(to: source.appendingPathComponent("package.json"))
        let script = """
        export async function deployStaging() {
          return { type: "message", title: "ready", body: "one" }
        }
        """
        try Data(script.utf8).write(to: source.appendingPathComponent("dist/index.js"))
        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"))
        try store.installLocal(from: source)
        store.setEnabled(true, id: "@example/museterm-deploy")
        let plugin = try XCTUnwrap(store.plugins.first)
        let tab = TerminalPluginTabContext(
            id: "tab", targetKind: "local", environment: "local", targetName: "", user: nil,
            host: nil, workingDirectory: nil, shell: nil
        )
        let node = nodeExecutable
        let result = try TerminalPluginRunner.run(
            .command(plugin: plugin, exportName: "deployStaging", commandID: "staging", tab: tab),
            nodeExecutable: URL(fileURLWithPath: node),
            sandbox: false
        )
        XCTAssertEqual(result, .message(title: "ready", body: "one"))
        try? FileManager.default.removeItem(at: root)
    }

    /// The host never looks Node up on `PATH`. Tests accept an override, then Homebrew, then `/usr/bin/node`.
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

    private func run(_ profile: URL, _ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        process.arguments = ["-f", profile.path] + arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return (process.terminationStatus, output)
    }

    func testCatalogInstallStaysDisabledAndKeepsTheDeclaredEntry() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-catalog-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = root.appendingPathComponent("catalog", isDirectory: true)
        let packageDirectory = catalog
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent("@example/museterm-deploy", isDirectory: true)
        try FileManager.default.createDirectory(at: packageDirectory.appendingPathComponent("dist"), withIntermediateDirectories: true)
        try Data(JSONSerialization.data(withJSONObject: example)).write(to: packageDirectory.appendingPathComponent("package.json"))
        try Data("export {}".utf8).write(to: packageDirectory.appendingPathComponent("dist/index.js"))
        let index = [["name": "@example/museterm-deploy", "version": "0.1.0", "description": "Deploy"]]
        try JSONSerialization.data(withJSONObject: index).write(to: catalog.appendingPathComponent("index.json"))

        let loaded = TerminalPluginCatalog.load(directory: catalog)
        XCTAssertEqual(loaded.plugins.map(\.name), ["@example/museterm-deploy"])
        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"))
        try store.installFromCatalog(
            packageName: "@example/museterm-deploy",
            version: "0.1.0",
            catalogDirectory: catalog,
            nodeExecutable: URL(fileURLWithPath: nodeExecutable)
        )
        let plugin = try XCTUnwrap(store.plugins.first)
        XCTAssertEqual(plugin.enabled, false)
        XCTAssertEqual(plugin.source, "catalog:0.1.0")
        XCTAssertEqual(plugin.entry, "dist/index.js")
        XCTAssertTrue(FileManager.default.fileExists(atPath: plugin.entryURL.path))
    }

    func testLocalInstallStaysDisabledUntilEnabled() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-test-\(UUID().uuidString)", isDirectory: true)
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: example)
        try data.write(to: source.appendingPathComponent("package.json"))
        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"))
        try store.installLocal(from: source)
        XCTAssertEqual(store.plugins.map(\.enabled), [false])
        store.setEnabled(true, id: "@example/museterm-deploy")
        XCTAssertEqual(store.plugins.map(\.enabled), [true])
        try? FileManager.default.removeItem(at: root)
    }

    func testScreenProvidersRequirePermissionAndRejectInvalidShape() {
        func providerIssues(_ provider: [String: Any],
                            permissions: [String] = ["palette", "agent.screen.read"]) -> [TerminalPluginIssue] {
            var package = example
            var manifest = package["museterm"] as! [String: Any]
            manifest["permissions"] = permissions
            manifest["screenProviders"] = [provider]
            package["museterm"] = manifest
            return issues(package)
        }

        let valid: [String: Any] = [
            "id": "agy-mcp",
            "kinds": ["agy"],
            "executables": ["agy-tui"],
            "export": "classifyScreen",
            "ruleVersion": 1,
            "priority": 100,
        ]
        XCTAssertTrue(providerIssues(valid).isEmpty, "\(providerIssues(valid))")

        XCTAssertTrue(providerIssues(valid, permissions: ["palette"])
            .contains { $0.path == "/museterm/permissions" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["unknown"], "export": "classifyScreen"])
            .contains { $0.path == "/museterm/screenProviders/0/kinds" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy"], "export": "bad-name"])
            .contains { $0.path == "/museterm/screenProviders/0/export" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy"], "export": "classifyScreen", "ruleVersion": 0])
            .contains { $0.path == "/museterm/screenProviders/0/ruleVersion" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy"], "export": "classifyScreen", "priority": 999])
            .contains { $0.path == "/museterm/screenProviders/0/priority" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy"], "export": "classifyScreen", "executables": ["agy"]])
            .contains { $0.path == "/museterm/screenProviders/0/executables/0" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy", "codex"], "export": "classifyScreen", "executables": ["agy-tui"]])
            .contains { $0.path == "/museterm/screenProviders/0/kinds" })
        XCTAssertTrue(providerIssues(["id": "agy-mcp", "kinds": ["agy"], "export": "classifyScreen", "extra": true])
            .contains { $0.path == "/museterm/screenProviders/0" })
    }

    func testAutoRespondProvidersRequirePermissionAndRejectInvalidShape() {
        func providerIssues(_ provider: [String: Any],
                            permissions: [String] = ["palette", "agent.auto_respond"]) -> [TerminalPluginIssue] {
            var package = example
            var manifest = package["museterm"] as! [String: Any]
            manifest["permissions"] = permissions
            manifest["autoRespondProviders"] = [provider]
            package["museterm"] = manifest
            return issues(package)
        }

        let valid: [String: Any] = [
            "id": "agy-default",
            "kinds": ["agy"],
            "export": "proposeAutoRespond",
            "priority": 100,
        ]
        XCTAssertTrue(providerIssues(valid).isEmpty, "\(providerIssues(valid))")

        XCTAssertTrue(providerIssues(valid, permissions: ["palette"])
            .contains { $0.path == "/museterm/permissions" })
        XCTAssertTrue(providerIssues(["id": "agy-default", "kinds": ["unknown"], "export": "proposeAutoRespond"])
            .contains { $0.path == "/museterm/autoRespondProviders/0/kinds" })
        XCTAssertTrue(providerIssues(["id": "agy-default", "kinds": ["agy"], "export": "propose-auto"])
            .contains { $0.path == "/museterm/autoRespondProviders/0/export" })
        XCTAssertTrue(providerIssues(["id": "agy-default", "kinds": ["agy"], "export": "proposeAutoRespond", "priority": 999])
            .contains { $0.path == "/museterm/autoRespondProviders/0/priority" })
    }

    func testInstalledPluginCarriesScreenProviders() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-screen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var package = example
        var manifest = package["museterm"] as! [String: Any]
        manifest["permissions"] = ["palette", "agent.screen.read"]
        manifest["screenProviders"] = [[
            "id": "agy-mcp",
            "kinds": ["agy"],
            "executables": ["agy-tui"],
            "export": "classifyScreen",
            "ruleVersion": 2,
            "priority": 100,
        ]]
        package["museterm"] = manifest
        try Data(JSONSerialization.data(withJSONObject: package))
            .write(to: source.appendingPathComponent("package.json"))

        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"))
        try store.installLocal(from: source)
        let plugin = try XCTUnwrap(store.plugins.first)
        XCTAssertEqual(plugin.screenProviders, [TerminalPluginScreenProvider(
            id: "agy-mcp",
            kinds: [.agy],
            executables: ["agy-tui"],
            exportName: "classifyScreen",
            ruleVersion: 2,
            priority: 100
        )])
    }

    func testPermissionGrowthDisablesPluginUntilReconfirmed() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-growth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let packageURL = source.appendingPathComponent("package.json")
        try Data(JSONSerialization.data(withJSONObject: example)).write(to: packageURL)

        let pluginsDirectory = root.appendingPathComponent("Plugins")
        let store = TerminalPluginStore(directory: pluginsDirectory)
        try store.installLocal(from: source)
        store.setEnabled(true, id: "@example/museterm-deploy")
        XCTAssertEqual(store.plugins.first?.enabled, true)

        // Simulate a plugin update that adds a permission without a new confirmation.
        let installedPackage = pluginsDirectory
            .appendingPathComponent("@example__museterm-deploy", isDirectory: true)
            .appendingPathComponent("package.json")
        var updated = try JSONSerialization.jsonObject(with: Data(contentsOf: installedPackage)) as! [String: Any]
        var updatedManifest = updated["museterm"] as! [String: Any]
        updatedManifest["permissions"] = ["palette", "terminal.fill", "agent.screen.read"]
        updated["museterm"] = updatedManifest
        try Data(JSONSerialization.data(withJSONObject: updated)).write(to: installedPackage)

        store.reload()
        XCTAssertEqual(store.plugins.first?.enabled, false, "A new permission must require confirmation")
        XCTAssertEqual(store.plugins.first?.requiresPermissionReview, true)

        store.setEnabled(true, id: "@example/museterm-deploy")
        XCTAssertEqual(store.plugins.first?.enabled, true)
        XCTAssertEqual(store.plugins.first?.requiresPermissionReview, false)
    }

    func testRemovingTheExtraPermissionClearsTheReviewHint() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-review-clear-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let packageURL = source.appendingPathComponent("package.json")
        try Data(JSONSerialization.data(withJSONObject: example)).write(to: packageURL)

        let pluginsDirectory = root.appendingPathComponent("Plugins")
        let store = TerminalPluginStore(directory: pluginsDirectory)
        try store.installLocal(from: source)
        store.setEnabled(true, id: "@example/museterm-deploy")

        let installedPackage = pluginsDirectory
            .appendingPathComponent("@example__museterm-deploy", isDirectory: true)
            .appendingPathComponent("package.json")
        var updated = try JSONSerialization.jsonObject(with: Data(contentsOf: installedPackage)) as! [String: Any]
        var manifest = updated["museterm"] as! [String: Any]
        manifest["permissions"] = ["palette", "terminal.fill", "agent.screen.read"]
        updated["museterm"] = manifest
        try Data(JSONSerialization.data(withJSONObject: updated)).write(to: installedPackage)
        store.reload()
        XCTAssertEqual(store.plugins.first?.requiresPermissionReview, true)

        // A later plugin update removes the extra permission; the hint should disappear.
        manifest["permissions"] = ["palette", "terminal.fill"]
        updated["museterm"] = manifest
        try Data(JSONSerialization.data(withJSONObject: updated)).write(to: installedPackage)
        store.reload()
        XCTAssertEqual(store.plugins.first?.requiresPermissionReview, false)
        XCTAssertEqual(store.plugins.first?.enabled, false)
    }

    func testLegacyEnabledStateWithoutPermissionSnapshotIsGrandfatheredOnce() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data(JSONSerialization.data(withJSONObject: example))
            .write(to: source.appendingPathComponent("package.json"))

        let pluginsDirectory = root.appendingPathComponent("Plugins")
        let store = TerminalPluginStore(directory: pluginsDirectory)
        try store.installLocal(from: source)
        let legacyState = ["@example/museterm-deploy": ["enabled": true, "source": "local"]]
        try Data(JSONSerialization.data(withJSONObject: legacyState))
            .write(to: pluginsDirectory.appendingPathComponent("state.json"))

        let reloaded = TerminalPluginStore(directory: pluginsDirectory)
        XCTAssertEqual(reloaded.plugins.first?.enabled, true)
        XCTAssertEqual(reloaded.plugins.first?.requiresPermissionReview, false)
        let state = try JSONSerialization.jsonObject(
            with: Data(contentsOf: pluginsDirectory.appendingPathComponent("state.json"))
        ) as! [String: Any]
        let record = state["@example/museterm-deploy"] as! [String: Any]
        XCTAssertEqual(Set(record["confirmedPermissions"] as? [String] ?? []), Set(["palette", "terminal.fill"]))
    }

    func testLegacyStateNeverGrandfathersScreenPermission() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-legacy-screen-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        var package = example
        var manifest = package["museterm"] as! [String: Any]
        manifest["permissions"] = ["palette", "agent.screen.read"]
        package["museterm"] = manifest
        try Data(JSONSerialization.data(withJSONObject: package))
            .write(to: source.appendingPathComponent("package.json"))

        let pluginsDirectory = root.appendingPathComponent("Plugins")
        let store = TerminalPluginStore(directory: pluginsDirectory)
        try store.installLocal(from: source)
        let legacyState = ["@example/museterm-deploy": ["enabled": true, "source": "local"]]
        try Data(JSONSerialization.data(withJSONObject: legacyState))
            .write(to: pluginsDirectory.appendingPathComponent("state.json"))

        let reloaded = TerminalPluginStore(directory: pluginsDirectory)
        XCTAssertEqual(reloaded.plugins.first?.enabled, false,
                       "A legacy enabled plugin must not gain the new screen permission without consent")
        XCTAssertEqual(reloaded.plugins.first?.requiresPermissionReview, true)
    }

    func testPreferenceValuesReadHostOwnedDefaults() {
        let preferences = [
            TerminalPluginPreference(name: "region", kind: .text, title: "Region", choices: []),
            TerminalPluginPreference(name: "notify", kind: .boolean, title: "Notify", choices: []),
            TerminalPluginPreference(name: "mode", kind: .dropdown, title: "Mode",
                                     choices: [.init(title: "Fast", value: "fast")]),
        ]
        let plugin = TerminalPlugin(
            id: "@example/prefs", directory: URL(fileURLWithPath: "/tmp"), displayName: "Prefs",
            version: "0.1.0", permissions: ["palette"], commands: [], preferences: preferences,
            screenProviders: [], autoRespondProviders: [], suggestExport: nil, recordingExport: nil,
            enabled: true, source: "local", entry: "dist/index.js"
        )
        let key = "plugin.preferences.\(plugin.id)"
        UserDefaults.standard.set(["region": "us", "notify": true, "mode": "fast"], forKey: key)
        defer { UserDefaults.standard.removeObject(forKey: key) }

        let values = TerminalPluginRunner.preferenceValues(plugin)
        XCTAssertEqual(values["region"] as? String, "us")
        XCTAssertEqual(values["notify"] as? Bool, true)
        XCTAssertEqual(values["mode"] as? String, "fast")
    }

    func testSidecarPanelWidthBoundsValidationAndBackwardCompatibility() throws {
        func sidecarIssues(
            _ panelOverrides: [String: Any],
            permissions: [String] = ["sidecar.panel"]
        ) -> [TerminalPluginIssue] {
            var panel: [String: Any] = [
                "id": "custom-panel",
                "title": ["en": "Custom", "zh-Hans": "自定义"],
                "kind": "webview",
                "export": "createCustom",
                "webEntry": "web/index.html",
            ]
            for (k, v) in panelOverrides { panel[k] = v }
            let pkg: [String: Any] = [
                "name": "@example/sidecar-bounds",
                "version": "1.0.0",
                "museterm": [
                    "schemaVersion": 1,
                    "engines": ["museterm": ">=1.281.0"],
                    "entry": "dist/index.js",
                    "displayName": ["en": "Sidecar Bounds", "zh-Hans": "侧边栏宽度"],
                    "permissions": permissions,
                    "sidecarPanels": [panel],
                ] as [String: Any],
            ]
            switch TerminalPluginManifest.read(package: pkg, appVersion: "1.281.0") {
            case .success: return []
            case .failure(let failure): return failure.issues
            }
        }

        // Omitting maxWidth stays backward compatible
        XCTAssertTrue(sidecarIssues(["minWidth": 320, "defaultWidth": 420]).isEmpty)
        // Valid full min/default/max bounds
        XCTAssertTrue(sidecarIssues(["minWidth": 320, "defaultWidth": 480, "maxWidth": 840]).isEmpty)
        // Exact host boundary values
        XCTAssertTrue(sidecarIssues(["minWidth": 280, "defaultWidth": 280, "maxWidth": 1200]).isEmpty)

        // Missing sidecar.panel permission
        XCTAssertTrue(sidecarIssues([:], permissions: ["palette"]).contains { $0.path == "/museterm/permissions" })

        // Out-of-range maxWidth and boolean values
        XCTAssertTrue(sidecarIssues(["maxWidth": 240]).contains { $0.path == "/museterm/sidecarPanels/0/maxWidth" })
        XCTAssertTrue(sidecarIssues(["maxWidth": 1400]).contains { $0.path == "/museterm/sidecarPanels/0/maxWidth" })
        XCTAssertTrue(sidecarIssues(["maxWidth": true]).contains { $0.path == "/museterm/sidecarPanels/0/maxWidth" })
        XCTAssertTrue(sidecarIssues(["minWidth": true]).contains { $0.path == "/museterm/sidecarPanels/0/minWidth" })

        // Ordering violations: minWidth > maxWidth, defaultWidth < minWidth, defaultWidth > maxWidth
        XCTAssertTrue(sidecarIssues(["minWidth": 600, "maxWidth": 500]).contains { $0.path == "/museterm/sidecarPanels/0/maxWidth" })
        XCTAssertTrue(sidecarIssues(["minWidth": 500, "defaultWidth": 400, "maxWidth": 700]).contains { $0.path == "/museterm/sidecarPanels/0/defaultWidth" })
        XCTAssertTrue(sidecarIssues(["minWidth": 320, "defaultWidth": 750, "maxWidth": 600]).contains { $0.path == "/museterm/sidecarPanels/0/defaultWidth" })
    }

    func testCommandResultSidecarOpenAndCloseEnforcePermissionAndOwnership() throws {
        let panel = TerminalPluginSidecarPanel(
            id: "inspector",
            title: "Inspector",
            symbol: "sidebar.right",
            kind: .webview,
            exportName: "createInspector",
            webEntry: "web/index.html",
            priority: 100
        )
        let allowedPlugin = TerminalPlugin(
            id: "@example/sidecar-cmd",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "Sidecar Cmd",
            version: "1.0.0",
            permissions: ["palette", "sidecar.panel"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [panel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: "dist/index.js"
        )
        let noPermPlugin = TerminalPlugin(
            id: "@example/no-sidecar-perm",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "No Perm",
            version: "1.0.0",
            permissions: ["palette"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [panel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: "dist/index.js"
        )
        let tab = TerminalPluginTabContext(
            id: "tab", targetKind: "local", environment: "local", targetName: "",
            user: nil, host: nil, workingDirectory: nil, shell: nil
        )
        let callAllowed = TerminalPluginRunner.Call.command(
            plugin: allowedPlugin, exportName: "run", commandID: "open", tab: tab
        )
        let callDenied = TerminalPluginRunner.Call.command(
            plugin: noPermPlugin, exportName: "run", commandID: "open", tab: tab
        )

        let openJSON = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["type": "openSidecar", "panelId": "inspector", "width": 520],
        ])
        XCTAssertEqual(try TerminalPluginRunner.decode(openJSON, expected: callAllowed), .openSidecar(panelID: "inspector", width: 520))

        let closeJSON = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["type": "closeSidecar", "panelId": "inspector"],
        ])
        XCTAssertEqual(try TerminalPluginRunner.decode(closeJSON, expected: callAllowed), .closeSidecar(panelID: "inspector"))

        // Missing sidecar.panel permission must fail
        XCTAssertThrowsError(try TerminalPluginRunner.decode(openJSON, expected: callDenied))

        // Foreign panelId must fail
        let unknownPanelJSON = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["type": "openSidecar", "panelId": "other-panel"],
        ])
        XCTAssertThrowsError(try TerminalPluginRunner.decode(unknownPanelJSON, expected: callAllowed))

        // Foreign pluginId must fail
        let foreignPluginJSON = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "result": ["type": "openSidecar", "pluginId": "@other/plugin", "panelId": "inspector"],
        ])
        XCTAssertThrowsError(try TerminalPluginRunner.decode(foreignPluginJSON, expected: callAllowed))
    }

    private func issues(_ value: [String: Any]) -> [TerminalPluginIssue] {
        switch TerminalPluginManifest.read(package: value, appVersion: "1.263.0-rc1") {
        case .success: return []
        case .failure(let failure): return failure.issues
        }
    }

    private func manifest(removing key: String) throws -> [String: Any] {
        var value = example
        var manifest = value["museterm"] as! [String: Any]
        manifest.removeValue(forKey: key)
        value["museterm"] = manifest
        return value
    }

    private var example: [String: Any] {
        [
            "name": "@example/museterm-deploy",
            "version": "0.1.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": ">=1.263.0-rc1"],
                "entry": "dist/index.js",
                "displayName": ["en": "Deploy", "zh-Hans": "部署"],
                "permissions": ["palette", "terminal.fill"],
                "commands": [[
                    "id": "staging",
                    "title": ["en": "Deploy staging", "zh-Hans": "部署到预发"],
                    "export": "deployStaging",
                ]],
            ] as [String: Any],
        ]
    }
}
