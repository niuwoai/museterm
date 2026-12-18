import AppKit
import Combine
import Darwin
import Foundation

/// Tracks two distinct upgrade mismatches so the user understands what changed without losing
/// running terminal processes:
/// 1. `diskAppUpdate`: The `.app` bundle on disk was replaced while this UI process is still running.
///    Relaunching the UI keeps managed runtime terminals alive and restores macOS Keychain/TCC trust.
/// 2. `runtimeVersionMismatch`: The persistent `museterm-runtime` daemon is still running an older
///    version than the App UI. Upgrading the App intentionally avoids killing the runtime so live
///    terminals stay intact; CLI write pairing is unaffected.
@MainActor
final class AppUpgradeStatusMonitor: ObservableObject {
    static let shared = AppUpgradeStatusMonitor()

    struct FileIdentity: Equatable, Sendable {
        let device: dev_t
        let inode: UInt64
    }

    struct DiskAppUpdate: Equatable, Sendable {
        let runningVersion: String
        let diskVersion: String
    }

    struct RuntimeVersionMismatch: Equatable, Sendable {
        let runtimeVersion: String
        let appVersion: String
    }

    @Published private(set) var diskAppUpdate: DiskAppUpdate?
    @Published private(set) var runtimeVersionMismatch: RuntimeVersionMismatch?
    @Published private(set) var observedRuntimeVersion: String?

    private let runningVersion: String
    private let initialExecutableIdentity: FileIdentity?
    private let bundleURL: URL?
    private let executableURL: URL?
    private var dismissedDiskKey: String?
    private var dismissedRuntimeKey: String?
    private var activationObserver: NSObjectProtocol?

    init(
        runningVersion: String = AppVersion.value,
        bundleURL: URL? = Bundle.main.bundleURL,
        executableURL: URL? = Bundle.main.executableURL,
        observeActivation: Bool = true
    ) {
        self.runningVersion = runningVersion
        self.bundleURL = bundleURL
        self.executableURL = executableURL
        self.initialExecutableIdentity = executableURL.flatMap(Self.fileIdentity(at:))
        if observeActivation,
           ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            activationObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshDiskAppState()
                }
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    var visibleDiskAppUpdate: DiskAppUpdate? {
        guard let update = diskAppUpdate else { return nil }
        let key = "\(update.runningVersion)->\(update.diskVersion)"
        return dismissedDiskKey == key ? nil : update
    }

    var visibleRuntimeVersionMismatch: RuntimeVersionMismatch? {
        guard let mismatch = runtimeVersionMismatch else { return nil }
        let key = "\(mismatch.runtimeVersion)->\(mismatch.appVersion)"
        return dismissedRuntimeKey == key ? nil : mismatch
    }

    func dismissDiskAppUpdate() {
        guard let update = diskAppUpdate else { return }
        dismissedDiskKey = "\(update.runningVersion)->\(update.diskVersion)"
        objectWillChange.send()
    }

    func dismissRuntimeVersionMismatch() {
        guard let mismatch = runtimeVersionMismatch else { return }
        dismissedRuntimeKey = "\(mismatch.runtimeVersion)->\(mismatch.appVersion)"
        objectWillChange.send()
    }

    func refreshDiskAppState() {
        guard let executableURL, let initialExecutableIdentity else { return }
        let currentIdentity = Self.fileIdentity(at: executableURL)
        let diskVersion = bundleURL.flatMap(Self.readBundleShortVersion(at:))
        evaluateDiskAppState(
            currentIdentity: currentIdentity,
            diskVersion: diskVersion
        )
    }

    func evaluateDiskAppState(currentIdentity: FileIdentity?, diskVersion: String?) {
        let executableChanged = initialExecutableIdentity != nil
            && currentIdentity != nil
            && currentIdentity != initialExecutableIdentity
        let versionChanged = diskVersion.map { !$0.isEmpty && $0 != runningVersion } ?? false
        if executableChanged || versionChanged {
            let effectiveDiskVersion = (diskVersion?.isEmpty == false ? diskVersion : nil) ?? runningVersion
            let next = DiskAppUpdate(runningVersion: runningVersion, diskVersion: effectiveDiskVersion)
            if diskAppUpdate != next {
                diskAppUpdate = next
            }
        } else if diskAppUpdate != nil {
            diskAppUpdate = nil
        }
    }

    nonisolated static func reportRuntimeVersion(_ version: String) {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { @MainActor in
            shared.observeRuntimeVersion(trimmed)
        }
    }

    func observeRuntimeVersion(_ version: String) {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if observedRuntimeVersion != trimmed {
            observedRuntimeVersion = trimmed
        }
        if trimmed != runningVersion {
            let next = RuntimeVersionMismatch(runtimeVersion: trimmed, appVersion: runningVersion)
            if runtimeVersionMismatch != next {
                runtimeVersionMismatch = next
            }
        } else if runtimeVersionMismatch != nil {
            runtimeVersionMismatch = nil
        }
    }

    /// Gracefully terminates this UI process (detaching runtime viewers via `applicationShouldTerminate`
    /// without killing managed terminal processes) and relaunches the updated `.app` on disk.
    func relaunchAppPreservingRuntime() {
        guard let bundlePath = bundleURL?.path, !bundlePath.isEmpty else { return }
        let pid = ProcessInfo.processInfo.processIdentifier
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = [
            "-c",
            "pid=\"$1\"; app=\"$2\"; i=0; while kill -0 \"$pid\" 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; [ $i -lt 50 ] && /usr/bin/open \"$app\"",
            "--",
            String(pid),
            bundlePath,
        ]
        launcher.standardInput = FileHandle.nullDevice
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        do {
            try launcher.run()
            NSApp.terminate(nil)
        } catch {
            NSLog("MuseTerm relaunch helper failed: %@", error.localizedDescription)
        }
    }

    nonisolated static func fileIdentity(at url: URL) -> FileIdentity? {
        var info = Darwin.stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileIdentity(device: info.st_dev, inode: info.st_ino)
    }

    nonisolated static func readBundleShortVersion(at bundleURL: URL) -> String? {
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["CFBundleShortVersionString"] as? String else {
            return nil
        }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
