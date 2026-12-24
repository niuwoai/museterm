import AppKit
import SwiftUI

/// Centered, skin-aware floating modal container hosting a plugin `modalSurface` (e.g. onboarding guide).
/// Core enforces Escape dismissal, backdrop dismissal, and strict sandbox isolation.
struct PluginModalOverlayView: View {
    let plugin: TerminalPlugin
    let surface: TerminalPluginModalSurface
    @ObservedObject var workspace: TerminalWorkspace
    @ObservedObject var preferences: TerminalPreferences
    let onDismiss: (_ handoffToPet: Bool, _ remainingSteps: Int) -> Void

    @State private var keyMonitor: Any?

    var body: some View {
        ZStack {
            Color.black.opacity(preferences.skin.spec.isDark ? 0.44 : 0.22)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    onDismiss(true, 0)
                }

            PluginModalWebViewContainer(
                plugin: plugin,
                surface: surface,
                workspace: workspace,
                preferences: preferences
            )
            .frame(width: surface.width, height: surface.height)
            .background(
                VisualEffectBackdrop(
                    material: preferences.skin.spec.isDark ? .hudWindow : .popover,
                    blendingMode: .withinWindow,
                    state: .active
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(preferences.skin.hairline.opacity(0.85), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(preferences.skin.spec.isDark ? 0.55 : 0.20), radius: 28, x: 0, y: 14)
        }
        .onAppear {
            installEscapeMonitor()
        }
        .onDisappear {
            removeEscapeMonitor()
        }
    }

    private func installEscapeMonitor() {
        removeEscapeMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 53, mods.isEmpty {
                onDismiss(true, 0)
                return nil
            }
            return event
        }
    }

    private func removeEscapeMonitor() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
    }
}

private struct PluginModalWebViewContainer: NSViewRepresentable {
    let plugin: TerminalPlugin
    let surface: TerminalPluginModalSurface
    let workspace: TerminalWorkspace
    let preferences: TerminalPreferences

    func makeCoordinator() -> PluginSurfaceWebCoordinator {
        let bridge = TerminalPluginHostBridge(workspace: workspace, preferences: preferences)
        return PluginSurfaceWebCoordinator(
            plugin: plugin,
            surfaceID: surface.id,
            surfaceKind: "modal",
            hostBridge: bridge
        )
    }

    func makeNSView(context: Context) -> PluginHitTestWebView {
        let htmlURL = plugin.directory.appendingPathComponent(surface.webEntry)
        return context.coordinator.makeWebView(
            htmlURL: htmlURL,
            skin: preferences.skin,
            hitTestRegionsEnabled: false
        )
    }

    func updateNSView(_ nsView: PluginHitTestWebView, context: Context) {}

    static func dismantleNSView(_ nsView: PluginHitTestWebView, coordinator: PluginSurfaceWebCoordinator) {
        coordinator.teardown()
    }
}
