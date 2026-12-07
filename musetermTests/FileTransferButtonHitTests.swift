import AppKit
import SwiftUI
import XCTest
@testable import museterm

@MainActor
final class FileTransferButtonHitTests: XCTestCase {
    func testBackgroundPaddingAndCenterInvokeButton() throws {
        var count = 0
        let host = NSHostingView(rootView: Button { count += 1 } label: {
            Text(L10n.string("file_transfer.upload")).frame(width: 60, height: 20)
        }
        .buttonStyle(FileTransferActionButtonStyle(fill: .black))
        .fixedSize())
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 76, height: 30),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let points = [NSPoint(x: 2, y: 15), NSPoint(x: 74, y: 15),
                      NSPoint(x: 38, y: 2), NSPoint(x: 38, y: 28), NSPoint(x: 38, y: 15)]
        for (index, point) in points.enumerated() {
            try click(host.convert(point, to: nil), in: window)
            XCTAssertEqual(count, index + 1, "The painted background at \(point) must invoke the button")
        }
    }

    func testTransferLayoutFitsNarrowSidebarAndRendersProgressPreview() throws {
        let suite = "FileTransferLayoutTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.setSidebarSection(.fileTransfer, expanded: true)
        let skin = TerminalVisualSkin.tokyoNight
        let upload = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let download = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        upload.preferences = preferences
        download.preferences = preferences
        let progress = TerminalFileTransferProgress(percent: 0.4, fileName: "release-archive.tar.gz", detail: nil,
            bytesTransferred: 4 * 1024 * 1024, totalBytes: 10 * 1024 * 1024, bytesPerSecond: 1_500_000)
        try XCTUnwrap(upload.selectedTab).updateFileTransferStatus(.transferring(kind: .upload, progress: progress))
        try XCTUnwrap(download.selectedTab).updateFileTransferStatus(.transferring(kind: .download, progress: progress))
        let content = HStack(alignment: .top, spacing: 12) {
            FileTransferSection(workspace: upload, skin: skin).frame(width: 220)
            FileTransferSection(workspace: download, skin: skin).frame(width: 220)
        }
        .padding(12)
        .background(skin.sidebarBackground)
        .tint(skin.accent)
        .preferredColorScheme(skin.preferredColorScheme)
        .environmentObject(preferences)
        let host = NSHostingView(rootView: content)
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 476, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        XCTAssertLessThanOrEqual(fitting.width, 477)
        XCTAssertGreaterThan(fitting.height, 100)
        window.setContentSize(fitting)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let directory = repo.appendingPathComponent(".scratch", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try png.write(to: directory.appendingPathComponent("file-transfer-progress-preview.png"))
    }

    private func click(_ point: NSPoint, in window: NSWindow) throws {
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point,
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.01,
            windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: false)
        window.sendEvent(down)
        window.sendEvent(up)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
