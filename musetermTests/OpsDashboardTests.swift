import SwiftUI
import XCTest
@testable import museterm

@MainActor
final class OpsDashboardTests: XCTestCase {
    private let host = SSHConnectionProfile(name: "Sample", host: "test.invalid")
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)
    private let client = UUID()
    private let plan = UUID()

    private func sample(_ status: OpsStatus, _ offset: TimeInterval = 0, metric: OpsMeasure = .disk,
                        scope: String? = nil, replacement: SSHConnectionProfile? = nil) -> OpsSnapshot {
        let target = replacement ?? host
        let reading: Int? = status.needsReview ? 97 : (status == .passed ? 42 : nil)
        let value = OpsSample(id: metric, scope: scope, value: reading, status: status)
        let server = OpsHostSnapshot(id: target.id, endpoint: OpsHostSnapshot.fingerprint(target),
                                    status: status, samples: [value])
        return OpsSnapshot(id: UUID(), startedAt: origin.addingTimeInterval(offset - 1),
                           finishedAt: origin.addingTimeInterval(offset), hosts: [server],
                           customerID: client, scheduleID: plan)
    }

    func testDedupSurvivesRestartAndClearedInboxThenRecoversOnce() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") } }
        func make() -> OpsAutomation {
            OpsAutomation(file: root.appendingPathComponent("state.json"), history: OpsHistory(file: nil),
                          profiles: { [host] in [host] })
        }
        let first = make()
        try first.saveCustomer(.init(id: client, name: "Confidential", members: [host.id]))
        try first.configure(.webhook, for: client, destination: .init(secret: "https://notify.invalid"))
        first.setSystemNotices(true)
        var system = [OpsScheduleStatus]()
        var external = [OpsScheduleStatus]()
        func observe(_ model: OpsAutomation) {
            model.deliver = { system.append($0.status) }
            model.sendAlert = { _, _, notice in
                guard let notice else { return XCTFail("Expected notice") }
                external.append(notice.status)
                XCTAssertFalse(notice.message.contains("Confidential"))
                XCTAssertFalse(notice.message.contains(self.host.host))
            }
        }
        observe(first)
        first.run.history.append(sample(.review))
        await first.drain()
        first.markRead(clear: true)
        let second = make()
        observe(second)
        second.run.history.append(sample(.review, 60))
        XCTAssertTrue(second.state.notices.isEmpty)
        XCTAssertEqual(second.state.incidents?.active.values.first?.repeats, 1)
        second.run.history.append(sample(.passed, 120))
        second.run.history.append(sample(.passed, 180))
        await second.drain()
        XCTAssertEqual(system, [.review, .recovered])
        XCTAssertEqual(external, system)
        XCTAssertEqual(second.state.notices.first?.recovered, 1)
        XCTAssertEqual(second.state.incidents?.active.count, 0)
        second.run.history.append(sample(.review, 240))
        await second.drain()
        XCTAssertEqual(external.last, .review)
        XCTAssertEqual(external.count, 3)
    }

    func testDailyReminderAndStatusChange() {
        var book = OpsIncidentBook()
        XCTAssertEqual(book.evaluate(sample(.review))?.status, .review)
        XCTAssertNil(book.evaluate(sample(.review, 86_399)))
        XCTAssertEqual(book.evaluate(sample(.review, 86_400))?.status, .review)
        XCTAssertNil(book.evaluate(sample(.review, 86_410)))
        let missing = book.evaluate(sample(.stopped(.timeout), 86_420))
        XCTAssertEqual(missing?.status, .incomplete)
        XCTAssertEqual(missing?.recovered, 0)
        XCTAssertNil(book.evaluate(sample(.stopped(.cancelled), 86_450)))
        XCTAssertEqual(book.active.count, 1)
        XCTAssertEqual(book.evaluate(sample(.passed, 86_500))?.status, .recovered)
    }

    func testDifferentEndpointScheduleCustomerOrCertificateDoesNotResolve() {
        var book = OpsIncidentBook()
        let issue = sample(.review, metric: .certificate, scope: "first")
        XCTAssertNotNil(book.evaluate(issue))
        var moved = host
        moved.host = "other.invalid"
        XCTAssertNil(book.evaluate(sample(.passed, 1, metric: .certificate, scope: "first", replacement: moved)))
        XCTAssertNil(book.evaluate(sample(.passed, 2, metric: .certificate, scope: "second")))
        var manual = sample(.passed, 3, metric: .certificate, scope: "first")
        manual.scheduleID = nil
        XCTAssertNil(book.evaluate(manual))
        var other = sample(.passed, 4, metric: .certificate, scope: "first")
        other.customerID = UUID()
        XCTAssertNil(book.evaluate(other))
        XCTAssertNil(book.evaluate(sample(.passed, 5)))
        XCTAssertEqual(book.active.count, 1)
        XCTAssertEqual(book.evaluate(sample(.passed, 6, metric: .certificate, scope: "first"))?.recovered, 1)
        XCTAssertNil(book.evaluate(issue))
        XCTAssertTrue(book.active.isEmpty)
    }

    func testNewIssueAndPartialRecoveryShareOneNotice() throws {
        var book = OpsIncidentBook()
        XCTAssertNotNil(book.evaluate(sample(.review)))
        let evidence = sample(.passed, 10).hosts[0].samples + sample(.review, 10, metric: .memory).hosts[0].samples
        let row = OpsHostSnapshot(id: host.id, endpoint: OpsHostSnapshot.fingerprint(host), status: .review,
                                  samples: evidence)
        let batch = OpsSnapshot(id: UUID(), startedAt: origin, finishedAt: origin.addingTimeInterval(10),
                                hosts: [row], customerID: client, scheduleID: plan)
        let alert = try XCTUnwrap(book.evaluate(batch))
        XCTAssertEqual(alert.status, .review)
        XCTAssertEqual(alert.recovered, 1)
        XCTAssertEqual(book.active.values.first?.measure, .memory)
        let request = try OpsDestination(secret: "https://notify.invalid").request(.webhook, notice: alert)
        let json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        XCTAssertEqual(json?["recovered"] as? Int, 1)
        XCTAssertEqual(json?["event"] as? String, "review")
    }

    func testMissedScheduleNeedsCompleteEvidence() {
        var book = OpsIncidentBook()
        let notice = OpsNotice(date: origin, status: .missed, scheduleID: plan, snapshotID: nil, customerID: client)
        XCTAssertTrue(book.observe(OpsIncident(notice)))
        XCTAssertFalse(book.observe(OpsIncident(notice)))
        XCTAssertEqual(book.evaluate(sample(.stopped(.timeout), 1))?.recovered, 0)
        XCTAssertEqual(book.evaluate(sample(.passed, 2))?.recovered, 2)
        XCTAssertTrue(book.active.isEmpty)
    }

    func testDashboardFiltersByCurrentIdentityAndIncludesUncheckedHosts() throws {
        var state = OpsAutomationState()
        let unknown = SSHConnectionProfile(name: "New", host: "new.invalid")
        state.customers = [.init(id: client, name: "A", members: [host.id, unknown.id, UUID()])]
        var book = OpsIncidentBook()
        let first = sample(.review)
        _ = book.evaluate(first)
        state.incidents = book
        var foreign = sample(.passed, 15)
        foreign.customerID = UUID()
        let data = [foreign, first, sample(.passed, 10, metric: .memory)]
        let model = OpsDashboard(state: state, profiles: [host, unknown], entries: data, client: client,
                                 days: 7, now: origin.addingTimeInterval(60))
        XCTAssertEqual(model.servers.count, 2)
        XCTAssertEqual(model.missingProfiles, 1)
        XCTAssertEqual(model.servers.first?.status, .review)
        XCTAssertNil(model.servers.last?.status)
        XCTAssertEqual(model.days.count, 7)
        XCTAssertEqual(model.days.reduce(0) { $0 + $1.checks }, 2)
        XCTAssertEqual(model.days.reduce(0) { $0 + $1.issues }, 1)
        var changed = host
        changed.host = "replacement.invalid"
        let new = OpsDashboard(state: state, profiles: [changed], entries: data, client: client,
                               days: 30, now: origin.addingTimeInterval(60))
        XCTAssertNil(new.servers.first?.last)
        XCTAssertTrue(new.incidents.isEmpty)
    }
}
