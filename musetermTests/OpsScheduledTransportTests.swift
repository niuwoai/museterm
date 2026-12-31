import XCTest
@testable import museterm

@MainActor
final class OpsScheduledTransportTests: XCTestCase {
    private func profile(_ fixture: TerminalRuntimeSSHTestFixture, wrong: Bool = false) -> SSHConnectionProfile {
        let meta = fixture.metadata
        return SSHConnectionProfile(name: "test", host: "127.0.0.1", user: meta.user, port: meta.port,
            identityFiles: [meta.root + "/client"],
            extraOptions: ["IdentityAgent=none", "UserKnownHostsFile=" + meta.root + (wrong ? "/wrong_known_hosts" : "/known_hosts"),
                           "GlobalKnownHostsFile=/dev/null", "StrictHostKeyChecking=no"],
            startupCommands: ["exit 99"])
    }

    func testAuthenticatedScheduledChannelOnlyAcceptsApprovedMetrics() async throws {
        let fixture = try TerminalRuntimeSSHTestFixture(allowCommand: true)
        defer { do { try fixture.stop() } catch { XCTFail("Fixture cleanup failed") } }
        let profile = profile(fixture)
        var approved = true
        let transport = try OpsScheduledTransport(profile: profile, metrics: [.disk], rules: "") { approved }
        defer { transport.release() }
        try await transport.prepare(timeout: .seconds(6))
        for _ in 0..<2 {
            let result = try await transport.perform(.init(text: OpsMetric.disk.command, metric: .disk), timeout: .seconds(4))
            XCTAssertEqual(result.code, 0)
            XCTAssertNotNil(result.reading)
        }
        for candidate in [OpsCommand(text: "true", metric: nil), .init(text: "true", metric: .disk),
                          .init(text: OpsMetric.memory.command, metric: .memory)] {
            do {
                _ = try await transport.perform(candidate, timeout: .seconds(1))
                XCTFail("Unapproved write accepted")
            } catch { XCTAssertEqual(error as? OpsFailure, .rejected) }
        }
        approved = false
        do {
            _ = try await transport.perform(.init(text: OpsMetric.disk.command, metric: .disk), timeout: .seconds(1))
            XCTFail("Stale approval accepted")
        } catch { XCTAssertEqual(error as? OpsFailure, .changed) }
    }

    func testDueScheduleUsesRealSSHAndReportsIncompleteLinuxCheck() async throws {
        let fixture = try TerminalRuntimeSSHTestFixture(allowCommand: true)
        defer { do { try fixture.stop() } catch { XCTFail("Fixture cleanup failed") } }
        let host = profile(fixture)
        let history = OpsHistory(file: nil)
        let automation = OpsAutomation(file: nil, history: history, profiles: { [host] in [host] })
        let customer = OpsCustomer(name: "Sample client", members: [host.id])
        try automation.saveCustomer(customer)
        var draft = OpsSchedule(customerID: customer.id)
        draft.enabled = true
        try automation.saveSchedule(draft, confirmed: [host], productionApproved: false)
        let slot = try XCTUnwrap(automation.state.schedules.first?.nextRun)
        automation.poll(at: slot)
        automation.poll(at: slot)
        let deadline = ContinuousClock.now + .seconds(10)
        while automation.run.running {
            guard ContinuousClock.now < deadline else { throw OpsFailure.timeout }
            try await Task.sleep(for: .milliseconds(25))
        }
        await history.flush()
        XCTAssertEqual(history.entries.count, 1)
        let snapshot = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(snapshot.customerID, customer.id)
        XCTAssertNotNil(snapshot.hosts.first?.samples.first?.value)
        XCTAssertEqual(snapshot.hosts.first?.samples.last?.status, .skipped)
        XCTAssertEqual(automation.state.notices.map(\.snapshotID), [snapshot.id])
        XCTAssertEqual(automation.state.notices.first?.incomplete, 1)
        XCTAssertEqual(automation.state.notices.first?.customerID, customer.id)
    }

    func testBackgroundPassUsesLoopbackSSHAndDrainsNotification() async throws {
        let fixture = try TerminalRuntimeSSHTestFixture(allowCommand: true)
        defer { do { try fixture.stop() } catch { XCTFail("Fixture cleanup failed") } }
        let host = profile(fixture)
        let history = OpsHistory(file: nil)
        let automation = OpsAutomation(file: nil, history: history, profiles: { [host] in [host] })
        let customer = OpsCustomer(name: "Local", members: [host.id])
        try automation.saveCustomer(customer)
        var next = automation.state
        next.background = true
        XCTAssertTrue(automation.persist(next))
        try automation.configure(.webhook, for: customer.id, destination: .init(secret: "https://fixture.invalid/"))
        var delivered = [UUID]()
        automation.sendAlert = { _, _, notice in
            try await Task.sleep(for: .milliseconds(30))
            if let id = notice?.snapshotID { delivered.append(id) }
        }
        var draft = OpsSchedule(customerID: customer.id)
        draft.enabled = true
        try automation.saveSchedule(draft, confirmed: [host], productionApproved: false)
        let slot = try XCTUnwrap(automation.state.schedules.first?.nextRun)
        await automation.backgroundPass { slot }
        let snapshot = try XCTUnwrap(history.entries.first)
        XCTAssertNotNil(snapshot.hosts.first?.samples.first?.value)
        XCTAssertEqual(delivered, [snapshot.id])
        XCTAssertEqual(automation.state.notices.first?.dispatch?.outcome, .accepted)
    }

    func testScheduleDoesNotAcceptWrongHostKey() async throws {
        let fixture = try TerminalRuntimeSSHTestFixture(allowCommand: true)
        defer { do { try fixture.stop() } catch { XCTFail("Fixture cleanup failed") } }
        let transport = try OpsScheduledTransport(profile: profile(fixture, wrong: true), metrics: [.disk], rules: "") { true }
        defer { transport.release() }
        do {
            try await transport.prepare(timeout: .seconds(6))
            XCTFail("Wrong host key accepted")
        } catch { XCTAssertEqual(error as? OpsFailure, .disconnected) }
    }

    func testTemplatesAndConnectionRestrictions() throws {
        let selection = OpsHealthSelection(templates: Set(OpsTemplate.allCases), certificatePath: "/etc/test.pem")
        for metric in selection.metrics { XCTAssertTrue(OpsScheduledTransport.permitted(metric, rules: ""), metric.title) }
        XCTAssertFalse(OpsScheduledTransport.permitted(.disk, rules: "df -Pk"))
        XCTAssertFalse(OpsScheduledTransport.supports(.init(host: "unsafe\nHost *")))
        XCTAssertFalse(OpsScheduledTransport.supports(.init(host: "local.test", extraOptions: ["LocalCommand true"])))
    }
}
