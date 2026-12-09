import AppKit
import XCTest
@testable import museterm

final class TerminalWindowCloseCoordinatorTests: XCTestCase {
    @MainActor
    func testApplicationTeardownKeepsRuntimeDetachSemanticsUntilProcessExit() {
        TerminalWindowCloseState.isAppTerminating = true
        defer { TerminalWindowCloseState.isAppTerminating = false }
        AppDelegate().applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(TerminalWindowCloseState.isAppTerminating)
    }
    private final class RecordingTabCloseConfirmer: TerminalTabCloseConfirming {
        var shouldAllowClose = true
        private(set) var requestedTabTitles: [String] = []

        func shouldClose(tab: TerminalSession) -> Bool {
            requestedTabTitles.append(tab.tabTitle)
            return shouldAllowClose
        }
    }

    @MainActor
    func testWindowCloseRequestClosesSelectedTabButKeepsWindowOpen() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)

        let shouldCloseWindow = coordinator.handleWindowCloseRequest()

        XCTAssertFalse(shouldCloseWindow)
        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    @MainActor
    func testWindowCloseRequestDeduplicatesSameKeyboardEvent() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)

        let firstShouldCloseWindow = coordinator.handleWindowCloseRequest(eventTimestamp: 300)
        let secondShouldCloseWindow = coordinator.handleWindowCloseRequest(eventTimestamp: 300)

        XCTAssertFalse(firstShouldCloseWindow)
        XCTAssertFalse(secondShouldCloseWindow)
        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    @MainActor
    func testWindowCloseRequestKeepsWindowOpenWhenTabCloseIsCancelled() throws {
        let confirmer = RecordingTabCloseConfirmer()
        confirmer.shouldAllowClose = false
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        workspace.newTab()
        let selectedTab = try XCTUnwrap(workspace.selectedTab)

        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)

        let shouldCloseWindow = coordinator.handleWindowCloseRequest()

        XCTAssertFalse(shouldCloseWindow)
        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedID, selectedTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    @MainActor
    func testWindowCloseRequestAllowsRealAppTermination() {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.newTab()
        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)

        TerminalWindowCloseState.isAppTerminating = true
        defer { TerminalWindowCloseState.isAppTerminating = false }
        let shouldCloseWindow = coordinator.handleWindowCloseRequest()

        XCTAssertTrue(shouldCloseWindow)
        XCTAssertEqual(workspace.tabs.count, 2)
    }

    @MainActor
    func testCloseCommandClosesOnlySelectedTabForRegisteredMainWindow() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)
        coordinator.configure(window: window)
        defer { window.close() }

        TerminalCommands.handleCloseCommand(
            focusedWorkspace: nil,
            keyWindow: window,
            eventTimestamp: 400
        )

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    @MainActor
    func testCloseCommandClosesSecondaryWindowWithoutTouchingMainTabs() {
        final class TrackingWindow: NSWindow {
            var performCloseCount = 0
            override func performClose(_ sender: Any?) {
                performCloseCount += 1
            }
        }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.newTab()
        let secondaryWindow = TrackingWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )

        TerminalCommands.handleCloseCommand(
            focusedWorkspace: workspace,
            keyWindow: secondaryWindow,
            eventTimestamp: 401
        )

        XCTAssertEqual(secondaryWindow.performCloseCount, 1)
        XCTAssertEqual(workspace.tabs.count, 2)
    }

    @MainActor
    func testWindowCloseCoordinatorReclaimsDelegateAndForwardsOtherCallbacks() throws {
        final class RecordingDelegate: NSObject, NSWindowDelegate {
            var didResizeCount = 0
            func windowDidResize(_ notification: Notification) {
                didResizeCount += 1
            }
        }

        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let originalDelegate = RecordingDelegate()
        window.delegate = originalDelegate

        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)
        coordinator.configure(window: window)
        defer {
            TerminalWindowCloseState.isAppTerminating = true
            window.close()
            TerminalWindowCloseState.isAppTerminating = false
        }

        XCTAssertTrue(window.delegate === coordinator)
        XCTAssertEqual(window.tabbingMode, .disallowed)

        // Simulate SwiftUI/AppKit overwriting window.delegate back to another delegate.
        let replacementDelegate = RecordingDelegate()
        window.delegate = replacementDelegate
        XCTAssertTrue(window.delegate === coordinator)

        // Forwarding must still reach the underlying delegate for non-close callbacks.
        XCTAssertTrue(coordinator.responds(to: #selector(NSWindowDelegate.windowDidResize(_:))))
        window.delegate?.windowDidResize?(Notification(name: NSWindow.didResizeNotification, object: window))
        XCTAssertEqual(replacementDelegate.didResizeCount, 1)

        // performClose must still close only the selected tab and keep the window open.
        window.performClose(nil)
        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
    }

    @MainActor
    func testShortcutBridgeSwallowsRepeatCloseTabKeyEventAndMatchesNonASCIILayout() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        workspace.newTab()
        workspace.newTab()
        XCTAssertEqual(workspace.tabs.count, 3)

        let suiteName = "museterm.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = TerminalPreferences(defaults: defaults)

        let coordinator = TerminalShortcutBridge.Coordinator()
        coordinator.install(
            hostView: NSView(frame: .zero),
            workspace: workspace,
            preferences: preferences,
            isCommandPaletteActive: { false },
            onAICommandTrigger: {},
            isAICommandActive: { false },
            onAICommandDismiss: {}
        )
        defer { coordinator.removeMonitor() }

        let initialEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 500,
            windowNumber: 0,
            context: nil,
            characters: "ц",
            charactersIgnoringModifiers: "ц",
            isARepeat: false,
            keyCode: 13
        ))
        XCTAssertNil(coordinator.handleKeyWindowEvent(initialEvent))
        XCTAssertEqual(workspace.tabs.count, 2)

        let repeatEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [.command],
            timestamp: 501,
            windowNumber: 0,
            context: nil,
            characters: "w",
            charactersIgnoringModifiers: "w",
            isARepeat: true,
            keyCode: 13
        ))
        // Repeat Cmd+W must be consumed instead of leaking to AppKit menu / performClose.
        XCTAssertNil(coordinator.handleKeyWindowEvent(repeatEvent))
        XCTAssertEqual(workspace.tabs.count, 2)
    }
}
