import AppKit
import Carbon.HIToolbox
import XCTest
@testable import museterm

@MainActor
final class TerminalAgentKeyRemapTests: XCTestCase {
    func testManifestValidatesKeyRemapsAndRequiresPermission() {
        func manifestIssues(
            keyRemaps: Any,
            permissions: [String] = ["palette", "agent.key_remap"],
            preferences: [[String: Any]]? = [[
                "name": "enable-image-paste",
                "type": "boolean",
                "title": ["en": "Image paste", "zh-Hans": "贴图优化"],
                "default": true,
            ]]
        ) -> [TerminalPluginIssue] {
            var museterm: [String: Any] = [
                "schemaVersion": 1,
                "engines": ["museterm": ">=1.274.5"],
                "entry": "dist/index.js",
                "displayName": ["en": "AGY Optimizer", "zh-Hans": "AGY 优化器"],
                "permissions": permissions,
                "commands": [[
                    "id": "status",
                    "title": ["en": "Status", "zh-Hans": "状态"],
                    "export": "status",
                ]],
                "keyRemaps": keyRemaps,
            ]
            if let preferences {
                museterm["preferences"] = preferences
            }
            let package: [String: Any] = [
                "name": "@niuwoai/museterm-agy-optimizer",
                "version": "0.2.0",
                "museterm": museterm,
            ]
            switch TerminalPluginManifest.read(package: package, appVersion: "1.274.5") {
            case .success: return []
            case .failure(let failure): return failure.issues
            }
        }

        let valid: [[String: Any]] = [[
            "id": "agy-image-paste",
            "kinds": ["agy"],
            "from": "option+char:v",
            "to": "control+char:v",
            "when": "clipboard_image",
            "preference": "enable-image-paste",
            "priority": 100,
        ]]
        XCTAssertTrue(manifestIssues(keyRemaps: valid).isEmpty)

        // Missing permission
        XCTAssertTrue(manifestIssues(keyRemaps: valid, permissions: ["palette"])
            .contains { $0.path == "/museterm/permissions" })

        // Command modifier is never allowed
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "bad-cmd", "kinds": ["agy"], "from": "command+char:v", "to": "control+char:v",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/from" })

        // Same from and to is rejected
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "same-key", "kinds": ["agy"], "from": "option+char:v", "to": "option+char:v",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/to" })

        // Missing or non-boolean preference is rejected
        XCTAssertTrue(manifestIssues(keyRemaps: valid, preferences: nil)
            .contains { $0.path == "/museterm/keyRemaps/0/preference" })
        XCTAssertTrue(manifestIssues(keyRemaps: valid, preferences: [[
            "name": "enable-image-paste",
            "type": "text",
            "title": ["en": "Text", "zh-Hans": "文本"],
        ]]).contains { $0.path == "/museterm/keyRemaps/0/preference" })
    }

    func testOptionVRemapsToCtrlVOnlyForAgyWithClipboardImage() throws {
        let plugin = optimizerPlugin(enabled: true)
        let optionV = try XCTUnwrap(keyEvent(
            type: .keyDown,
            modifiers: [.option],
            characters: "√",
            charactersIgnoringModifiers: "v",
            keyCode: UInt16(kVK_ANSI_V)
        ))
        let agyActive = activeSnapshot(.agy)

        // Active agy + local shell + clipboard image -> remaps to Ctrl+V
        let match = TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        )
        XCTAssertEqual(match?.pluginID, plugin.id)
        XCTAssertEqual(match?.remap.to.storageValue, "control+char:v")

        let synthesizedDown = try XCTUnwrap(match?.remap.to.synthesizeEvent(from: optionV, type: .keyDown))
        XCTAssertEqual(synthesizedDown.modifierFlags.intersection([.control, .option, .shift, .command]), .control)
        XCTAssertEqual(synthesizedDown.characters, "\u{16}")
        XCTAssertEqual(synthesizedDown.charactersIgnoringModifiers, "v")
        XCTAssertEqual(synthesizedDown.keyCode, UInt16(kVK_ANSI_V))

        let synthesizedUp = try XCTUnwrap(match?.remap.to.synthesizeEvent(from: optionV, type: .keyUp))
        XCTAssertEqual(synthesizedUp.type, .keyUp)
        XCTAssertEqual(synthesizedUp.modifierFlags.intersection([.control, .option, .shift, .command]), .control)
        XCTAssertEqual(synthesizedUp.keyCode, UInt16(kVK_ANSI_V))

        // No clipboard image -> no remap (preserves normal Option+V behavior)
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { false }
        ))

        // Preference disabled -> no remap
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in false },
            clipboardHasImage: { true }
        ))

        // Plugin disabled -> no remap
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [optimizerPlugin(enabled: false)],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))

        // Other agent / exited / SSH / IME composing -> no remap
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: activeSnapshot(.claude),
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: exitedSnapshot(.agy),
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: false,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV,
            agentStatus: agyActive,
            isLocalShell: true,
            hasMarkedText: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
    }

    func testBundledPluginLoadsDisabledCanBeEnabledAndHonorsPreferenceDefaults() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-bundled-plugin-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let userPlugins = root.appendingPathComponent("UserPlugins", isDirectory: true)
        let bundledPlugins = root.appendingPathComponent("BundledPlugins", isDirectory: true)
        let optimizerDir = bundledPlugins.appendingPathComponent("@niuwoai__museterm-agy-optimizer", isDirectory: true)
        try FileManager.default.createDirectory(at: optimizerDir.appendingPathComponent("dist"), withIntermediateDirectories: true)

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let exampleDir = repoRoot.appendingPathComponent("examples/museterm-agy-optimizer", isDirectory: true)
        try FileManager.default.copyItem(
            at: exampleDir.appendingPathComponent("package.json"),
            to: optimizerDir.appendingPathComponent("package.json")
        )
        try FileManager.default.copyItem(
            at: exampleDir.appendingPathComponent("dist/index.js"),
            to: optimizerDir.appendingPathComponent("dist/index.js")
        )

        let store = TerminalPluginStore(directory: userPlugins, bundledDirectory: bundledPlugins)
        let loaded = try XCTUnwrap(store.plugins.first { $0.id == "@niuwoai/museterm-agy-optimizer" })
        XCTAssertTrue(loaded.isBundled)
        XCTAssertFalse(loaded.enabled)
        XCTAssertEqual(loaded.keyRemaps.count, 1)
        XCTAssertEqual(loaded.keyRemaps.first?.from.storageValue, "option+char:v")
        XCTAssertEqual(loaded.keyRemaps.first?.to.storageValue, "control+char:v")
        XCTAssertEqual(loaded.keyRemaps.first?.when, .clipboardImage)
        XCTAssertEqual(loaded.preferences.first(where: { $0.name == "enable-image-paste" })?.defaultBool, true)

        // Enabling persists state even before userPlugins directory existed.
        store.setEnabled(true, id: loaded.id)
        let enabledPlugin = try XCTUnwrap(store.plugins.first { $0.id == loaded.id })
        XCTAssertTrue(enabledPlugin.enabled)
        XCTAssertTrue(TerminalAgentKeyRemapCoordinator.defaultBooleanPreference(
            plugin: enabledPlugin,
            name: "enable-image-paste"
        ))

        // Removing a bundled plugin is a no-op.
        store.remove(id: loaded.id)
        XCTAssertNotNil(store.plugins.first { $0.id == loaded.id })
    }

    private func optimizerPlugin(enabled: Bool) -> TerminalPlugin {
        TerminalPlugin(
            id: "@niuwoai/museterm-agy-optimizer",
            directory: URL(fileURLWithPath: "/tmp"),
            displayName: "AGY Optimizer",
            version: "0.2.0",
            permissions: ["palette", "agent.auto_respond", "agent.key_remap"],
            commands: [],
            preferences: [
                TerminalPluginPreference(
                    name: "enable-image-paste",
                    kind: .boolean,
                    title: "Enable image paste",
                    choices: [],
                    defaultBool: true
                ),
            ],
            screenProviders: [],
            autoRespondProviders: [],
            keyRemaps: [
                TerminalPluginKeyRemap(
                    id: "agy-image-paste",
                    kinds: [.agy],
                    from: TerminalPluginKeyChord(storageValue: "option+char:v")!,
                    to: TerminalPluginKeyChord(storageValue: "control+char:v")!,
                    when: .clipboardImage,
                    preferenceName: "enable-image-paste",
                    priority: 100
                ),
            ],
            suggestExport: nil,
            recordingExport: nil,
            enabled: enabled,
            source: "bundled:0.2.0",
            entry: "dist/index.js"
        )
    }

    private func activeSnapshot(_ kind: TerminalAgentKind) -> TerminalAgentSnapshot {
        TerminalAgentSnapshot(
            instanceID: UUID(),
            runID: UUID(),
            kind: kind,
            activity: .unknown,
            blockReason: nil,
            lastResult: nil,
            source: .foregroundProcess,
            confidence: .medium,
            reason: .foregroundDetected,
            updatedAt: Date(),
            expiresAt: nil,
            reportSequence: 0,
            ruleVersion: TerminalAgentScreenRules.version,
            context: nil
        )
    }

    private func exitedSnapshot(_ kind: TerminalAgentKind) -> TerminalAgentSnapshot {
        TerminalAgentSnapshot(
            instanceID: UUID(),
            runID: UUID(),
            kind: kind,
            activity: .exited,
            blockReason: nil,
            lastResult: nil,
            source: .foregroundProcess,
            confidence: .high,
            reason: .processExited,
            updatedAt: Date(),
            expiresAt: nil,
            reportSequence: 0,
            ruleVersion: TerminalAgentScreenRules.version,
            context: nil
        )
    }

    private func keyEvent(
        type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags,
        characters: String,
        charactersIgnoringModifiers: String,
        keyCode: UInt16
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 1,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: charactersIgnoringModifiers,
            isARepeat: false,
            keyCode: keyCode
        )
    }
}
