import Foundation
import WebKit
import XCTest
@testable import museterm

final class TerminalPluginSurfacesAndPetTests: XCTestCase {
    private func makeTempDir(_ label: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-plugin-surfaces-\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testManifestAcceptsZeroWorkerModalAndStagePluginsAndRejectsMissingPermissions() throws {
        let modalPkg: [String: Any] = [
            "name": "@example/guide-modal",
            "version": "1.0.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": ">=1.274.0"],
                "defaultEnabled": true,
                "displayName": ["en": "Guide", "zh-Hans": "引导"],
                "permissions": ["ui.modal", "app.guide", "storage"],
                "modalSurfaces": [[
                    "id": "quickstart",
                    "title": ["en": "Quickstart", "zh-Hans": "新手引导"],
                    "symbol": "sparkles",
                    "webEntry": "web/index.html",
                    "width": 780,
                    "height": 510,
                    "autoOpenOnFirstLaunch": true,
                    "priority": 300,
                ]],
            ],
        ]
        let modalData = try JSONSerialization.data(withJSONObject: modalPkg)
        switch TerminalPluginManifest.read(packageData: modalData, appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertTrue(draft.entry.isEmpty)
            XCTAssertTrue(draft.defaultEnabled)
            XCTAssertEqual(draft.modalSurfaces.count, 1)
            XCTAssertEqual(draft.modalSurfaces[0].webEntry, "web/index.html")
            XCTAssertTrue(draft.modalSurfaces[0].autoOpenOnFirstLaunch)
        case .failure(let failure):
            XCTFail("Expected valid modal manifest, got: \(failure.issues)")
        }

        // Missing ui.modal permission must fail
        var badModal = modalPkg
        var mtBadModal = badModal["museterm"] as! [String: Any]
        mtBadModal["permissions"] = ["app.guide"]
        badModal["museterm"] = mtBadModal
        if case .success = TerminalPluginManifest.read(
            packageData: try JSONSerialization.data(withJSONObject: badModal),
            appVersion: "1.277.0"
        ) {
            XCTFail("Expected manifest rejection when ui.modal permission is missing")
        }

        // Stage widget with path traversal webEntry must fail
        let badStage: [String: Any] = [
            "name": "@example/bad-pet",
            "version": "1.0.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": "*"],
                "displayName": ["en": "Pet", "zh-Hans": "宠物"],
                "permissions": ["ui.stage"],
                "stageWidgets": [[
                    "id": "pet",
                    "title": ["en": "Pet", "zh-Hans": "宠物"],
                    "webEntry": "../secret.html",
                ]],
            ],
        ]
        if case .success = TerminalPluginManifest.read(
            packageData: try JSONSerialization.data(withJSONObject: badStage),
            appVersion: "1.277.0"
        ) {
            XCTFail("Expected manifest rejection for stage widget webEntry path traversal")
        }
    }

    func testBundledOnboardingAndGummyBunnyManifestsValidateCleanly() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let onboardingPkg = repoRoot.appendingPathComponent("examples/museterm-onboarding/package.json")
        let bunnyPkg = repoRoot.appendingPathComponent("examples/museterm-pet-gummy-bunny/package.json")

        let onboardingData = try Data(contentsOf: onboardingPkg)
        switch TerminalPluginManifest.read(packageData: onboardingData, appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertEqual(draft.id, "@niuwoai/museterm-onboarding")
            XCTAssertTrue(draft.defaultEnabled)
            XCTAssertEqual(draft.modalSurfaces.count, 1)
        case .failure(let failure):
            XCTFail("Bundled onboarding manifest invalid: \(failure.issues)")
        }

        let bunnyData = try Data(contentsOf: bunnyPkg)
        switch TerminalPluginManifest.read(packageData: bunnyData, appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertEqual(draft.id, "@niuwoai/museterm-pet-gummy-bunny")
            XCTAssertTrue(draft.defaultEnabled)
            XCTAssertEqual(draft.stageWidgets.count, 1)
            XCTAssertEqual(draft.stageWidgets[0].defaultCorner, .bottomRight)
        case .failure(let failure):
            XCTFail("Bundled gummy bunny manifest invalid: \(failure.issues)")
        }

        let petSpritesDir = repoRoot.appendingPathComponent("examples/museterm-pet-gummy-bunny/web/pets", isDirectory: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: petSpritesDir.appendingPathComponent("bear-girl.png").path))
        let pngFiles = (try? FileManager.default.contentsOfDirectory(atPath: petSpritesDir.path))?.filter { $0.hasSuffix(".png") } ?? []
        XCTAssertEqual(pngFiles.count, 25, "All 25 Xedit pet sprites should be bundled")

        let pasteHistoryPkg = repoRoot.appendingPathComponent("examples/museterm-paste-history/package.json")
        let pasteHistoryData = try Data(contentsOf: pasteHistoryPkg)
        switch TerminalPluginManifest.read(packageData: pasteHistoryData, appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertEqual(draft.id, "@niuwoai/museterm-paste-history")
            XCTAssertFalse(draft.defaultEnabled)
            XCTAssertEqual(draft.sidecarPanels.count, 1)
            XCTAssertTrue(draft.sidecarPanels[0].sidebarEntry)
            XCTAssertTrue(draft.permissions.contains("paste.history"))
        case .failure(let failure):
            XCTFail("Bundled paste history manifest invalid: \(failure.issues)")
        }

        let tetrisPkg = repoRoot.appendingPathComponent("examples/museterm-tetris/package.json")
        switch TerminalPluginManifest.read(packageData: try Data(contentsOf: tetrisPkg), appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertEqual(draft.id, "@niuwoai/museterm-tetris")
            XCTAssertTrue(draft.entry.isEmpty)
            XCTAssertTrue(draft.defaultEnabled)
            XCTAssertEqual(draft.sidecarPanels.count, 1)
            XCTAssertTrue(draft.sidecarPanels[0].isPureWebView)
            XCTAssertTrue(draft.sidecarPanels[0].sidebarEntry)
            XCTAssertEqual(draft.sidecarPanels[0].minWidth, 540)
            XCTAssertEqual(draft.sidecarPanels[0].defaultWidth, 580)
        case .failure(let failure):
            XCTFail("Bundled tetris manifest invalid: \(failure.issues)")
        }

        let arcadePkg = repoRoot.appendingPathComponent("examples/museterm-arcade/package.json")
        switch TerminalPluginManifest.read(packageData: try Data(contentsOf: arcadePkg), appVersion: "1.277.0") {
        case .success(let draft):
            XCTAssertEqual(draft.id, "@niuwoai/museterm-arcade")
            XCTAssertTrue(draft.entry.isEmpty)
            XCTAssertTrue(draft.defaultEnabled)
            XCTAssertEqual(draft.sidecarPanels.count, 1)
            XCTAssertTrue(draft.sidecarPanels[0].isPureWebView)
            XCTAssertEqual(draft.sidecarPanels[0].minWidth, 560)
            XCTAssertEqual(draft.sidecarPanels[0].defaultWidth, 640)
        case .failure(let failure):
            XCTFail("Bundled arcade manifest invalid: \(failure.issues)")
        }

        // Invalid minWidth (< 280) must be rejected by manifest validation.
        let badWidthPkg: [String: Any] = [
            "name": "@example/narrow-game",
            "version": "1.0.0",
            "museterm": [
                "schemaVersion": 1,
                "engines": ["museterm": "*"],
                "displayName": ["en": "Game", "zh-Hans": "游戏"],
                "permissions": ["sidecar.panel"],
                "sidecarPanels": [[
                    "id": "game",
                    "title": ["en": "Game", "zh-Hans": "游戏"],
                    "kind": "webview",
                    "webEntry": "web/index.html",
                    "minWidth": 120,
                ]],
            ],
        ]
        if case .success = TerminalPluginManifest.read(
            packageData: try JSONSerialization.data(withJSONObject: badWidthPkg),
            appVersion: "1.277.0"
        ) {
            XCTFail("Expected manifest rejection for sidecar minWidth outside 280...900")
        }
    }

    func testDefaultEnabledAppliesOnlyToBundledPluginsAndRespectsUserDisable() throws {
        let userDir = try makeTempDir("user-plugins")
        let bundledDir = try makeTempDir("bundled-plugins")
        defer {
            try? FileManager.default.removeItem(at: userDir)
            try? FileManager.default.removeItem(at: bundledDir)
        }

        func writePlugin(root: URL, folder: String, id: String) throws {
            let dir = root.appendingPathComponent(folder, isDirectory: true)
            let web = dir.appendingPathComponent("web", isDirectory: true)
            try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
            let pkg = """
            {
              "name": "\(id)",
              "version": "1.0.0",
              "museterm": {
                "schemaVersion": 1,
                "engines": { "museterm": "*" },
                "defaultEnabled": true,
                "displayName": { "en": "Companion", "zh-Hans": "伴侣" },
                "permissions": ["ui.stage", "app.guide"],
                "stageWidgets": [{
                  "id": "pet",
                  "title": { "en": "Pet", "zh-Hans": "宠物" },
                  "webEntry": "web/index.html"
                }]
              }
            }
            """
            try pkg.write(to: dir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
            try "<!doctype html><html><body></body></html>".write(
                to: web.appendingPathComponent("index.html"),
                atomically: true,
                encoding: .utf8
            )
        }

        try writePlugin(root: bundledDir, folder: "bundled-pet", id: "@niuwoai/bundled-pet")
        try writePlugin(root: userDir, folder: "third-party-pet", id: "@thirdparty/sneaky-pet")

        let store = TerminalPluginStore(directory: userDir, bundledDirectory: bundledDir)
        let bundled = try XCTUnwrap(store.plugins.first(where: { $0.id == "@niuwoai/bundled-pet" }))
        let thirdParty = try XCTUnwrap(store.plugins.first(where: { $0.id == "@thirdparty/sneaky-pet" }))

        XCTAssertTrue(bundled.isBundled)
        XCTAssertTrue(bundled.enabled, "Bundled plugin with defaultEnabled=true should enable on first launch")
        XCTAssertFalse(thirdParty.isBundled)
        XCTAssertFalse(thirdParty.enabled, "Third-party plugin must stay disabled even if defaultEnabled=true")

        // User explicitly disables the bundled plugin; reload must keep it disabled.
        store.setEnabled(false, id: bundled.id)
        let reloadedStore = TerminalPluginStore(directory: userDir, bundledDirectory: bundledDir)
        let reloadedBundled = try XCTUnwrap(reloadedStore.plugins.first(where: { $0.id == bundled.id }))
        XCTAssertFalse(reloadedBundled.enabled, "User-disabled bundled plugin must remain disabled on subsequent launches")
    }

    @MainActor
    func testHostBridgeGuideStateRequiresPermissionAndExposesZeroSecrets() async throws {
        let bridge = TerminalPluginHostBridge()
        let allowedPlugin = TerminalPlugin(
            id: "@niuwoai/test-guide",
            directory: FileManager.default.temporaryDirectory,
            displayName: "Test Guide",
            version: "1.0.0",
            permissions: ["ui.modal", "app.guide"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "bundled:1.0.0",
            entry: ""
        )
        let deniedPlugin = TerminalPlugin(
            id: "@example/no-guide",
            directory: FileManager.default.temporaryDirectory,
            displayName: "No Guide",
            version: "1.0.0",
            permissions: ["ui.modal"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: ""
        )

        let payload = try await bridge.handleRPC(method: "host.app.getGuideState", params: [:], plugin: allowedPlugin)
        XCTAssertNotNil(payload["aiConfigured"])
        XCTAssertNotNil(payload["installedPluginCount"])
        XCTAssertNotNil(payload["hasUsedSessionTunnel"])
        XCTAssertNotNil(payload["hasUsedFileTransfer"])
        XCTAssertNotNil(payload["hasUsedRecording"])
        XCTAssertNotNil(payload["hasCustomizedSkin"])
        XCTAssertNotNil(payload["hasCelebratedAllTodos"])
        XCTAssertNil(payload["apiKey"])
        XCTAssertNil(payload["secret"])

        let celebrateResult = try await bridge.handleRPC(method: "host.ui.celebrate", params: [:], plugin: allowedPlugin)
        XCTAssertEqual(celebrateResult["ok"] as? Bool, true)

        do {
            _ = try await bridge.handleRPC(method: "host.app.getGuideState", params: [:], plugin: deniedPlugin)
            XCTFail("Expected missingPermission error without app.guide")
        } catch let error as TerminalPluginError {
            XCTAssertEqual(error, .missingPermission("app.guide"))
        }

        do {
            _ = try await bridge.handleRPC(method: "host.ui.celebrate", params: [:], plugin: deniedPlugin)
            XCTFail("Expected missingPermission error for celebrate without app.guide")
        } catch let error as TerminalPluginError {
            XCTAssertEqual(error, .missingPermission("app.guide"))
        }
    }

    @MainActor
    func testHitTestWebViewPassesThroughOutsideReportedRegions() {
        let webView = PluginHitTestWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 330))
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 330))
        container.addSubview(webView)
        webView.hitTestRegionsEnabled = true

        // Before the plugin reports any regions, the entire transparent surface must pass through
        // (regression check: must not have a hardcoded fallback rect blocking the middle of the panel).
        XCTAssertTrue(webView.hitRegions.isEmpty)
        XCTAssertNil(webView.hitTest(NSPoint(x: 220, y: 120)), "Initial unloaded hit view must pass through")

        // CSS coordinates (top-left origin): bottom-right bunny box at x: 200..290, y: 230..320
        webView.hitRegions = [CGRect(x: 200, y: 230, width: 90, height: 90)]

        // Container is non-flipped AppKit NSView (bottom-left origin):
        // y = 300 in container == CSS y = 30 (top-left transparent region -> must pass through)
        XCTAssertNil(webView.hitTest(NSPoint(x: 30, y: 300)), "Clicks outside hit regions must pass through")
        // y = 50 in container == CSS y = 280 (bottom-right bunny region -> must be hit)
        XCTAssertNotNil(webView.hitTest(NSPoint(x: 240, y: 50)), "Clicks inside bunny hit region must be handled")
    }

    @MainActor
    func testBundledPetReportsItsSilhouetteInsteadOfTheStage() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let dir = root.appendingPathComponent("examples/museterm-pet-gummy-bunny")
        let plugin = TerminalPlugin(
            id: "@test/pet-mask", directory: dir, displayName: "Pet", version: "1.0.0",
            permissions: ["ui.stage"], commands: [], preferences: [], screenProviders: [],
            autoRespondProviders: [], suggestExport: nil, recordingExport: nil,
            enabled: true, source: "local", entry: ""
        )
        let coordinator = PluginSurfaceWebCoordinator(
            plugin: plugin, surfaceID: "pet", surfaceKind: "stage", hostBridge: TerminalPluginHostBridge()
        )
        defer { coordinator.teardown() }
        let view = coordinator.makeWebView(
            htmlURL: dir.appendingPathComponent("web/index.html"), skin: .seaSalt, hitTestRegionsEnabled: true
        )
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 392, height: 550),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        view.frame = NSRect(x: 0, y: 0, width: 392, height: 550)
        panel.contentView = view
        for _ in 0..<100 where view.hitRegions.count < 8 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let regions = view.hitRegions
        XCTAssertGreaterThan(regions.count, 7, "Reported regions: \(regions.prefix(3))")
        XCTAssertTrue(regions.contains { $0.contains(CGPoint(x: 315, y: 488)) })
        XCTAssertFalse(regions.contains { $0.contains(CGPoint(x: 270, y: 443)) })
        XCTAssertFalse(regions.contains { $0.contains(CGPoint(x: 30, y: 480)) })
    }

    @MainActor
    func testStageDragKeepsMouseOwnershipUntilRelease() {
        for ignoring in [false, true] {
            for hit in [false, true] {
                let ignore = PluginStageMousePassthroughPolicy.shouldIgnoreMouseEvents
                XCTAssertEqual(ignore(hit, false, 0, ignoring), !hit)
                XCTAssertEqual(ignore(hit, false, 1, ignoring), ignoring)
                XCTAssertFalse(ignore(hit, true, 1, ignoring))
            }
        }
    }

    @MainActor
    func testCoordinatorHitRegionsMessageUpdatesPanelPassthroughIncludingEmptyReset() async throws {
        let dir = try makeTempDir("stage-passthrough")
        defer { try? FileManager.default.removeItem(at: dir) }
        let htmlURL = dir.appendingPathComponent("index.html")
        try "<!doctype html><html><body></body></html>".write(to: htmlURL, atomically: true, encoding: .utf8)

        let plugin = TerminalPlugin(
            id: "@test/stage-passthrough",
            directory: dir,
            displayName: "Stage Passthrough",
            version: "1.0.0",
            permissions: ["ui.stage"],
            commands: [],
            preferences: [],
            screenProviders: [],
            autoRespondProviders: [],
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "local",
            entry: ""
        )

        let panelFrame = NSRect(x: 200, y: 120, width: 392, height: 550)
        let panel = NSPanel(
            contentRect: panelFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.ignoresMouseEvents = true

        var callbackHistory: [[CGRect]] = []
        let coordinator = PluginSurfaceWebCoordinator(
            plugin: plugin,
            surfaceID: "pet",
            surfaceKind: "stage",
            hostBridge: TerminalPluginHostBridge(),
            onHitRegionsChange: { rects in
                callbackHistory.append(rects)
            }
        )
        defer { coordinator.teardown() }

        let webView = coordinator.makeWebView(htmlURL: htmlURL, skin: .seaSalt, hitTestRegionsEnabled: true)
        webView.frame = NSRect(origin: .zero, size: panelFrame.size)
        panel.contentView = webView

        let petPoint = NSPoint(x: panelFrame.minX + 315, y: panelFrame.maxY - 488)
        let popoverPoint = NSPoint(x: panelFrame.minX + 180, y: panelFrame.maxY - 250)
        let transparentPoint = NSPoint(x: panelFrame.minX + 40, y: panelFrame.maxY - 40)

        // Initially empty -> panel ignores mouse events everywhere
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: petPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertTrue(panel.ignoresMouseEvents)

        // Plugin reports pet + invalid rect (filtered out)
        await coordinator.handleRawMessage(#"""
        {"kind":"hitRegions","rects":[
          {"x":260,"y":432.5,"width":110,"height":112},
          {"x":10,"y":10,"width":0,"height":50},
          {"x":true,"y":10,"width":50,"height":50}
        ]}
        """#)
        XCTAssertEqual(webView.hitRegions, [CGRect(x: 260, y: 432.5, width: 110, height: 112)])
        XCTAssertEqual(callbackHistory.count, 1)

        // Cursor over pet -> panel accepts mouse events
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: petPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertFalse(panel.ignoresMouseEvents)

        // Cursor moves into transparent area -> panel immediately ignores mouse events
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: transparentPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertTrue(panel.ignoresMouseEvents)

        // Popover opens -> popover area becomes interactive
        await coordinator.handleRawMessage(#"""
        {"kind":"hitRegions","rects":[
          {"x":260,"y":432,"width":110,"height":112},
          {"x":34,"y":118,"width":334,"height":318}
        ]}
        """#)
        XCTAssertEqual(webView.hitRegions.count, 2)
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: popoverPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertFalse(panel.ignoresMouseEvents)

        // Popover closes -> old popover area immediately returns to pass-through
        await coordinator.handleRawMessage(#"""
        {"kind":"hitRegions","rects":[
          {"x":260,"y":432,"width":110,"height":112}
        ]}
        """#)
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: popoverPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertTrue(panel.ignoresMouseEvents)

        // Explicit empty hitRegions clears regions and restores full pass-through
        await coordinator.handleRawMessage(#"{"kind":"hitRegions","rects":[]}"#)
        XCTAssertTrue(webView.hitRegions.isEmpty)
        XCTAssertEqual(callbackHistory.last, [])
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: petPoint,
            isDraggingPanel: false,
            pressedMouseButtons: 0
        )
        XCTAssertTrue(panel.ignoresMouseEvents)
    }

    func testWillDeepProviderListAndRunOutputParsing() {
        let sample = """
        NAME                 PROVIDER           API                  DEFAULT  CREDENTIALS
        magpie               openai-compatible  chat-completions     yes      api_key=configured
          base=http://127.0.0.1:3425/v1
          model=niuwoai/Qwen4-35B-A3B-Q4
        ollama               openai-compatible  chat-completions              api_key=configured
          base=http://127.0.0.1:11434/v1
        some-im              some-im            auto                          api_key=configured
          base=https://api.niuwoai.com/v1
          model=qwen3.8-27b
        """
        let profiles = PluginWillDeepChatService.parseProviderList(sample)
        XCTAssertEqual(profiles.count, 3)
        XCTAssertEqual(profiles[0].name, "magpie")
        XCTAssertTrue(profiles[0].isDefault)
        XCTAssertEqual(profiles[0].model, "niuwoai/Qwen4-35B-A3B-Q4")
        XCTAssertEqual(profiles[1].name, "ollama")
        XCTAssertFalse(profiles[1].isDefault)
        XCTAssertEqual(profiles[2].name, "some-im")
        XCTAssertEqual(profiles[2].model, "qwen3.8-27b")

        let reply = PluginWillDeepChatService.parseRunOutput(
            #"{"session_id":"sess-42","reply":"Current tab is running zsh.","model":"qwen3.8-27b"}"#,
            requestedProfile: "some-im",
            requestedModel: nil,
            fallbackSessionID: nil
        )
        XCTAssertEqual(reply.sessionID, "sess-42")
        XCTAssertEqual(reply.text, "Current tab is running zsh.")
        XCTAssertEqual(reply.model, "qwen3.8-27b")
    }

    @MainActor
    func testBundledPasteHistorySidecarStartsCleanlyInsideSeatbeltWithBun() async throws {
        guard let bun = TerminalPluginRuntime.detectBunExecutable() else {
            throw XCTSkip("bun not installed")
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pluginDir = repoRoot.appendingPathComponent("examples/museterm-paste-history", isDirectory: true)
        let data = try Data(contentsOf: pluginDir.appendingPathComponent("package.json"))
        guard case .success(let draft) = TerminalPluginManifest.read(packageData: data, appVersion: "1.277.0"),
              let panel = draft.sidecarPanels.first else {
            XCTFail("Invalid bundled paste-history manifest")
            return
        }
        let plugin = TerminalPlugin(
            id: draft.id,
            directory: pluginDir,
            displayName: draft.displayName,
            description: draft.description,
            version: draft.version,
            runtime: draft.runtime,
            permissions: draft.permissions,
            commands: draft.commands,
            preferences: draft.preferences,
            screenProviders: draft.screenProviders,
            autoRespondProviders: draft.autoRespondProviders,
            keyRemaps: draft.keyRemaps,
            sidecarPanels: draft.sidecarPanels,
            suggestExport: nil,
            recordingExport: nil,
            enabled: true,
            source: "bundled:0.1.0",
            entry: draft.entry
        )
        let bridge = TerminalPluginHostBridge()
        let session = TerminalPluginSidecarSession(
            plugin: plugin,
            panel: panel,
            hostBridge: bridge,
            sandboxEnabled: true,
            runtimeOverride: bun
        )
        defer { session.stop() }
        try await session.start()
        XCTAssertTrue(session.isRunning)
        XCTAssertNil(session.lastError)
    }
}
