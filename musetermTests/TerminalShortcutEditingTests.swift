import Darwin
import XCTest
@testable import museterm

@MainActor
final class TerminalShortcutEditingTests: XCTestCase {
    func testTagsRoundTripAndSurviveReplacingRecordedSteps() throws {
        let original = makeShortcut(tags: ["  发布  ", "QA", "qa", "", "Nightly  build"])
        let decoded = try TerminalShortcutStore.decodeEditableText(TerminalShortcutStore.editableText(for: [original]))
        let stored = try XCTUnwrap(decoded.first)
        XCTAssertEqual(stored.tags, ["发布", "QA", "Nightly build"])

        let replacement = try TerminalShortcutDraft.make(
            title: stored.title,
            steps: [TerminalShortcutStep(text: "pwd")],
            replacing: stored,
            existingTitles: [],
            requiresUserAuthentication: nil,
            allowsAutomationPlayback: nil
        )
        XCTAssertEqual(replacement.tags, stored.tags)
        XCTAssertEqual(replacement.id, original.id)
    }

    func testExternalEditUpdatesOnlyItsStepsAndKeepsProtectedInput() throws {
        try withTemporaryStore { directory in
            let protected = TerminalShortcutEvent(
                delayMilliseconds: 15,
                bytes: [],
                requiresEchoOff: true,
                transientProtectedBytes: Array("test-vault-fixture".utf8)
            )
            var original = makeShortcut(tags: ["QA"])
            original.events.append(protected)
            original.events.append(TerminalShortcutEvent(delayMilliseconds: 3, bytes: [0xff, 0x1b]))
            let other = makeShortcut(tags: ["Other"])
            TerminalShortcutStore.save([original, other])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            let draft = try TerminalShortcutExternalDraft(shortcut: workspace.shortcutForEditing(id: original.id), directory: directory)
            defer { draft.removeFile() }

            let editable = try String(contentsOf: draft.fileURL, encoding: .utf8)
            XCTAssertFalse(editable.contains("test-vault-fixture"))
            XCTAssertFalse(editable.contains("requiresUserAuthentication"))
            XCTAssertFalse(editable.contains("\"Nightly\""))
            let changed = editable.replacingOccurrences(of: "echo", with: "pwd")
            XCTAssertNotEqual(changed, editable)
            try changed.write(to: draft.fileURL, atomically: true, encoding: .utf8)

            try workspace.setShortcutTags(["QA", "Nightly"], replacing: ["QA"], id: original.id)
            try workspace.applyExternalShortcutEdit(draft)
            let shortcuts = TerminalShortcutStore.load()
            let saved = try XCTUnwrap(shortcuts.first { $0.id == original.id })
            XCTAssertEqual(saved.tags, ["QA", "Nightly"])
            XCTAssertEqual(saved.events.first?.bytes, Array("pwd\r".utf8))
            XCTAssertEqual(saved.events.last?.bytes, [0xff, 0x1b])
            XCTAssertEqual(saved.durationMilliseconds, 18)
            XCTAssertTrue(saved.requiresUserAuthentication)
            XCTAssertFalse(saved.allowsAutomationPlayback)
            XCTAssertTrue(saved.hasProtectedInput)
            var cache: [String: [UInt8]] = [:]
            XCTAssertEqual(saved.events[1].resolvedBytes(cache: &cache), protected.transientProtectedBytes)
            XCTAssertEqual(shortcuts.first { $0.id == other.id }, other)
        }
    }

    func testInvalidOrStaleEditsKeepStoredSteps() throws {
        try withTemporaryStore { directory in
            let shortcut = makeShortcut(tags: [])
            TerminalShortcutStore.save([shortcut])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            let original = try workspace.shortcutForEditing(id: shortcut.id)
            let first = try TerminalShortcutExternalDraft(shortcut: original, directory: directory)
            let second = try TerminalShortcutExternalDraft(shortcut: original, directory: directory)
            defer {
                first.removeFile()
                second.removeFile()
            }

            for invalidJSON in ["{", #"{"events":[]}"#, #"{"events":[{"text":"ls","delayMilliseconds":9223372036854775807}]}"#] {
                try invalidJSON.write(to: first.fileURL, atomically: true, encoding: .utf8)
                XCTAssertThrowsError(try workspace.applyExternalShortcutEdit(first))
                XCTAssertEqual(TerminalShortcutStore.load().first, original)
            }

            try #"{"events":[{"text":"pwd\r"}]}"#.write(to: first.fileURL, atomically: true, encoding: .utf8)
            try workspace.applyExternalShortcutEdit(first)
            XCTAssertThrowsError(try workspace.applyExternalShortcutEdit(second)) { error in
                XCTAssertEqual(error as? TerminalShortcutExternalDraftError, .changedRecording)
            }
            XCTAssertEqual(TerminalShortcutStore.load().first?.events.first?.bytes, Array("pwd\r".utf8))
        }
    }

    func testExternalEditRejectsProtectedReferenceChanges() throws {
        try withTemporaryStore { directory in
            let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
            try MuseTermUnifiedSecretLibrary(directory: directory).add(entry, value: Data("synthetic".utf8))
            let event = TerminalShortcutEvent(
                delayMilliseconds: 0,
                bytes: [],
                requiresEchoOff: true,
                protectedBytesReference: entry.reference
            )
            var shortcut = makeShortcut(tags: [])
            shortcut.events = [event]
            shortcut.hasProtectedInput = true
            TerminalShortcutStore.save([shortcut])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            let draft = try TerminalShortcutExternalDraft(
                shortcut: workspace.shortcutForEditing(id: shortcut.id),
                directory: directory
            )
            defer { draft.removeFile() }

            let text = try String(contentsOf: draft.fileURL, encoding: .utf8)
                .replacingOccurrences(of: entry.reference, with: "typo-password")
            try text.write(to: draft.fileURL, atomically: true, encoding: .utf8)
            XCTAssertThrowsError(try workspace.applyExternalShortcutEdit(draft)) { error in
                XCTAssertEqual(error as? TerminalShortcutExternalDraftError, .protectedEventsChanged)
            }
            XCTAssertEqual(TerminalShortcutStore.load().first, shortcut)
        }
    }

    func testExternalBytesSurviveSavingAndReloading() throws {
        try withTemporaryStore { _ in
            let bytes: [UInt8] = [0x0D, 0xCC, 0x81]
            let shortcut = TerminalShortcut(
                id: UUID(),
                title: "Bytes",
                createdAt: Date(timeIntervalSince1970: 1),
                updatedAt: Date(timeIntervalSince1970: 2),
                durationMilliseconds: 10,
                events: [TerminalShortcutEvent(delayMilliseconds: 0, bytes: bytes)],
                hasProtectedInput: false
            )
            TerminalShortcutStore.save([shortcut])
            XCTAssertEqual(TerminalShortcutStore.load().first?.events.first?.bytes, bytes)
        }
    }

    func testLibraryDraftAppliesTagsAndRejectsAStaleOrUnchangedSnapshot() throws {
        try withTemporaryStore { directory in
            let shortcut = makeShortcut(tags: ["Old"])
            TerminalShortcutStore.save([shortcut])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            let draft = try TerminalShortcutExternalDraft(
                library: workspace.shortcutsForExternalEditing(),
                directory: directory
            )
            defer { draft.removeFile() }

            var document = try XCTUnwrap(
                JSONSerialization.jsonObject(with: Data(contentsOf: draft.fileURL)) as? [[String: Any]]
            )
            document[0]["tags"] = ["Release", "Prod"]
            try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
                .write(to: draft.fileURL, options: .atomic)
            try workspace.applyShortcutLibraryDraft(draft)
            XCTAssertEqual(TerminalShortcutStore.load().first?.tags, ["Release", "Prod"])

            let untouched = try TerminalShortcutExternalDraft(
                library: workspace.shortcutsForExternalEditing(),
                directory: directory
            )
            defer { untouched.removeFile() }
            XCTAssertThrowsError(try workspace.applyShortcutLibraryDraft(untouched)) { error in
                XCTAssertEqual(error as? TerminalShortcutExternalDraftError, .unchangedDraft)
            }

            let stale = try TerminalShortcutExternalDraft(
                library: workspace.shortcutsForExternalEditing(),
                directory: directory
            )
            defer { stale.removeFile() }
            try workspace.setShortcutTags(["New"], replacing: ["Release", "Prod"], id: shortcut.id)
            XCTAssertThrowsError(try workspace.applyShortcutLibraryDraft(stale)) { error in
                XCTAssertEqual(error as? TerminalShortcutExternalDraftError, .changedLibrary)
            }
        }
    }

    func testTagEditsPersistAndRejectAnOutOfDateTagList() throws {
        try withTemporaryStore { _ in
            let shortcut = makeShortcut(tags: ["Dev", "Old"])
            TerminalShortcutStore.save([shortcut])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            try workspace.setShortcutTags(["生产", "QA"], replacing: shortcut.tags, id: shortcut.id)
            XCTAssertEqual(workspace.shortcuts.first?.tags, ["生产", "QA"])
            XCTAssertEqual(TerminalShortcutStore.load().first?.tags, ["生产", "QA"])
            XCTAssertThrowsError(try workspace.setShortcutTags([], replacing: shortcut.tags, id: shortcut.id))
            try workspace.setShortcutTags([], replacing: ["生产", "QA"], id: shortcut.id)
            XCTAssertEqual(TerminalShortcutStore.load().first?.tags, [])
        }
    }

    func testFailedCapturesRemainInMemoryAndCanBeRetriedAfterLockContention() throws {
        try withTemporaryStore { directory in
            let stored = makeShortcut(tags: [])
            try TerminalShortcutStore.saveOrThrow([stored])
            let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
            var captured = makeShortcut(tags: [])
            captured.events.append(TerminalShortcutEvent(delayMilliseconds: 0, bytes: [], requiresEchoOff: true,
                                                        transientProtectedBytes: Array("synthetic-retained".utf8)))
            captured.hasProtectedInput = true
            let second = makeShortcut(tags: ["Second"])
            let fd = Darwin.open(directory.appendingPathComponent(".vault.lock").path, O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { return XCTFail("Could not open fixture lock") }
            defer { Darwin.close(fd) }
            XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
            workspace.saveRecordedShortcut(captured)
            workspace.saveRecordedShortcut(second)
            workspace.retryUnsavedShortcuts()
            XCTAssertEqual(workspace.unsavedShortcuts, [captured, second])
            XCTAssertEqual(workspace.shortcuts, [stored])
            XCTAssertNotNil(workspace.shortcutPlaybackError)
            XCTAssertEqual(flock(fd, LOCK_UN), 0)
            // Another successful save/refresh must not erase either draft.
            XCTAssertTrue(workspace.upsertShortcut(makeShortcut(tags: ["Other"])))
            XCTAssertEqual(workspace.unsavedShortcuts, [captured, second])
            workspace.retryUnsavedShortcuts()
            XCTAssertTrue(workspace.unsavedShortcuts.isEmpty)
            XCTAssertNil(workspace.shortcutPlaybackError)
            let saved = try XCTUnwrap(TerminalShortcutStore.storedShortcutsForEditing().first { $0.id == captured.id })
            XCTAssertTrue(try XCTUnwrap(saved.events.last).transientProtectedBytes.isEmpty)
            var cache: [String: [UInt8]] = [:]
            XCTAssertEqual(try saved.events.last?.resolvedBytesOrThrow(cache: &cache), Array("synthetic-retained".utf8))
            XCTAssertEqual(try TerminalShortcutStore.storedShortcutsForEditing().count, 4)
            workspace.retryUnsavedShortcuts()
            XCTAssertEqual(try TerminalShortcutStore.storedShortcutsForEditing().count, 4)
        }
    }

    private func makeShortcut(tags: [String]) -> TerminalShortcut {
        TerminalShortcut(
            id: UUID(),
            title: "Recording",
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20),
            durationMilliseconds: 100,
            events: [TerminalShortcutEvent(delayMilliseconds: 0, bytes: Array("echo\r".utf8))],
            hasProtectedInput: false,
            requiresUserAuthentication: true,
            allowsAutomationPlayback: false,
            tags: tags
        )
    }

    private func withTemporaryStore(_ test: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-shortcut-edit-\(UUID().uuidString)", isDirectory: true)
        let previous = TerminalShortcutStore._setTestDirectoryOverride(directory)
        defer {
            _ = TerminalShortcutStore._setTestDirectoryOverride(previous)
            try? FileManager.default.removeItem(at: directory)
        }
        try test(directory)
    }
}
