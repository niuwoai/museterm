import AppKit
import SwiftTerm
import XCTest
@testable import museterm

@MainActor
final class TerminalAgentImageUploadControllerTests: XCTestCase {
    private let image = NSImage(size: NSSize(width: 16, height: 16))

    private func makeSession() -> TerminalSession {
        let session = TerminalSession(sequence: 1, launchConfiguration: .localShell())
        session.observeAgentLaunch(command: "agy", runID: UUID())
        return session
    }

    func testCommittedOutputKeepsQueueAndFinishesOnePreviewAtATime() async throws {
        let session = makeSession()
        let host = session.controller
        let revision = host.contentRevision
        XCTAssertTrue(host.agentImageUploads.stage(image: image))
        XCTAssertTrue(host.agentImageUploads.stage(image: image))
        let ids = session.gallery.items.map(\.id)

        host.terminalView.feed(text: "Uploading image...")
        host.terminalView.onProcessOutputCommitted?()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(host.contentRevision, revision)
        XCTAssertEqual(session.gallery.items.map(\.id), ids)

        host.terminalView.feed(text: "\u{1b}[2J\u{1b}[H[Image #1]")
        host.terminalView.onProcessOutputCommitted?()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(session.gallery.items.map(\.id), Array(ids.dropFirst()))
        host.setActive(false)
        XCTAssertFalse(session.gallery.isVisible)
    }

    func testCollapsedAGYSummaryClosesBothUploadingPreviews() async throws {
        let session = makeSession()
        let host = session.controller
        XCTAssertTrue(host.agentImageUploads.stage(image: image))
        XCTAssertTrue(host.agentImageUploads.stage(image: image))
        XCTAssertTrue(session.gallery.isVisible)

        host.terminalView.feed(text: "  ▸ 📎 2 media attached  (ctrl+o to expand)\r\n────────\r\n> ")
        host.terminalView.onProcessOutputCommitted?()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(session.gallery.items.isEmpty)
        XCTAssertFalse(session.gallery.isVisible)
    }

    func testSnapshotScheduledBeforePasteDoesNotClearLaterPreview() async throws {
        let session = makeSession()
        let host = session.controller
        host.terminalView.onProcessOutputCommitted?()
        let revision = host.contentRevision
        host.terminalView.onProcessOutputCommitted?()
        XCTAssertTrue(host.agentImageUploads.stage(image: image))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertGreaterThan(host.contentRevision, revision)
        XCTAssertEqual(session.gallery.items.count, 1)
        host.agentImageUploads.clear()
    }

    func testNewRunOfSameAgentDropsOnlyPreviousUploads() {
        let session = makeSession()
        let uploads = session.controller.agentImageUploads
        XCTAssertTrue(uploads.stage(image: image))
        let first = session.gallery.items.first?.id
        uploads.outputCommitted()
        session.observeAgentLaunch(command: "agy", runID: UUID())
        uploads.evaluate()
        XCTAssertFalse(session.gallery.isVisible)
        XCTAssertTrue(uploads.stage(image: image))
        XCTAssertNotEqual(session.gallery.items.first?.id, first)
        uploads.clear()
    }

    func testOSCNativeGalleryKeepsItsOwnItems() {
        let session = makeSession()
        let uploads = session.controller.agentImageUploads
        XCTAssertTrue(uploads.stage(image: image))
        session.gallery.receive(Array("v=1;hello;willdeep".utf8))
        session.gallery.receive(Array(#"v=1;list;[{"id":"native","name":"shot.png","mutable":true}]"#.utf8))
        uploads.evaluate()
        XCTAssertFalse(uploads.stage(image: image))
        XCTAssertEqual(session.gallery.items.map(\.id), ["native"])
    }

    func testOnlyAcceptedPasteReadsClipboardAndStagesOnce() async throws {
        let session = makeSession()
        let host = session.controller
        let uploads = host.agentImageUploads
        let view = host.terminalView
        let paste: ArraySlice<UInt8> = [0x16]
        var reads = 0
        uploads.readPreview = { [image] in
            reads += 1
            return (image, nil)
        }
        view.externalSend = { _, _ in false }
        uploads.prepareClipboardPaste()
        view.send(source: view, data: paste)
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(session.gallery.items.isEmpty)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        view.externalSend = { _, _ in true }
        view.send(source: view, data: [0x03])
        XCTAssertEqual(reads, 0)
        uploads.prepareClipboardPaste()
        view.send(source: view, data: paste)
        view.send(source: view, data: [0x03])
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(session.gallery.items.count, 1)
        host.processTerminated(source: view, exitCode: 0)
        XCTAssertFalse(session.gallery.isVisible)
    }

    func testTimeoutWithoutOutputAndNextPaste() async throws {
        let session = makeSession()
        let uploads = TerminalAgentImageUploadController(
            gallery: session.gallery, agent: { session.agentStatus }, viewport: { "" }, timeout: 0.05
        )
        XCTAssertTrue(uploads.stage(image: image))
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(session.gallery.isVisible)
        XCTAssertTrue(uploads.stage(image: image))
        XCTAssertEqual(session.gallery.items.count, 1)
        uploads.evaluate(now: .distantFuture)
        XCTAssertFalse(session.gallery.isVisible)
    }
}
