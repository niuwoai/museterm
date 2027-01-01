import AppKit
import XCTest
@testable import museterm

@MainActor
final class TerminalInspectionTests: XCTestCase {
    private func waitFor(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !ready() {
            guard ContinuousClock.now < deadline else { throw OpsFailure.timeout }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func testBundledInspectionWithRealRuntime() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/inspect-\(UUID().uuidString.prefix(10))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") } }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/museterm-runtime")
        let service = Process()
        service.executableURL = helper
        service.arguments = ["--root", root.path]
        var env = ["PATH": "/usr/bin:/bin", "HOME": root.path, "TMPDIR": root.path, "TERM": "xterm-256color"]
        service.environment = env
        service.standardInput = FileHandle.nullDevice
        service.standardOutput = FileHandle.nullDevice
        service.standardError = FileHandle.nullDevice
        try service.run()
        defer { if service.isRunning { service.terminate(); service.waitUntilExit() } }
        try await waitFor { FileManager.default.fileExists(atPath: root.appendingPathComponent("ui-capability").path) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        let tab = workspace.newTab()
        let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 900, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tab.controller.container
        tab.controller.layoutTerminalViews()
        defer { tab.terminate(); window.close() }
        env["PROMPT_COMMAND"] = #"printf '\033]777;MuseTerm;end=%d\a\033]777;MuseTerm;context=2f,74657374,700,64656d6f,2f62696e2f62617368\a' "$?""#
        let launch = TerminalRuntimeLaunch(executable: "/bin/bash", arguments: ["--noprofile", "--norc", "-i"],
                                           environment: env, directory: root.path)
        tab.controller.startRuntime(launch, root: root, executable: helper) { tab.markStartupCommandsFinished() }
        try await waitFor { tab.playbookAvailable && tab.playbookChannel.ready }
        let store = TerminalPluginStore(directory: root.appendingPathComponent("Plugins"),
                                        bundledDirectory: Bundle.main.resourceURL?.appendingPathComponent("BundledPlugins"))
        store.setEnabled(true, id: "@niuwoai/museterm-termbot")
        let entry = try XCTUnwrap(store.enabledSidebarEntryPanels().first { $0.panel.id == "termbot" })
        let bridge = TerminalPluginHostBridge(workspace: workspace)
        let session = TerminalPluginSidecarSession(plugin: entry.plugin, panel: entry.panel, hostBridge: bridge)
        defer { session.stop() }
        try await session.start()
        let params: [String: Any] = ["tabID": tab.id.uuidString, "runID": tab.processRunID.uuidString,
            "environment": tab.environment.rawValue, "inputRevision": tab.playbookChannel.inputRevision.uuidString,
            "automatic": true, "command": "/bin/pwd"]
        let start = try await bridge.handleRPC(method: "host.terminal.beginInspection", params: params,
                                              plugin: entry.plugin, session: session)
        XCTAssertEqual(start["status"] as? String, "watching")
        let id = try XCTUnwrap(start["id"] as? String)
        try await waitFor { tab.playbookChannel.ready && tab.playbookChannel.inputRevision.uuidString != params["inputRevision"] as? String }
        let result = try await bridge.handleRPC(method: "host.terminal.waitInspection", params: ["id": id],
                                               plugin: entry.plugin, session: session)
        XCTAssertEqual(result["status"] as? String, "completed")
        XCTAssertEqual(result["exitCode"] as? Int, 0)
        XCTAssertTrue((result["output"] as? String)?.contains(root.path) == true)
        try await waitFor { tab.playbookAvailable && tab.playbookChannel.ready }
        let stale = try await TerminalInspection.begin(params, in: workspace, tab: tab, session: session)
        XCTAssertEqual(stale["status"] as? String, "unavailable")
        var manual = params
        manual["automatic"] = false
        manual["command"] = "printf checked"
        manual["inputRevision"] = tab.playbookChannel.inputRevision.uuidString
        let denied = try await TerminalInspection.begin(manual, in: workspace, tab: tab, session: session) { _,_ in false }
        XCTAssertEqual(denied["status"] as? String, "declined")
        let approved = try await TerminalInspection.begin(manual, in: workspace, tab: tab, session: session) { _,_ in true }
        XCTAssertEqual(approved["status"] as? String, "watching")
        try await waitFor { tab.aiLease == nil && tab.runtimeInfo?.controlOwner == nil }
        XCTAssertFalse(tab.playbookChannel.ready)
        let pending = try XCTUnwrap(session.inspection)
        tab.controller.sendProcessInput(bytes: [13])
        try await waitFor { tab.playbookChannel.ready }
        let manualResult = await pending.result()
        XCTAssertEqual(manualResult["status"] as? String, "completed")
        XCTAssertEqual(manualResult["output"] as? String, "checked")
    }

    func testAutomaticCommandsAreExactAndNeverProduction() {
        XCTAssertFalse(TerminalInspectionPolicy.allows("/bin/df -h", environment: .local, rules: "regex:^df "))
        XCTAssertTrue(TerminalInspectionPolicy.sensitive("cat /tmp/.env"))
        for line in ["/bin/df -h", "/bin/pwd", "/usr/bin/head -c 4096 README.md"] {
            XCTAssertTrue(TerminalInspectionPolicy.allows(line, environment: .development, rules: ""))
            XCTAssertFalse(TerminalInspectionPolicy.allows(line, environment: .production, rules: ""))
        }
        for line in ["df -h", "/bin/df -h; pwd", "/bin/df -h\n", "/bin/df -h > out",
                     "/usr/bin/head -c 4096 .env", "/usr/bin/head -c 4096 /etc/shadow",
                     "/bin/df -h $(pwd)", "sudo /bin/df -h", "/bin/df -h | wc", "/bin/pwd\r"] {
            XCTAssertFalse(TerminalInspectionPolicy.allows(line, environment: .local, rules: ""))
        }
    }

    func testFastAndSplitShellFramesReturnOnlyTheMatchingOutput() throws {
        let text = "old\u{1b}]777;MuseTerm;start=707764\u{7}\u{1b}[32mhere\u{1b}[0m\r\n\u{1b}]777;MuseTerm;end=1\u{7}later"
        let bytes = Array(text.utf8)
        for split in 0...bytes.count {
            let capture = TerminalInspectionCapture(command: "pwd", automatic: true, shell: "zsh")
            capture.input(Array("pwd\r".utf8), fromTool: true)
            capture.receive(bytes[..<split])
            capture.receive(bytes[split...])
            XCTAssertEqual(capture.result?["output"] as? String, "here")
            XCTAssertEqual(capture.result?["exitCode"] as? Int, 1)
        }
    }

    func testManualBashWaitsForReturnAndRedactsOutput() {
        let capture = TerminalInspectionCapture(command: "pwd", automatic: false, shell: "bash")
        capture.input(Array("pwd".utf8), fromTool: true)
        capture.receive(Array("old prompt".utf8)[...])
        XCTAssertNil(capture.result)
        capture.input([13], fromTool: false)
        capture.receive(Array("password=example_test_only\n\u{1b}]777;MuseTerm;end=0\u{7}".utf8)[...])
        XCTAssertEqual(capture.result?["exitCode"] as? Int, 0)
        XCTAssertFalse((capture.result?["output"] as? String ?? "").contains("example_test_only"))
    }

    func testEditingOrInteractingCancelsCapture() {
        for extra in [[UInt8(8)], [3], [32], [13, 13]] {
            let capture = TerminalInspectionCapture(command: "pwd", automatic: false, shell: "bash")
            capture.input(Array("pwd".utf8), fromTool: true)
            capture.input(extra, fromTool: false)
            capture.receive(Array("other\u{1b}]777;MuseTerm;end=0\u{7}".utf8)[...])
            XCTAssertNil(capture.result?["output"])
            XCTAssertEqual(capture.result?["status"] as? String, "changed")
        }
    }

    func testLargeOutputRetainsHeaderAndLastRowWithinLimit() {
        let capture = TerminalInspectionCapture(command: "/bin/df -h", automatic: true, shell: "bash")
        capture.input(Array("/bin/df -h\r".utf8), fromTool: true)
        let rows = "Filesystem\nroot\n" + String(repeating: "mount\n", count: 10_000) + "last\n"
        capture.receive(Array((rows + "\u{1b}]777;MuseTerm;end=0\u{7}").utf8)[...])
        let text = capture.result?["output"] as? String ?? ""
        XCTAssertTrue(text.hasPrefix("Filesystem\nroot"))
        XCTAssertTrue(text.hasSuffix("last"))
        XCTAssertLessThanOrEqual(text.count, 6_000)
        XCTAssertEqual(capture.result?["truncated"] as? Bool, true)
    }

    func testMissingOrDifferentStartCannotClaimOutput() {
        for start in ["", "\u{1b}]777;MuseTerm;start=6c73\u{7}"] {
            let capture = TerminalInspectionCapture(command: "pwd", automatic: true, shell: "zsh")
            capture.input(Array("pwd\r".utf8), fromTool: true)
            capture.receive(Array((start + "other\u{1b}]777;MuseTerm;end=0\u{7}").utf8)[...])
            XCTAssertNil(capture.result?["output"])
        }
    }
}
