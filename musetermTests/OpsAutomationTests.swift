import AppKit
import SwiftUI
import XCTest
@testable import museterm

@MainActor
private final class ScheduleProbe: OpsTransport {
    var checks = 0
    var delay = Duration.zero
    var released = false
    var result = OpsReceipt(code: 0, reading: 93)
    var approved: () -> Bool = { true }
    func prepare(timeout: Duration) async throws { guard approved() else { throw OpsFailure.changed } }
    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        checks += 1
        try await Task.sleep(for: delay)
        guard approved() else { throw OpsFailure.changed }
        return result
    }
    func release() { released = true }
}

@MainActor
final class OpsAutomationTests: XCTestCase {
    private var hosts = [SSHConnectionProfile(name: "Private alpha", host: "one.example", user: "private-user",
                                              identityFiles: ["/private/test-identity"])]
    private let probe = ScheduleProbe()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ops-automation-\(hosts[0].id)")
    }

    private func cleanup() {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") }
    }

    private func make(persist: Bool = false) -> OpsAutomation {
        OpsAutomation(file: persist ? root.appendingPathComponent("jobs.json") : nil,
            history: OpsHistory(file: nil), profiles: { [weak self] in self?.hosts ?? [] }) {
                [probe] _, _, _, approve in
                probe.approved = approve
                return probe
            }
    }

    private func setup(_ service: OpsAutomation, enabled: Bool = true) throws -> OpsSchedule {
        let customer = OpsCustomer(name: "Lab", members: Set(hosts.map(\.id)))
        try service.saveCustomer(customer)
        var item = OpsSchedule(customerID: customer.id)
        item.enabled = enabled
        try service.saveSchedule(item, confirmed: hosts, productionApproved: false, now: start)
        return try XCTUnwrap(service.state.schedules.first)
    }

    private func settle(_ service: OpsAutomation) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while service.run.running {
            guard ContinuousClock.now < deadline else { throw OpsFailure.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
        await service.run.history.flush()
    }

    func testLocalCalendarHourlyDailyWeeklyAndDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23, minute: 17)))
        var schedule = OpsSchedule(customerID: UUID())
        schedule.minute = 17
        schedule.frequency = .hourly
        XCTAssertEqual(schedule.next(after: date, calendar: calendar), date.addingTimeInterval(3600))
        schedule.frequency = .daily
        schedule.hour = 2
        let next = try XCTUnwrap(schedule.next(after: date, calendar: calendar))
        XCTAssertEqual(calendar.component(.day, from: next), 8)
        XCTAssertEqual(calendar.component(.hour, from: next), 3)
        schedule.frequency = .weekly
        schedule.weekday = 2
        let monday = try XCTUnwrap(schedule.next(after: date, calendar: calendar))
        XCTAssertEqual(calendar.component(.weekday, from: monday), 2)
        XCTAssertEqual(calendar.component(.hour, from: monday), 2)
        schedule.minute = 60
        XCTAssertNil(schedule.next(after: date))
    }

    func testNewSchedulesOffAndProductionNeedsConfirmation() throws {
        let service = make()
        hosts[0].environment = .production
        var item = try setup(service, enabled: false)
        XCTAssertFalse(service.state.notify)
        XCTAssertNil(item.nextRun)
        service.poll(at: start.addingTimeInterval(100_000))
        XCTAssertFalse(service.run.running)
        item.enabled = true
        XCTAssertThrowsError(try service.saveSchedule(item, confirmed: hosts, productionApproved: false, now: start))
        try service.saveSchedule(item, confirmed: hosts, productionApproved: true, now: start)
        XCTAssertNotNil(service.state.schedules.first?.nextRun)
    }

    func testDueOncePersistsAnonymousSummaryAndCustomerSnapshot() async throws {
        defer { cleanup() }
        let service = make(persist: true)
        let schedule = try setup(service)
        let slot = try XCTUnwrap(schedule.nextRun)
        var alerts = [OpsNotice]()
        service.deliver = { alerts.append($0) }
        service.setSystemNotices(true)
        service.poll(at: slot.addingTimeInterval(-1))
        XCTAssertFalse(service.run.running)
        service.poll(at: slot)
        service.poll(at: slot)
        try await settle(service)
        service.poll(at: slot)
        XCTAssertEqual(probe.checks, 3)
        XCTAssertEqual(alerts.count, 1)
        XCTAssertEqual(alerts.first?.review, 1)
        let entry = try XCTUnwrap(service.run.history.entries.first)
        XCTAssertEqual(entry.scheduleID, schedule.id)
        XCTAssertEqual(entry.customerID, schedule.customerID)
        XCTAssertEqual(service.state.schedules.first?.lastStatus, .review)
        service.run.history.append(entry)
        XCTAssertEqual(alerts.count, 1)
        let loaded = make(persist: true)
        loaded.poll(at: slot)
        XCTAssertFalse(loaded.run.running)
        XCTAssertEqual(loaded.unread, 1)
        loaded.markRead()
        XCTAssertEqual(loaded.unread, 0)
        loaded.markRead(clear: true)
        XCTAssertTrue(loaded.state.notices.isEmpty)
        let json = try String(contentsOf: root.appendingPathComponent("jobs.json"), encoding: .utf8)
        for secret in ["Private alpha", "one.example", "private-user", "/private/test-identity", "command awk"] {
            XCTAssertFalse(json.contains(secret))
        }
    }

    func testLateWakeCoalescesMissedChecksWithoutConnections() throws {
        let service = make()
        let schedule = try setup(service)
        let wake = try XCTUnwrap(schedule.nextRun).addingTimeInterval(86_400 * 9 + 301)
        service.poll(at: wake)
        service.poll(at: wake)
        XCTAssertEqual(service.state.notices.map(\.status), [.missed])
        XCTAssertTrue(try XCTUnwrap(service.state.schedules.first?.nextRun) > wake)
        XCTAssertFalse(service.run.running)
    }

    func testInterruptedSlotDoesNotReplayOnRestart() async throws {
        defer { cleanup() }
        let service = make(persist: true)
        let schedule = try setup(service)
        let slot = try XCTUnwrap(schedule.nextRun)
        service.poll(at: slot)
        let restarted = make(persist: true)
        restarted.poll(at: slot)
        restarted.poll(at: slot)
        XCTAssertEqual(restarted.state.notices.map(\.status), [.interrupted])
        XCTAssertFalse(restarted.run.running)
        service.pause(schedule.id)
        try await settle(service)
    }

    func testChangedEndpointOrIdentitySuspendsWithoutConnecting() throws {
        let service = make()
        let item = try setup(service)
        hosts[0].identityFiles = ["/another-identity"]
        service.poll(at: try XCTUnwrap(item.nextRun))
        XCTAssertFalse(service.run.running)
        XCTAssertEqual(service.state.notices.map(\.status), [.changed])
        XCTAssertEqual(service.state.schedules.first?.enabled, false)
        XCTAssertEqual(probe.checks, 0)
    }

    func testCustomerMembershipChangePausesAndCannotCrossGroups() throws {
        let service = make()
        let item = try setup(service)
        var group = try XCTUnwrap(service.state.customer(item.customerID))
        XCTAssertThrowsError(try service.saveCustomer(OpsCustomer(name: "lab")))
        XCTAssertThrowsError(try service.saveCustomer(OpsCustomer(name: "Other", members: group.members)))
        group.name = "Renamed"
        try service.saveCustomer(group)
        XCTAssertTrue(try XCTUnwrap(service.state.schedules.first?.enabled))
        group.members.removeAll()
        try service.saveCustomer(group)
        XCTAssertFalse(try XCTUnwrap(service.state.schedules.first?.enabled))
        XCTAssertNil(service.state.schedules.first?.approval)
        service.deleteCustomer(group.id)
        XCTAssertNotNil(service.state.customer(group.id))
        service.deleteSchedule(item.id)
        service.deleteCustomer(group.id)
        XCTAssertNil(service.state.customer(group.id))
        XCTAssertEqual(hosts.count, 1)
    }

    func testPauseInProgressStopsFurtherChecks() async throws {
        let service = make()
        let item = try setup(service)
        probe.delay = .seconds(30)
        service.poll(at: try XCTUnwrap(item.nextRun))
        for _ in 0..<200 where probe.checks == 0 { await Task.yield() }
        service.pause(item.id)
        try await settle(service)
        XCTAssertEqual(probe.checks, 1)
        XCTAssertTrue(probe.released)
        XCTAssertEqual(service.state.schedules.first?.lastStatus, .cancelled)
        XCTAssertNil(service.state.inFlight)
        XCTAssertTrue(service.state.notices.isEmpty)
    }

    func testNormalChecksDoNotNotifyButPartialChecksDo() async throws {
        let service = make()
        let item = try setup(service)
        probe.result = .init(code: 0, reading: 5)
        service.poll(at: try XCTUnwrap(item.nextRun))
        try await settle(service)
        XCTAssertTrue(service.state.notices.isEmpty)
        probe.result = .init(code: 1, reading: nil)
        service.poll(at: try XCTUnwrap(service.state.schedules.first?.nextRun))
        try await settle(service)
        XCTAssertEqual(service.state.notices.first?.incomplete, 1)
        let previous = try XCTUnwrap(service.run.history.entries.last)
        var current = try XCTUnwrap(service.run.history.entries.first)
        current.customerID = UUID()
        XCTAssertTrue(OpsComparison.candidates(for: current, in: [previous]).isEmpty)
        XCTAssertNil(OpsComparison(current, baseline: previous).baseline)
    }

    func testNotificationPermissionAndNoCustomerOrHostDetails() {
        let coordinator = TerminalNotificationCoordinator.makeForTesting()
        var messages = [String]()
        coordinator.notificationSink = { _, title, body, info in
            messages.append(title + body)
            XCTAssertEqual(info.count, 1)
            XCTAssertEqual(info["opsAlert"] as? Bool, true)
        }
        let item = OpsNotice(date: start, status: .review, scheduleID: UUID(), snapshotID: UUID(), review: 1)
        coordinator.isAuthorizedOverride = false
        coordinator.postOpsNotice(item)
        XCTAssertTrue(messages.isEmpty)
        coordinator.isAuthorizedOverride = true
        coordinator.postOpsNotice(item)
        XCTAssertEqual(messages.count, 1)
        XCTAssertFalse(messages[0].contains("one.example"))
        XCTAssertFalse(messages[0].contains("Private alpha"))
    }

    func testManualAlertsAreLocalByDefaultAndBounded() async throws {
        let service = make()
        var attempts = 0
        service.deliver = { _ in attempts += 1 }
        var plan = OpsPlan(healthProfiles: hosts)
        let row = OpsRow(target: plan.targets[0], results: plan.steps.map {
            OpsStepResult(receipt: .init(code: 0, reading: 99), metric: $0.metric)
        }, status: .review)
        for _ in 0...OpsAutomation.noticeLimit {
            // Distinct clients are independent incidents even with identical readings.
            plan.customerID = UUID()
            let entry = try XCTUnwrap(OpsSnapshot.capture(plan, rows: [row], startedAt: start))
            service.run.history.append(entry)
        }
        await service.run.history.flush()
        XCTAssertEqual(attempts, 0)
        XCTAssertEqual(service.unread, OpsAutomation.noticeLimit)
        XCTAssertTrue(service.state.notices.allSatisfy { $0.review == 1 && $0.scheduleID == nil })
    }

    func testCorruptConfigurationCannotScheduleOrOverwrite() throws {
        defer { cleanup() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("jobs.json")
        try Data("broken".utf8).write(to: file)
        let service = make(persist: true)
        XCTAssertNotNil(service.error)
        XCTAssertThrowsError(try service.saveCustomer(.init(name: "Test")))
        XCTAssertEqual(try Data(contentsOf: file), Data("broken".utf8))
    }

    func testAutomationSheetAndEditorMountWithoutOpeningTabs() throws {
        let service = make()
        let item = try setup(service, enabled: false)
        let suite = "OpsAutomationTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SSHConnectionStore(defaults: defaults)
        hosts.forEach(store.upsert)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        let panel = NSHostingView(rootView: OpsAutomationPanel(automation: service, workspace: workspace, store: store))
        let editor = NSHostingView(rootView: OpsScheduleEditor(automation: service, store: store, draft: item))
        XCTAssertGreaterThan(panel.fittingSize.width, 0)
        XCTAssertGreaterThan(editor.fittingSize.width, 0)
        XCTAssertTrue(workspace.tabs.isEmpty)
        XCTAssertFalse(service.run.running)
    }
}
