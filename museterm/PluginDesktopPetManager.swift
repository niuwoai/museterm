import AppKit
import Combine
import Foundation
import SwiftUI

/// Non-activating borderless floating NSPanel hosting an enabled desktop pet stage widget plugin.
/// Stays visible across all macOS Spaces and apps; only accepts keyboard focus when the user explicitly
/// focuses an input (such as the WillDeep pet chat box).
private final class PluginDesktopPetPanel: NSPanel {
    var allowsKeyFocus = false
    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }
}

/// Pure window-level mouse passthrough decision logic for transparent stage widget panels.
/// On macOS, WindowServer routes clicks, drags, hovers, and scroll events at the window level before
/// `NSView.hitTest(_:)` runs, so transparent regions outside `hitRegions` must set `ignoresMouseEvents = true`.
enum PluginStageMousePassthroughPolicy {
    static func shouldIgnoreMouseEvents(
        hit: Bool, isDraggingPanel: Bool, pressedMouseButtons: Int, currentlyIgnoringMouseEvents: Bool
    ) -> Bool {
        if isDraggingPanel { return false }
        if pressedMouseButtons != 0 { return currentlyIgnoringMouseEvents }
        return !hit
    }

    @MainActor
    static func applyPassthrough(
        to panel: NSPanel,
        webView: PluginHitTestWebView,
        mouseScreenLocation: NSPoint,
        isDraggingPanel: Bool,
        pressedMouseButtons: Int
    ) {
        let shouldIgnore = shouldIgnoreMouseEvents(
            hit: webView.containsHitPoint(screenPoint: mouseScreenLocation),
            isDraggingPanel: isDraggingPanel,
            pressedMouseButtons: pressedMouseButtons,
            currentlyIgnoringMouseEvents: panel.ignoresMouseEvents
        )
        if panel.ignoresMouseEvents != shouldIgnore {
            panel.ignoresMouseEvents = shouldIgnore
        }
    }
}

/// Core-owned container for desktop-wide floating plugin stage widgets (e.g. MuseTerm's gummy pet).
/// Contains zero pet artwork, zero dialogue, and zero onboarding copy — it only manages:
/// - Transparent, click-through NSPanel lifecycle across macOS Spaces
/// - Smooth desktop dragging & magnetic edge/corner snapping
/// - Core Quiet Gate & native right-click menu so no plugin can spam or trap the user
@MainActor
final class PluginDesktopPetManager: ObservableObject {
    static let shared = PluginDesktopPetManager()

    @Published private(set) var activePluginID: String?
    @Published private(set) var activeWidgetID: String?
    @Published private(set) var isVisible = false

    private var panel: PluginDesktopPetPanel?
    private var coordinator: PluginSurfaceWebCoordinator?
    private let hostBridge = TerminalPluginHostBridge()
    private var cancellables = Set<AnyCancellable>()
    private var isAttached = false

    // Drag tracking in screen coordinates
    private var dragStartMouseLocation: NSPoint?
    private var dragStartPanelOrigin: NSPoint?

    // Window-level transparent mouse passthrough tracking
    private var mouseEventMonitor: Any?
    private var mouseTrackingTimer: Timer?
    private var panelWindowObservers: [NSObjectProtocol] = []
    private var lastMouseTrackingSnapshot: (location: NSPoint, buttons: Int, frame: NSRect)?

    private var isDraggingPanel: Bool {
        dragStartMouseLocation != nil
    }

    private init() {}

    func attach(workspace: TerminalWorkspace, preferences: TerminalPreferences) {
        hostBridge.workspace = workspace
        hostBridge.preferences = preferences
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        if !isAttached {
            isAttached = true
            TerminalPluginStore.shared.$plugins
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.syncActiveStage()
                }
                .store(in: &cancellables)

            PluginGuidePreferences.shared.$stageHidden
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.syncActiveStage()
                }
                .store(in: &cancellables)
        }
        syncActiveStage()
    }

    func toggleVisibility() {
        PluginGuidePreferences.shared.stageHidden.toggle()
        syncActiveStage()
    }

    func setVisible(_ visible: Bool) {
        PluginGuidePreferences.shared.stageHidden = !visible
        syncActiveStage()
    }

    func selectStagePlugin(pluginID: String) {
        PluginGuidePreferences.shared.activeStagePluginID = pluginID
        PluginGuidePreferences.shared.stageHidden = false
        syncActiveStage()
    }

    func snapToCorner(_ corner: TerminalPluginStageWidget.Corner) {
        guard let panel, let screen = panel.screen ?? NSScreen.main else { return }
        let target = cornerOrigin(for: panel.frame.size, in: screen.visibleFrame, corner: corner)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
            panel.animator().setFrameOrigin(target)
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                self?.syncMousePassthrough(force: true)
            }
        })
        PluginGuidePreferences.shared.savedStageOrigin = target
    }

    func shutdown() {
        PluginWillDeepChatService.shared.cancelActiveChat()
        PluginCelebrationOverlay.shared.dismissImmediately()
        teardownPanel()
    }

    private func setInteractiveFocus(_ enabled: Bool) {
        guard let panel else { return }
        panel.allowsKeyFocus = enabled
        if enabled {
            panel.makeKeyAndOrderFront(nil)
            if #available(macOS 14.0, *) {
                NSApp.activate()
            } else {
                NSApp.activate(ignoringOtherApps: true)
            }
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
        syncMousePassthrough(force: true)
    }

    func syncActiveStage() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard !PluginGuidePreferences.shared.stageHidden else {
            teardownPanel()
            return
        }

        let widgets = TerminalPluginStore.shared.enabledStageWidgets()
        guard !widgets.isEmpty else {
            teardownPanel()
            return
        }

        let preferredID = PluginGuidePreferences.shared.activeStagePluginID
        let chosen = widgets.first(where: { $0.plugin.id == preferredID }) ?? widgets[0]

        if activePluginID == chosen.plugin.id,
           activeWidgetID == chosen.widget.id,
           panel != nil {
            panel?.orderFrontRegardless()
            isVisible = true
            syncMousePassthrough(force: true)
            return
        }

        mount(plugin: chosen.plugin, widget: chosen.widget)
    }

    private func mount(plugin: TerminalPlugin, widget: TerminalPluginStageWidget) {
        teardownPanel()

        let htmlURL = plugin.directory.appendingPathComponent(widget.webEntry)
        guard FileManager.default.fileExists(atPath: htmlURL.path) else { return }

        let size = NSSize(width: widget.width, height: widget.height)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let initialOrigin: NSPoint
        if let saved = PluginGuidePreferences.shared.savedStageOrigin,
           isOriginVisible(saved, size: size) {
            initialOrigin = magneticallySnappedOrigin(saved, size: size, in: visibleFrame)
        } else {
            initialOrigin = cornerOrigin(for: size, in: visibleFrame, corner: widget.defaultCorner)
        }

        let panel = PluginDesktopPetPanel(
            contentRect: NSRect(origin: initialOrigin, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false

        let skin = hostBridge.preferences?.skin ?? .seaSalt
        let coord = PluginSurfaceWebCoordinator(
            plugin: plugin,
            surfaceID: widget.id,
            surfaceKind: "stage",
            hostBridge: hostBridge,
            onDragEvent: { [weak self] phase, _ in
                self?.handleDrag(phase: phase)
            },
            onInteractiveFocusChange: { [weak self] enabled in
                self?.setInteractiveFocus(enabled)
            },
            onContextMenuRequest: { [weak self] in
                self?.buildCoreContextMenu()
            },
            onHitRegionsChange: { [weak self] _ in
                self?.syncMousePassthrough(force: true)
            }
        )
        let webView = coord.makeWebView(
            htmlURL: htmlURL,
            skin: skin,
            hitTestRegionsEnabled: true
        )
        webView.frame = NSRect(origin: .zero, size: size)
        webView.autoresizingMask = [.width, .height]

        panel.contentView = webView
        panel.orderFrontRegardless()

        self.panel = panel
        self.coordinator = coord
        self.activePluginID = plugin.id
        self.activeWidgetID = widget.id
        self.isVisible = true
        startMousePassthroughTracking(for: panel)
        syncMousePassthrough(force: true)
    }

    private func teardownPanel() {
        stopMousePassthroughTracking()
        coordinator?.teardown()
        coordinator = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        activePluginID = nil
        activeWidgetID = nil
        isVisible = false
        dragStartMouseLocation = nil
        dragStartPanelOrigin = nil
    }

    // MARK: - Window-Level Mouse Passthrough Synchronization

    private func startMousePassthroughTracking(for panel: NSPanel) {
        stopMousePassthroughTracking()

        let trackedEvents: NSEvent.EventTypeMask = [
            .mouseMoved,
            .leftMouseDown, .rightMouseDown, .otherMouseDown,
            .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseUp, .rightMouseUp, .otherMouseUp,
            .scrollWheel
        ]
        mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: trackedEvents) { [weak self] event in
            self?.syncMousePassthrough(force: false)
            switch event.type {
            case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                DispatchQueue.main.async { [weak self] in
                    self?.syncMousePassthrough(force: true)
                }
            default:
                break
            }
            return event
        }

        // Lightweight cursor poll so transparent click-through also stays accurate when another app is active.
        let timer = Timer(timeInterval: 0.025, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncMousePassthrough(force: false)
            }
        }
        timer.tolerance = 0.008
        RunLoop.main.add(timer, forMode: .default)
        mouseTrackingTimer = timer

        let center = NotificationCenter.default
        let windowNotificationNames: [Notification.Name] = [
            NSWindow.didMoveNotification,
            NSWindow.didResizeNotification,
            NSWindow.didChangeScreenNotification
        ]
        panelWindowObservers = windowNotificationNames.map { name in
            center.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncMousePassthrough(force: true)
                }
            }
        }
        panelWindowObservers.append(
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncMousePassthrough(force: true)
                }
            }
        )
    }

    private func stopMousePassthroughTracking() {
        mouseTrackingTimer?.invalidate()
        mouseTrackingTimer = nil
        if let monitor = mouseEventMonitor {
            NSEvent.removeMonitor(monitor)
            mouseEventMonitor = nil
        }
        let center = NotificationCenter.default
        for observer in panelWindowObservers {
            center.removeObserver(observer)
        }
        panelWindowObservers.removeAll()
        lastMouseTrackingSnapshot = nil
    }

    private func syncMousePassthrough(force: Bool) {
        guard let panel, let webView = coordinator?.webView else { return }
        let location = NSEvent.mouseLocation
        let buttons = NSEvent.pressedMouseButtons
        let frame = panel.frame
        if !force,
           let last = lastMouseTrackingSnapshot,
           last.location == location,
           last.buttons == buttons,
           last.frame == frame {
            return
        }
        lastMouseTrackingSnapshot = (location, buttons, frame)
        PluginStageMousePassthroughPolicy.applyPassthrough(
            to: panel,
            webView: webView,
            mouseScreenLocation: location,
            isDraggingPanel: isDraggingPanel,
            pressedMouseButtons: buttons
        )
    }

    // MARK: - Smooth Desktop Dragging & Screen Edge Clamping

    private func handleDrag(phase: String) {
        guard let panel else { return }
        switch phase {
        case "begin":
            dragStartMouseLocation = NSEvent.mouseLocation
            dragStartPanelOrigin = panel.frame.origin
            syncMousePassthrough(force: true)

        case "move":
            guard let startMouse = dragStartMouseLocation,
                  let startOrigin = dragStartPanelOrigin else { return }
            let now = NSEvent.mouseLocation
            var next = NSPoint(
                x: startOrigin.x + (now.x - startMouse.x),
                y: startOrigin.y + (now.y - startMouse.y)
            )
            next = clampOriginToVisibleScreens(next, size: panel.frame.size)
            panel.setFrameOrigin(next)

        case "end":
            defer {
                dragStartMouseLocation = nil
                dragStartPanelOrigin = nil
                syncMousePassthrough(force: true)
            }
            guard let screen = screenContaining(point: NSEvent.mouseLocation)
                ?? screenContaining(frame: panel.frame)
                ?? NSScreen.main else { return }
            let snapped = magneticallySnappedOrigin(panel.frame.origin, size: panel.frame.size, in: screen.visibleFrame)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
                panel.animator().setFrameOrigin(snapped)
            }, completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.syncMousePassthrough(force: true)
                }
            })
            PluginGuidePreferences.shared.savedStageOrigin = snapped

        default:
            break
        }
    }

    private func cornerOrigin(
        for size: NSSize,
        in visible: NSRect,
        corner: TerminalPluginStageWidget.Corner
    ) -> NSPoint {
        let margin: CGFloat = 18
        switch corner {
        case .bottomRight:
            return NSPoint(x: visible.maxX - size.width - margin, y: visible.minY + margin)
        case .bottomLeft:
            return NSPoint(x: visible.minX + margin, y: visible.minY + margin)
        case .topRight:
            return NSPoint(x: visible.maxX - size.width - margin, y: visible.maxY - size.height - margin)
        case .topLeft:
            return NSPoint(x: visible.minX + margin, y: visible.maxY - size.height - margin)
        }
    }

    private func isOriginVisible(_ origin: NSPoint, size: NSSize) -> Bool {
        let rect = NSRect(origin: origin, size: size)
        return NSScreen.screens.contains { $0.visibleFrame.intersects(rect.insetBy(dx: 40, dy: 40)) }
    }

    private func screenContaining(point: NSPoint) -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(point) })
    }

    private func screenContaining(frame: NSRect) -> NSScreen? {
        let center = NSPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main
    }

    private func clampOriginToVisibleScreens(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let candidate = NSRect(origin: origin, size: size)
        guard let screen = screenContaining(point: NSEvent.mouseLocation)
            ?? screenContaining(frame: candidate)
            ?? NSScreen.main else { return origin }
        let vf = screen.visibleFrame
        let minX = vf.minX - size.width * 0.35
        let maxX = vf.maxX - size.width * 0.65
        let minY = vf.minY
        let maxY = vf.maxY - size.height * 0.6
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    private func magneticallySnappedOrigin(_ origin: NSPoint, size: NSSize, in vf: NSRect) -> NSPoint {
        let margin: CGFloat = 16
        let snapThreshold: CGFloat = 36
        var x = min(max(origin.x, vf.minX + margin), vf.maxX - size.width - margin)
        var y = min(max(origin.y, vf.minY + margin), vf.maxY - size.height - margin)

        if abs(x - (vf.minX + margin)) < snapThreshold { x = vf.minX + margin }
        if abs((vf.maxX - size.width - margin) - x) < snapThreshold { x = vf.maxX - size.width - margin }
        if abs(y - (vf.minY + margin)) < snapThreshold { y = vf.minY + margin }
        if abs((vf.maxY - size.height - margin) - y) < snapThreshold { y = vf.maxY - size.height - margin }
        return NSPoint(x: x, y: y)
    }

    // MARK: - Core-Owned Context Menu (Quiet Gate)

    private func buildCoreContextMenu() -> NSMenu {
        let menu = NSMenu()
        if !TerminalPluginStore.shared.enabledModalSurfaces().isEmpty {
            let guideItem = NSMenuItem(
                title: L10n.string("plugin.pet.menu.open_guide"),
                action: #selector(menuOpenGuide),
                keyEquivalent: ""
            )
            guideItem.target = self
            menu.addItem(guideItem)
            menu.addItem(.separator())
        }

        if PluginGuidePreferences.shared.isQuietActive {
            let resumeItem = NSMenuItem(
                title: L10n.string("plugin.pet.menu.resume_reminders"),
                action: #selector(menuResumeReminders),
                keyEquivalent: ""
            )
            resumeItem.target = self
            menu.addItem(resumeItem)
        } else {
            let quietItem = NSMenuItem(
                title: L10n.string("plugin.pet.menu.quiet_1h"),
                action: #selector(menuQuietOneHour),
                keyEquivalent: ""
            )
            quietItem.target = self
            menu.addItem(quietItem)
        }

        let brItem = NSMenuItem(
            title: L10n.string("plugin.pet.menu.snap_bottom_right"),
            action: #selector(menuSnapBottomRight),
            keyEquivalent: ""
        )
        brItem.target = self
        menu.addItem(brItem)

        let blItem = NSMenuItem(
            title: L10n.string("plugin.pet.menu.snap_bottom_left"),
            action: #selector(menuSnapBottomLeft),
            keyEquivalent: ""
        )
        blItem.target = self
        menu.addItem(blItem)

        menu.addItem(.separator())

        let manageItem = NSMenuItem(
            title: L10n.string("plugin.pet.menu.manage_plugins"),
            action: #selector(menuOpenPluginCenter),
            keyEquivalent: ""
        )
        manageItem.target = self
        menu.addItem(manageItem)

        let hideItem = NSMenuItem(
            title: L10n.string("plugin.pet.menu.hide"),
            action: #selector(menuHidePet),
            keyEquivalent: ""
        )
        hideItem.target = self
        menu.addItem(hideItem)

        return menu
    }

    @objc private func menuOpenGuide() {
        guard let first = TerminalPluginStore.shared.enabledModalSurfaces().first else { return }
        _ = TerminalMainWindowRegistry.shared.reopenHiddenWindowIfNeeded()
        if #available(macOS 14.0, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        NotificationCenter.default.post(
            name: .openPluginModal,
            object: nil,
            userInfo: ["pluginID": first.plugin.id, "surfaceID": first.surface.id]
        )
    }

    @objc private func menuQuietOneHour() {
        PluginGuidePreferences.shared.setQuiet(minutes: 60)
    }

    @objc private func menuResumeReminders() {
        PluginGuidePreferences.shared.setQuiet(minutes: 0)
    }

    @objc private func menuSnapBottomRight() {
        snapToCorner(.bottomRight)
    }

    @objc private func menuSnapBottomLeft() {
        snapToCorner(.bottomLeft)
    }

    @objc private func menuOpenPluginCenter() {
        guard let preferences = hostBridge.preferences else { return }
        SettingsWindowOpener.open(preferences: preferences, tab: .plugins)
    }

    @objc private func menuHidePet() {
        setVisible(false)
    }
}

/// Compact sidebar footer toggle button placed next to the Settings gear so users can
/// effortlessly summon or hide the active desktop pet plugin. Renders nothing when no
/// stage-widget plugin is enabled.
struct PluginDesktopPetToggleButton: View {
    let accent: Color
    @ObservedObject private var pluginStore = TerminalPluginStore.shared
    @ObservedObject private var petManager = PluginDesktopPetManager.shared

    var body: some View {
        let widgets = pluginStore.enabledStageWidgets()
        if let active = widgets.first(where: { $0.plugin.id == petManager.activePluginID }) ?? widgets.first {
            let label = petManager.isVisible
                ? L10n.format("plugin.pet.toggle.hide", active.widget.title)
                : L10n.format("plugin.pet.toggle.show", active.widget.title)
            Button {
                petManager.toggleVisibility()
            } label: {
                Image(systemName: active.widget.symbol)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(petManager.isVisible ? accent : Color.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(label)
            .accessibilityLabel(label)
        }
    }
}
