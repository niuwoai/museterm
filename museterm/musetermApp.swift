//
//  musetermApp.swift
//  museterm
//
//  Created by rocky on 2026/6/30.
//

import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIconManager.apply(TerminalPreferences.savedAppIcon(from: .standard))
        ProductUsage.shared.start()
        SomeIMUpdateController.shared.start()
        PerformanceWatchdog.shared.start(isActive: NSApp.isActive)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            MobileLANGatewayManager.shared.restoreAccessAfterLaunch()
        }
        // Opt-in HTTP transport: restore the user's saved choice on launch.
        Task { @MainActor in
            if MCPHTTPManager.shared.isEnabled { await MCPHTTPManager.shared.start() }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        ProductUsage.shared.record(.active)
        PerformanceWatchdog.shared.setActive(true)
    }

    func applicationDidResignActive(_ notification: Notification) {
        PerformanceWatchdog.shared.setActive(false)
    }

    // 移动端接入启用时，即使没有窗口也留在后台；用户仍可用 Cmd+Q 退出。
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !MobileLANGatewayManager.shared.accessRequested
    }

    // 移动端接入隐藏主窗口后，从 Dock 重新打开时优先恢复原窗口，避免额外生成第二个工作区窗口。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard !flag else { return true }
        return !TerminalMainWindowRegistry.shared.reopenHiddenWindowIfNeeded()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do { try TerminalRuntimeWorkspaceLifecycle.shared.prepareForExit() }
        catch {
            let alert = NSAlert()
            alert.messageText = L10n.string("runtime.workspace.save_failed")
            alert.informativeText = L10n.string("runtime.workspace.exit_cancelled")
            alert.runModal()
            return .terminateCancel
        }
        TerminalWindowCloseState.isAppTerminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        OpsAutomation.shared.stop()
        PerformanceWatchdog.shared.stop()
        PluginDesktopPetManager.shared.shutdown()
        // Closing the mobile-access gateway invalidates every temporary pairing
        // before the process exits.
        MobileLANGatewayManager.shared.shutdown()
        // Closing a floating window during teardown must still detach its PTY.
        TerminalWindowCloseState.isAppTerminating = true
    }
}

@main
enum MuseTermEntry {
    @MainActor static func main() {
        guard CommandLine.arguments.dropFirst().contains(OpsBackground.argument) else {
            musetermApp.main()
            return
        }
        OpsBackground.execute()
    }
}

struct musetermApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var preferences: TerminalPreferences

    init() {
        ProductUsage.shared.inspectBeforeLaunch()
        let preferences = TerminalPreferences()
        #if DEBUG
        TerminalToolAccessTestFixture.configure(preferences)
        #endif
        _preferences = StateObject(wrappedValue: preferences)
        PerformanceWatchdog.shared.observe(preferences)
    }

    var body: some Scene {
        WindowGroup {
            ContentView(preferences: preferences)
        }
        // 隐藏标题文字由 WindowConfigurator 负责，保留系统标题栏的鼠标行为。
        .windowStyle(.titleBar)
        .commands {
            SomeIMUpdateCommands()

            TerminalCommands(preferences: preferences)

            CommandGroup(replacing: .appInfo) {
                Button(L10n.string("menu.about")) {
                    AboutWindowOpener.open(preferences: preferences)
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button(L10n.string("menu.settings")) {
                    SettingsWindowOpener.open(preferences: preferences)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}
