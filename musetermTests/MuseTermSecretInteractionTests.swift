import AppKit
import XCTest
@testable import museterm

@MainActor
final class MuseTermSecretInteractionTests: XCTestCase {
    private var roots: [URL] = []

    override func tearDown() {
        for root in roots { try? FileManager.default.removeItem(at: root) }
        roots.removeAll()
        super.tearDown()
    }

    private func fixture() async throws -> (MuseTermLocalSecretStore, MuseTermSecretEntry, MuseTermSecretEntry) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("secret-interaction-\(UUID())")
        roots.append(root)
        let store = MuseTermLocalSecretStore(directory: root)
        let first = MuseTermSecretEntry(id: UUID(), name: "Synthetic first")
        let second = MuseTermSecretEntry(id: UUID(), name: "Synthetic second")
        for entry in [first, second] {
            try await store.add(entry, value: Data("synthetic-fixture-value".utf8),
                                authorization: .init(deadline: .now + .seconds(5)), requestProof: nil)
        }
        return (store, first, second)
    }

    func testSettingsReadReusesSameEntryUntilFixedSixtySecondBoundary() async throws {
        let (store, entry, _) = try await fixture()
        var now = ContinuousClock.now
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in prompts += 1 }, now: { now })
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        now += .seconds(59)
        _ = try await vault.readForSettings(entry, reason: "synthetic copy")
        XCTAssertEqual(prompts, 1)
        now += .seconds(1)
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        XCTAssertEqual(prompts, 2, "Reading at 59s must not slide the approval deadline")
    }

    func testReadApprovalIsScopedToOneEntryAndExplicitSettingsReads() async throws {
        let (store, first, second) = try await fixture()
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in prompts += 1 })
        _ = try await vault.readForSettings(first, reason: "synthetic reveal")
        _ = try await vault.readForSettings(second, reason: "synthetic reveal")
        _ = try await vault.readForSettings(first, reason: "synthetic copy")
        XCTAssertEqual(prompts, 3)
        _ = try await vault.read(first, reason: "synthetic non-UI read")
        XCTAssertEqual(prompts, 4)
        _ = try await vault.readForSettings(first, reason: "synthetic reveal")
        XCTAssertEqual(prompts, 5, "A generic read must not grant UI reuse")
    }

    func testWritesAndToolGenerationAlwaysAuthenticateAndInvalidateReadApproval() async throws {
        let (store, entry, _) = try await fixture()
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in prompts += 1 })
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        let request = roots[0].appendingPathComponent("request-proof")
        try Data().write(to: request)
        let generated = try await vault.create(name: "Synthetic tool generation", reason: "synthetic tool",
            requestProof: .init(file: request, deadline: .now + .seconds(5)))
        XCTAssertEqual(prompts, 2)
        _ = try await vault.readForSettings(entry, reason: "synthetic copy")
        XCTAssertEqual(prompts, 3)
        _ = try await vault.update(entry, name: entry.name, rotate: true)
        XCTAssertEqual(prompts, 4)
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        XCTAssertEqual(prompts, 5)
        try await vault.delete(generated)
        XCTAssertEqual(prompts, 6)
        try await vault.delete(entry)
        XCTAssertEqual(prompts, 7, "Deletes must not reuse the preceding approval")
    }

    func testReadFailureAndExplicitInvalidationDoNotLeaveApproval() async throws {
        let (store, first, _) = try await fixture()
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in prompts += 1 })
        _ = try await vault.readForSettings(first, reason: "synthetic reveal")
        vault.invalidateReadApproval()
        _ = try await vault.readForSettings(first, reason: "synthetic copy")
        XCTAssertEqual(prompts, 2)
        try await store.delete(first.id, authorization: .init(deadline: .now + .seconds(5)))
        do {
            _ = try await vault.readForSettings(first, reason: "synthetic removed entry")
            XCTFail("Removed entry must fail even with cached approval")
        } catch MuseTermSecretError.storage(.notFound) {}
        try await store.add(first, value: Data("synthetic-new-value".utf8),
                            authorization: .init(deadline: .now + .seconds(5)), requestProof: nil)
        _ = try await vault.readForSettings(first, reason: "synthetic restored entry")
        XCTAssertEqual(prompts, 3)
    }

    func testInvalidationDuringAuthenticationCannotResurrectApproval() async throws {
        let (store, entry, _) = try await fixture()
        var prompts = 0
        var duringAuthentication: (() -> Void)?
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in
            prompts += 1
            duringAuthentication?()
        })
        duringAuthentication = { vault.invalidateReadApproval() }
        do {
            _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
            XCTFail("An invalidated pending UI read must fail")
        } catch MuseTermSecretError.denied {}
        duringAuthentication = nil
        _ = try await vault.readForSettings(entry, reason: "synthetic retry")
        XCTAssertEqual(prompts, 2)
    }

    func testDeniedAuthenticationDoesNotSeedApproval() async throws {
        let (store, entry, _) = try await fixture()
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in
            prompts += 1
            if prompts == 1 { throw MuseTermSecretError.denied }
        })
        do {
            _ = try await vault.readForSettings(entry, reason: "synthetic denied")
            XCTFail("Denied authentication must fail")
        } catch MuseTermSecretError.denied {}
        _ = try await vault.readForSettings(entry, reason: "synthetic retry")
        XCTAssertEqual(prompts, 2)
    }

    func testClipboardMarksLocalOnlyAndClearsOnlyItsOwnGeneration() throws {
        let pasteboard = FakePasteboard()
        let writer = MuseTermSecretClipboardWriter(pasteboard: pasteboard)
        defer { writer.clear() }
        try writer.copy("synthetic-first")
        XCTAssertEqual(pasteboard.options, .currentHostOnly)
        XCTAssertEqual(pasteboard.items.count, 1)
        XCTAssertEqual(pasteboard.items.first?.string(forType: .string), "synthetic-first")
        XCTAssertNotNil(pasteboard.items.first?.string(forType: .init("org.nspasteboard.ConcealedType")))
        XCTAssertNotNil(pasteboard.items.first?.string(forType: .init("org.nspasteboard.TransientType")))
        XCTAssertEqual(MuseTermSecretVault.displayLifetime, .seconds(15))
        let firstGeneration = writer.generation
        try writer.copy("synthetic-second")
        writer.clear(generation: firstGeneration)
        XCTAssertEqual(pasteboard.items.first?.string(forType: .string), "synthetic-second")
        pasteboard.changeCount += 1
        writer.clear()
        XCTAssertEqual(pasteboard.clears, 0, "Later clipboard changes belong to the user")
        try writer.copy("synthetic-owned")
        writer.clear()
        XCTAssertEqual(pasteboard.clears, 1)
    }

    func testClipboardWriteFailureIsReportedAndDoesNotClearLaterContent() {
        let pasteboard = FakePasteboard()
        pasteboard.succeeds = false
        let writer = MuseTermSecretClipboardWriter(pasteboard: pasteboard)
        XCTAssertThrowsError(try writer.copy("synthetic-failed"))
        pasteboard.changeCount += 1
        writer.clear()
        XCTAssertEqual(pasteboard.clears, 0)
    }

    func testNativeSelectionCopyAndBothExportMethodsUseProtectedWriter() throws {
        let pasteboard = FakePasteboard()
        let writer = MuseTermSecretClipboardWriter(pasteboard: pasteboard)
        defer { writer.clear() }
        let view = MuseTermSecretTextView(frame: .zero)
        view.string = "synthetic-你😀-end"
        view.setSelectedRange((view.string as NSString).range(of: "你😀"))
        var copies = 0
        view.copySelection = { value, _ in
            copies += 1
            do { try writer.copy(value); return true }
            catch { XCTFail("Synthetic copy failed"); return false }
        }
        view.copy(nil)
        XCTAssertEqual(pasteboard.items.first?.string(forType: .string), "你😀")
        let named = NSPasteboard(name: .init("secret-selection-fixture-\(UUID())"))
        XCTAssertTrue(view.writeSelection(to: named, type: .string))
        XCTAssertTrue(view.writeSelection(to: named, types: [.string, .rtf]))
        XCTAssertFalse(view.writeSelection(to: named, type: .rtf))
        XCTAssertEqual(copies, 3)
        XCTAssertEqual(pasteboard.options, .currentHostOnly)
        XCTAssertNil(view.validRequestor(forSendType: .string, returnType: nil))
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.copy(nil)
        XCTAssertEqual(copies, 3)
        MuseTermSecretSelectableText.dismantleNSView(view, coordinator: ())
        XCTAssertEqual(view.string, "")
        XCTAssertNil(view.copySelection)
    }

    func testSelectionCopyCannotOutliveTheReadApproval() async throws {
        let (store, entry, _) = try await fixture()
        var now = ContinuousClock.now
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in }, now: { now })
        let pasteboard = FakePasteboard()
        let writer = MuseTermSecretClipboardWriter(pasteboard: pasteboard)
        defer { writer.clear() }
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        now += .seconds(59)
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal again")
        let copy = MuseTermSecretSelectableText.protectedCopyHandler { value in
            do { try vault.copySettingsSelection(value, entryID: entry.id, write: writer.copy); return true }
            catch { return false }
        }
        XCTAssertTrue(copy("synthetic-selection", nil))
        let count = pasteboard.changeCount
        now += .seconds(1)
        XCTAssertFalse(copy("synthetic-expired-selection", nil))
        XCTAssertEqual(pasteboard.changeCount, count)
    }

    func testInvalidWriteParametersInvalidateEarlierReadApproval() async throws {
        let (store, entry, _) = try await fixture()
        var prompts = 0
        let vault = MuseTermSecretVault(store: store, authenticate: { _ in prompts += 1 })
        _ = try await vault.readForSettings(entry, reason: "synthetic reveal")
        do {
            _ = try await vault.update(entry, name: String(repeating: "a", count: 65))
            XCTFail("Invalid name must fail")
        } catch MuseTermSecretError.invalidName {}
        _ = try await vault.readForSettings(entry, reason: "synthetic copy")
        XCTAssertEqual(prompts, 2)
        do {
            _ = try await vault.create(name: String(repeating: "a", count: 65), reason: "synthetic invalid create")
            XCTFail("Invalid name must fail")
        } catch MuseTermSecretError.invalidName {}
        _ = try await vault.readForSettings(entry, reason: "synthetic copy")
        XCTAssertEqual(prompts, 3)
    }

    func testProductionCopyAdapterRefusesAlternatePasteboards() {
        var copies = 0
        let copy = MuseTermSecretSelectableText.protectedCopyHandler { _ in copies += 1; return true }
        let named = NSPasteboard(name: .init("secret-export-fixture-\(UUID())"))
        XCTAssertFalse(copy("synthetic", named))
        XCTAssertEqual(copies, 0)
        XCTAssertTrue(copy("synthetic", nil))
        XCTAssertEqual(copies, 1)
    }

    func testScheduledClipboardClearUsesFifteenSecondDeadline() async throws {
        let pasteboard = FakePasteboard()
        let scheduled = expectation(description: "Synthetic timer scheduled")
        let cleared = expectation(description: "Synthetic timer clears its owned content")
        var continuation: CheckedContinuation<Void, Error>?
        let writer = MuseTermSecretClipboardWriter(pasteboard: pasteboard, wait: { duration in
            XCTAssertEqual(duration, .seconds(15))
            try await withCheckedThrowingContinuation { pending in
                continuation = pending
                scheduled.fulfill()
            }
        })
        defer { writer.clear() }
        try writer.copy("synthetic-timed-value")
        await fulfillment(of: [scheduled], timeout: 2)
        XCTAssertEqual(pasteboard.clears, 0)
        pasteboard.onClear = { cleared.fulfill() }
        continuation?.resume()
        await fulfillment(of: [cleared], timeout: 2)
        pasteboard.onClear = nil
        XCTAssertEqual(pasteboard.clears, 1)
    }

    private final class FakePasteboard: MuseTermSecretPasteboard {
        var changeCount = 0
        var options: NSPasteboard.ContentsOptions = []
        var items: [NSPasteboardItem] = []
        var succeeds = true
        var clears = 0
        var onClear: (() -> Void)?
        func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int {
            self.options = options
            changeCount += 1
            return changeCount
        }
        func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool {
            guard succeeds else { return false }
            items = objects.compactMap { $0 as? NSPasteboardItem }
            return true
        }
        func clearContents() -> Int {
            clears += 1
            items = []
            changeCount += 1
            onClear?()
            return changeCount
        }
    }
}
