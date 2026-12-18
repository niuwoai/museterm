import Foundation
import XCTest
@testable import museterm

@MainActor
final class AppUpgradeAndPairingTests: XCTestCase {
    func testBuiltInClientPairingWritesPrivateFileAuthorizesAndRevokes() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-cli-pair-\(UUID().uuidString)", isDirectory: true)
        defer {
            TerminalToolAccess.revoke(clientID: TerminalToolAccess.builtInClientID)
            try? FileManager.default.removeItem(at: root)
        }

        let token = try TerminalToolAccess.pairBuiltInClient(at: root)
        XCTAssertEqual(token.count, 64)

        let tokenURL = TerminalToolAccess.builtInClientTokenURL(at: root)
        XCTAssertEqual(TerminalToolAccess.readPrivateToken(at: tokenURL), token)
        XCTAssertTrue(TerminalToolAccess.isPaired(clientID: TerminalToolAccess.builtInClientID))
        XCTAssertTrue(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.builtInClientID, token: token))
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.builtInClientID, token: "wrong-token"))

        // Rejects overly permissive file permissions.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tokenURL.path)
        XCTAssertNil(TerminalToolAccess.readPrivateToken(at: tokenURL))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
        XCTAssertEqual(TerminalToolAccess.readPrivateToken(at: tokenURL), token)

        TerminalToolAccess.revoke(clientID: TerminalToolAccess.builtInClientID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tokenURL.path))
        XCTAssertFalse(TerminalToolAccess.authorizes(clientID: TerminalToolAccess.builtInClientID, token: token))
    }

    func testUpgradeMonitorDetectsDiskAppReplacementAndRuntimeVersionMismatch() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-upgrade-monitor-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let appBundle = root.appendingPathComponent("MuseTerm.app", isDirectory: true)
        let macOSDir = appBundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let execURL = macOSDir.appendingPathComponent("MuseTerm")
        try Data("v1".utf8).write(to: execURL)
        let plistURL = appBundle.appendingPathComponent("Contents/Info.plist")
        try writeInfoPlist(version: "1.274.4", to: plistURL)

        let monitor = AppUpgradeStatusMonitor(
            runningVersion: "1.274.4",
            bundleURL: appBundle,
            executableURL: execURL,
            observeActivation: false
        )
        monitor.refreshDiskAppState()
        XCTAssertNil(monitor.visibleDiskAppUpdate)

        // Simulate in-place replacement of the executable and Info.plist on disk.
        let replacementURL = macOSDir.appendingPathComponent("MuseTerm.new")
        try Data("v2".utf8).write(to: replacementURL)
        _ = try FileManager.default.replaceItemAt(execURL, withItemAt: replacementURL)
        try writeInfoPlist(version: "1.274.5", to: plistURL)

        monitor.refreshDiskAppState()
        XCTAssertEqual(
            monitor.visibleDiskAppUpdate,
            .init(runningVersion: "1.274.4", diskVersion: "1.274.5")
        )
        monitor.dismissDiskAppUpdate()
        XCTAssertNil(monitor.visibleDiskAppUpdate)
        XCTAssertNotNil(monitor.diskAppUpdate)

        // Runtime version mismatch
        monitor.observeRuntimeVersion("1.274.2")
        XCTAssertEqual(
            monitor.visibleRuntimeVersionMismatch,
            .init(runtimeVersion: "1.274.2", appVersion: "1.274.4")
        )
        monitor.dismissRuntimeVersionMismatch()
        XCTAssertNil(monitor.visibleRuntimeVersionMismatch)
        XCTAssertNotNil(monitor.runtimeVersionMismatch)

        // Matching runtime version clears mismatch
        monitor.observeRuntimeVersion("1.274.4")
        XCTAssertNil(monitor.runtimeVersionMismatch)
    }

    func testCLIScriptPrefersPrivateCLIAccessTokenFile() throws {
        let script = MuseTermCLIInstaller.script
        XCTAssertTrue(script.contains("CLI_ACCESS_TOKEN_FILE"))
        XCTAssertTrue(script.contains("read_private_token_file(CLI_ACCESS_TOKEN_FILE)"))
    }

    private func writeInfoPlist(version: String, to url: URL) throws {
        let plist: [String: Any] = ["CFBundleShortVersionString": version]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
    }
}
