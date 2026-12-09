import AppKit
import SwiftUI

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

enum TerminalWindowCloseState {
    static var isAppTerminating = false
}

/// 弱引用记录「主终端窗口 -> 工作区」映射，供菜单命令在 @FocusedValue 滞后或失效时也能精确区分
/// 主终端窗口与次级窗口（设置、关于、预览、悬浮窗等）。
final class TerminalMainWindowRegistry {
    static let shared = TerminalMainWindowRegistry()

    private let workspacesByWindow = NSMapTable<NSWindow, TerminalWorkspace>.weakToWeakObjects()

    func register(window: NSWindow, workspace: TerminalWorkspace) {
        workspacesByWindow.setObject(workspace, forKey: window)
    }

    func unregister(window: NSWindow) {
        workspacesByWindow.removeObject(forKey: window)
    }

    func workspace(for window: NSWindow?) -> TerminalWorkspace? {
        guard let window else { return nil }
        return workspacesByWindow.object(forKey: window)
    }
}

final class TerminalWindowCloseCoordinator: NSObject, NSWindowDelegate {
    private weak var workspace: TerminalWorkspace?
    private weak var configuredWindow: NSWindow?
    private weak var forwardedDelegate: NSWindowDelegate?
    private var delegateObservation: NSKeyValueObservation?
    private var isWindowClosing = false
    private var isReassigningDelegate = false

    func bind(workspace: TerminalWorkspace) {
        self.workspace = workspace
        workspace.onAllTabsClosed = { [weak self] in
            self?.closeWindowAfterLastTabClosed()
        }
        if let configuredWindow {
            TerminalMainWindowRegistry.shared.register(window: configuredWindow, workspace: workspace)
        }
    }

    // 最后一个标签关闭后关掉宿主窗口；App 配置了 last-window-closed 即退出，
    // 因此关闭最后一个窗口等价于退出 App，多窗口时只影响当前窗口。
    private func closeWindowAfterLastTabClosed() {
        guard let window = configuredWindow else {
            NSApp.terminate(nil)
            return
        }
        // 关闭请求可能来自 windowShouldClose 委托内部，异步执行避免重入。
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            guard self.workspace?.tabs.isEmpty ?? true else { return }
            self.isWindowClosing = true
            window.close()
        }
    }

    func configure(window: NSWindow?) {
        guard let window else { return }
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.tabbingMode = .disallowed
        isWindowClosing = false

        if configuredWindow !== window {
            detachFromConfiguredWindow()
            configuredWindow = window
            observeDelegate(of: window)
        }
        if let workspace {
            TerminalMainWindowRegistry.shared.register(window: window, workspace: workspace)
        }
        installDelegateIfNeeded(on: window)
    }

    private func observeDelegate(of window: NSWindow) {
        delegateObservation?.invalidate()
        delegateObservation = window.observe(\.delegate, options: [.new]) { [weak self, weak window] _, _ in
            guard let self, let window, !self.isWindowClosing, !self.isReassigningDelegate else { return }
            self.installDelegateIfNeeded(on: window)
        }
    }

    private func installDelegateIfNeeded(on window: NSWindow) {
        guard window.delegate !== self else { return }
        if let existing = window.delegate, existing !== self {
            forwardedDelegate = existing
        }
        isReassigningDelegate = true
        window.delegate = self
        isReassigningDelegate = false
    }

    private func detachFromConfiguredWindow() {
        delegateObservation?.invalidate()
        delegateObservation = nil
        if let configuredWindow {
            if configuredWindow.delegate === self {
                isReassigningDelegate = true
                configuredWindow.delegate = forwardedDelegate
                isReassigningDelegate = false
            }
            TerminalMainWindowRegistry.shared.unregister(window: configuredWindow)
        }
        configuredWindow = nil
        forwardedDelegate = nil
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if super.responds(to: aSelector) { return true }
        if let forwardedDelegate, forwardedDelegate !== self {
            return forwardedDelegate.responds(to: aSelector)
        }
        return false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if super.responds(to: aSelector) { return self }
        if let forwardedDelegate, forwardedDelegate !== self, forwardedDelegate.responds(to: aSelector) {
            return forwardedDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        let shouldClose = handleWindowCloseRequest(eventTimestamp: NSApp.currentEvent?.timestamp)
        guard shouldClose else { return false }
        if let forwardedResult = forwardedDelegate?.windowShouldClose?(sender) {
            return forwardedResult
        }
        return true
    }

    @discardableResult
    func handleWindowCloseRequest(eventTimestamp: TimeInterval? = nil) -> Bool {
        guard !TerminalWindowCloseState.isAppTerminating else { return true }
        guard let workspace, !workspace.tabs.isEmpty else { return true }

        _ = workspace.closeSelectedTabFromShortcut(eventTimestamp: eventTimestamp)
        return false
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === configuredWindow else { return }
        isWindowClosing = true
        let originalDelegate = forwardedDelegate
        detachFromConfiguredWindow()
        originalDelegate?.windowWillClose?(notification)
    }

    deinit {
        detachFromConfiguredWindow()
    }
}

private final class WindowConfiguringNSView: NSView {
    var onWindowChange: ((NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}

struct WindowConfigurator: NSViewRepresentable {
    @ObservedObject var workspace: TerminalWorkspace

    func makeCoordinator() -> TerminalWindowCloseCoordinator {
        let coordinator = TerminalWindowCloseCoordinator()
        coordinator.bind(workspace: workspace)
        return coordinator
    }

    func makeNSView(context: Context) -> NSView {
        let view = WindowConfiguringNSView()
        let coordinator = context.coordinator
        coordinator.bind(workspace: workspace)
        view.onWindowChange = { [weak coordinator] window in
            coordinator?.configure(window: window)
        }
        DispatchQueue.main.async {
            coordinator.configure(window: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.bind(workspace: workspace)
        if let configuringView = nsView as? WindowConfiguringNSView {
            configuringView.onWindowChange = { [weak coordinator] window in
                coordinator?.configure(window: window)
            }
        }
        coordinator.configure(window: nsView.window)
        DispatchQueue.main.async {
            coordinator.configure(window: nsView.window)
        }
    }
}
