import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import museterm

final class MuseTermLocalSecretStoreTests: XCTestCase {
    private let value = Data("synthetic value for encryption tests".utf8)

    func testEmptyStoreListsWithoutCreatingEncryptionFiles() async throws {
        let fixture = try makeFixture()
        let entries = try await fixture.store.list()
        XCTAssertTrue(entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.directory.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.key.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.payload.path))
    }

    func testRoundTripAcrossStoreInstancesAndPreservesReferenceWhenEdited() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try await fixture.store.add(entry, value: value, authorization: grant(), requestProof: nil)
        let onDisk = try Data(contentsOf: fixture.payload)
        XCTAssertNil(onDisk.range(of: value))
        XCTAssertNil(onDisk.range(of: Data(value.base64EncodedString().utf8)))
        XCTAssertEqual(try permissions(of: fixture.directory), 0o700)
        XCTAssertEqual(try permissions(of: fixture.payload), 0o600)
        XCTAssertEqual(try permissions(of: fixture.key), 0o600)

        let reopened = MuseTermLocalSecretStore(directory: fixture.directory)
        let entries = try await reopened.list()
        XCTAssertEqual(entries, [entry])
        let firstRead = try await reopened.read(entry.id, authorization: grant())
        XCTAssertEqual(Data(firstRead.utf8), value)

        let renamed = MuseTermSecretEntry(id: entry.id, name: "Renamed")
        try await reopened.update(renamed, replacement: nil, authorization: grant())
        let renamedList = try await fixture.store.list()
        XCTAssertEqual(renamedList, [renamed])
        XCTAssertEqual(renamedList.first?.reference, entry.reference)
        let retained = try await fixture.store.read(entry.id, authorization: grant())
        XCTAssertEqual(Data(retained.utf8), value)

        let replacement = Data("rotated synthetic value".utf8)
        try await reopened.update(renamed, replacement: replacement, authorization: grant())
        let rotated = try await fixture.store.read(entry.id, authorization: grant())
        XCTAssertEqual(Data(rotated.utf8), replacement)
        try await reopened.delete(entry.id, authorization: grant())
        let remaining = try await fixture.store.list()
        XCTAssertTrue(remaining.isEmpty)
        await expect(.notFound) { _ = try await reopened.read(entry.id, authorization: self.grant()) }
    }

    func testCommitReturnsAuthoritativeMetadataWithoutASecondRead() async throws {
        let fixture = try makeFixture()
        let original = MuseTermSecretEntry(id: UUID(), name: "Original", source: .recording)
        let created = try await fixture.store.add(original, value: Data([0xFF, 0x00]), authorization: grant(), requestProof: nil)
        XCTAssertEqual(created.source, .recording)
        XCTAssertEqual(created.valueType, .protectedInput)
        let stale = MuseTermSecretEntry(id: original.id, name: "Renamed")
        let updated = try await fixture.store.update(stale, replacement: value, authorization: grant())
        XCTAssertEqual(updated.name, "Renamed")
        XCTAssertEqual(updated.source, .recording)
        XCTAssertEqual(updated.valueType, .text)
        // Metadata already returned by the commit remains usable while an
        // independent writer makes a new list request unavailable.
        let fd = Darwin.open(fixture.directory.appendingPathComponent(".vault.lock").path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return XCTFail("Could not open fixture lock") }
        defer { Darwin.close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        await expect(.inUse) { _ = try await fixture.store.list() }
        XCTAssertEqual(updated.id, created.id)
        XCTAssertEqual(flock(fd, LOCK_UN), 0)
    }

    func testRecordingCipherRemainsCompatibleWithExistingSealedBoxes() throws {
        let key = SymmetricKey(size: .bits256)
        let oldCiphertext = try XCTUnwrap(AES.GCM.seal(value, using: key).combined)
        XCTAssertEqual(try MuseTermLocalVaultCipher.open(oldCiphertext, using: key), value)
        let newCiphertext = try MuseTermLocalVaultCipher.seal(value, using: key)
        XCTAssertEqual(try AES.GCM.open(AES.GCM.SealedBox(combined: newCiphertext), using: key), value)
    }

    func testSecondInstanceCannotModifyAStoreWhileItsFileLockIsHeld() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try await fixture.store.add(entry, value: value, authorization: grant(), requestProof: nil)
        let lockPath = fixture.directory.appendingPathComponent(".vault.lock").path
        let fd = Darwin.open(lockPath, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return XCTFail("Could not open the test lock") }
        defer { Darwin.close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        let reopened = MuseTermLocalSecretStore(directory: fixture.directory)
        await expect(.inUse) { try await reopened.delete(entry.id, authorization: self.grant()) }
        XCTAssertEqual(flock(fd, LOCK_UN), 0)
        let entries = try await reopened.list()
        XCTAssertEqual(entries, [entry])
    }

    func testMissingOrReplacedKeyNeverOverwritesTheStore() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try await fixture.store.add(entry, value: value, authorization: grant(), requestProof: nil)
        let original = try Data(contentsOf: fixture.payload)
        let savedKey = fixture.directory.appendingPathComponent("saved-test-key")
        try FileManager.default.moveItem(at: fixture.key, to: savedKey)

        await expect(.missingKey) { _ = try await fixture.store.list() }
        await expect(.missingKey) {
            try await fixture.store.add(MuseTermSecretEntry(id: UUID(), name: "New fixture"), value: self.value,
                                        authorization: self.grant(), requestProof: nil)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.key.path))
        XCTAssertTrue(try Data(contentsOf: fixture.payload) == original)

        let other = try makeFixture()
        try await other.store.add(entry, value: value, authorization: grant(), requestProof: nil)
        try FileManager.default.copyItem(at: other.key, to: fixture.key)
        await expect(.corrupt) { _ = try await fixture.store.list() }
        await expect(.corrupt) { try await fixture.store.delete(entry.id, authorization: self.grant()) }
        XCTAssertTrue(try Data(contentsOf: fixture.payload) == original)
    }

    func testRejectsSymlinkedKeyAndUnsafeFilePermissions() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        try await fixture.store.add(entry, value: value, authorization: grant(), requestProof: nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.payload.path)
        await expect(.unsafePermissions) { _ = try await fixture.store.list() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.payload.path)
        let savedKey = fixture.directory.appendingPathComponent("saved-test-key")
        try FileManager.default.moveItem(at: fixture.key, to: savedKey)
        try FileManager.default.createSymbolicLink(at: fixture.key, withDestinationURL: savedKey)
        await expect(.unsafePermissions) { _ = try await fixture.store.list() }
        await expect(.unsafePermissions) { try await fixture.store.delete(entry.id, authorization: self.grant()) }
    }

    func testRejectsFileWithAnAdditionalACLGrantDespiteOwnerOnlyMode() async throws {
        let fixture = try makeFixture()
        try await fixture.store.add(MuseTermSecretEntry(id: UUID(), name: "Synthetic"), value: value,
                                    authorization: grant(), requestProof: nil)
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone allow read", fixture.key.path]
        try chmod.run()
        chmod.waitUntilExit()
        XCTAssertEqual(chmod.terminationStatus, 0)
        XCTAssertEqual(try permissions(of: fixture.key), 0o600)
        await expect(.unsafePermissions) { _ = try await fixture.store.list() }
    }

    func testRejectsCorruptPayloadAndCiphertextSwappedBetweenEntries() async throws {
        let fixture = try makeFixture()
        let first = MuseTermSecretEntry(id: UUID(), name: "First fixture")
        let second = MuseTermSecretEntry(id: UUID(), name: "Second fixture")
        try await fixture.store.add(first, value: value, authorization: grant(), requestProof: nil)
        try await fixture.store.add(second, value: value, authorization: grant(), requestProof: nil)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: fixture.payload)) as? [String: Any])
        var records = try XCTUnwrap(json["entries"] as? [String: [String: Any]])
        let otherCiphertext = try XCTUnwrap(records[second.id.uuidString]?["sealedValue"])
        records[first.id.uuidString]?["sealedValue"] = otherCiphertext
        json["entries"] = records
        try JSONSerialization.data(withJSONObject: json).write(to: fixture.payload)
        await expect(.corrupt) { _ = try await fixture.store.read(first.id, authorization: self.grant()) }

        let broken = Data("not a vault".utf8)
        try broken.write(to: fixture.payload)
        await expect(.corrupt) { _ = try await fixture.store.list() }
        await expect(.corrupt) { try await fixture.store.delete(second.id, authorization: self.grant()) }
        XCTAssertTrue(try Data(contentsOf: fixture.payload) == broken)
    }

    func testCancelledOrExpiredRequestsDoNotCreateVaultFiles() async throws {
        let fixture = try makeFixture()
        let entry = MuseTermSecretEntry(id: UUID(), name: "Synthetic")
        let requestFile = fixture.directory.appendingPathComponent("missing-test-request.json")
        do {
            try await fixture.store.add(entry, value: value, authorization: grant(),
                                        requestProof: .init(file: requestFile, deadline: ContinuousClock.now + .seconds(5)))
            XCTFail("Expected a cancelled request")
        } catch is CancellationError {}
        do {
            try await fixture.store.add(entry, value: value,
                                        authorization: .init(deadline: ContinuousClock.now - .seconds(1)), requestProof: nil)
            XCTFail("Expected expired approval")
        } catch MuseTermSecretError.expired {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.key.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.payload.path))
    }

    @MainActor
    func testHostedUnitTestsNeverUseTheRealUserVault() {
        let real = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MuseTerm/Secrets", isDirectory: true)
        XCTAssertNotEqual(MuseTermLocalSecretStore.defaultDirectory.standardizedFileURL, real.standardizedFileURL)
        XCTAssertTrue(MuseTermLegacyShortcutImport.defaultDirectories.isEmpty)
    }

    private func expect(_ issue: MuseTermSecretError.StorageFailure, operation: () async throws -> Void,
                        file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Expected storage failure \(issue)", file: file, line: line)
        } catch MuseTermSecretError.storage(let failure) {
            XCTAssertEqual(failure, issue, file: file, line: line)
        } catch {
            XCTFail("Expected a storage failure, got \(type(of: error))", file: file, line: line)
        }
    }

    private struct Fixture {
        let directory: URL
        let store: MuseTermLocalSecretStore
        var key: URL { directory.appendingPathComponent("vault.key") }
        var payload: URL { directory.appendingPathComponent("vault.json") }
    }

    private func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("museterm-vault-test-\(UUID())")
        addTeardownBlock {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
        }
        return Fixture(directory: directory, store: MuseTermLocalSecretStore(directory: directory))
    }

    private func grant() -> MuseTermSecretAuthorization { .init(deadline: ContinuousClock.now + .seconds(5)) }

    private func permissions(of url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try XCTUnwrap((attributes[.posixPermissions] as? NSNumber)?.intValue)
    }
}
