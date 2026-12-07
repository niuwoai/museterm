import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import museterm

@MainActor
final class MuseTermUnifiedSecretLibraryTests: XCTestCase {
    @MainActor
    private struct Fixture {
        let root: URL
        var directory: URL { root.appendingPathComponent("new-library") }
        var source: URL { root.appendingPathComponent("legacy") }
        var payload: URL { directory.appendingPathComponent("vault.json") }
        var key: URL { directory.appendingPathComponent("vault.key") }
        var library: MuseTermUnifiedSecretLibrary { MuseTermUnifiedSecretLibrary(directory: directory) }
        var importing: MuseTermUnifiedSecretLibrary { MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: [source]) }
    }

    func testEmptyAndMissingLegacyDirectoriesHaveNoWriteSideEffects() async throws {
        let fixture = try makeFixture()
        XCTAssertTrue(try fixture.importing.list().isEmpty)
        XCTAssertTrue(try fixture.importing.recordings().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.path))
        try FileManager.default.createDirectory(at: fixture.directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        XCTAssertTrue(try fixture.library.list().isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path), [])
    }

    func testCaptureAndManualEntriesShareOneAtomicSnapshotAndPreserveBytes() async throws {
        let fixture = try makeFixture()
        let manual = MuseTermSecretEntry(id: UUID(), name: "Synthetic manual")
        try fixture.library.add(manual, value: Data("synthetic-manual".utf8))
        let bytes: [UInt8] = [0xFF, 0x00, 0x1B, 0x5B, 0x41, 0x0D]
        let recording = shortcut(title: "Capture", events: [captured(bytes)])
        let saved = try fixture.library.mutateRecordings { $0.append(recording) }
        let event = try XCTUnwrap(saved.first?.events.first)
        let reference = try XCTUnwrap(event.protectedBytesReference)
        let entry = try fixture.library.metadata(reference: reference)
        XCTAssertEqual(entry.source, .recording)
        XCTAssertEqual(entry.valueType, .protectedInput)
        XCTAssertEqual(entry.references, [.init(recordingID: recording.id, title: recording.title, eventCount: 1)])
        XCTAssertFalse(event.appendedReturn)
        XCTAssertTrue(event.transientProtectedBytes.isEmpty)
        XCTAssertEqual(try fixture.library.recordingBytes(reference: reference), bytes)
        expect(.protectedInput) { _ = try fixture.library.readText(entry.id) }
        let actorStore = MuseTermLocalSecretStore(directory: fixture.directory)
        let entries = try await actorStore.list()
        XCTAssertEqual(entries.count, 2)
        let disk = try Data(contentsOf: fixture.payload)
        XCTAssertNil(disk.range(of: Data(bytes)))
        XCTAssertNil(disk.range(of: Data(Data(bytes).base64EncodedString().utf8)))
        let json = try object(fixture.payload)
        XCTAssertNotNil(json["recordings"])
        XCTAssertNotNil(json["entries"])
        XCTAssertEqual(json["version"] as? Int, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("shortcuts.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.appendingPathComponent("protected-vault.json").path))
    }

    func testTwoRecordingsAndRepeatedStepsPreventDeleteUntilLastUnbindThenRetainEntry() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Shared synthetic")
        try fixture.library.add(entry, value: Data("synthetic-shared".utf8))
        let first = shortcut(title: "First", events: [bound(entry), bound(entry)])
        let second = shortcut(title: "Second", events: [bound(entry)])
        try fixture.library.mutateRecordings { $0 = [first, second] }
        let metadata = try fixture.library.metadata(reference: entry.reference)
        XCTAssertEqual(metadata.references.map(\.eventCount), [2, 1])
        expect(.referenced) { try fixture.library.delete(entry.id) }
        try fixture.library.mutateRecordings { $0.removeAll { $0.id == first.id } }
        expect(.referenced) { try fixture.library.delete(reference: entry.reference) }
        try fixture.library.mutateRecordings { $0.removeAll() }
        XCTAssertEqual(try fixture.library.list().count, 1)
        XCTAssertTrue(try fixture.library.metadata(reference: entry.reference).references.isEmpty)
        XCTAssertEqual(try fixture.library.readText(entry.id), "synthetic-shared")
        try fixture.library.delete(entry.id)
        XCTAssertTrue(try fixture.library.list().isEmpty)
    }

    func testActorDeleteSeesNewReferencesAddedBySecondInstanceAndCompleteLibraryBeyond24Rows() async throws {
        let fixture = try makeFixture()
        let store = MuseTermLocalSecretStore(directory: fixture.directory)
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try await store.add(entry, value: Data("synthetic".utf8), authorization: grant(), requestProof: nil)
        let staleUI = try await store.list()
        XCTAssertTrue(try XCTUnwrap(staleUI.first).references.isEmpty)
        let other = MuseTermUnifiedSecretLibrary(directory: fixture.directory)
        var recordings = (0..<30).map { shortcut(title: "Ordinary \($0)", events: [plain()]) }
        let old = shortcut(title: "Outside recent window", events: [bound(entry)])
        recordings.append(old)
        try other.mutateRecordings { $0 = recordings }
        do {
            try await store.delete(entry.id, authorization: grant())
            XCTFail("A stale UI must not bypass a new reference")
        } catch MuseTermSecretError.storage(let issue) { XCTAssertEqual(issue, .referenced) }
        XCTAssertEqual(try other.recordings().count, 31)
        try fixture.library.upsertRecordings([recordings[0]])
        XCTAssertEqual(try fixture.library.recordings().count, 31)
        expect(.referenced) { try fixture.library.delete(entry.id) }
    }

    func testStrictMutationsReloadOtherInstancesAndRollbackFailures() async throws {
        let fixture = try makeFixture()
        let first = shortcut(title: "First", events: [plain()])
        let second = shortcut(title: "Second", events: [plain()])
        try fixture.library.mutateRecordings { $0.append(first) }
        try MuseTermUnifiedSecretLibrary(directory: fixture.directory).mutateRecordings { $0.append(second) }
        let renamed = try fixture.library.mutateRecordings { rows in
            let index = try XCTUnwrap(rows.firstIndex { $0.id == first.id })
            rows[index].title = "Renamed"
        }
        XCTAssertEqual(renamed.count, 2)
        XCTAssertEqual(renamed.first { $0.id == second.id }, second)
        let before = try Data(contentsOf: fixture.payload)
        enum Abort: Error { case expected }
        XCTAssertThrowsError(try fixture.library.mutateRecordings { rows in rows.removeAll(); throw Abort.expected })
        XCTAssertEqual(try Data(contentsOf: fixture.payload), before)
        let broken = shortcut(title: "Dangling", events: [TerminalShortcutEvent(delayMilliseconds: 0, bytes: [], requiresEchoOff: true,
                                                                               protectedBytesReference: MuseTermSecretEntry(id: UUID(), name: "").reference)])
        expect(.notFound) { try fixture.library.mutateRecordings { $0.append(broken) } }
        XCTAssertEqual(try Data(contentsOf: fixture.payload), before)
    }

    func testStaleBulkSaveAndCASCannotEraseAnotherInstancesNewBinding() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try fixture.library.add(entry, value: Data("synthetic".utf8))
        let recording = shortcut(title: "Originally plain", events: [plain()])
        try fixture.library.mutateRecordings { $0.append(recording) }
        let stale = try fixture.library.recordings()
        // Deliberately leave updatedAt unchanged: timestamps are not a revision.
        try MuseTermUnifiedSecretLibrary(directory: fixture.directory).mutateRecordings { rows in
            rows[0].events.append(bound(entry))
        }
        let before = try Data(contentsOf: fixture.payload)
        expect(.conflict) { try fixture.library.upsertRecordings(stale) }
        expect(.conflict) { try fixture.library.replaceRecordings([], expected: stale) }
        XCTAssertEqual(try Data(contentsOf: fixture.payload), before)
        expect(.referenced) { try fixture.library.delete(entry.id) }
        let fresh = try fixture.library.recordings()
        try fixture.library.replaceRecordings([], expected: fresh)
        XCTAssertTrue(try fixture.library.recordings().isEmpty)
        XCTAssertEqual(try fixture.library.list().count, 1)
    }

    func testFailedCaptureAndApprovalNeverPublishPartialEntriesOrRecordings() async throws {
        let fixture = try makeFixture()
        let missing = MuseTermSecretEntry(id: UUID(), name: "Missing")
        expect(.notFound) {
            try fixture.library.mutateRecordings { rows in
                rows.append(shortcut(title: "Would create value", events: [captured(Array("synthetic".utf8))]))
                rows.append(shortcut(title: "Missing reference", events: [bound(missing)]))
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.key.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.payload.path))
        do {
            try fixture.library.add(MuseTermSecretEntry(id: UUID(), name: "Cancelled"), value: Data("synthetic".utf8)) {
                throw MuseTermSecretError.expired
            }
            XCTFail("Expected approval expiry")
        } catch MuseTermSecretError.expired {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.key.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.payload.path))
    }

    func testMutationResultIsALosslessCASBaselineIncludingSubsecondDates() async throws {
        let fixture = try makeFixture()
        var recording = shortcut(title: "Subsecond date", events: [plain()])
        recording.createdAt = Date(timeIntervalSinceReferenceDate: 810_123_456.1234567)
        recording.updatedAt = Date(timeIntervalSinceReferenceDate: 810_123_457.9876543)
        let saved = try fixture.library.mutateRecordings { $0.append(recording) }
        XCTAssertEqual(try fixture.library.recordings(), saved)
        try fixture.library.replaceRecordings([], expected: saved)
        XCTAssertTrue(try fixture.library.recordings().isEmpty)
    }

    func testSharedManualValueHasPerStepReturnAndCacheDoesNotDuplicateIt() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic shared")
        try fixture.library.add(entry, value: Data("synthetic-value".utf8))
        let previous = TerminalShortcutStore._setTestDirectoryOverride(fixture.directory)
        defer { _ = TerminalShortcutStore._setTestDirectoryOverride(previous) }
        let one = bound(entry, appendedReturn: true)
        let two = bound(entry, appendedReturn: false)
        try fixture.library.mutateRecordings { $0.append(shortcut(title: "Shared", events: [one, two])) }
        var cache: [String: [UInt8]] = [:]
        XCTAssertEqual(try one.resolvedBytesOrThrow(cache: &cache), Array("synthetic-value".utf8) + [0x0D])
        XCTAssertEqual(try two.resolvedBytesOrThrow(cache: &cache), Array("synthetic-value".utf8))
        XCTAssertEqual(try one.resolvedBytesOrThrow(cache: &cache), Array("synthetic-value".utf8) + [0x0D])
        XCTAssertEqual(try fixture.library.readText(entry.id), "synthetic-value")
    }

    func testUpdatingASharedValueDoesNotChangePerStepReturnSettings() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic shared")
        try fixture.library.add(entry, value: Data("before".utf8))
        let previous = TerminalShortcutStore._setTestDirectoryOverride(fixture.directory)
        defer { _ = TerminalShortcutStore._setTestDirectoryOverride(previous) }
        let recording = shortcut(title: "Shared returns", events: [bound(entry, appendedReturn: true), bound(entry, appendedReturn: false)])
        try fixture.library.mutateRecordings { $0.append(recording) }

        try fixture.library.saveProtectedInput(Data("after".utf8), account: entry.reference, appendingReturn: true)
        let saved = try XCTUnwrap(fixture.library.recordings().first)
        XCTAssertEqual(saved.events.map(\.appendedReturn), [true, false])
        var cache: [String: [UInt8]] = [:]
        XCTAssertEqual(try XCTUnwrap(saved.events.first).resolvedBytesOrThrow(cache: &cache), Array("after\r".utf8))
        XCTAssertEqual(try XCTUnwrap(saved.events.last).resolvedBytesOrThrow(cache: &cache), Array("after".utf8))
    }

    func testMutationOutputIsCanonicalAndCanImmediatelyBeUsedAsCASBaseline() async throws {
        let fixture = try makeFixture()
        var recording = shortcut(title: "  Canonical  ", events: [plain()])
        recording.tags = ["  alpha  beta ", "ALPHA beta"]
        let saved = try fixture.library.mutateRecordings { $0.append(recording) }
        let normalized = try XCTUnwrap(saved.first)
        XCTAssertEqual(normalized.title, "Canonical")
        XCTAssertEqual(normalized.tags, ["alpha beta"])
        XCTAssertEqual(try fixture.library.recordings(), saved)
        try fixture.library.replaceRecordings([], expected: saved)
        XCTAssertTrue(try fixture.library.recordings().isEmpty)
    }

    func testSimpleCapturedReturnIsStepMetadataAndComplexControlsStayBytes() async throws {
        let fixture = try makeFixture()
        let controls = Array("a\u{7f}b\r".utf8)
        let rows = try fixture.library.mutateRecordings { rows in
            rows.append(shortcut(title: "Inputs", events: [captured(Array("synthetic\r".utf8)), captured(controls)]))
        }
        let events = try XCTUnwrap(rows.first).events
        let first = try XCTUnwrap(events.first?.protectedBytesReference)
        let second = try XCTUnwrap(events.last?.protectedBytesReference)
        XCTAssertTrue(events[0].appendedReturn)
        XCTAssertFalse(events[1].appendedReturn)
        XCTAssertEqual(try fixture.library.recordingBytes(reference: first), Array("synthetic".utf8))
        XCTAssertEqual(try fixture.library.recordingBytes(reference: second), controls)
        XCTAssertEqual(try fixture.library.metadata(reference: first).valueType, .text)
        XCTAssertEqual(try fixture.library.metadata(reference: second).valueType, .protectedInput)
    }

    func testEditableTextAndMissingPlaybackDoNotWriteOrReadKeychain() async throws {
        let fixture = try makeFixture()
        let previous = TerminalShortcutStore._setTestDirectoryOverride(fixture.directory)
        defer { _ = TerminalShortcutStore._setTestDirectoryOverride(previous) }
        let draft = shortcut(title: "Unsaved", events: [captured(Array("synthetic-transient".utf8))])
        let text = TerminalShortcutStore.editableText(for: [draft])
        XCTAssertFalse(text.contains("synthetic-transient"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.path))
        let missing = bound(MuseTermSecretEntry(id: UUID(), name: "Missing"))
        var cache: [String: [UInt8]] = [:]
        expect(.notFound) { _ = try missing.resolvedBytesOrThrow(cache: &cache) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.path))
    }

    func testCorruptRecordingReferenceAndMissingSnapshotMemberBlockDeletion() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try fixture.library.add(entry, value: Data("synthetic".utf8))
        try fixture.library.mutateRecordings { $0.append(shortcut(title: "Reference", events: [bound(entry)])) }
        var json = try object(fixture.payload)
        var recordings = try XCTUnwrap(json["recordings"] as? [[String: Any]])
        var events = try XCTUnwrap(recordings[0]["events"] as? [[String: Any]])
        events[0]["protectedBytesReference"] = "muse-secret-ref:invalid"
        recordings[0]["events"] = events
        json["recordings"] = recordings
        try writeJSON(json, to: fixture.payload)
        let broken = try Data(contentsOf: fixture.payload)
        expect(.corrupt) { try fixture.library.delete(entry.id) }
        expect(.corrupt) { _ = try fixture.library.recordings() }
        XCTAssertEqual(try Data(contentsOf: fixture.payload), broken)
        json.removeValue(forKey: "recordings")
        try writeJSON(json, to: fixture.payload)
        expect(.corrupt) { try fixture.library.delete(entry.id) }
    }

    func testLockPreventsRecordingBindingsAndSecretDeletionTogether() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try fixture.library.add(entry, value: Data("synthetic".utf8))
        let before = try Data(contentsOf: fixture.payload)
        let fd = Darwin.open(fixture.directory.appendingPathComponent(".vault.lock").path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return XCTFail("Fixture lock open failed") }
        defer { Darwin.close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        expect(.inUse) { try fixture.library.mutateRecordings { $0.append(shortcut(title: "New binding", events: [bound(entry)])) } }
        expect(.inUse) { try fixture.library.delete(entry.id) }
        XCTAssertEqual(try Data(contentsOf: fixture.payload), before)
        XCTAssertEqual(flock(fd, LOCK_UN), 0)
    }

    func testLegacyImportIsReadOnlyIdempotentAndPreservesSharedAccounts() async throws {
        let fixture = try makeFixture()
        let account = "terminal-shortcut/shared-synthetic-account"
        let other = "terminal-shortcut/other-synthetic-account"
        let recordings = [shortcut(title: "First", events: [legacyBound(account)]),
                          shortcut(title: "Second", events: [legacyBound(account), legacyBound(other)])]
        let bytes = Data("synthetic-legacy\r".utf8)
        try writeLegacy(fixture, recordings: recordings, values: [account: bytes, other: bytes])
        let files = ["shortcuts.json", "protected-vault.key", "protected-vault.json"]
        let originals = try files.map { try Data(contentsOf: fixture.source.appendingPathComponent($0)) }
        let timestamps = try files.map { try FileManager.default.attributesOfItem(atPath: fixture.source.appendingPathComponent($0).path)[.modificationDate] as? Date }
        for file in files { try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: fixture.source.appendingPathComponent(file).path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: fixture.source.path)
        let entries = try fixture.importing.list()
        XCTAssertEqual(entries.count, 2) // Equal plaintext is not an identity.
        XCTAssertTrue(entries.allSatisfy { $0.source == .legacyRecording })
        let shared = try XCTUnwrap(entries.first { $0.references.count == 2 })
        XCTAssertEqual(shared.references.map(\.eventCount), [1, 1])
        XCTAssertEqual(try fixture.importing.recordings().count, 2)
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: shared.reference), Array("synthetic-legacy".utf8))
        XCTAssertTrue(try fixture.importing.recordings().flatMap(\.events).allSatisfy(\.appendedReturn))
        expect(.referenced) { try fixture.importing.delete(shared.id) }
        for (index, file) in files.enumerated() {
            XCTAssertEqual(try Data(contentsOf: fixture.source.appendingPathComponent(file)), originals[index])
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fixture.source.appendingPathComponent(file).path)[.modificationDate] as? Date, timestamps[index])
        }
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: fixture.source.path)), Set(files))
        let snapshot = try Data(contentsOf: fixture.payload)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.source.path)
        // After import the original source can be malformed or absent. New reads
        // must not inspect it or produce another set of entries.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.source.appendingPathComponent("shortcuts.json").path)
        try Data("malformed old file".utf8).write(to: fixture.source.appendingPathComponent("shortcuts.json"))
        XCTAssertEqual(try fixture.importing.list(), entries)
        XCTAssertEqual(try Data(contentsOf: fixture.payload), snapshot)
    }

    func testLegacyComplexNonUTF8BytesRemainPlayableAndRefuseStringRead() async throws {
        let fixture = try makeFixture()
        let account = "legacy/complex"
        let bytes = Data([0xFF, 0xFE, 0x00, 0x0D, 0x1B])
        try writeLegacy(fixture, recordings: [shortcut(title: "Complex", events: [legacyBound(account)])], values: [account: bytes])
        let entry = try XCTUnwrap(fixture.importing.list().first)
        XCTAssertEqual(entry.valueType, .protectedInput)
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: entry.reference), Array(bytes))
        XCTAssertFalse(try XCTUnwrap(fixture.importing.recordings().first?.events.first).appendedReturn)
        expect(.protectedInput) { _ = try fixture.importing.readText(entry.id) }
    }

    func testLegacyMissingValuesStayUnresolvedWithoutHidingRecordings() async throws {
        let fixture = try makeFixture()
        let missing = "legacy/missing"
        let present = "legacy/present"
        try writeLegacy(fixture,
                        recordings: [shortcut(title: "Missing", events: [legacyBound(missing)]),
                                     shortcut(title: "Present", events: [legacyBound(present)])],
                        values: [present: Data("synthetic".utf8)])
        let sourceBefore = try Data(contentsOf: fixture.source.appendingPathComponent("shortcuts.json"))
        let imported = try fixture.importing.recordings()
        XCTAssertEqual(imported.count, 2)
        let missingReference = try XCTUnwrap(imported.first { $0.title == "Missing" }?.events.first?.protectedBytesReference)
        XCTAssertEqual(missingReference, missing)
        let presentReference = try XCTUnwrap(imported.first { $0.title == "Present" }?.events.first?.protectedBytesReference)
        XCTAssertTrue(presentReference.hasPrefix("muse-secret-ref:"))
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: presentReference), Array("synthetic".utf8))
        expect(.notFound) { _ = try fixture.importing.recordingBytes(reference: missing) }
        // A missing value must not block saving unrelated recordings.
        try fixture.importing.mutateRecordings { $0.append(shortcut(title: "New", events: [plain()])) }
        XCTAssertEqual(try fixture.importing.recordings().count, 3)
        // Repair the unresolved step by binding a known entry; the rest of the
        // library remains intact and the replacement gains a real reference.
        let replacement = MuseTermSecretEntry(id: UUID(), name: "Replacement")
        try fixture.importing.add(replacement, value: Data("synthetic-fixed".utf8))
        try fixture.importing.mutateRecordings { rows in
            let index = try XCTUnwrap(rows.firstIndex { $0.title == "Missing" })
            rows[index].events[0].protectedBytesReference = replacement.reference
        }
        expect(.referenced) { try fixture.importing.delete(replacement.id) }
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: replacement.reference), Array("synthetic-fixed".utf8))
        XCTAssertEqual(try Data(contentsOf: fixture.source.appendingPathComponent("shortcuts.json")), sourceBefore)

        // A missing or unreadable legacy key file also leaves steps unresolved
        // instead of failing the whole import.
        let keyless = try makeFixture()
        try writeLegacy(keyless, recordings: [shortcut(title: "Missing key", events: [legacyBound(missing)])],
                        values: [missing: Data("synthetic".utf8)])
        try FileManager.default.moveItem(at: keyless.source.appendingPathComponent("protected-vault.key"),
                                        to: keyless.root.appendingPathComponent("withheld-key"))
        let keylessRecording = try XCTUnwrap(keyless.importing.recordings().first)
        XCTAssertEqual(try XCTUnwrap(keylessRecording.events.first?.protectedBytesReference), missing)
        XCTAssertTrue(try keyless.importing.list().isEmpty)
    }

    func testRepairingMissingLegacyAliasImmediatelyProtectsAllReferences() async throws {
        let fixture = try makeFixture()
        let account = "legacy/missing-repaired"
        try writeLegacy(fixture, recordings: [shortcut(title: "Needs repair", events: [legacyBound(account), legacyBound(account)])], values: [:])
        XCTAssertEqual(try fixture.importing.recordings().count, 1)
        try fixture.importing.saveProtectedInput(Data("synthetic-repaired".utf8), account: account, appendingReturn: true)
        let entry = try XCTUnwrap(fixture.importing.list().first)
        XCTAssertEqual(entry.references.count, 1)
        XCTAssertEqual(entry.references.first?.eventCount, 2)
        let events = try XCTUnwrap(fixture.importing.recordings().first).events
        XCTAssertTrue(events.allSatisfy { $0.protectedBytesReference == entry.reference && $0.appendedReturn })
        expect(.referenced) { try fixture.importing.delete(reference: account) }
        expect(.referenced) { try fixture.importing.delete(entry.id) }
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: account), Array("synthetic-repaired".utf8))
    }

    func testMissingLegacyAliasThatLooksCanonicalDoesNotBlockImport() async throws {
        let fixture = try makeFixture()
        let account = MuseTermSecretEntry(id: UUID(), name: "Missing").reference
        try writeLegacy(fixture, recordings: [shortcut(title: "Unresolved", events: [legacyBound(account)])], values: [:])
        let imported = try XCTUnwrap(fixture.importing.recordings().first)
        let reference = try XCTUnwrap(imported.events.first?.protectedBytesReference)
        XCTAssertFalse(reference.hasPrefix("muse-secret-ref:"))
        expect(.notFound) { _ = try fixture.importing.recordingBytes(reference: reference) }
        try fixture.importing.mutateRecordings { $0.append(shortcut(title: "New", events: [plain()])) }
        XCTAssertEqual(try fixture.importing.recordings().count, 2)
    }

    func testWrappedMissingAliasCannotCollideWithAnotherLegacyAccount() async throws {
        let fixture = try makeFixture()
        let missing = MuseTermSecretEntry(id: UUID(), name: "Missing").reference
        let real = "legacy-unresolved:\(missing)"
        try writeLegacy(fixture, recordings: [shortcut(title: "Missing", events: [legacyBound(missing), legacyBound(missing)]),
                                              shortcut(title: "Real", events: [legacyBound(real)])],
                        values: [real: Data("synthetic-real".utf8)])
        let recordings = try fixture.importing.recordings()
        XCTAssertEqual(recordings.count, 2)
        let events = try XCTUnwrap(recordings.first { $0.title == "Missing" }).events
        let unresolved = try XCTUnwrap(events.first?.protectedBytesReference)
        XCTAssertNotEqual(unresolved, real)
        XCTAssertEqual(events.last?.protectedBytesReference, unresolved)
        expect(.notFound) { _ = try fixture.importing.recordingBytes(reference: unresolved) }
        let reference = try XCTUnwrap(recordings.first { $0.title == "Real" }?.events.first?.protectedBytesReference)
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: reference), Array("synthetic-real".utf8))
    }

    func testOnlyImportedMissingAliasesAreAllowedAndRemovedMarkersCannotBeReused() async throws {
        let fixture = try makeFixture()
        let missing = "legacy/explicitly-missing"
        expect(.notFound) {
            try fixture.library.mutateRecordings { $0.append(shortcut(title: "Invalid", events: [legacyBound(missing)])) }
        }
        try writeLegacy(fixture, recordings: [shortcut(title: "Imported", events: [legacyBound(missing)])], values: [:])
        XCTAssertEqual(try fixture.importing.recordings().count, 1)
        // Changing a recorded unresolved alias does not grant a new exception.
        expect(.notFound) {
            try fixture.importing.mutateRecordings { $0[0].events[0].protectedBytesReference = "legacy/typo" }
        }
        XCTAssertEqual(try fixture.importing.recordings().first?.events.first?.protectedBytesReference, missing)
        try fixture.importing.mutateRecordings { $0.removeAll() }
        expect(.notFound) {
            try fixture.importing.mutateRecordings { $0.append(shortcut(title: "Retired", events: [legacyBound(missing)])) }
        }
        XCTAssertTrue(try fixture.importing.recordings().isEmpty)
    }

    func testLegacyKeychainOnlyValuesAreRecoveredDuringImport() async throws {
        let fixture = try makeFixture()
        let account = "legacy/keychain-only"
        let bytes = Data("synthetic-keychain".utf8)
        MuseTermKeychain._useTestStorage(true)
        defer { MuseTermKeychain._useTestStorage(false) }
        XCTAssertTrue(MuseTermKeychain.save(bytes.base64EncodedString(), account: account))
        try writeLegacy(fixture, recordings: [shortcut(title: "Keychain", events: [legacyBound(account)])], values: [:])
        let event = try XCTUnwrap(fixture.importing.recordings().first?.events.first)
        let reference = try XCTUnwrap(event.protectedBytesReference)
        XCTAssertTrue(reference.hasPrefix("muse-secret-ref:"))
        XCTAssertEqual(try fixture.importing.recordingBytes(reference: reference), Array(bytes))
        XCTAssertEqual(try XCTUnwrap(fixture.importing.list().first).source, .legacyRecording)
    }

    func testCorruptLegacySourceDoesNotBecomeAnEmptySuccessfulImport() async throws {
        let fixture = try makeFixture()
        try FileManager.default.createDirectory(at: fixture.source, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data("broken source".utf8).write(to: fixture.source.appendingPathComponent("shortcuts.json"))
        expect(.legacyImportFailed) { _ = try fixture.importing.recordings() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.path))
    }

    func testEmptyLegacySnapshotIsImportedOnceAndFallbackDirectoryWorks() async throws {
        let fixture = try makeFixture()
        try writeLegacy(fixture, recordings: [], values: [:])
        let fallback = MuseTermUnifiedSecretLibrary(directory: fixture.directory,
            legacyDirectories: [fixture.root.appendingPathComponent("absent-willdeep"), fixture.source])
        XCTAssertTrue(try fallback.recordings().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.payload.path))
        try Data("broken source after successful empty import".utf8).write(to: fixture.source.appendingPathComponent("shortcuts.json"))
        XCTAssertTrue(try fallback.recordings().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("absent-willdeep").path))
    }

    func testV1ManualVaultUpgradesAndImportsRecordingInSamePayload() async throws {
        let fixture = try makeFixture()
        let manual = MuseTermSecretEntry(id: UUID(), name: "V1 manual")
        try fixture.library.add(manual, value: Data("synthetic-v1".utf8))
        var json = try object(fixture.payload)
        json["version"] = 1
        json.removeValue(forKey: "recordings")
        var entries = try XCTUnwrap(json["entries"] as? [String: [String: Any]])
        entries[manual.id.uuidString]?.removeValue(forKey: "source")
        entries[manual.id.uuidString]?.removeValue(forKey: "valueType")
        json["entries"] = entries
        try writeJSON(json, to: fixture.payload)
        try writeLegacy(fixture, recordings: [shortcut(title: "Legacy", events: [legacyBound("legacy/v1")])], values: ["legacy/v1": Data("synthetic-legacy".utf8)])
        let list = try fixture.importing.list()
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(try fixture.importing.readText(manual.id), "synthetic-v1")
        XCTAssertEqual(try fixture.importing.recordings().count, 1)
        XCTAssertEqual(try object(fixture.payload)["version"] as? Int, 2)
    }

    func testCompatibilityDraftSaveBindsToStableEntryAndMovesReturnToStep() async throws {
        let fixture = try makeFixture()
        let previous = TerminalShortcutStore._setTestDirectoryOverride(fixture.directory)
        defer { _ = TerminalShortcutStore._setTestDirectoryOverride(previous) }
        let account = "legacy-editor/synthetic"
        XCTAssertTrue(TerminalShortcutStore.saveProtectedInput("synthetic", account: account, appendingReturn: true))
        try TerminalShortcutStore.saveOrThrow([shortcut(title: "Draft", events: [legacyBound(account)])])
        let event = try XCTUnwrap(TerminalShortcutStore.storedShortcutsForEditing().first?.events.first)
        let stable = try XCTUnwrap(event.protectedBytesReference)
        XCTAssertTrue(stable.hasPrefix("muse-secret-ref:"))
        XCTAssertTrue(event.appendedReturn)
        XCTAssertEqual(try fixture.library.recordingBytes(reference: stable), Array("synthetic".utf8))
        var cache: [String: [UInt8]] = [:]
        XCTAssertEqual(try event.resolvedBytesOrThrow(cache: &cache), Array("synthetic\r".utf8))
        XCTAssertFalse(TerminalShortcutStore.deleteProtectedInput(account: account))
    }

    func testCompatibilityDeleteRefusesBoundValuesAndCleanupNeverDeletesOrUsesKeychain() async throws {
        let fixture = try makeFixture()
        let previous = TerminalShortcutStore._setTestDirectoryOverride(fixture.directory)
        defer { _ = TerminalShortcutStore._setTestDirectoryOverride(previous) }
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try fixture.library.add(entry, value: Data("synthetic".utf8))
        let recording = shortcut(title: "Bound", events: [bound(entry)])
        try TerminalShortcutStore.mutateStoredShortcuts { $0.append(recording) }
        XCTAssertFalse(TerminalShortcutStore.deleteProtectedInput(account: entry.reference))
        TerminalShortcutStore.deleteProtectedInputs(for: recording)
        TerminalShortcutStore.deleteProtectedInputs(removedFrom: [recording], keeping: [])
        XCTAssertEqual(try fixture.library.list().count, 1)
        XCTAssertFalse(TerminalShortcutStore.saveProtectedInput("", account: entry.reference, appendingReturn: false))
        try TerminalShortcutStore.mutateStoredShortcuts { $0.removeAll() }
        XCTAssertEqual(try fixture.library.list().count, 1)
        XCTAssertTrue(TerminalShortcutStore.deleteProtectedInput(account: entry.reference))
    }

    private func makeFixture() throws -> Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("museterm-unified-test-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        addTeardownBlock {
            let source = root.appendingPathComponent("legacy")
            if FileManager.default.fileExists(atPath: source.path) {
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: source.path)
            }
            try FileManager.default.removeItem(at: root)
        }
        return Fixture(root: root)
    }

    private func shortcut(title: String, events: [TerminalShortcutEvent]) -> TerminalShortcut {
        TerminalShortcut(id: UUID(), title: title, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                         updatedAt: Date(timeIntervalSince1970: 1_700_000_001), durationMilliseconds: 1,
                         events: events, hasProtectedInput: events.contains(where: \.requiresEchoOff))
    }
    private func captured(_ bytes: [UInt8]) -> TerminalShortcutEvent {
        TerminalShortcutEvent(delayMilliseconds: 0, bytes: [], requiresEchoOff: true, transientProtectedBytes: bytes)
    }
    private func bound(_ entry: MuseTermSecretEntry, appendedReturn: Bool = false) -> TerminalShortcutEvent {
        TerminalShortcutEvent(delayMilliseconds: 0, bytes: [], requiresEchoOff: true,
                              protectedBytesReference: entry.reference, appendedReturn: appendedReturn)
    }
    private func legacyBound(_ account: String) -> TerminalShortcutEvent {
        TerminalShortcutEvent(delayMilliseconds: 0, bytes: [], requiresEchoOff: true, protectedBytesReference: account)
    }
    private func plain() -> TerminalShortcutEvent { TerminalShortcutEvent(delayMilliseconds: 0, bytes: [0x41]) }
    private func grant() -> MuseTermSecretAuthorization { .init(deadline: ContinuousClock.now + .seconds(5)) }

    private func object(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
    private func writeJSON(_ value: [String: Any], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]).write(to: url)
    }
    private func expect(_ issue: MuseTermSecretError.StorageFailure, operation: () throws -> Void,
                        file: StaticString = #filePath, line: UInt = #line) {
        do { try operation(); XCTFail("Expected \(issue)", file: file, line: line) }
        catch MuseTermSecretError.storage(let actual) { XCTAssertEqual(actual, issue, file: file, line: line) }
        catch { XCTFail("Unexpected error type \(type(of: error))", file: file, line: line) }
    }

    private func writeLegacy(_ fixture: Fixture, recordings: [TerminalShortcut], values: [String: Data]) throws {
        try FileManager.default.createDirectory(at: fixture.source, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(recordings).write(to: fixture.source.appendingPathComponent("shortcuts.json"))
        let key = SymmetricKey(size: .bits256)
        let rawKey = key.withUnsafeBytes { Data($0) }
        try rawKey.write(to: fixture.source.appendingPathComponent("protected-vault.key"))
        let sealed = try values.mapValues { try MuseTermLocalVaultCipher.seal($0, using: key).base64EncodedString() }
        try writeJSON(["version": 1, "entries": sealed], to: fixture.source.appendingPathComponent("protected-vault.json"))
        for name in ["shortcuts.json", "protected-vault.key", "protected-vault.json"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.source.appendingPathComponent(name).path)
        }
    }
}
