import AppKit
import SwiftUI
import XCTest
@testable import museterm

@MainActor
final class PlaybookEditorTests: XCTestCase {
    func testMCPReviewOnlyRegistersSaveShortcut() throws {
        XCTAssertFalse(TerminalRuntimeService.isEnabled)
        let suite = "PlaybookReviewTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SSHConnectionStore(defaults: defaults)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let draft = try PlaybookDraft.make(.object([
            "title": .string("Review"), "steps": .array([.object(["command": .string("pwd")])])
        ]), source: .mcp)
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 720, height: 570),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        var saved: [UUID] = []
        var ran: [UUID] = []
        func pressReturn(_ flags: NSEvent.ModifierFlags) throws -> Bool {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
            let handled = window.performKeyEquivalent(with: event)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            return handled
        }
        func present(onRun: ((TerminalAutomationPlaybook) -> Void)?) {
            let editor = TerminalAutomationPlaybookEditor(initialPlaybook: draft, workspace: workspace,
                sshStore: store, skin: .tokyoNight, onCancel: { XCTFail("Unexpected cancel") },
                onSave: { saved.append($0.id) }, onRun: onRun)
            window.contentView = NSHostingView(rootView: editor)
            window.orderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        present(onRun: nil)
        XCTAssertFalse(try pressReturn([.command, .shift]))
        XCTAssertTrue(saved.isEmpty)
        XCTAssertTrue(try pressReturn(.command))
        XCTAssertEqual(saved, [draft.id])

        // Positive control: the same key event dispatches in a normal editor, without sending terminal input.
        present { ran.append($0.id) }
        XCTAssertTrue(try pressReturn(.command))
        XCTAssertEqual(saved, [draft.id, draft.id])
        XCTAssertTrue(ran.isEmpty)
        XCTAssertTrue(try pressReturn([.command, .shift]))
        XCTAssertEqual(ran, [draft.id])
        XCTAssertEqual(saved, [draft.id, draft.id])
    }

    func testCompactEditorWithEightHostsAndCloseAction() throws {
        XCTAssertFalse(TerminalRuntimeService.isEnabled)
        let suite = "PlaybookEditorTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SSHConnectionStore(defaults: defaults)
        for index in 1...8 {
            let name = index == 8 ? "Staging · Long database cluster name · 08" : "Server 0\(index)"
            store.upsert(SSHConnectionProfile(name: name, host: "node-\(index).example.test"))
        }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let skin = TerminalVisualSkin.tokyoNight
        var cancels = 0
        var saved: TerminalAutomationPlaybook?
        var draft = TerminalAutomationPlaybook.blank()
        draft.steps[0].command = "df -h"
        let editor = TerminalAutomationPlaybookEditor(initialPlaybook: draft, workspace: workspace, sshStore: store,
            skin: skin, onCancel: { cancels += 1 }, onSave: { saved = $0 },
            onRun: { _ in XCTFail("Unexpected run") })
            .tint(skin.accent).preferredColorScheme(skin.preferredColorScheme)
        let host = NSHostingView(rootView: editor)
        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 720, height: 570),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        XCTAssertEqual(fitting.width, 720, accuracy: 1)
        XCTAssertLessThanOrEqual(fitting.height, 570)
        window.setContentSize(fitting)
        host.layoutSubtreeIfNeeded()
        func click(x: CGFloat, fromTop: CGFloat) throws {
            let point = NSPoint(x: x, y: fitting.height - fromTop)
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            let up = try event(.leftMouseUp)
            NSApp.postEvent(up, atStart: false)
            window.sendEvent(try event(.leftMouseDown))
            window.sendEvent(up)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        // Select a host in the third column, and verify what the editor actually saves.
        try click(x: 486, fromTop: 229)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "playbook-editor"
        attachment.lifetime = .keepAlways
        add(attachment)
        try click(x: fitting.width - 42, fromTop: fitting.height - 22)
        XCTAssertEqual(saved?.targets, [.selectedTab, .sshProfile(store.profiles[1].id)])
        XCTAssertEqual(saved?.steps.first?.name, L10n.format("automation.playbook.test.step", 1))
        try click(x: fitting.width - 32, fromTop: 26)
        XCTAssertEqual(cancels, 1)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(window.performKeyEquivalent(with: escape))
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertEqual(cancels, 2)
    }
}
