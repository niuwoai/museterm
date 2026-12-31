import Foundation
import Darwin
import ServiceManagement
import UserNotifications

// Both processes take the same lifetime lock before reading either archive.
// CLOEXEC keeps a child SSH process from inheriting ownership after a crash.
nonisolated final class OpsLease {
    private let fd: Int32

    init?(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let descriptor = open(directory.appendingPathComponent("scheduler.lock").path,
                              O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw OpsFailure.invalid }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            close(descriptor)
            if busy { return nil }
            throw OpsFailure.invalid
        }
        fd = descriptor
    }

    deinit { close(fd) }
}

enum OpsBackground {
    static let argument = "--ops-inspections"
    static let plist = "im.some.museterm.inspections.plist"
    static var service: SMAppService { .agent(plistName: plist) }
    private static var lease: OpsLease?

    static func claim() throws -> Bool {
        if lease == nil { lease = try OpsLease(directory: MuseTermLegacyCompatibility.directory("Ops")) }
        return lease != nil
    }

    static func execute() {
        // Enter before SwiftUI/AppDelegate initialization. No workspaces, model,
        // local servers, updater, or permission dialogs in this process.
        guard service.status == .enabled else { return }
        do { guard try claim() else { return } } catch { exit(EXIT_FAILURE) }
        Task { @MainActor in
            let automation = OpsAutomation.shared
            automation.deliver = { notice in
                guard UserDefaults.standard.object(forKey: TerminalPreferences.Keys.notificationsEnabled) as? Bool ?? true
                else { return }
                automation.enqueue { await systemNotice(notice) }
            }
            await automation.backgroundPass()
            exit(automation.error == nil ? EXIT_SUCCESS : EXIT_FAILURE)
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in }
        withExtendedLifetime(timer) { RunLoop.main.run() }
    }

    private static func systemNotice(_ notice: OpsNotice) async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = L10n.string("ops.alert.title")
        content.body = notice.message
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: "ops-\(notice.id)", content: content, trigger: nil))
        } catch { NSLog("MuseTerm: inspection notification unavailable") }
    }
}

extension OpsAutomation {
    func setBackground(_ enabled: Bool) throws {
        let service = OpsBackground.service
        var next = state
        next.background = enabled
        next.lastWake = nil
        // Disable locally first, including when macOS rejects deregistration.
        if !enabled {
            guard persist(next) else { throw OpsFailure.invalid }
            if [.enabled, .requiresApproval].contains(service.status) { try service.unregister() }
            return
        }
        if service.status != .enabled && service.status != .requiresApproval { try service.register() }
        guard [.enabled, .requiresApproval].contains(service.status), persist(next) else { throw OpsFailure.invalid }
    }

    func backgroundPass(now: () -> Date = Date.init) async {
        guard state.background == true, error == nil, !waiting else { return }
        await run.history.flush()
        var next = state
        next.lastWake = now()
        guard persist(next) else { return }
        rules = { UserDefaults.standard.string(forKey: TerminalPreferences.Keys.customDangerousCommandRules) ?? "" }
        // Only drain the slots already due when this process woke up.
        let cutoff = now()
        repeat {
            poll(at: now())
            while run.running {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { run.cancel(); return }
            }
            await run.history.flush()
        } while error == nil && state.schedules.contains { $0.enabled && ($0.nextRun ?? .distantFuture) <= cutoff }
        await drain()
    }
}
