import AppKit
import SwiftUI
import XCTest
@testable import museterm

// Executables installed exclusively in the temporary, test-owned fixture.
// No live daemon, host processes, clock or credentials are needed.
enum OpsTemplateSamples {
    static let certificate = "/etc/ssl/cert.pem"

    static func install(in root: URL, failingDocker: Bool = false) throws {
        let files = [
            "getconf": #"""
            #!/bin/sh
            [ "$1" = _NPROCESSORS_ONLN ] || exit 1
            printf '%s\n' 4
            """#,
            "awk": #"""
            #!/bin/sh
            if [ "$4" = /proc/loadavg ]; then
              printf '%s\n' '6.00 4.00 0.80 1/17 200' | /usr/bin/awk "$1" "$2" "$3"
            else
              exec /usr/bin/awk "$@"
            fi
            """#,
            "docker": failingDocker ? "#!/bin/sh\nexit 1\n" : #"""
            #!/bin/sh
            [ "$1" = --host ] && [ "$2" = unix:///var/run/docker.sock ] && [ "$3" = ps ] || exit 1
            [ -z "$DOCKER_CONTEXT$DOCKER_HOST" ] || exit 1
            case "$OPS_SAMPLE" in
              empty) exit 0 ;;
              malformed) printf '%s\n' 'unknown' ;;
              normal) printf '%s\n' 'running|Up 2 hours (healthy)' 'exited|Exited (0) 1 hour ago' ;;
              *) printf '%s\n' 'running|Up 1 hour (unhealthy)' 'paused|Up 1 hour (Paused)' 'restarting|Restarting (2)' 'exited|Exited (1) 4 days ago' 'dead|Dead' ;;
            esac
            """#,
            "ps": #"""
            #!/bin/sh
            [ "$OPS_SAMPLE" = "missing" ] && exit 1
            printf '%s\n' 'init S init' 'nginx Ss nginx: master process' 'nginx T nginx: worker process' 'nginx Z nginx: worker process' 'nginx S nginx: worker process is shutting down'
            [ "$OPS_SAMPLE" = "none" ] && exit 0
            printf '%s\n' 'nginx S nginx: worker process' 'nginx R nginx: worker process'
            """#,
            "date": #"""
            #!/bin/sh
            if [ "$2" = "-d" ]; then
              [ -n "$3" ] && [ "$4" = "+%s" ] || exit 1
              printf '%s\n' 9000000
            else
              case "$OPS_SAMPLE" in
                expired) printf '%s\n' 9000001 ;;
                soon) printf '%s\n' 8999999 ;;
                later) printf '%s\n' 6407999 ;;
                *) printf '%s\n' 6408000 ;;
              esac
            fi
            """#
        ]
        for (name, script) in files {
            let file = root.appendingPathComponent(name)
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
    }
}

@MainActor
final class OpsHealthTemplateTests: XCTestCase {
    private func fixture(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ops-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") } }
        try OpsTemplateSamples.install(in: root)
        try body(root)
    }

    private func probe(_ metric: OpsMetric, at root: URL, sample: String = "", shell: String = "/bin/bash") throws -> OpsStepResult {
        let command = OpsCommand(text: metric.command, metric: metric)
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-f", "-c", String(decoding: try command.wire().dropLast(), as: UTF8.self)]
        process.environment = ["PATH": "\(root.path):/usr/bin:/bin", "OPS_SAMPLE": sample, "HOME": root.path,
                               "DOCKER_HOST": "unused", "DOCKER_CONTEXT": "unused"]
        process.standardOutput = output
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        let bytes = Array(output.fileHandleForReading.readDataToEndOfFile())
        let events = TerminalShellIntegrationParser().accept(bytes[...])
        guard events.count == 1, case .playbookStep(let id, let code, let value) = events[0] else {
            throw OpsFailure.unverified
        }
        XCTAssertEqual(id, command.id)
        XCTAssertEqual(code, process.terminationStatus)
        return OpsStepResult(receipt: .init(code: code, reading: value), metric: metric)
    }

    func testSelectionPreservesDefaultsAndRequiresValidInput() throws {
        XCTAssertEqual(OpsHealthSelection().metrics, [.disk, .inodes, .memory])
        XCTAssertTrue(OpsHealthSelection(templates: []).metrics.isEmpty)
        for path in ["", "relative.pem", "/a/../a.crt", "/a';id;.crt", "/a\nb.pem", "/etc/privkey.pem",
                     "/etc/tls.key", "/etc/$(id).pem", "/etc/tls*.pem", "/etc/fullchain.pem\n"] {
            let selection = OpsHealthSelection(templates: [.resources, .certificate], certificatePath: path)
            XCTAssertNotNil(selection.error)
            XCTAssertTrue(selection.metrics.isEmpty)
        }
        let path = "/etc/letsencrypt/live/test.example/fullchain.pem"
        let metric = OpsMetric.certificate(try XCTUnwrap(OpsCertificateFile(path)))
        XCTAssertTrue(metric.command.contains(path))
        XCTAssertThrowsError(try OpsCommand(text: metric.command + "; true", metric: metric).wire())
    }

    func testLinuxLoadAcrossCPUsAndStrictPercentageBoundary() throws {
        try fixture { root in
            for shell in ["/bin/bash", "/bin/zsh"] {
                let values = try OpsLoadWindow.allCases.map { try probe(.load($0), at: root, shell: shell) }
                XCTAssertEqual(values.map(\.reading), [150, 100, 20])
                XCTAssertEqual(values.map(\.status), [.review, .review, .passed])
            }
        }
        XCTAssertEqual(OpsMetric.memory.status(for: 101), .stopped(.unverified))
        XCTAssertEqual(OpsMetric.load(.one).status(for: 99), .passed)
    }

    func testDockerHealthAndExitClassification() throws {
        try fixture { root in
            for shell in ["/bin/bash", "/bin/zsh"] {
                XCTAssertEqual(try probe(.docker, at: root, shell: shell).reading, 5)
                XCTAssertEqual(try probe(.docker, at: root, sample: "normal", shell: shell).status, .passed)
                XCTAssertEqual(try probe(.docker, at: root, sample: "empty", shell: shell).status, .noRunningContainers)
                XCTAssertEqual(try probe(.docker, at: root, sample: "malformed", shell: shell).status, .failed(1))
            }
        }
    }

    func testNginxExcludesMasterZombiesAndDrainingWorkers() throws {
        try fixture { root in
            XCTAssertEqual(try probe(.nginx, at: root).reading, 2)
            XCTAssertEqual(try probe(.nginx, at: root, sample: "none").status, .review)
            XCTAssertEqual(try probe(.nginx, at: root, sample: "missing").status, .failed(1))
        }
    }

    func testRealOpenSSLWithSyntheticClock() throws {
        let metric = OpsMetric.certificate(try XCTUnwrap(OpsCertificateFile(OpsTemplateSamples.certificate)))
        try fixture { root in
            for shell in ["/bin/bash", "/bin/zsh"] {
                let expiry = try probe(metric, at: root, shell: shell)
                XCTAssertEqual(expiry.reading, 30)
                XCTAssertEqual(expiry.status, .review)
                XCTAssertEqual(try probe(metric, at: root, sample: "expired", shell: shell).reading, 0)
                XCTAssertEqual(try probe(metric, at: root, sample: "soon", shell: shell).reading, 1)
                XCTAssertEqual(try probe(metric, at: root, sample: "later", shell: shell).status, .passed)
            }
            let malformed = root.appendingPathComponent("invalid.pem")
            try "invalid".write(to: malformed, atomically: true, encoding: .utf8)
            let invalid = OpsMetric.certificate(try XCTUnwrap(OpsCertificateFile(malformed.path)))
            XCTAssertEqual(try probe(invalid, at: root).status, .unavailable(.certificate))
            let missing = OpsMetric.certificate(try XCTUnwrap(OpsCertificateFile("/missing/ops-fixture.pem")))
            XCTAssertEqual(try probe(missing, at: root).status, .unavailable(.file))
        }
    }

    func testNativeReviewCanPresentAllTemplatesWithoutConnecting() throws {
        let suite = "OpsTemplateReview-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SSHConnectionStore(defaults: defaults)
        store.upsert(SSHConnectionProfile(name: "Test", host: "example.invalid"))
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        let review = OpsReviewSheet(plan: nil, workspace: workspace, store: store, run: workspace.operations)
        let view = NSHostingView(rootView: review)
        let size = view.fittingSize
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertTrue(workspace.tabs.isEmpty)
        XCTAssertFalse(workspace.operations.running)
        let all = OpsHealthSelection(templates: Set(OpsTemplate.allCases), certificatePath: OpsTemplateSamples.certificate)
        let plan = OpsPlan(healthProfiles: store.profiles, selection: all)
        XCTAssertEqual(plan.steps.count, 9)
        XCTAssertEqual(plan.rules.count, 5)
        XCTAssertEqual(Set(plan.rules).count, 5)
        XCTAssertTrue(plan.steps.allSatisfy { !$0.name.hasPrefix("ops.") })
    }

    func testOnlyBoundedNumericReadingsPassParser() {
        for invalid in ["-1", "+1", "42.1", "10000000", "123,0", "secret"] {
            let wire = Array("\u{1b}]777;MuseTerm;ops=\(UUID()),0,\(invalid)\u{07}".utf8)
            XCTAssertTrue(TerminalShellIntegrationParser().accept(wire[...]).isEmpty)
        }
    }
}
