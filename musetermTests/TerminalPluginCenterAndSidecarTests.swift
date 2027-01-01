import CryptoKit
import Foundation
import SwiftUI
import WebKit
import XCTest
@testable import museterm

final class TerminalPluginCenterAndSidecarTests: XCTestCase {
    @MainActor
    private func webPages(in view: NSView?) -> [WKWebView] {
        guard let view else { return [] }
        if let web = view as? WKWebView { return [web] }
        return view.subviews.flatMap { webPages(in: $0) }
    }

    @MainActor
    func testSidecarMountKeepsWebKitPageWhenDockIsRecreated() async throws {
        let manager = PluginSidecarHostManager(notificationCenter: NotificationCenter())
        let panel = TerminalPluginSidecarPanel(id: "chat", title: "Chat", symbol: "message",
            kind: .webview, exportName: "", webEntry: "index.html", priority: 1)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try "<textarea></textarea>".write(to: directory.appendingPathComponent("index.html"),
                                          atomically: true, encoding: .utf8)
        let plugin = TerminalPlugin(id: "test.web", directory: directory, displayName: "Test",
            version: "1.0.0", permissions: ["sidecar.panel"], commands: [], preferences: [],
            screenProviders: [], autoRespondProviders: [], suggestExport: nil, recordingExport: nil,
            enabled: true, source: "local", entry: "index.html")
        let session = manager.session(for: plugin, panel: panel)
        let suite = "test.sidecar.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 410, height: 540),
                              styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        defer { manager.stopAll(); parent.close() }
        var controller: PluginSidecarWindowController?
        var rootCount = 0
        var wantsDock = false
        func mount() {
            let socket = PluginSidecarMount(pluginID: "test.web", panel: panel, manager: manager,
                overlay: false, onDismiss: { parent.contentView = nil }, onDock: { wantsDock = true }) { placement in
                controller = placement.controller
                rootCount += 1
                return PluginSidecarSessionBody(session: session, plugin: plugin, panel: panel,
                    preferences: preferences, placement: placement)
            }
            parent.contentView = NSHostingView(rootView: socket)
            parent.orderFront(nil)
            parent.contentView?.layoutSubtreeIfNeeded()
        }
        mount()
        for _ in 0..<150 {
            if let page = webPages(in: parent.contentView).first, !page.isLoading,
               page.url != nil, page.window === parent { break }
            try await Task.sleep(for: .milliseconds(40))
        }
        let page = try XCTUnwrap(webPages(in: parent.contentView).first)
        let original = try XCTUnwrap(controller)
        _ = try await page.evaluateJavaScript("document.querySelector('textarea').value = 'pending'")
        original.placement.toggle()
        XCTAssertNotNil(original.window)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(webPages(in: original.window?.contentView), [page])
        XCTAssertTrue(page.window === original.window)
        _ = try await page.evaluateJavaScript("document.querySelector('textarea').value += ' draft'")
        original.placement.toggle()
        XCTAssertTrue(wantsDock)
        mount()
        try await Task.sleep(for: .milliseconds(250))
        for _ in 0..<100 where page.window !== parent {
            try await Task.sleep(for: .milliseconds(30))
        }
        XCTAssertTrue(page.window === parent)
        XCTAssertEqual(rootCount, 1)
        XCTAssertEqual(webPages(in: parent.contentView), [page])
        let value = try await page.evaluateJavaScript("document.querySelector('textarea').value")
        XCTAssertEqual(value as? String, "pending draft")
    }

    @MainActor
    func testSidecarWindowRetainsViewAndIndependentLifecycleAcrossDocking() throws {
        let manager = PluginSidecarHostManager(notificationCenter: NotificationCenter())
        let panel = TerminalPluginSidecarPanel(id: "notes", title: "Notes", symbol: "pencil",
            kind: .webview, exportName: "", webEntry: "index.html", priority: 1)
        let id = "@test/windows"
        let controller = PluginSidecarWindowController(pluginID: id, panel: panel, manager: manager)
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 500),
                              styleMask: [.titled], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        defer { manager.stopAll(); parent.close() }
        let socket = try XCTUnwrap(parent.contentView)
        let draft = NSTextView()
        draft.string = "unsent"
        var requestedDock = false
        controller.mount(in: socket, hide: {
            manager.updateActivePanel(pluginID: nil, panelID: nil, reason: "unmount")
        }, show: { requestedDock = true }) { _ in draft }
        manager.updateActivePanel(pluginID: id, panelID: panel.id, reason: "test")
        controller.placement.toggle()
        let window = try XCTUnwrap(controller.window)
        XCTAssertNil(window.parent)
        XCTAssertTrue(window.styleMask.contains([.resizable, .miniaturizable, .closable]))
        XCTAssertTrue(draft.window === window)
        XCTAssertTrue(manager.bringWindowForward(pluginID: id, panelID: panel.id))
        XCTAssertTrue(controller.window === window)
        XCTAssertTrue(manager.isPanelOpen(pluginID: id, panelID: panel.id))
        manager.updateActivePanel(pluginID: id, panelID: "other", reason: "test")
        manager.updateWindowVisibility(false, pluginID: id, panelID: panel.id, reason: "minimize")
        XCTAssertFalse(manager.lifecycleState(pluginID: id, panelID: panel.id).isVisible)
        XCTAssertTrue(manager.lifecycleState(pluginID: id, panelID: "other").isVisible)
        controller.placement.toggle()
        XCTAssertTrue(requestedDock)
        let returning = try XCTUnwrap(manager.takeWindowForDock(pluginID: id, panelID: panel.id))
        XCTAssertTrue(returning === controller)
        returning.mount(in: socket, hide: {}, show: {}) { _ in XCTFail("Content rebuilt"); return NSView() }
        manager.updateActivePanel(pluginID: id, panelID: panel.id, reason: "dock")
        XCTAssertFalse(manager.isPanelOpen(pluginID: id, panelID: "other"))
        XCTAssertTrue(draft.window === parent)
        XCTAssertEqual(draft.string, "unsent")
        XCTAssertNil(controller.window)
        XCTAssertFalse(controller.placement.isDetached)
        controller.detach()
        manager.closeWindow(pluginID: id, panelID: panel.id)
        XCTAssertNil(controller.window)
        XCTAssertFalse(manager.isPanelOpen(pluginID: id, panelID: panel.id))
        XCTAssertFalse(manager.bringWindowForward(pluginID: id, panelID: panel.id))
    }

    func testSidecarMoreMenuMatchesPanelCapabilities() {
        func actions(_ kind: TerminalPluginSidecarPanel.Kind, export: String) -> [PluginSidecarMenuAction] {
            let panel = TerminalPluginSidecarPanel(
                id: "sample", title: "Sample", symbol: "square", kind: kind, exportName: export,
                webEntry: kind == .webview ? "index.html" : nil, priority: 1
            )
            return PluginSidecarMenuAction.items(for: panel)
        }
        XCTAssertEqual(actions(.webview, export: ""), [.reload])
        XCTAssertEqual(actions(.webview, export: "createPanel"), [.logs, .restart])
        XCTAssertEqual(actions(.chat, export: "createChat"), [.logs, .restart, .clear])
    }

    @MainActor
    func testTermBotModelListRequiresPermissionAndOnlyReturnsNames() async throws {
        MuseTermKeychain._useTestStorage(true)
        defer { MuseTermKeychain._useTestStorage(false) }
        let suite = "termbot.models.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.aiProvider = .azureOpenAI
        preferences.aiModel = "team-model"
        preferences.aiBaseURL = "https://example.invalid"
        XCTAssertTrue(preferences.saveAIAPIKey(UUID().uuidString))
        let bridge = TerminalPluginHostBridge(preferences: preferences)
        func models(_ permissions: [String]) async throws -> [String: Any] {
            let plugin = TerminalPlugin(id: "@test/termbot", directory: FileManager.default.temporaryDirectory,
                displayName: "termBot", version: "0.5.0", permissions: permissions, commands: [], preferences: [],
                screenProviders: [], autoRespondProviders: [], suggestExport: nil, recordingExport: nil,
                enabled: true, source: "local", entry: "worker.js")
            return try await bridge.handleRPC(method: "host.ai.listModels",
                params: ["provider": AIProviderKind.azureOpenAI.rawValue], plugin: plugin)
        }
        do {
            _ = try await models(["sidecar.panel"])
            XCTFail("Model discovery should require ai.chat")
        } catch TerminalPluginError.missingPermission(let name) { XCTAssertEqual(name, "ai.chat") }
        // Azure deployments have no discovery endpoint. Keep the manually configured model.
        let response = try await models(["ai.chat"])
        XCTAssertEqual(Set(response.keys), ["models"])
        XCTAssertEqual(response["models"] as? [String], ["team-model"])
        XCTAssertEqual(preferences.aiModel, "team-model")
    }

    @MainActor
    func testTermBotLoadsLocalAssetsInWebKit() async throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/museterm-termbot")
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(PluginLocalSchemeHandler(pluginDirectory: source),
                                   forURLScheme: PluginLocalSchemeHandler.scheme)
        let stub = """
        window.museterm = {locale:'zh-Hans',theme:'dark',onMessage(cb){window.receive = cb},onOpen(){},onFocus(){},
          postMessage(m){window.request = m.type; window.payload = m}}
        """
        config.userContentController.addUserScript(WKUserScript(source: stub,
            injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 640), configuration: config)
        let url = try XCTUnwrap(URL(string: "museterm-plugin://plugin/web/index.html"))
        web.load(URLRequest(url: url))
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(50))
            let ready = try await web.evaluateJavaScript("window.request === 'refresh' && document.querySelectorAll('nav button').length === 3 && getComputedStyle(document.body).display === 'flex'")
            if ready as? Bool == true {
                let selected = try await web.evaluateJavaScript("""
                window.receive({type:'model',current:{provider:'mock',model:'initial'},
                  providers:[{id:'mock',name:'Test',configured:true}]})
                window.receive({type:'tabs',tabs:[{id:'one',shortID:'T001',title:'Test',targetKind:'local',environment:'local'}]})
                const closed = () => document.querySelector('#picker').hidden &&
                  document.querySelector('#models').hidden && document.activeElement === document.querySelector('textarea')
                document.querySelector('#attach').click()
                document.querySelector('#options button').click()
                const tabClosed = closed()
                document.querySelector('#attach').click()
                document.querySelector('#model').click()
                window.receive({...window.payload,models:['test/alternate']})
                document.querySelector('.modelRow[title="test/alternate"]').click()
                const modelClosed = closed()
                document.querySelector('textarea').value = 'test'
                document.querySelector('textarea').dispatchEvent(new Event('input'))
                document.querySelector('#send').click()
                tabClosed && modelClosed && window.payload.ids[0] === 'one' && window.payload.choice.model
                """)
                XCTAssertEqual(selected as? String, "test/alternate")
                let rendered = try await web.evaluateJavaScript(#"""
                window.receive({type:'answer',cards:[],text:
                  '| 文件系统 | 总容量 | 已用 | 可用 | 使用率 |\n|---|---:|---:|---:|---:|\n| Docker | 99G | 91G | 3.8G | **97%** |'})
                const table = document.querySelector('#thread table')
                const main = document.querySelector('main')
                table.tHead.rows[0].cells.length === 5 &&
                  table.querySelector('td:last-child strong').textContent === '97%' &&
                  getComputedStyle(table.querySelector('td:last-child')).textAlign === 'right' &&
                  main.scrollWidth <= main.clientWidth
                """#)
                XCTAssertEqual(rendered as? Bool, true)
                return
            }
        }
        XCTFail("The local termBot sidecar did not initialize in WebKit")
    }

    @MainActor
    func testTermBotSidecarWithSandboxedWorker() async throws {
        let root = try makeTempDir("termbot")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("examples/museterm-termbot")
        try store.installLocal(from: source)
        XCTAssertTrue(store.enabledSidebarEntryPanels().isEmpty)
        store.setEnabled(true, id: "@niuwoai/museterm-termbot")
        let entry = try XCTUnwrap(store.enabledSidebarEntryPanels().first)
        XCTAssertEqual(entry.panel.id, "termbot")
        guard let bun = TerminalPluginRuntime.detectBunExecutable() else {
            throw XCTSkip("Bun executable not installed")
        }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let first = try XCTUnwrap(workspace.selectedTab)
        let bridge = TerminalPluginHostBridge(workspace: workspace)
        let session = TerminalPluginSidecarSession(plugin: entry.plugin, panel: entry.panel,
            hostBridge: bridge, sandboxEnabled: true, runtimeOverride: bun)
        defer { session.stop() }
        var events: [String] = []
        session.onWebMessageFromPlugin = { json in events.append(json) }
        try await session.start()
        await session.sendWebMessageFromView(#"{"type":"send","text":"新建标签"}"#)
        XCTAssertEqual(workspace.tabs.count, 2, session.lastError ?? "newTab")
        await session.sendWebMessageFromView(#"{"type":"send","text":"切换到第一个标签"}"#)
        XCTAssertEqual(workspace.selectedID, first.id)
        XCTAssertTrue(events.contains { $0.contains("moved") })
        events.removeAll()
        await session.sendWebMessageFromView(#"{"type":"send","text":"切到第二个标签页，然后附加到上下文"}"#)
        let second = try XCTUnwrap(workspace.tabs.last)
        XCTAssertEqual(workspace.selectedID, second.id)
        XCTAssertTrue(events.contains { $0.contains(#""context""#) && $0.contains(second.id.uuidString) })
        events.removeAll()
        await session.restart()
        XCTAssertTrue(session.isRunning)
        await session.sendWebMessageFromView(#"{"type":"send","text":"/tabs"}"#)
        XCTAssertTrue(events.contains { $0.contains(#""list""#) })
        XCTAssertNil(session.lastError)
    }

    @MainActor
    func testTermBotTabPermissionsAndStableTargets() async throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let first = try XCTUnwrap(workspace.selectedTab)
        let bridge = TerminalPluginHostBridge(workspace: workspace)
        func plugin(_ permissions: [String]) -> TerminalPlugin {
            TerminalPlugin(id: "@test/termbot", directory: FileManager.default.temporaryDirectory,
                           displayName: "termBot", version: "0.1.0", permissions: permissions,
                           commands: [], preferences: [], screenProviders: [], autoRespondProviders: [],
                           suggestExport: nil, recordingExport: nil, enabled: true, source: "local", entry: "worker.js")
        }
        let full = plugin(["terminal.tabs", "terminal.read_context", "terminal.fill"])
        let target = ["tabID": first.id.uuidString]
        for (method, permissions) in [("listTabs", ["terminal.read_context"]), ("getContext", ["terminal.tabs"]),
                                      ("getContext", ["terminal.read_context"]), ("newTab", ["terminal.fill"]),
                                      ("focusTab", ["ai.chat"]), ("fill", ["terminal.tabs"]),
                                      ("beginInspection", ["terminal.tabs", "terminal.fill", "terminal.read_context", "ai.chat"])] {
            do {
                _ = try await bridge.handleRPC(method: "host.terminal." + method, params: target, plugin: plugin(permissions))
                XCTFail("Missing permission for " + method)
            } catch TerminalPluginError.missingPermission(let name) { XCTAssertFalse(name.isEmpty) }
        }
        let created = try await bridge.handleRPC(method: "host.terminal.newTab", params: [:], plugin: full)
        let second = try XCTUnwrap(workspace.selectedTab)
        XCTAssertEqual(created["id"] as? String, second.id.uuidString)
        XCTAssertNotEqual(first.id, second.id)
        let list = try await bridge.handleRPC(method: "host.terminal.listTabs", params: [:], plugin: full)
        let tabs = try XCTUnwrap(list["tabs"] as? [[String: Any]])
        XCTAssertEqual(tabs.count, 2)
        XCTAssertEqual(Set(tabs[0].keys), ["id", "title", "shortID", "targetKind", "environment", "isSelected", "runID", "inputRevision"])
        let ctx = try await bridge.handleRPC(method: "host.terminal.getContext", params: target, plugin: full)
        XCTAssertEqual(ctx["tabID"] as? String, first.id.uuidString)
        XCTAssertEqual(workspace.selectedID, second.id)
        for (method, id) in [("getContext", "bad"), ("focusTab", UUID().uuidString), ("fill", first.id.uuidString)] {
            do {
                _ = try await bridge.handleRPC(method: "host.terminal." + method, params: ["tabID": id, "command": "pwd"], plugin: full)
                XCTFail("Unexpected fallback for " + method)
            } catch TerminalPluginError.failed(let reason) {
                XCTAssertEqual(reason, L10n.string("plugin.tabs.unavailable"))
            }
        }
        _ = try await bridge.handleRPC(method: "host.terminal.focusTab", params: target, plugin: full)
        XCTAssertEqual(workspace.selectedID, first.id)
        for line in ["pwd\n", "ls\rpwd", "a\tb", "\u{1B}[A", "a\u{2028}b"] {
            XCTAssertThrowsError(try bridge.fillTerminal(command: line, plugin: full))
        }
        XCTAssertFalse(try TerminalPluginFill.apply("pwd", plugin: full, in: workspace,
            selectedID: first.id, environment: first.environment) { label, command in
                XCTAssertTrue(label.contains(first.shortID))
                XCTAssertEqual(command, "pwd")
                return false
            })
        XCTAssertThrowsError(try TerminalPluginFill.apply("pwd", plugin: full, in: workspace,
            selectedID: first.id, environment: first.environment) { _, _ in
                workspace.select(second)
                return true
            }) { error in
                guard case TerminalPluginError.failed(let message) = error else { return XCTFail("Expected blocked fill") }
                XCTAssertEqual(message, L10n.string("plugin.fill.blocked"))
            }
    }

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

    @MainActor
    func testSidecarWidthBoundsClampingPersistenceAndSafeTerminalWidth() throws {
        let suiteName = "museterm.test.sidecar.width.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = PluginSidecarHostManager(userDefaults: defaults, notificationCenter: NotificationCenter())
        let panel = TerminalPluginSidecarPanel(
            id: "notes",
            title: "Notes",
            symbol: "note.text",
            kind: .webview,
            exportName: "createNotes",
            webEntry: "web/index.html",
            priority: 100,
            minWidth: 340,
            defaultWidth: 440,
            maxWidth: 680
        )
        let plugin = TerminalPlugin(
            id: "@test/sidecar-width",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "Sidecar Width",
            version: "1.0.0",
            permissions: ["sidecar.panel"],
            commands: [],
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

        // Default width matches manifest declaration
        XCTAssertEqual(manager.preferredWidth(for: plugin.id, panel: panel), 440)

        // User drag is clamped to [340, 680] and persisted
        XCTAssertEqual(manager.setUserDraggedWidth(950, pluginID: plugin.id, panel: panel), 680)
        XCTAssertEqual(manager.preferredWidth(for: plugin.id, panel: panel), 680)
        XCTAssertEqual(manager.setUserDraggedWidth(200, pluginID: plugin.id, panel: panel), 340)
        XCTAssertEqual(manager.preferredWidth(for: plugin.id, panel: panel), 340)

        // Host API runtime bounds & width update clamps and rejects invalid ranges
        let updated = try manager.configureWidth(
            plugin: plugin,
            panel: panel,
            width: 900,
            minWidth: 360,
            defaultWidth: 480,
            maxWidth: 720
        )
        XCTAssertEqual(updated.bounds, PluginSidecarWidthBounds(minWidth: 360, defaultWidth: 480, maxWidth: 720))
        XCTAssertEqual(updated.width, 720)

        XCTAssertThrowsError(try manager.configureWidth(
            plugin: plugin, panel: panel, width: nil, minWidth: 700, defaultWidth: nil, maxWidth: 600
        ))
        XCTAssertThrowsError(try manager.configureWidth(
            plugin: plugin, panel: panel, width: nil, minWidth: 360, defaultWidth: 800, maxWidth: 720
        ))
        XCTAssertThrowsError(try manager.configureWidth(
            plugin: plugin, panel: panel, width: nil, minWidth: 100, defaultWidth: nil, maxWidth: nil
        ))
        XCTAssertThrowsError(try manager.configureWidth(
            plugin: plugin, panel: panel, width: nil, minWidth: nil, defaultWidth: nil, maxWidth: 1500
        ))

        // Main terminal preserves at least 320pt safe width when window narrows
        let narrowAvailable = PluginSidecarWidthBounds.availableSidecarMaxWidth(
            windowWidth: 920,
            leftSidebarWidth: 220,
            railWidth: 38
        )
        XCTAssertEqual(narrowAvailable, 334)
        XCTAssertEqual(updated.bounds.effectiveDisplayWidth(preferred: 720, availableMaxWidth: narrowAvailable), 334)
        // When window widens again, preferred 720pt takes effect without losing persisted width
        let wideAvailable = PluginSidecarWidthBounds.availableSidecarMaxWidth(
            windowWidth: 1600,
            leftSidebarWidth: 220,
            railWidth: 38
        )
        XCTAssertEqual(updated.bounds.effectiveDisplayWidth(preferred: 720, availableMaxWidth: wideAvailable), 720)
    }

    func testWebPanelBridgeAcceptsOnlySidecarMethodsFromMainFrame() {
        for method in ["open", "close", "setWidth", "getState"] {
            let name = "host.sidecar.\(method)"
            XCTAssertTrue(SidecarWebRequest.permits(name, isMainFrame: true))
            XCTAssertFalse(SidecarWebRequest.permits(name, isMainFrame: false))
        }
        for name in ["host.terminal.fill", "host.ui.openSettings", "host.sidecar.unknown", ""] {
            XCTAssertFalse(SidecarWebRequest.permits(name, isMainFrame: true))
        }
    }

    @MainActor
    func testSidecarHostBridgeEnforcesEnabledPermissionAndOwnership() async throws {
        let suiteName = "museterm.test.sidecar.bridge.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let center = NotificationCenter()
        let manager = PluginSidecarHostManager(userDefaults: defaults, notificationCenter: center)
        let bridge = TerminalPluginHostBridge(sidecarManager: manager, notificationCenter: center)

        let ownPanel = TerminalPluginSidecarPanel(
            id: "alpha",
            title: "Alpha",
            symbol: "sparkles",
            kind: .webview,
            exportName: "createAlpha",
            webEntry: "web/index.html",
            priority: 100,
            minWidth: 320,
            defaultWidth: 420,
            maxWidth: 700
        )
        let enabledPlugin = TerminalPlugin(
            id: "@test/plugin-a",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "Plugin A",
            version: "1.0.0",
            permissions: ["sidecar.panel"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [ownPanel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: "src/index.ts"
        )
        let disabledPlugin = TerminalPlugin(
            id: "@test/plugin-disabled",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "Disabled",
            version: "1.0.0",
            permissions: ["sidecar.panel"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [ownPanel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: false,
            source: "local",
            entry: "src/index.ts"
        )
        let missingPermPlugin = TerminalPlugin(
            id: "@test/plugin-no-perm",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "No Perm",
            version: "1.0.0",
            permissions: ["palette"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            sidecarPanels: [ownPanel],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: "src/index.ts"
        )

        // Disabled plugin rejected
        do {
            _ = try await bridge.handleRPC(method: "host.sidecar.open", params: ["panelId": "alpha"], plugin: disabledPlugin)
            XCTFail("Expected disabled plugin to be rejected")
        } catch let error as TerminalPluginError {
            XCTAssertEqual(error, .disabled("Disabled"))
        }

        // Missing sidecar.panel permission rejected
        do {
            _ = try await bridge.handleRPC(method: "host.sidecar.open", params: ["panelId": "alpha"], plugin: missingPermPlugin)
            XCTFail("Expected missing permission to be rejected")
        } catch let error as TerminalPluginError {
            XCTAssertEqual(error, .missingPermission("sidecar.panel"))
        }

        // Foreign pluginId rejected
        do {
            _ = try await bridge.handleRPC(
                method: "host.sidecar.open",
                params: ["pluginId": "@test/plugin-b", "panelId": "alpha"],
                plugin: enabledPlugin
            )
            XCTFail("Expected foreign pluginId to be rejected")
        } catch let error as TerminalPluginError {
            XCTAssertEqual(error, .missingPermission("sidecar.panel"))
        }

        // Undeclared panelId rejected
        do {
            _ = try await bridge.handleRPC(
                method: "host.sidecar.open",
                params: ["panelId": "not-mine"],
                plugin: enabledPlugin
            )
            XCTFail("Expected undeclared panelId to be rejected")
        } catch is TerminalPluginError {
            // Expected
        }

        // Legitimate open + setWidth + close posts scoped notifications and clamps width
        var openedEvents: [(String, String, Bool)] = []
        var closedEvents: [(String, String)] = []
        let openObs = center.addObserver(forName: .openPluginSidecar, object: nil, queue: nil) { note in
            if let pid = note.userInfo?["pluginID"] as? String,
               let panelID = note.userInfo?["panelID"] as? String {
                openedEvents.append((pid, panelID, (note.userInfo?["forceOpen"] as? Bool) ?? false))
            }
        }
        let closeObs = center.addObserver(forName: .closePluginSidecar, object: nil, queue: nil) { note in
            if let pid = note.userInfo?["pluginID"] as? String,
               let panelID = note.userInfo?["panelID"] as? String {
                closedEvents.append((pid, panelID))
            }
        }
        defer {
            center.removeObserver(openObs)
            center.removeObserver(closeObs)
        }

        let openReply = try await bridge.handleRPC(
            method: "host.sidecar.open",
            params: ["panelId": "alpha", "width": 999],
            plugin: enabledPlugin
        )
        XCTAssertEqual(openReply["ok"] as? Bool, true)
        XCTAssertEqual(openReply["width"] as? Double, 700)
        XCTAssertEqual(openedEvents.count, 1)
        XCTAssertEqual(openedEvents.first?.0, "@test/plugin-a")
        XCTAssertEqual(openedEvents.first?.1, "alpha")
        XCTAssertEqual(openedEvents.first?.2, true)

        manager.updateActivePanel(pluginID: "@test/plugin-a", panelID: "alpha", reason: "test_open")
        let closeReply = try await bridge.handleRPC(
            method: "host.sidecar.close",
            params: ["panelId": "alpha"],
            plugin: enabledPlugin
        )
        XCTAssertEqual(closeReply["ok"] as? Bool, true)
        XCTAssertEqual(closeReply["closed"] as? Bool, true)
        XCTAssertEqual(closedEvents.count, 1)
        XCTAssertEqual(closedEvents.first?.0, "@test/plugin-a")
        XCTAssertEqual(closedEvents.first?.1, "alpha")
    }

    func testSidecarLifecycleCoordinatorTransitionsAreOrderedAndDeduplicated() {
        var coordinator = PluginSidecarLifecycleCoordinator()

        // 1. Open panel A -> open, visibilityChange(true)
        let openA = coordinator.setActivePanel(pluginID: "pA", panelID: "main", reason: "user_open")
        XCTAssertEqual(openA.map(\.kind), [.open, .visibilityChange])
        XCTAssertEqual(openA.last?.isVisible, true)
        // Re-opening A while already open is a no-op
        XCTAssertTrue(coordinator.setActivePanel(pluginID: "pA", panelID: "main", reason: "repeat").isEmpty)

        // 2. Focus -> focus (idempotent)
        let focusA = coordinator.setFocus(pluginID: "pA", panelID: "main", isFocused: true, reason: "click")
        XCTAssertEqual(focusA.map(\.kind), [.focus])
        XCTAssertTrue(coordinator.setFocus(pluginID: "pA", panelID: "main", isFocused: true, reason: "repeat").isEmpty)

        // 3. Overlay presented -> blur; focus blocked while occluded
        let overlayBlur = coordinator.setOverlayOccluded(true, reason: "command_palette")
        XCTAssertEqual(overlayBlur.map(\.kind), [.blur])
        XCTAssertTrue(coordinator.setFocus(pluginID: "pA", panelID: "main", isFocused: true, reason: "blocked").isEmpty)
        XCTAssertTrue(coordinator.setOverlayOccluded(false, reason: "dismissed").isEmpty)
        XCTAssertEqual(coordinator.setFocus(pluginID: "pA", panelID: "main", isFocused: true, reason: "refocus").map(\.kind), [.focus])

        // 4. Window hidden -> blur + visibilityChange(false), panel stays open; restored -> visibilityChange(true)
        let winHide = coordinator.setWindowVisible(false, reason: "miniaturized")
        XCTAssertEqual(winHide.map(\.kind), [.blur, .visibilityChange])
        XCTAssertTrue(coordinator.state(pluginID: "pA", panelID: "main").isOpen)
        XCTAssertFalse(coordinator.state(pluginID: "pA", panelID: "main").isVisible)
        let winShow = coordinator.setWindowVisible(true, reason: "deminiaturized")
        XCTAssertEqual(winShow.map(\.kind), [.visibilityChange])
        XCTAssertEqual(winShow.first?.isVisible, true)

        // 5. Switch from panel A (focused) to panel B -> A gets blur, visibilityChange(false), close; B gets open, visibilityChange(true)
        _ = coordinator.setFocus(pluginID: "pA", panelID: "main", isFocused: true, reason: "focus_a")
        let switchAB = coordinator.setActivePanel(pluginID: "pB", panelID: "side", reason: "switch")
        XCTAssertEqual(switchAB.map { "\($0.pluginID):\($0.kind.rawValue):\($0.isVisible)" }, [
            "pA:blur:true",
            "pA:visibilityChange:false",
            "pA:close:false",
            "pB:open:true",
            "pB:visibilityChange:true",
        ])

        // 6. Switch to built-in inspector / sessionTunnel clears active sidecar cleanly
        let clearB = coordinator.clearActivePanel(reason: "session_tunnel")
        XCTAssertEqual(clearB.map(\.kind), [.visibilityChange, .close])
        XCTAssertFalse(coordinator.state(pluginID: "pB", panelID: "side").isOpen)

        // 7. Re-open long-lived panel A later emits open + visibilityChange(true) again
        let reopenA = coordinator.setActivePanel(pluginID: "pA", panelID: "main", reason: "reopen")
        XCTAssertEqual(reopenA.map(\.kind), [.open, .visibilityChange])
    }

    @MainActor
    func testBunWorkerReceivesLifecycleCallbacksAndCallsHostSidecarAPI() async throws {
        guard let bun = TerminalPluginRuntime.detectBunExecutable() else {
            throw XCTSkip("Bun executable not installed on this test host")
        }
        let root = try makeTempDir("bun-sidecar-lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }

        let pluginDir = root.appendingPathComponent("lifecycle-plugin", isDirectory: true)
        let srcDir = pluginDir.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        let entryTS = """
        export async function createSidecar(host: any) {
          const events: string[] = [];
          const record = (name: string, ev: any) => {
            events.push(`${name}:${ev?.isOpen}:${ev?.isVisible}:${ev?.isFocused}`);
          };
          return {
            onOpen(ev: any) { record("open", ev); },
            onClose(ev: any) { record("close", ev); },
            onVisibilityChange(ev: any) { record("vis", ev); },
            onFocus(ev: any) { record("focus", ev); },
            onBlur(ev: any) { record("blur", ev); },
            async onMessage(input: { text: string }) {
              if (input.text === "resize") {
                const state = await host.sidecar.setWidth({ minWidth: 360, defaultWidth: 460, maxWidth: 640, width: 900 });
                host.ui.postMessage({ id: "resize-reply", role: "assistant", text: `w=${state.width}|min=${state.minWidth}|max=${state.maxWidth}` });
                return;
              }
              host.ui.postMessage({ id: "events-reply", role: "assistant", text: events.join(",") });
            }
          };
        }
        """
        try entryTS.write(to: srcDir.appendingPathComponent("index.ts"), atomically: true, encoding: .utf8)

        let suiteName = "museterm.test.sidecar.bun.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let center = NotificationCenter()
        let manager = PluginSidecarHostManager(userDefaults: defaults, notificationCenter: center)

        let panel = TerminalPluginSidecarPanel(
            id: "main",
            title: "Main",
            symbol: "sparkles",
            kind: .chat,
            exportName: "createSidecar",
            webEntry: nil,
            priority: 100,
            minWidth: 320,
            defaultWidth: 400,
            maxWidth: 700
        )
        let plugin = TerminalPlugin(
            id: "@test/bun-lifecycle",
            directory: pluginDir,
            displayName: "Bun Lifecycle",
            version: "1.0.0",
            runtime: .bun,
            permissions: ["sidecar.panel"],
            commands: [],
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

        manager.updateActivePanel(pluginID: plugin.id, panelID: panel.id, reason: "user_open")
        let session = manager.session(for: plugin, panel: panel, sandboxEnabled: true, runtimeOverride: bun)
        defer { manager.stopAll() }

        try await session.start()
        manager.updateFocus(pluginID: plugin.id, panelID: panel.id, isFocused: true, reason: "click")
        manager.updateFocus(pluginID: plugin.id, panelID: panel.id, isFocused: false, reason: "terminal_click")
        manager.updateActivePanel(pluginID: nil, panelID: nil, reason: "user_close")
        manager.updateActivePanel(pluginID: plugin.id, panelID: panel.id, reason: "user_reopen")
        try await Task.sleep(for: .milliseconds(80))

        await session.sendUserMessage("dump", includeTerminalContext: false, provider: nil, model: nil)
        let dumpMsg = try XCTUnwrap(session.messages.last(where: { $0.id == "events-reply" }))
        XCTAssertEqual(
            dumpMsg.text,
            "open:true:true:false,vis:true:true:false,focus:true:true:true,blur:true:true:false,vis:false:false:false,close:false:false:false,open:true:true:false,vis:true:true:false"
        )

        await session.sendUserMessage("resize", includeTerminalContext: false, provider: nil, model: nil)
        let resizeMsg = try XCTUnwrap(session.messages.last(where: { $0.id == "resize-reply" }))
        XCTAssertEqual(resizeMsg.text, "w=640|min=360|max=640")
    }
}
