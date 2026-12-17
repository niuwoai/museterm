import SwiftTerm
import SwiftUI
import XCTest
@testable import museterm

@MainActor
final class TerminalGalleryTests: XCTestCase {
    func testUnknownOscNumberNeverReachesTheScreen() {
        let delegate = GalleryTerminalDelegate()
        let terminal = Terminal(delegate: delegate, options: TerminalOptions(cols: 80, rows: 24))
        let before = screenText(terminal)

        terminal.feed(text: "\u{1b}]7771;v=1;hello;willdeep 0.1\u{7}visible")

        XCTAssertEqual(screenText(terminal).filter { !$0.isWhitespace }, "visible")
        XCTAssertFalse(screenText(terminal).contains("7771"))
    }

    func testAnnouncedListOpensTheColumnAndAnEmptyListClosesIt() {
        let gallery = TerminalGalleryState()
        XCTAssertFalse(gallery.isVisible)

        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        XCTAssertFalse(gallery.isVisible, "A hello without images keeps the full terminal")

        gallery.receive(Array("v=1;list;[{\"id\":\"abc\",\"name\":\"shot.png\",\"mutable\":true}]".utf8))
        XCTAssertTrue(gallery.isVisible)
        XCTAssertEqual(gallery.items.map(\.id), ["abc"])
        XCTAssertTrue(gallery.items[0].canDelete)

        gallery.receive(Array("v=1;list;[]".utf8))
        XCTAssertFalse(gallery.isVisible)
    }

    func testEmptyColumnTakesNoWidthEvenAfterPasteFailure() {
        let gallery = TerminalGalleryState()
        XCTAssertEqual(columnWidth(gallery), 0, accuracy: 0.5)
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        let failures: [TerminalGalleryPasteFailure] = [
            .notJoined, .unsupportedFormat, .pasteboardTooLarge,
            .imageTooLarge, .thumbnailLimit, .protocolEncodeFailed
        ]
        for failure in failures {
            gallery.notePasteFailure(failure)
            XCTAssertEqual(columnWidth(gallery), 0, accuracy: 0.5,
                           "A paste failure must not open an empty image column: \(failure)")
        }
    }

    func testRemovingLastImageReleasesColumnWidthDespitePasteFailure() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.receive(Array("v=1;list;[{\"id\":\"abc\",\"name\":\"shot.png\",\"mutable\":true}]".utf8))
        gallery.notePasteFailure(.imageTooLarge)
        XCTAssertEqual(columnWidth(gallery), 120, accuracy: 0.5)

        gallery.receive(Array("v=1;remove;abc".utf8))

        XCTAssertEqual(columnWidth(gallery), 0, accuracy: 0.5)
        XCTAssertEqual(gallery.pasteFailure, .imageTooLarge)
    }

    func testEmptyListReleasesColumnWidthDespitePasteFailure() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.receive(Array("v=1;list;[{\"id\":\"abc\",\"name\":\"shot.png\",\"mutable\":true}]".utf8))
        gallery.notePasteFailure(.unsupportedFormat)

        gallery.receive(Array("v=1;list;[]".utf8))

        XCTAssertEqual(columnWidth(gallery), 0, accuracy: 0.5)
    }

    func testPasteFailureNoticeDoesNotChangeTerminalSize() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.notePasteFailure(.imageTooLarge)
        let host = NSHostingView(rootView: Color.clear
            .frame(width: 600, height: 240)
            .overlay(alignment: .topTrailing) {
                TerminalGalleryPasteNotice(gallery: gallery)
            })

        XCTAssertEqual(host.fittingSize.width, 600, accuracy: 0.5)
        XCTAssertEqual(host.fittingSize.height, 240, accuracy: 0.5)
    }

    private func columnWidth(_ gallery: TerminalGalleryState) -> CGFloat {
        let host = NSHostingView(rootView: TerminalGalleryColumn(
            gallery: gallery, onOpen: { _ in }, onDelete: { _ in }
        ).frame(height: 240))
        return host.fittingSize.width
    }

    func testGalleryConnectionChangesAfterByeAndNewHello() {
        let gallery = TerminalGalleryState()
        let before = gallery.connectionEpoch
        gallery.receive(Array("v=1;hello;first".utf8))
        let first = gallery.connectionEpoch
        XCTAssertNotEqual(first, before)
        gallery.receive(Array("v=1;bye;".utf8))
        XCTAssertFalse(gallery.joined)
        gallery.receive(Array("v=1;hello;second".utf8))
        XCTAssertTrue(gallery.joined)
        XCTAssertNotEqual(gallery.connectionEpoch, first)
    }

    func testAPasteShowsImmediatelyAndSettlesWhenAcknowledged() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        let image = NSImage(size: NSSize(width: 1, height: 1))

        gallery.stagePaste(nonce: "paste1", image: image)
        XCTAssertEqual(gallery.items.map(\.state), [.pending])
        XCTAssertFalse(gallery.items[0].canDelete, "A paste still in flight has no delete icon")

        gallery.receive(Array("v=1;list;[{\"id\":\"final-id\",\"name\":\"clipboard.png\",\"mutable\":true}]".utf8))
        gallery.receive(Array("v=1;ack;paste1;final-id".utf8))

        XCTAssertEqual(gallery.items.map(\.id), ["final-id"])
        XCTAssertEqual(gallery.items[0].image, image)
        XCTAssertTrue(gallery.items[0].canDelete)
    }

    func testRejectionTextMapsKnownReasons() {
        XCTAssertEqual(TerminalGalleryRejectionText.message(for: "limit"),
                       L10n.string("gallery.reject.limit"))
        XCTAssertEqual(TerminalGalleryRejectionText.message(for: "not a png"),
                       L10n.string("gallery.reject.not a png"))
        XCTAssertTrue(TerminalGalleryRejectionText.message(for: "custom")
                      .contains("custom"))
    }

    func testRejectKeepsTheThumbnailRemovableWithoutTellingTheProgram() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.stagePaste(nonce: "paste1", image: NSImage(size: NSSize(width: 1, height: 1)))

        gallery.receive(Array("v=1;reject;paste1;limit".utf8))

        XCTAssertTrue(gallery.isVisible)
        guard case .rejected("limit") = gallery.items[0].state else {
            return XCTFail("Expected the refusal to be visible")
        }
        XCTAssertTrue(gallery.items[0].canDelete)
    }

    func testGalleryRefusesPasteWhenThumbnailLimitIsReached() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        let image = NSImage(size: NSSize(width: 1, height: 1))
        for index in 0..<TerminalGalleryProtocol.maximumImages {
            XCTAssertTrue(gallery.stagePaste(nonce: "paste\(index)", image: image))
        }
        XCTAssertFalse(gallery.stagePaste(nonce: "extra", image: image))
        XCTAssertEqual(gallery.items.count, TerminalGalleryProtocol.maximumImages)
    }

    func testFailedPasteDiscardsOnlyItsPendingThumbnail() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.receive(Array("v=1;list;[{\"id\":\"existing\",\"name\":\"draft.png\",\"mutable\":true}]".utf8))
        gallery.stagePaste(nonce: "paste1", image: NSImage(size: NSSize(width: 1, height: 1)))

        gallery.discardPendingPaste(nonce: "paste1")

        XCTAssertTrue(gallery.joined)
        XCTAssertEqual(gallery.items.map(\.id), ["existing"])
    }

    func testBlobPiecesReassembleIntoTheListedImage() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.receive(Array("v=1;list;[{\"id\":\"gen1\",\"name\":\"generated.png\",\"mutable\":false}]".utf8))
        let png = Data(base64Encoded: Self.onePixelPNG)!
        let encoded = png.base64EncodedString()
        let split = encoded.index(encoded.startIndex, offsetBy: 8)

        gallery.receive(Array("v=1;blob;gen1;0;2;\(encoded[..<split])".utf8))
        XCTAssertNil(gallery.items[0].image)
        gallery.receive(Array("v=1;blob;gen1;1;2;\(encoded[split...])".utf8))

        XCTAssertNotNil(gallery.items[0].image)
        XCTAssertFalse(gallery.items[0].canDelete, "A finished image cannot be deleted")
    }

    func testDropFramesStayInsideOneRuntimeWriteAndCarryNoImageInTheRecord() throws {
        let png = Data(repeating: 0x5a, count: 90_000)
        let outgoing = try XCTUnwrap(TerminalGalleryProtocol.drop(nonce: "abc123", png: png))

        XCTAssertGreaterThan(outgoing.frames.count, 1)
        for frame in outgoing.frames {
            XCTAssertLessThanOrEqual(frame.count, TerminalGalleryProtocol.maximumFrameBytes)
            XCTAssertEqual(frame.prefix(2), [0x1b, 0x5d])
        }
        XCTAssertFalse(outgoing.validationText.contains("Wg"))
        XCTAssertLessThan(outgoing.validationText.count, 64)
    }

    func testGalleryFramesAllowOnlyTheirOwnRedactedValidation() throws {
        let deletion = try XCTUnwrap(TerminalGalleryProtocol.delete(id: "abc123"))
        let deleteFrame = try XCTUnwrap(deletion.frames.first)
        let deleteValidation = Array(deletion.validationText.utf8)
        XCTAssertTrue(TerminalGalleryProtocol.matchesRedactedValidation(deleteFrame, validation: deleteValidation))
        XCTAssertTrue(TerminalGalleryProtocol.isRedactedValidation(deleteValidation))
        XCTAssertFalse(TerminalGalleryProtocol.isRedactedValidation(Array("\u{1b}]7771;delete;bad;extra".utf8)))
        XCTAssertFalse(TerminalGalleryProtocol.matchesRedactedValidation(deleteFrame, validation: Array("harmless".utf8)))
        XCTAssertFalse(TerminalGalleryProtocol.matchesRedactedValidation(deleteFrame + [0x41], validation: deleteValidation))

        let paste = try XCTUnwrap(TerminalGalleryProtocol.drop(nonce: "paste1", png: Data(repeating: 0x5a, count: 90_000)))
        XCTAssertGreaterThan(paste.frames.count, 1)
        for frame in paste.frames {
            XCTAssertTrue(TerminalGalleryProtocol.matchesRedactedValidation(frame,
                validation: Array(paste.validationText.utf8)))
        }
        XCTAssertFalse(TerminalGalleryProtocol.matchesRedactedValidation(
            Array("printf 'unsafe'\n".utf8), validation: deleteValidation))
    }

    func testFramerReturnsTheBytesAroundAFrameAndHoldsAnUnfinishedOne() {
        var framer = TerminalGalleryFramer()
        let first = framer.push(Array("hi\u{1b}]7771;v=1;hel".utf8)[...], now: 10)
        XCTAssertEqual(String(bytes: first.plain, encoding: .utf8), "hi")
        XCTAssertTrue(first.frames.isEmpty)

        let second = framer.push(Array("lo;willdeep\u{7}".utf8)[...], now: 10.5)
        XCTAssertEqual(second.frames.count, 1)
        XCTAssertTrue(second.plain.isEmpty)

        let third = framer.push(Array("!".utf8)[...], now: 10.6)
        XCTAssertEqual(String(bytes: third.plain, encoding: .utf8), "!")

        var stale = TerminalGalleryFramer()
        _ = stale.push(Array("\u{1b}]7771;v=1;hel".utf8)[...], now: 1)
        let expired = stale.push(Array("\u{1b}[A".utf8)[...], now: 9)
        XCTAssertEqual(expired.plain, Array("\u{1b}[A".utf8))
        let dropped = stale.push(Array("after".utf8)[...], now: 9)
        XCTAssertEqual(String(bytes: dropped.plain, encoding: .utf8), "after")
    }

    func testByeRemovesTheColumn() {
        let gallery = TerminalGalleryState()
        gallery.receive(Array("v=1;hello;willdeep 0.1".utf8))
        gallery.receive(Array("v=1;list;[{\"id\":\"abc\",\"name\":\"shot.png\",\"mutable\":true}]".utf8))

        gallery.receive(Array("v=1;bye;".utf8))

        XCTAssertFalse(gallery.joined)
        XCTAssertFalse(gallery.isVisible)
    }

    func testReadOnlyDeliverySupportsMultipleTabsSameNamesOutOfOrderBlobsAndResetOnHello() {
        let tabA = TerminalGalleryState()
        let tabB = TerminalGalleryState()

        // Tab A: mixed draft (mutable: true) and read-only deliveries (mutable: false),
        // including two versions with the same filename but distinct ids.
        tabA.receive(Array("v=1;hello;willdeep 1.0".utf8))
        tabB.receive(Array("v=1;hello;willdeep 1.0".utf8))

        // Out-of-order blob arrives before list on Tab A -> cached and attached when list arrives.
        tabA.receive(Array("v=1;blob;res-1;0;1;\(Self.onePixelPNG)".utf8))
        tabA.receive(Array(
            "v=1;list;[{\"id\":\"draft-1\",\"name\":\"input.png\",\"mutable\":true},{\"id\":\"res-1\",\"name\":\"preview.png\",\"mutable\":false},{\"id\":\"res-2\",\"name\":\"preview.png\",\"mutable\":false}]".utf8
        ))
        tabA.receive(Array("v=1;blob;draft-1;0;1;\(Self.onePixelPNG)".utf8))
        tabA.receive(Array("v=1;blob;res-2;0;1;\(Self.onePixelPNG)".utf8))

        // Tab B has its own isolated item.
        tabB.receive(Array("v=1;list;[{\"id\":\"b-only\",\"name\":\"tab-b.png\",\"mutable\":false}]".utf8))
        tabB.receive(Array("v=1;blob;b-only;0;1;\(Self.onePixelPNG)".utf8))

        XCTAssertEqual(tabA.items.map(\.id), ["draft-1", "res-1", "res-2"])
        XCTAssertTrue(tabA.items.allSatisfy { $0.image != nil })
        XCTAssertEqual(tabA.items[0].mutable, true)
        XCTAssertEqual(tabA.items[1].mutable, false)
        XCTAssertEqual(tabA.items[2].mutable, false)
        XCTAssertEqual(tabB.items.map(\.id), ["b-only"])

        // Read-only items stay immutable while drafts can be deleted and preserve read-only results.
        XCTAssertEqual(tabA.item("res-1")?.mutable, false)
        XCTAssertEqual(tabA.item("draft-1")?.mutable, true)
        XCTAssertNotNil(TerminalGalleryProtocol.delete(id: "draft-1"))
        tabA.receive(Array(
            "v=1;list;[{\"id\":\"res-1\",\"name\":\"preview.png\",\"mutable\":false},{\"id\":\"res-2\",\"name\":\"preview.png\",\"mutable\":false}]".utf8
        ))
        XCTAssertEqual(tabA.items.map(\.id), ["res-1", "res-2"])
        XCTAssertTrue(tabA.items.allSatisfy { $0.image != nil })

        // New hello starts a fresh session and clears stale items without affecting Tab B.
        tabA.receive(Array("v=1;hello;willdeep 1.1".utf8))
        XCTAssertTrue(tabA.items.isEmpty)
        XCTAssertFalse(tabA.isVisible)
        XCTAssertEqual(tabB.items.map(\.id), ["b-only"])
        XCTAssertTrue(tabB.isVisible)

        // Reset (e.g. on process exit) clears Tab B cleanly.
        tabB.reset()
        XCTAssertFalse(tabB.joined)
        XCTAssertTrue(tabB.items.isEmpty)
    }

    private func screenText(_ terminal: Terminal) -> String {
        (0..<terminal.rows).map { terminal.getLine(row: $0)?.translateToString(trimRight: true) ?? "" }
            .joined(separator: "\n")
    }

    private static let onePixelPNG =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
}

private final class GalleryTerminalDelegate: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}
