import XCTest
@testable import museterm

@MainActor
final class MuseTermCLIInstallerTests: XCTestCase {
    private var root: URL!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-cli-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private var url: URL { root.appendingPathComponent("museterm") }

    func testScriptExposesVersionCommandAndEmbedsAppVersion() {
        XCTAssertTrue(MuseTermCLIInstaller.script.contains("VERSION = \"\(AppVersion.value)\""))
        XCTAssertTrue(MuseTermCLIInstaller.script.contains(
            "when \"--version\", \"-v\", \"version\" then puts VERSION"
        ))
        XCTAssertTrue(MuseTermCLIInstaller.script.contains("museterm --version"))
    }

    func testStatusIsMissingWithoutAFile() {
        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .missing)
        XCTAssertNil(MuseTermCLIInstaller.installedVersion(at: url))
        XCTAssertFalse(MuseTermCLIInstaller.isInstalled(at: url))
        XCTAssertFalse(MuseTermCLIInstaller.isUpdateAvailable(at: url))
    }

    func testInstallWritesCurrentExecutableScript() throws {
        try MuseTermCLIInstaller.install(at: url)

        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), MuseTermCLIInstaller.script)
        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .current(version: AppVersion.value))
        XCTAssertEqual(MuseTermCLIInstaller.installedVersion(at: url), AppVersion.value)
        XCTAssertFalse(MuseTermCLIInstaller.isUpdateAvailable(at: url))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o755)
    }

    func testOutdatedScriptIsReportedAndUpdated() throws {
        let outdated = MuseTermCLIInstaller.script.replacingOccurrences(
            of: "VERSION = \"\(AppVersion.value)\"",
            with: "VERSION = \"0.0.1\""
        )
        try Data(outdated.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .updateAvailable(version: "0.0.1"))
        XCTAssertEqual(MuseTermCLIInstaller.installedVersion(at: url), "0.0.1")

        try MuseTermCLIInstaller.install(at: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .current(version: AppVersion.value))
    }

    func testNonExecutableScriptNeedsRepair() throws {
        try Data(MuseTermCLIInstaller.script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .updateAvailable(version: AppVersion.value))

        try MuseTermCLIInstaller.install(at: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .current(version: AppVersion.value))
    }

    func testForeignFileRequiresExplicitOverwrite() throws {
        try Data("#!/bin/sh\necho other\n".utf8).write(to: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .foreign)
        XCTAssertEqual(MuseTermCLIInstaller.installedFileState(at: url), .foreign)
        XCTAssertFalse(MuseTermCLIInstaller.isUpdateAvailable(at: url))

        // The install primitive replaces the file; Settings gates this behind a confirmation.
        try MuseTermCLIInstaller.install(at: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .current(version: AppVersion.value))
    }

    func testUnreadableFileIsForeign() throws {
        try Data([0xFF, 0xFE, 0x00, 0x01]).write(to: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .foreign)
    }

    func testSymlinkIsForeignEvenWhenTargetIsOurScript() throws {
        let target = root.appendingPathComponent("real-script")
        try Data(MuseTermCLIInstaller.script.utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .foreign)
    }

    func testDanglingSymlinkIsForeign() throws {
        let missing = root.appendingPathComponent("missing-target")
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: missing)

        XCTAssertEqual(MuseTermCLIInstaller.installedFileState(at: url), .foreign)
        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .foreign)
    }

    func testDirectoryAtInstallPathIsRejected() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .directory)
        XCTAssertThrowsError(try MuseTermCLIInstaller.install(at: url))
    }

    func testMissingDirectoryIsCreated() throws {
        let nested = root.appendingPathComponent("a/b/museterm")

        try MuseTermCLIInstaller.install(at: nested)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: nested), .current(version: AppVersion.value))
        let mode = try FileManager.default.attributesOfItem(
            atPath: nested.deletingLastPathComponent().path
        )[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o755)
    }

    func testLoginShellNameComesFromTheUserAccount() {
        XCTAssertFalse(UserLoginShell.name.isEmpty)
        XCTAssertEqual(
            URL(fileURLWithPath: UserLoginShell.path).lastPathComponent,
            UserLoginShell.name
        )
    }

    func testInstalledScriptPrintsItsVersion() throws {
        try MuseTermCLIInstaller.install(at: url)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [url.path, "--version"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()

        try process.run()
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(text.trimmingCharacters(in: .whitespacesAndNewlines), AppVersion.value)
    }

    func testEmbeddedVersionParsesOnlyTheVersionLine() {
        XCTAssertEqual(MuseTermCLIInstaller.embeddedVersion(in: "VERSION = \"1.2.3\"\n"), "1.2.3")
        XCTAssertNil(MuseTermCLIInstaller.embeddedVersion(in: "VERSION = \"\"\n"))
        XCTAssertNil(MuseTermCLIInstaller.embeddedVersion(in: "# VERSION = \"1.2.3\"\n"))
    }

    func testVersionComparisonHandlesReleaseCandidates() {
        XCTAssertEqual(
            MuseTermCLIInstaller.compareVersions("1.274.0-rc6", "1.274.0-rc7"),
            .orderedAscending
        )
        XCTAssertEqual(
            MuseTermCLIInstaller.compareVersions("1.274.0-rc10", "1.274.0-rc9"),
            .orderedDescending
        )
        XCTAssertEqual(
            MuseTermCLIInstaller.compareVersions("1.274.0", "1.274.0-rc9"),
            .orderedDescending
        )
        XCTAssertEqual(
            MuseTermCLIInstaller.compareVersions("1.275.0-rc1", "1.274.0"),
            .orderedDescending
        )
        XCTAssertEqual(
            MuseTermCLIInstaller.compareVersions("1.274.0-rc7", "1.274.0-rc7"),
            .orderedSame
        )
        XCTAssertNil(MuseTermCLIInstaller.compareVersions("not-a-version", "1.274.0"))
    }

    func testNewerInstalledScriptIsNotOfferedAsAnUpdate() throws {
        let newer = MuseTermCLIInstaller.script.replacingOccurrences(
            of: "VERSION = \"\(AppVersion.value)\"",
            with: "VERSION = \"1.275.0-rc1\""
        )
        try Data(newer.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .newerInstalled(version: "1.275.0-rc1"))
        XCTAssertFalse(MuseTermCLIInstaller.isUpdateAvailable(at: url))
    }

    func testSameVersionWithModifiedScriptNeedsReinstall() throws {
        let modified = MuseTermCLIInstaller.script.replacingOccurrences(
            of: "# Installed by MuseTerm. Safe to replace on app updates.",
            with: "# Edited by the user."
        )
        try Data(modified.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .updateAvailable(version: AppVersion.value))
        XCTAssertTrue(MuseTermCLIInstaller.isUpdateAvailable(at: url))
    }

    func testFailedInstallKeepsThePreviousExecutable() throws {
        let previous = MuseTermCLIInstaller.script.replacingOccurrences(
            of: "VERSION = \"\(AppVersion.value)\"",
            with: "VERSION = \"0.0.1\""
        )
        try Data(previous.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path) }

        XCTAssertThrowsError(try MuseTermCLIInstaller.install(at: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), previous)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: url.path))
        XCTAssertEqual(MuseTermCLIInstaller.installedVersion(at: url), "0.0.1")
    }

    func testInstallReplacesASymlinkWithARegularFile() throws {
        let target = root.appendingPathComponent("real-script")
        try Data(MuseTermCLIInstaller.script.utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)

        try MuseTermCLIInstaller.install(at: url)

        XCTAssertEqual(MuseTermCLIInstaller.status(at: url), .current(version: AppVersion.value))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeRegular)
    }
}
