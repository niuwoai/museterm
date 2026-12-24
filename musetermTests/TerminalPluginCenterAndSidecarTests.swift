import CryptoKit
import Foundation
import XCTest
@testable import museterm

final class TerminalPluginCenterAndSidecarTests: XCTestCase {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-center-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func runZip(in directory: URL, archiveURL: URL, paths: [String], extraArgs: [String] = []) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-q", "-r"] + extraArgs + [archiveURL.path] + paths
        process.currentDirectoryURL = directory
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "zip failed")
    }

    func testManifestAcceptsBunTypeScriptSidecarPluginAndValidatesWebViewEntry() throws {
        let valid: [String: Any] = [
            "name": "@example/bun-sidecar",
            "version": "0.1.0",
            "museterm": [
                "schemaVersion": 1,
                "runtime": "bun",
                "engines": ["museterm": ">=1.274.0"],
                "entry": "src/index.ts",
                "displayName": ["en": "Bun Sidecar", "zh-Hans": "Bun 侧边栏"],
                "permissions": ["sidecar.panel", "ai.chat", "terminal.read_context", "storage"],
                "sidecarPanels": [
                    [
                        "id": "chat",
                        "title": ["en": "Chat", "zh-Hans": "聊天"],
                        "kind": "chat",
                        "export": "createChat",
                    ],
                    [
                        "id": "dash",
                        "title": ["en": "Dashboard", "zh-Hans": "仪表盘"],
                        "kind": "webview",
                        "export": "createDash",
                        "webEntry": "web/index.html",
                        "sidebarEntry": false,
                    ],
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: valid)
        switch TerminalPluginManifest.read(packageData: data, appVersion: "1.276.0") {
        case .success(let draft):
            XCTAssertEqual(draft.runtime, .bun)
            XCTAssertEqual(draft.sidecarPanels.count, 2)
            XCTAssertEqual(draft.sidecarPanels[0].kind, .chat)
            XCTAssertTrue(draft.sidecarPanels[0].sidebarEntry)
            XCTAssertEqual(draft.sidecarPanels[1].kind, .webview)
            XCTAssertEqual(draft.sidecarPanels[1].webEntry, "web/index.html")
            XCTAssertFalse(draft.sidecarPanels[1].sidebarEntry)
        case .failure(let failure):
            XCTFail("Expected valid manifest, got: \(failure.issues)")
        }

        // Non-boolean sidebarEntry must fail
        var badSidebarEntry = valid
        var mtBadSidebar = badSidebarEntry["museterm"] as! [String: Any]
        mtBadSidebar["sidecarPanels"] = [[
            "id": "chat",
            "title": ["en": "Chat", "zh-Hans": "聊天"],
            "kind": "chat",
            "export": "createChat",
            "sidebarEntry": "yes",
        ]]
        badSidebarEntry["museterm"] = mtBadSidebar
        let badSidebarData = try JSONSerialization.data(withJSONObject: badSidebarEntry)
        if case .success = TerminalPluginManifest.read(packageData: badSidebarData, appVersion: "1.276.0") {
            XCTFail("Expected failure when sidebarEntry is not a boolean")
        }

        // Missing sidecar.panel permission must fail
        var missingPerm = valid
        var museterm = missingPerm["museterm"] as! [String: Any]
        museterm["permissions"] = ["ai.chat"]
        missingPerm["museterm"] = museterm
        let badData = try JSONSerialization.data(withJSONObject: missingPerm)
        if case .success = TerminalPluginManifest.read(packageData: badData, appVersion: "1.276.0") {
            XCTFail("Expected failure when sidecar.panel permission is missing")
        }

        // WebView panel with traversal webEntry must fail
        var badWeb = valid
        var mtWeb = badWeb["museterm"] as! [String: Any]
        mtWeb["sidecarPanels"] = [[
            "id": "dash",
            "title": ["en": "Dash", "zh-Hans": "仪表盘"],
            "kind": "webview",
            "export": "createDash",
            "webEntry": "../escape.html",
        ]]
        badWeb["museterm"] = mtWeb
        let badWebData = try JSONSerialization.data(withJSONObject: badWeb)
        if case .success = TerminalPluginManifest.read(packageData: badWebData, appVersion: "1.276.0") {
            XCTFail("Expected failure for webEntry traversal")
        }
    }

    func testZipInstallerInstallsGitHubWrappedArchiveAndVerifiesSHA256() throws {
        let root = try makeTempDir("zip-ok")
        defer { try? FileManager.default.removeItem(at: root) }

        // Simulate GitHub archive single wrapper directory `repo-main/`
        let wrapper = root.appendingPathComponent("repo-main", isDirectory: true)
        let srcDir = wrapper.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let pkgJSON = """
        {
          "name": "@example/zip-ts-plugin",
          "version": "1.0.0",
          "type": "module",
          "museterm": {
            "schemaVersion": 1,
            "runtime": "bun",
            "engines": { "museterm": "*" },
            "entry": "src/index.ts",
            "displayName": { "en": "Zip TS Plugin", "zh-Hans": "ZIP TS 插件" },
            "permissions": ["palette"],
            "commands": [{
              "id": "hello",
              "title": { "en": "Hello", "zh-Hans": "你好" },
              "export": "hello"
            }]
          }
        }
        """
        try pkgJSON.write(to: wrapper.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "export function hello() { return { type: 'message', title: 'Hi from TS' }; }\n"
            .write(to: srcDir.appendingPathComponent("index.ts"), atomically: true, encoding: .utf8)

        let zipURL = root.appendingPathComponent("plugin.zip")
        try runZip(in: root, archiveURL: zipURL, paths: ["repo-main"])

        // Verify SHA-256 check
        let bytes = try Data(contentsOf: zipURL)
        let sha = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try TerminalPluginArchiveInstaller.verifySHA256(of: zipURL, expectedHex: sha)
        XCTAssertThrowsError(
            try TerminalPluginArchiveInstaller.verifySHA256(of: zipURL, expectedHex: String(repeating: "0", count: 64))
        )

        // Install into isolated plugin store
        let storeRoot = root.appendingPathComponent("Plugins", isDirectory: true)
        let store = TerminalPluginStore(directory: storeRoot)
        let installed = try store.installZip(from: zipURL, source: "zip")
        XCTAssertEqual(installed.id, "@example/zip-ts-plugin")
        XCTAssertEqual(installed.runtime, .bun)
        XCTAssertFalse(installed.enabled)
    }

    func testZipInstallerRejectsZipSlipAndSymlinks() throws {
        XCTAssertFalse(TerminalPluginArchiveInstaller.isSafeRelativeArchivePath("../evil.txt"))
        XCTAssertFalse(TerminalPluginArchiveInstaller.isSafeRelativeArchivePath("/etc/passwd"))
        XCTAssertFalse(TerminalPluginArchiveInstaller.isSafeRelativeArchivePath("a/../../b"))
        XCTAssertTrue(TerminalPluginArchiveInstaller.isSafeRelativeArchivePath("repo-main/src/index.ts"))

        let root = try makeTempDir("zip-symlink")
        defer { try? FileManager.default.removeItem(at: root) }
        let pkgDir = root.appendingPathComponent("bad-plugin", isDirectory: true)
        try FileManager.default.createDirectory(at: pkgDir, withIntermediateDirectories: true)
        try "{}".write(to: pkgDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(
            atPath: pkgDir.appendingPathComponent("leak").path,
            withDestinationPath: "/etc/hosts"
        )
        let zipURL = root.appendingPathComponent("symlink.zip")
        try runZip(in: root, archiveURL: zipURL, paths: ["bad-plugin"], extraArgs: ["-y"])

        let staging = root.appendingPathComponent("staging", isDirectory: true)
        XCTAssertThrowsError(
            try TerminalPluginArchiveInstaller.extractAndValidate(zipURL: zipURL, into: staging)
        )
    }

    func testRegistryParserSupportsArrayAndStructuredObjectAndGitHubSources() throws {
        let structured = """
        {
          "schemaVersion": 1,
          "name": "Company Registry",
          "plugins": [
            {
              "name": "@acme/sidecar-chat",
              "version": "0.2.0",
              "displayName": { "en": "Acme Chat", "zh-Hans": "Acme 聊天" },
              "description": { "en": "Chat sidecar", "zh-Hans": "侧边聊天" },
              "runtime": "bun",
              "permissions": ["sidecar.panel", "ai.chat"],
              "github": { "repo": "acme/museterm-plugins", "ref": "main", "subpath": "plugins/chat" },
              "tags": ["ai", "sidecar"]
            }
          ]
        }
        """
        let entries = try TerminalPluginRegistryClient.parseIndex(
            data: Data(structured.utf8),
            registryName: "Fallback"
        )
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].registryName, "Company Registry")
        XCTAssertEqual(entries[0].runtime, .bun)
        XCTAssertTrue(entries[0].hasSidecar)
        XCTAssertEqual(
            entries[0].resolvedZipURL?.absoluteString,
            "https://github.com/acme/museterm-plugins/archive/refs/heads/main.zip"
        )
        XCTAssertEqual(entries[0].resolvedSubpath, "plugins/chat")

        // Registry URL policy
        XCTAssertTrue(TerminalPluginRegistrySource.isAllowedRegistryURL(URL(string: "https://raw.githubusercontent.com/org/repo/main/index.json")!))
        XCTAssertTrue(TerminalPluginRegistrySource.isAllowedRegistryURL(URL(string: "http://127.0.0.1:8080/index.json")!))
        XCTAssertFalse(TerminalPluginRegistrySource.isAllowedRegistryURL(URL(string: "http://example.com/index.json")!))
    }

    @MainActor
    func testBunExecutesTypeScriptPluginAndBidirectionalSidecarRPC() async throws {
        guard let bun = TerminalPluginRuntime.detectBunExecutable() else {
            throw XCTSkip("Bun executable not installed on this test host")
        }
        let root = try makeTempDir("bun-live")
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("ts-sidecar", isDirectory: true)
        let srcDir = pluginDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let entryTS = """
        interface Msg { text: string }
        export function pingCommand(): { type: "message"; title: string; body: string } {
          const answer: number = 21 * 2;
          return { type: "message", title: "Bun TS", body: `answer=${answer}` };
        }
        export async function createSidecar(host: any) {
          return {
            async onInit() {
              await host.storage.set("booted", true);
            },
            async onMessage(input: Msg) {
              const providers = await host.ai.listProviders();
              const saved = await host.storage.get("booted");
              host.ui.postMessage({
                id: "reply-1",
                role: "assistant",
                text: `echo:${input.text}|providers:${providers.providers.length}|booted:${saved}`,
                streaming: false,
                actions: [{ id: "act-1", label: "Run ls", kind: "fill", command: "ls -la" }]
              });
            },
            async onWebMessage(payload: any) {
              host.ui.postWebMessage({ ok: true, received: payload });
            }
          };
        }
        """
        try entryTS.write(to: srcDir.appendingPathComponent("index.ts"), atomically: true, encoding: .utf8)

        let panel = TerminalPluginSidecarPanel(
            id: "chat",
            title: "TS Chat",
            symbol: "sparkles",
            kind: .chat,
            exportName: "createSidecar",
            webEntry: nil,
            priority: 100
        )
        let plugin = TerminalPlugin(
            id: "@test/bun-ts-sidecar",
            directory: pluginDir,
            displayName: "Bun TS Sidecar",
            version: "0.1.0",
            runtime: .bun,
            permissions: ["palette", "sidecar.panel", "ai.chat", "storage"],
            commands: [
                TerminalPluginCommand(id: "ping", title: "Ping", subtitle: "", symbol: "bolt", priority: 10, exportName: "pingCommand")
            ],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [panel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: "src/index.ts"
        )

        // 1. Short-lived TypeScript command execution via Bun inside Seatbelt sandbox!
        let tabCtx = TerminalPluginTabContext(
            id: UUID().uuidString,
            targetKind: "local",
            environment: "local",
            targetName: "local",
            user: nil,
            host: nil,
            workingDirectory: nil,
            shell: nil
        )
        let cmdResult = try TerminalPluginRunner.run(
            .command(plugin: plugin, exportName: "pingCommand", commandID: "ping", tab: tabCtx),
            nodeExecutable: bun,
            sandbox: true
        )
        XCTAssertEqual(cmdResult, .message(title: "Bun TS", body: "answer=42"))

        // 2. Long-lived bidirectional Bun Sidecar session (chat + storage + AI providers + webview messaging)
        let prefs = TerminalPreferences()
        let bridge = TerminalPluginHostBridge(workspace: nil, preferences: prefs)
        let session = TerminalPluginSidecarSession(
            plugin: plugin,
            panel: panel,
            hostBridge: bridge,
            sandboxEnabled: true,
            runtimeOverride: bun
        )
        defer { session.stop() }

        var receivedWebJSON: String?
        session.onWebMessageFromPlugin = { json in receivedWebJSON = json }

        try await session.start()
        XCTAssertTrue(session.isRunning)

        await session.sendUserMessage("hello bun", includeTerminalContext: false, provider: nil, model: nil)
        XCTAssertTrue(session.messages.contains {
            $0.role == "assistant"
                && $0.text.contains("echo:hello bun")
                && $0.text.contains("booted:true")
                && $0.actions.first?.command == "ls -la"
        }, "Unexpected sidecar messages: \(session.messages)")

        await session.sendWebMessageFromView(#"{"ping":123}"#)
        // Give the stdout readability callback a brief moment to deliver the notification
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(receivedWebJSON?.contains("123") == true, "Expected web message reply, got: \(String(describing: receivedWebJSON))")
    }

    func testEnabledSidebarEntryPanelsFiltersHiddenPanelsAndEmptyState() throws {
        let root = try makeTempDir("rail-entries")
        defer { try? FileManager.default.removeItem(at: root) }

        let userPlugins = root.appendingPathComponent("UserPlugins", isDirectory: true)
        let bundledPlugins = root.appendingPathComponent("BundledPlugins", isDirectory: true)
        let mixedDir = bundledPlugins.appendingPathComponent("@example__mixed-sidecar", isDirectory: true)
        try FileManager.default.createDirectory(at: mixedDir.appendingPathComponent("web"), withIntermediateDirectories: true)
        try "<html></html>".write(to: mixedDir.appendingPathComponent("web/index.html"), atomically: true, encoding: .utf8)

        let manifest: [String: Any] = [
            "name": "@example/mixed-sidecar",
            "version": "1.0.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": ">=1.274.0"],
                "displayName": ["en": "Mixed Sidecar", "zh-Hans": "混合侧边栏"],
                "permissions": ["sidecar.panel"],
                "sidecarPanels": [
                    [
                        "id": "visible-panel",
                        "title": ["en": "Visible", "zh-Hans": "显示入口"],
                        "symbol": "doc.on.clipboard",
                        "kind": "webview",
                        "webEntry": "web/index.html",
                        "sidebarEntry": true,
                        "priority": 120,
                    ],
                    [
                        "id": "hidden-panel",
                        "title": ["en": "Hidden", "zh-Hans": "隐藏入口"],
                        "symbol": "sparkles",
                        "kind": "webview",
                        "webEntry": "web/index.html",
                        "sidebarEntry": false,
                        "priority": 200,
                    ],
                ],
            ],
        ]
        try JSONSerialization.data(withJSONObject: manifest)
            .write(to: mixedDir.appendingPathComponent("package.json"))

        let store = TerminalPluginStore(directory: userPlugins, bundledDirectory: bundledPlugins)
        // Disabled initially -> rail has zero entries and stays hidden
        XCTAssertTrue(store.enabledSidebarEntryPanels().isEmpty)

        // Once enabled -> only panels with sidebarEntry == true appear in the right rail
        store.setEnabled(true, id: "@example/mixed-sidecar")
        XCTAssertEqual(store.enabledSidecarPanels().map(\.panel.id), ["hidden-panel", "visible-panel"])
        XCTAssertEqual(store.enabledSidebarEntryPanels().map(\.panel.id), ["visible-panel"])

        // Disabling again -> rail empties and hides again
        store.setEnabled(false, id: "@example/mixed-sidecar")
        XCTAssertTrue(store.enabledSidebarEntryPanels().isEmpty)
    }
}
