import AppKit
import Combine
import SwiftUI

/// The dock and the window take turns owning the same hosting view. Keeping its
/// root value alive lets its draft and WebKit page outlive SwiftUI remounts.
@MainActor
final class PluginSidecarPlacement: ObservableObject {
    var isDetached: Bool { controller?.window != nil }
    @Published var overlay = false
    weak var controller: PluginSidecarWindowController?

    func toggle() {
        if isDetached { controller?.requestDock() }
        else { controller?.detach() }
    }

    func dismiss() { controller?.dismiss() }
}

@MainActor
final class PluginSidecarWindowController: NSObject, NSWindowDelegate {
    let pluginID: String
    let panel: TerminalPluginSidecarPanel
    let placement = PluginSidecarPlacement()
    private weak var manager: PluginSidecarHostManager?
    private weak var origin: NSWindow?
    private(set) var window: NSWindow?
    private(set) var content: NSView?
    private var hideDock: (() -> Void)?
    private var showDock: (() -> Void)?

    init(pluginID: String, panel: TerminalPluginSidecarPanel, manager: PluginSidecarHostManager) {
        self.pluginID = pluginID
        self.panel = panel
        self.manager = manager
        super.init()
        placement.controller = self
    }

    func mount(in container: NSView, hide: @escaping () -> Void, show: @escaping () -> Void,
               makeContent: (PluginSidecarPlacement) -> NSView) {
        hideDock = hide
        showDock = show
        if content == nil { content = makeContent(placement) }
        guard let content else { return }
        let previous = window
        previous?.delegate = nil
        previous?.contentView = nil
        window = nil
        content.removeFromSuperview()
        content.translatesAutoresizingMaskIntoConstraints = true
        content.autoresizingMask = [.width, .height]
        content.frame = container.bounds
        container.addSubview(content)
        if previous != nil {
            DispatchQueue.main.async { [weak self] in self?.placement.objectWillChange.send() }
        }
        previous?.close()
    }

    func detach() {
        guard window == nil, let content, let manager, let parent = content.window else { return }
        origin = parent
        let bounds = manager.widthBounds(for: pluginID, panel: panel)
        let minimum = NSSize(width: max(320, CGFloat(bounds.minWidth)), height: 320)
        let size = NSSize(width: max(content.bounds.width, minimum.width),
                          height: max(minimum.height, min(content.bounds.height, 780)))
        let frame = parent.convertToScreen(content.convert(content.bounds, to: nil))
        let detached = NSWindow(contentRect: NSRect(origin: frame.origin, size: size),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                backing: .buffered, defer: false, screen: parent.screen)
        detached.isReleasedWhenClosed = false
        detached.tabbingMode = .disallowed
        detached.title = panel.title
        detached.contentMinSize = minimum
        detached.delegate = self
        detached.setFrameTopLeftPoint(NSPoint(x: frame.minX, y: frame.maxY))
        detached.setFrame(detached.constrainFrameRect(detached.frame, to: parent.screen), display: false)
        window = detached
        manager.didDetach(self)
        placement.overlay = false
        placement.objectWillChange.send()
        content.removeFromSuperview()
        detached.contentView = content
        hideDock?()
        bringForward()
    }

    func bringForward() {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    func requestDock() {
        guard let window else { return }
        if window.styleMask.contains(.fullScreen) {
            dockAfterFullScreen = true
            window.toggleFullScreen(nil)
            return
        }
        if let origin {
            if origin.isMiniaturized { origin.deminiaturize(nil) }
            origin.makeKeyAndOrderFront(nil)
        }
        showDock?()
    }

    private var dockAfterFullScreen = false

    func windowDidExitFullScreen(_ notification: Notification) {
        guard dockAfterFullScreen else { return }
        dockAfterFullScreen = false
        requestDock()
    }

    func dismiss() {
        if let window { window.close() }
        else { hideDock?() }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        closing.delegate = nil
        window = nil
        manager?.didCloseWindow(self)
        hideDock = nil
        showDock = nil
    }
}

/// A stable socket in the main window. SwiftUI can discard the socket on
/// detach without dismantling the plugin content that moved out of it.
@MainActor
struct PluginSidecarMount<Content: View>: NSViewRepresentable {
    let pluginID: String
    let panel: TerminalPluginSidecarPanel
    let manager: PluginSidecarHostManager
    let overlay: Bool
    let onDismiss: () -> Void
    let onDock: () -> Void
    let makeContent: (PluginSidecarPlacement) -> Content

    func makeCoordinator() -> PluginSidecarWindowController {
        manager.takeWindowForDock(pluginID: pluginID, panelID: panel.id)
            ?? PluginSidecarWindowController(pluginID: pluginID, panel: panel, manager: manager)
    }

    func makeNSView(context: Context) -> NSView {
        let socket = NSView()
        context.coordinator.mount(in: socket, hide: onDismiss, show: onDock) { placement in
            placement.overlay = overlay
            let hosting = NSHostingView(rootView: makeContent(placement))
            hosting.sizingOptions = []
            return hosting
        }
        return socket
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let placement = context.coordinator.placement
        guard !placement.isDetached, placement.overlay != overlay else { return }
        DispatchQueue.main.async { [weak placement] in
            if placement?.isDetached == false { placement?.overlay = overlay }
        }
    }
}
