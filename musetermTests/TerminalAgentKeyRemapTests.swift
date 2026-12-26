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
            // Exercise NSNumber bridging through the same JSON reader used by installed plugins.
            guard let data = try? JSONSerialization.data(withJSONObject: package) else {
                XCTFail("Invalid key remap test fixture")
                return []
            }
            switch TerminalPluginManifest.read(packageData: data, appVersion: "1.274.5") {
            case .success: return []
            case .failure(let failure): return failure.issues
            }
        }

        let valid: [[String: Any]] = [
            [
                "id": "agy-image-paste",
                "kinds": ["agy"],
                "from": "option+char:v",
                "to": "control+char:v",
                "when": "clipboard_image",
                "galleryUploadPreview": true,
                "preference": "enable-image-paste",
                "priority": 100,
            ],
            [
                "id": "agy-command-image-paste",
                "kinds": ["agy"],
                "from": "command+char:v",
                "to": "control+char:v",
                "when": "clipboard_image",
                "galleryUploadPreview": true,
                "preference": "enable-image-paste",
                "priority": 100,
            ],
        ]
        XCTAssertTrue(manifestIssues(keyRemaps: valid).isEmpty)

        // Missing permission
        XCTAssertTrue(manifestIssues(keyRemaps: valid, permissions: ["palette"])
            .contains { $0.path == "/museterm/permissions" })

        // Command+V without clipboard_image, other Command shortcuts, and Command targets are rejected
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "bad-cmd-always", "kinds": ["agy"], "from": "command+char:v", "to": "control+char:v",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/from" })
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "bad-cmd-c", "kinds": ["agy"], "from": "command+char:c", "to": "control+char:v", "when": "clipboard_image",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/from" })
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "bad-cmd-to", "kinds": ["agy"], "from": "option+char:v", "to": "command+char:v", "when": "clipboard_image",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/to" })

        // Same from and to is rejected
        XCTAssertTrue(manifestIssues(keyRemaps: [[
            "id": "same-key", "kinds": ["agy"], "from": "option+char:v", "to": "option+char:v",
        ]]).contains { $0.path == "/museterm/keyRemaps/0/to" })

        let previewKey = "galleryUploadPreview"
        let invalidOverrides: [[String: Any]] = [
            ["when": "always"], ["to": "control+char:c"], ["to": "control+shift+char:v"],
            [previewKey: 0], [previewKey: 1], [previewKey: "true"], [previewKey: NSNull()],
        ]
        var missingCondition = valid[0]
        missingCondition.removeValue(forKey: "when")
        let invalidRemaps = invalidOverrides.map { valid[0].merging($0) { _, new in new } }
        for remap in invalidRemaps + [missingCondition] {
            XCTAssertTrue(manifestIssues(keyRemaps: [remap]).contains {
                $0.path == "/museterm/keyRemaps/0/galleryUploadPreview"
            }, String(describing: remap))
        }
        var ordinary = missingCondition
        ordinary["to"] = "control+char:c"
        ordinary[previewKey] = false
        XCTAssertTrue(manifestIssues(keyRemaps: [ordinary]).isEmpty)
        ordinary.removeValue(forKey: previewKey)
        XCTAssertTrue(manifestIssues(keyRemaps: [ordinary]).isEmpty)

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
        XCTAssertEqual(match?.remap.shouldPreviewClipboardImage, true)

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

    func testCommandVRemapsToCtrlVOnlyForAgyWithClipboardImage() throws {
        let plugin = optimizerPlugin(enabled: true)
        let commandV = try XCTUnwrap(keyEvent(
            type: .keyDown,
            modifiers: NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x108),
            characters: "v",
            charactersIgnoringModifiers: "v",
            keyCode: UInt16(kVK_ANSI_V)
        ))
        let agyActive = activeSnapshot(.agy)

        // Active agy + local shell + clipboard image -> remaps Cmd+V to Ctrl+V with clean flags
        let match = TerminalAgentKeyRemapCoordinator.resolve(
            event: commandV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        )
        XCTAssertEqual(match?.pluginID, plugin.id)
        XCTAssertEqual(match?.remap.id, "agy-command-image-paste")
        XCTAssertEqual(match?.remap.to.storageValue, "control+char:v")
        XCTAssertEqual(match?.remap.shouldPreviewClipboardImage, true)

        let synthesizedDown = try XCTUnwrap(match?.remap.to.synthesizeEvent(from: commandV, type: .keyDown))
        XCTAssertEqual(synthesizedDown.modifierFlags, .control)
        XCTAssertEqual(synthesizedDown.characters, "\u{16}")
        XCTAssertEqual(synthesizedDown.charactersIgnoringModifiers, "v")
        XCTAssertEqual(synthesizedDown.keyCode, UInt16(kVK_ANSI_V))

        // No clipboard image -> Cmd+V is NOT remapped (normal text paste preserved)
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: commandV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { false }
        ))

        // Non-agy / SSH / preference off -> Cmd+V is NOT remapped
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: commandV,
            agentStatus: activeSnapshot(.claude),
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: commandV,
            agentStatus: agyActive,
            isLocalShell: false,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertNil(TerminalAgentKeyRemapCoordinator.resolve(
            event: commandV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in false },
            clipboardHasImage: { true }
        ))
    }

    func testShortcutBridgeRemapsCommandVKeyDownAndKeyUpToCtrlV() throws {
        let suiteName = "museterm.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = TerminalPreferences(defaults: defaults)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let hostView = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        let terminalView = FocusableLocalProcessTerminalView(frame: hostView.bounds)
        hostView.addSubview(terminalView)
        window.contentView = hostView
        XCTAssertTrue(window.makeFirstResponder(terminalView))

        let plugin = optimizerPlugin(enabled: true)
        let agyActive = activeSnapshot(.agy)
        var clipboardHasImage = true
        terminalView.remapKeyEvent = { event in
            TerminalAgentKeyRemapCoordinator.resolve(
                event: event,
                agentStatus: agyActive,
                isLocalShell: true,
                plugins: [plugin],
                preferenceLookup: { _, _ in true },
                clipboardHasImage: { clipboardHasImage }
            )?.remap.to
        }

        let coordinator = TerminalShortcutBridge.Coordinator()
        coordinator.install(
            hostView: hostView,
            workspace: workspace,
            preferences: preferences,
            isCommandPaletteActive: { false },
            onAICommandTrigger: {},
            isAICommandActive: { false },
            onAICommandDismiss: {}
        )
        defer { coordinator.removeMonitor() }

        let cmdVDown = try XCTUnwrap(keyEvent(
            type: .keyDown,
            modifiers: [.command],
            characters: "v",
            charactersIgnoringModifiers: "v",
            keyCode: UInt16(kVK_ANSI_V)
        ))
        let remappedDown = try XCTUnwrap(coordinator.handleKeyWindowEvent(cmdVDown))
        XCTAssertEqual(remappedDown.modifierFlags, .control)
        XCTAssertEqual(remappedDown.characters, "\u{16}")
        XCTAssertEqual(remappedDown.keyCode, UInt16(kVK_ANSI_V))

        let cmdVUp = try XCTUnwrap(keyEvent(
            type: .keyUp,
            modifiers: [.command],
            characters: "v",
            charactersIgnoringModifiers: "v",
            keyCode: UInt16(kVK_ANSI_V)
        ))
        let remappedUp = try XCTUnwrap(coordinator.handleKeyWindowEvent(cmdVUp))
        XCTAssertEqual(remappedUp.type, .keyUp)
        XCTAssertEqual(remappedUp.modifierFlags, .control)
        XCTAssertEqual(remappedUp.keyCode, UInt16(kVK_ANSI_V))

        // Without a clipboard image, Cmd+V passes through unmodified for normal text paste.
        clipboardHasImage = false
        let passthrough = try XCTUnwrap(coordinator.handleKeyWindowEvent(cmdVDown))
        XCTAssertEqual(passthrough.modifierFlags.intersection([.control, .option, .shift, .command]), .command)
        XCTAssertEqual(passthrough.characters, "v")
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
        XCTAssertEqual(loaded.keyRemaps.count, 2)
        XCTAssertEqual(loaded.keyRemaps.map(\.from.storageValue), ["option+char:v", "command+char:v"])
        XCTAssertEqual(loaded.keyRemaps.map(\.to.storageValue), ["control+char:v", "control+char:v"])
        XCTAssertEqual(loaded.keyRemaps.map(\.when), [.clipboardImage, .clipboardImage])
        XCTAssertEqual(loaded.keyRemaps.map(\.galleryUploadPreview), [true, true])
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

    func testDirectCtrlVTriggersGalleryUploadPreviewOnlyForActiveAgyWithClipboardImage() throws {
        let plugin = optimizerPlugin(enabled: true)
        let ctrlV = try XCTUnwrap(keyEvent(
            type: .keyDown,
            modifiers: [.control],
            characters: "\u{16}",
            charactersIgnoringModifiers: "v",
            keyCode: UInt16(kVK_ANSI_V)
        ))
        let agyActive = activeSnapshot(.agy)

        XCTAssertTrue(TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
            event: ctrlV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
        XCTAssertFalse(TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
            event: ctrlV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { false }
        ))
        XCTAssertFalse(TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
            event: ctrlV,
            agentStatus: agyActive,
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in false },
            clipboardHasImage: { true }
        ))
        XCTAssertFalse(TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
            event: ctrlV,
            agentStatus: activeSnapshot(.claude),
            isLocalShell: true,
            plugins: [plugin],
            preferenceLookup: { _, _ in true },
            clipboardHasImage: { true }
        ))
    }

    func testDirectPreviewIgnoresOtherKeysRepeatsAndKeyUpBeforeReadingClipboard() throws {
        let ctrlC = try XCTUnwrap(keyEvent(
            type: .keyDown, modifiers: .control, characters: "\u{03}",
            charactersIgnoringModifiers: "c", keyCode: UInt16(kVK_ANSI_C)
        ))
        let invalid = optimizerPlugin(enabled: true, target: "control+char:c")
        XCTAssertFalse(invalid.keyRemaps.contains(where: \.shouldPreviewClipboardImage))
        let presses: [(NSEvent.EventType, Bool)] = [(.keyUp, false), (.keyDown, true)]
        let events = try presses.map { type, repeated in
            try XCTUnwrap(keyEvent(
                type: type, modifiers: .control, characters: "\u{16}",
                charactersIgnoringModifiers: "v", keyCode: UInt16(kVK_ANSI_V), isARepeat: repeated
            ))
        }
        for event in events + [ctrlC] {
            XCTAssertFalse(TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
                event: event, agentStatus: activeSnapshot(.agy), isLocalShell: true,
                plugins: [invalid, optimizerPlugin(enabled: true)],
                preferenceLookup: { _, _ in true },
                clipboardHasImage: {
                    XCTFail("Unexpected clipboard read")
                    return true
                }
            ))
        }
    }

    func testDirectCtrlVSkipsInactivePluginsAndSessionsBeforeClipboardAccess() throws {
        let ctrlV = try XCTUnwrap(keyEvent(
            type: .keyDown, modifiers: .control, characters: "\u{16}",
            charactersIgnoringModifiers: "v", keyCode: UInt16(kVK_ANSI_V)
        ))
        func preview(
            local: Bool = true, attachOnly: Bool = false, composing: Bool = false,
            enabled: Bool = true, optedIn: Bool = true, exited: Bool = false
        ) -> Bool {
            TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
                event: ctrlV, agentStatus: exited ? exitedSnapshot(.agy) : activeSnapshot(.agy),
                isLocalShell: local, isAttachOnly: attachOnly, hasMarkedText: composing,
                plugins: [optimizerPlugin(enabled: enabled, preview: optedIn)],
                preferenceLookup: { _, _ in true },
                clipboardHasImage: {
                    XCTFail("Unexpected clipboard read")
                    return true
                }
            )
        }
        XCTAssertFalse(preview(local: false))
        XCTAssertFalse(preview(attachOnly: true))
        XCTAssertFalse(preview(composing: true))
        XCTAssertFalse(preview(enabled: false))
        XCTAssertFalse(preview(optedIn: false))
        XCTAssertFalse(preview(exited: true))
    }

    func testOrdinaryRemapKeepsItsTargetWithoutOpeningPreview() throws {
        let plugin = optimizerPlugin(enabled: true, target: "control+char:c", preview: false)
        let optionV = try XCTUnwrap(keyEvent(
            type: .keyDown, modifiers: .option, characters: "√",
            charactersIgnoringModifiers: "v", keyCode: UInt16(kVK_ANSI_V)
        ))
        let match = try XCTUnwrap(TerminalAgentKeyRemapCoordinator.resolve(
            event: optionV, agentStatus: activeSnapshot(.agy), isLocalShell: true, plugins: [plugin],
            preferenceLookup: { _, _ in true }, clipboardHasImage: { true }
        ))
        XCTAssertEqual(match.remap.to.storageValue, "control+char:c")
        XCTAssertFalse(match.remap.shouldPreviewClipboardImage)
    }

    private func optimizerPlugin(
        enabled: Bool, target: String = "control+char:v", preview: Bool = true
    ) -> TerminalPlugin {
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
                    to: TerminalPluginKeyChord(storageValue: target)!,
                    when: .clipboardImage,
                    preferenceName: "enable-image-paste",
                    priority: 100,
                    galleryUploadPreview: preview
                ),
                TerminalPluginKeyRemap(
                    id: "agy-command-image-paste",
                    kinds: [.agy],
                    from: TerminalPluginKeyChord(storageValue: "command+char:v")!,
                    to: TerminalPluginKeyChord(storageValue: target)!,
                    when: .clipboardImage,
                    preferenceName: "enable-image-paste",
                    priority: 100,
                    galleryUploadPreview: preview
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
        keyCode: UInt16,
        isARepeat: Bool = false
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
            isARepeat: isARepeat,
            keyCode: keyCode
        )
    }
}
