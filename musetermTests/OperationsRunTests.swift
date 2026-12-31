import AppKit
import XCTest
@testable import museterm

@MainActor
private final class OpsTestTransport: OpsTransport {
    var receipts: [OpsReceipt]
    var commands: [String] = []
    var released = false
    var delay = Duration.zero

    init(_ receipts: [OpsReceipt]) { self.receipts = receipts }
    func prepare(timeout: Duration) async throws {}
    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        commands.append(command.text)
        try await Task.sleep(for: delay)
        guard !receipts.isEmpty else { throw OpsFailure.disconnected }
        return receipts.removeFirst()
    }
    func release() { released = true }
}

@MainActor
final class OperationsRunTests: XCTestCase {
    private func prompt(_ channel: PlaybookChannel, host: String = "demo", code: Int32 = 0) {
        channel.receive(.commandFinished(code))
        channel.receive(.executionContext(.init(workingDirectory: "/", user: "test",
                                                uid: 700, host: host, shell: "/bin/bash")))
    }

    private func wait(for condition: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(15)
        while !condition() {
            guard ContinuousClock.now < limit else { throw OpsFailure.timeout }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    func testEchoAndStaleCompletionCannotAdvance() throws {
        let channel = PlaybookChannel()
        let id = UUID()
        XCTAssertThrowsError(try channel.reserve())
        prompt(channel)
        try channel.reserve()
        try channel.begin(id)
        channel.acknowledge(id, success: true)
        channel.receive(.playbookStep(UUID(), 0, nil))
        prompt(channel)
        XCTAssertNil(channel.completed)
        XCTAssertEqual(channel.failure, .unverified)
    }

    func testPromptWithoutStepReceiptStopsBatch() throws {
        let channel = PlaybookChannel()
        prompt(channel)
        try channel.reserve()
        let id = UUID()
        try channel.begin(id)
        channel.acknowledge(id, success: true)
        prompt(channel)
        XCTAssertNil(channel.completed)
        XCTAssertEqual(channel.failure, .unverified)
    }

    func testOutputBeforeWriteAckWaitsForBoth() throws {
        let channel = PlaybookChannel()
        let id = UUID()
        prompt(channel)
        try channel.reserve()
        try channel.begin(id)
        channel.receive(.playbookStep(id, 17, nil))
        prompt(channel, code: 17)
        XCTAssertNil(channel.completed)
        channel.acknowledge(id, success: true)
        XCTAssertEqual(channel.completed?.code, 17)
    }

    func testIdentityChangeStopsPendingStep() throws {
        let channel = PlaybookChannel()
        let id = UUID()
        prompt(channel)
        try channel.reserve()
        try channel.begin(id)
        channel.acknowledge(id, success: true)
        channel.receive(.playbookStep(id, 0, nil))
        prompt(channel, host: "another")
        XCTAssertNil(channel.completed)
        XCTAssertEqual(channel.failure, .changed)
    }

    func testCommandRoundTripWithRealShells() throws {
        for shell in ["/bin/bash", "/bin/zsh"] {
            for (command, code) in [("v='a b'\ntest \"$v\" = 'a b'", 0), ("false", 1), ("(exit 27)", 27)] {
                let item = OpsCommand(text: command, metric: nil)
                let wire = try item.wire()
                XCTAssertFalse(wire.contains(10))
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: shell)
                process.arguments = ["-f", "-c", String(decoding: wire.dropLast(), as: UTF8.self)]
                process.standardOutput = pipe
                try process.run()
                process.waitUntilExit()
                let bytes = Array(pipe.fileHandleForReading.readDataToEndOfFile())
                let parser = TerminalShellIntegrationParser()
                let events = bytes.flatMap { parser.accept([$0][...]) }
                XCTAssertEqual(events, [.playbookStep(item.id, Int32(code), nil)])
                XCTAssertEqual(process.terminationStatus, Int32(code))
            }
        }
    }

    func testTwoTargetsRemainIndependentAndExportIsAnonymous() async throws {
        let a = SSHConnectionProfile(name: "private-A", host: "alpha.test")
        let b = SSHConnectionProfile(name: "private-B", host: "beta.test")
        let plan = OpsPlan(healthProfiles: [a, b, a])
        let first = OpsTestTransport([.init(code: 2, reading: nil)])
        let second = OpsTestTransport([89, 90, 5].map { .init(code: 0, reading: $0) })
        let run = OperationsRun()
        run.start(plan, timeout: .seconds(2)) { $0.id == a.id ? first : second }
        try await wait { !run.running }
        XCTAssertEqual(run.rows.map(\.status), [.failed(2), .review])
        XCTAssertEqual(run.rows.first?.results.map(\.status), [.failed(2), .skipped, .skipped])
        XCTAssertEqual(first.commands.count, 1)
        XCTAssertEqual(second.commands.count, 3)
        XCTAssertTrue(first.released && second.released)
        XCTAssertTrue(run.report.contains("90%"))
        XCTAssertFalse(run.report.contains("private-"))
        XCTAssertFalse(run.report.contains("alpha.test"))
    }

    func testLinuxProbeSamplesThroughShellAndParser() throws {
        let samples: [(OpsMetric, String, Int?)] = [
            (.disk, "Filesystem 1024-blocks Used Available Capacity Mounted on\n/dev/root 100 93 7 93% /", 93),
            (.inodes, "Filesystem Inodes IUsed IFree IUse% Mounted on\n/dev/root 100 20 80 20% /", 20),
            (.memory, "MemTotal: 8000 kB\nMemAvailable: 2000 kB", 75),
            (.memory, "MemTotal: 8000 kB\nMemAvailable: unknown kB", nil),
            (.memory, "MemTotal: 8000 kB", nil),
            (.disk, "header\n/dev/root 100 93 7 93% /home", nil)
        ]
        for (metric, sample, expected) in samples {
            let command = OpsCommand(text: metric.command, metric: metric)
            let input = String(decoding: try command.wire().dropLast(), as: UTF8.self)
                .replacingOccurrences(of: "LC_ALL=C command df -Pk / | ", with: "")
                .replacingOccurrences(of: "LC_ALL=C command df -Pi / | ", with: "")
                .replacingOccurrences(of: " /proc/meminfo", with: "")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-f", "-c", input]
            let stdin = Pipe(), stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            try process.run()
            try stdin.fileHandleForWriting.write(contentsOf: Data((sample + "\n").utf8))
            try stdin.fileHandleForWriting.close()
            process.waitUntilExit()
            let bytes = Array(stdout.fileHandleForReading.readDataToEndOfFile())
            let events = TerminalShellIntegrationParser().accept(bytes[...])
            XCTAssertEqual(events, [.playbookStep(command.id, expected == nil ? 1 : 0, expected)])
        }
    }

    func testMissingReadingDoesNotPass() {
        let step = OpsStepResult(receipt: .init(code: 0, reading: nil), metric: .disk)
        XCTAssertEqual(step.status, .stopped(.unverified))
    }

    func testCancelDoesNotStartQueuedTargets() async throws {
        let plan = OpsPlan(healthProfiles: (0..<7).map { SSHConnectionProfile(host: "test\($0).example") })
        let run = OperationsRun()
        var started = 0
        run.start(plan, timeout: .seconds(1)) { _ in
            started += 1
            let transport = OpsTestTransport([])
            transport.delay = .seconds(20)
            return transport
        }
        try await wait { started == OperationsRun.concurrentTargets }
        run.cancel()
        try await wait { !run.running }
        XCTAssertEqual(started, OperationsRun.concurrentTargets)
        XCTAssertTrue(run.rows.allSatisfy { $0.status == .stopped(.cancelled) })
    }

    func testRestrictedHealthOptionsAndControlInput() throws {
        XCTAssertFalse(TabOpsTransport.supportedOption("LocalCommand echo unexpected"))
        XCTAssertFalse(TabOpsTransport.supportedOption("ConnectTimeout=3\nRemoteCommand pwd"))
        XCTAssertThrowsError(try OpsCommand(text: "echo x\u{03}", metric: nil).wire())
    }

    private func profile(_ fixture: TerminalRuntimeSSHTestFixture) -> SSHConnectionProfile {
        let meta = fixture.metadata
        return SSHConnectionProfile(name: "loopback", host: "127.0.0.1", user: meta.user,
            port: meta.port, identityFiles: [meta.root + "/client"],
            extraOptions: ["BatchMode=yes", "ConnectTimeout=3", "IdentityAgent=none",
                "UserKnownHostsFile=" + meta.root + "/known_hosts", "GlobalKnownHostsFile=/dev/null",
                "StrictHostKeyChecking=yes"], connectionReuseEnabled: false)
    }

    func testRealRuntimeStopsAfterTimeoutWithoutSendingNextStep() async throws {
        let root = URL(fileURLWithPath: "/private/tmp/ops-\(UUID().uuidString.prefix(12))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") } }
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/museterm-runtime")
        let service = Process()
        service.executableURL = helper
        service.arguments = ["--root", root.path]
        let env = ["PATH": "/usr/bin:/bin", "HOME": root.path, "TMPDIR": root.path, "TERM": "xterm-256color"]
        service.environment = env
        service.standardInput = FileHandle.nullDevice
        service.standardOutput = FileHandle.nullDevice
        service.standardError = FileHandle.nullDevice
        try service.run()
        defer { if service.isRunning { service.terminate(); service.waitUntilExit() } }
        try await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("ui-capability").path) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        let tab = workspace.newTab()
        let window = NSWindow(contentRect: NSRect(x: -2000, y: -2000, width: 900, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = tab.controller.container
        tab.controller.layoutTerminalViews()
        defer { tab.terminate(); window.close() }
        var shellEnv = env
        shellEnv["PROMPT_COMMAND"] = #"printf '\033]777;MuseTerm;end=%d\a\033]777;MuseTerm;context=2f,74657374,700,64656d6f,2f62696e2f62617368\a' "$?""#
        let launch = TerminalRuntimeLaunch(executable: "/bin/bash", arguments: ["--noprofile", "--norc", "-i"],
                                           environment: shellEnv, directory: root.path)
        tab.controller.startRuntime(launch, root: root, executable: helper) { tab.markStartupCommandsFinished() }
        try await wait { tab.playbookAvailable && tab.playbookChannel.ready }
        let playbook = TerminalAutomationPlaybook(title: "Timeout", targets: [.selectedTab],
            steps: [.init(command: "true"), .init(command: "sleep 2"), .init(command: "printf NEVER_SENT")])
        let plan = try OpsPlan(playbook: playbook, profiles: [], selected: tab)
        let run = workspace.operations
        let store = SSHConnectionStore()
        run.start(plan, timeout: .seconds(1)) { target in
            try TabOpsTransport(target: target, health: false, workspace: workspace, store: store, approvedRules: "")
        }
        try await wait { !run.running }
        XCTAssertEqual(run.rows.first?.results.map(\.status), [.passed, .stopped(.timeout), .skipped])
        try await wait { tab.playbookChannel.ready }
        XCTAssertFalse(tab.isPlayingShortcut)
        XCTAssertFalse(tab.controller.visibleScreenText().contains("NEVER_SENT"))
    }

    func testTwoAuthenticatedSSHProfilesStopAtRemoteFailure() async throws {
        try await exerciseSSH(health: false)
    }

    func testTwoSSHHealthChecksReadDiskAndRejectNonLinuxInodes() async throws {
        try await exerciseSSH(health: true)
    }

    func testDroppedSSHDoesNotInterruptOtherTarget() async throws {
        try await exerciseSSH(health: false, dropFirst: true)
    }

    func testLinuxSamplesAcrossTwoRealSSHConnections() async throws {
        try await exerciseSSH(health: true, linuxSamples: true)
    }

    // The transport, shell, awk and parser are real. Only df and /proc input are synthetic.
    private func installLinuxSamples(_ fixture: TerminalRuntimeSSHTestFixture, disk: Int) throws {
        let root = URL(fileURLWithPath: fixture.metadata.root)
        let files = [
            "df": """
            #!/bin/sh
            case "$1" in
            -Pk) used=\(disk) ;;
            -Pi) used=21 ;;
            *) exit 1 ;;
            esac
            printf 'Filesystem Total Used Free Use%% Mount\\n/dev/root 100 %d %d %d%% /\\n' "$used" "$((100-used))" "$used"
            """,
            "awk": """
            #!/bin/sh
            if [ "$2" = /proc/meminfo ]; then
              printf 'MemTotal: 8000 kB\\nMemAvailable: 2000 kB\\n' | /usr/bin/awk "$1"
            else
              exec /usr/bin/awk "$@"
            fi
            """
        ]
        for (name, body) in files {
            let file = root.appendingPathComponent(name)
            try body.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let config = root.appendingPathComponent("bashrc")
        let setup = try String(contentsOf: config, encoding: .utf8)
        try (setup + "\nexport PATH=\"\(root.path):$PATH\"\n").write(to: config, atomically: true, encoding: .utf8)
    }

    func testTemplateReportOverTwoRealSSHConnections() async throws {
        try await exerciseSSH(health: true, templateSamples: true)
    }

    private func prepareTemplates(_ fixture: TerminalRuntimeSSHTestFixture, failingDocker: Bool) throws {
        let root = URL(fileURLWithPath: fixture.metadata.root)
        try OpsTemplateSamples.install(in: root, failingDocker: failingDocker)
        let config = root.appendingPathComponent("bashrc")
        let setup = try String(contentsOf: config, encoding: .utf8)
        try (setup + "\nexport PATH=\"\(root.path):/usr/bin:/bin\"\n").write(to: config, atomically: true, encoding: .utf8)
    }

    private func exerciseSSH(health: Bool, dropFirst: Bool = false, linuxSamples: Bool = false,
                             templateSamples: Bool = false) async throws {
        let first = try TerminalRuntimeSSHTestFixture(interactiveShell: true)
        defer { do { try first.stop() } catch { XCTFail("Fixture cleanup failed") } }
        let second = try TerminalRuntimeSSHTestFixture(interactiveShell: true)
        defer { do { try second.stop() } catch { XCTFail("Fixture cleanup failed") } }
        if linuxSamples {
            try installLinuxSamples(first, disk: 94)
            try installLinuxSamples(second, disk: 32)
        }
        if templateSamples {
            try prepareTemplates(first, failingDocker: true)
            try prepareTemplates(second, failingDocker: false)
        }
        var profiles = [profile(first), profile(second)]
        for index in profiles.indices { profiles[index].startupCommands = ["printf NEVER_SENT"] }
        let name = "ops-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = SSHConnectionStore(defaults: defaults)
        profiles.forEach(store.upsert)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        defer {
            for tab in workspace.tabs { tab.terminate() }
            for profile in profiles {
                let file = SSHConfigMaterializer.configFileURL(for: profile, forOperations: true)
                if FileManager.default.fileExists(atPath: file.path) {
                    do { try FileManager.default.removeItem(at: file) } catch { XCTFail("Fixture config cleanup failed") }
                }
            }
        }
        let playbook = TerminalAutomationPlaybook(title: "Isolated SSH",
            targets: profiles.map { .sshProfile($0.id) },
            steps: [.init(command: dropFirst ? "sleep 2" : "cd /"), .init(command: dropFirst ? "true" : "test \"$PWD\" = /"),
                    .init(command: "(exit 13)"), .init(command: "printf NEVER_SENT")])
        let selection = templateSamples ? OpsHealthSelection(templates: [.docker, .nginx, .load, .certificate],
            certificatePath: OpsTemplateSamples.certificate) : OpsHealthSelection()
        let plan = health ? OpsPlan(healthProfiles: profiles, selection: selection) :
            try OpsPlan(playbook: playbook, profiles: profiles, selected: nil)
        let run = workspace.operations
        run.start(plan, workspace: workspace, store: store, seconds: 7)
        if dropFirst {
            try await wait { workspace.tabs.first?.controller.visibleScreenText().contains("sleep 2") == true }
            try first.disconnect()
        }
        try await wait { !run.running }
        XCTAssertEqual(run.rows.count, 2)
        XCTAssertEqual(workspace.tabs.count, 2)
        for profile in profiles {
            XCTAssertFalse(FileManager.default.fileExists(atPath: SSHConfigMaterializer.configFileURL(for: profile).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: SSHConfigMaterializer.configFileURL(for: profile, forOperations: true).path))
        }
        if linuxSamples {
            XCTAssertEqual(run.rows.map(\.status), [.review, .passed])
            XCTAssertEqual(run.rows[0].results.map(\.reading), [94, 21, 75])
            XCTAssertEqual(run.rows[1].results.map(\.reading), [32, 21, 75])
            XCTAssertTrue(run.report.contains("94%"))
            XCTAssertFalse(run.report.contains("127.0.0.1"))
        }
        if templateSamples {
            XCTAssertEqual(run.rows.map(\.status), [.incomplete, .review])
            XCTAssertEqual(run.rows[0].results.map(\.status),
                           [.review, .review, .passed, .unavailable(.docker), .passed, .review])
            XCTAssertEqual(run.rows[1].results.map(\.reading), [150, 100, 20, 5, 2, 30])
            XCTAssertTrue(run.report.contains("150%"))
            XCTAssertTrue(run.report.contains(OpsProbeIssue.docker.label))
            XCTAssertTrue(run.report.contains(L10n.format("ops.certificate.days", 30)))
            XCTAssertFalse(run.report.contains("30%"))
            for text in [OpsTemplateSamples.certificate, "127.0.0.1", "loopback", "docker.sock", "notAfter="] {
                XCTAssertFalse(run.report.contains(text))
            }
        }
        for (row, tab) in zip(run.rows, workspace.tabs) {
            if linuxSamples || templateSamples { continue }
            if dropFirst && row.id == profiles.first?.id {
                guard case .stopped = row.status else { return XCTFail("Expected stopped host") }
                XCTAssertEqual(row.results.dropFirst().map(\.status), [.skipped, .skipped, .skipped])
                continue
            }
            if health {
                let disk = try XCTUnwrap(row.results.first?.reading)
                let expected: OpsStatus = disk >= OpsStepResult.threshold ? .review : .passed
                XCTAssertEqual(row.results.map(\.status), [expected, .failed(1), .skipped])
                continue
            }
            let channel = tab.playbookChannel
            let screen = tab.controller.visibleScreenText()
            let flags = ["__SSH_INTERACTIVE__", "_museterm_remote", "PROMPT_COMMAND", "emit_context", "esac", "syntax error", "not found", "Permission denied",
                         "Host key verification failed", "Connection refused"].filter { screen.contains($0) }
            let state = "available=\(tab.playbookAvailable), ready=\(channel.ready), identity=\(channel.identity != nil), shell=\(tab.shellName ?? "-"), observed=\(tab.executionContext.confidence), flags=\(flags)"
            XCTAssertEqual(row.results.map(\.status), [.passed, .passed, .failed(13), .skipped], state + " count=\(screen.count), prompt=\(screen.components(separatedBy: "__SSH_INTERACTIVE__").count)")
        }
        XCTAssertTrue(workspace.tabs.allSatisfy { !$0.isPlayingShortcut })
        XCTAssertFalse(workspace.tabs.contains { $0.controller.visibleScreenText().contains("NEVER_SENT") })
    }
}
