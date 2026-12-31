import AppKit
import SwiftUI
import ServiceManagement
import XCTest
@testable import museterm

private final class OpsHTTPFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url, url.host == "notify.invalid",
              let response = HTTPURLResponse(url: url, statusCode: Int(url.lastPathComponent) ?? 500,
                                             httpVersion: nil, headerFields: nil)
        else { client?.urlProtocol(self, didFailWithError: OpsFailure.invalid); return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("ok".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
private final class BackgroundProbe: OpsTransport {
    var count = 0
    func prepare(timeout: Duration) async throws {}
    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        count += 1
        return OpsReceipt(code: 0, reading: 96)
    }
    func release() {}
}

@MainActor
final class OpsBackgroundTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let host = SSHConnectionProfile(name: "internal", host: "private.invalid", user: "operator")
    private let probe = BackgroundProbe()
    private let hook = OpsDestination(secret: "https://notify.invalid/opaque")
    private var file: URL { root.appendingPathComponent("jobs.json") }

    private func make() -> OpsAutomation {
        OpsAutomation(file: file, history: OpsHistory(file: root.appendingPathComponent("history.json")),
                      profiles: { [host] in [host] }) { [probe] _, _, _, _ in probe }
    }

    private func seed(_ automation: OpsAutomation, background: Bool = true) throws -> OpsCustomer {
        let customer = OpsCustomer(name: "Hidden account", members: [host.id])
        try automation.saveCustomer(customer)
        var next = automation.state
        next.background = background
        XCTAssertTrue(automation.persist(next))
        var item = OpsSchedule(customerID: customer.id)
        item.enabled = true
        try automation.saveSchedule(item, confirmed: [host], productionApproved: false)
        addTeardownBlock { [root] in try FileManager.default.removeItem(at: root) }
        return customer
    }

    func testEmbeddedAgentStartsOnlyInspectionMode() throws {
        let bundle = Bundle.main.bundleURL
        let plist = bundle.appendingPathComponent("Contents/Library/LaunchAgents/" + OpsBackground.plist)
        let info = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: plist),
                                      format: nil) as? [String: Any])
        XCTAssertEqual(info["ProgramArguments"] as? [String], ["MuseTerm", OpsBackground.argument])
        XCTAssertEqual(info["StartInterval"] as? Int, 60)
        let program = try XCTUnwrap(info["BundleProgram"] as? String)
        XCTAssertEqual(bundle.appendingPathComponent(program).path, Bundle.main.executableURL?.path)
        XCTAssertNil(info["KeepAlive"])
    }

    func testLeaseBlocksSecondWriterAndReleases() throws {
        var lease = try OpsLease(directory: root)
        defer { do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") } }
        XCTAssertNotNil(lease)
        XCTAssertNil(try OpsLease(directory: root))
        lease = nil
        XCTAssertNotNil(try OpsLease(directory: root))
    }

    func testNewPanelsMountWithoutEnablingAnything() throws {
        let service = make()
        let client = try seed(service, background: false)
        let panel = NSHostingView(rootView: OpsBackgroundPanel(automation: service))
        let editor = NSHostingView(rootView: OpsClientDelivery(automation: service, client: client))
        XCTAssertGreaterThan(panel.fittingSize.width, 0)
        XCTAssertGreaterThan(editor.fittingSize.height, 0)
        XCTAssertEqual(service.state.background, false)
        XCTAssertNil(service.state.customer(client.id)?.route)
    }

    func testHTTPSubmissionChecksStatusAndResponseBodyWithoutNetwork() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpsHTTPFixture.self]
        for (status, channel, accepted) in [(200, OpsChannel.slack, true), (200, .telegram, false),
                                            (204, .webhook, true), (302, .webhook, false), (429, .slack, false)] {
            let target = OpsDestination(secret: "https://notify.invalid/\(status)")
            let request = try target.request(.webhook, notice: nil)
            do {
                try await OpsExternal.submit(request, channel: channel, config: config)
                XCTAssertTrue(accepted)
            } catch OpsFailure.rejected { XCTAssertFalse(accepted) }
        }
    }

    func testOldSettingsAreOptedOut() async throws {
        let service = make()
        _ = try seed(service, background: false)
        var old = service.state
        old.background = nil
        XCTAssertTrue(service.persist(old))
        let fresh = make()
        let due = try XCTUnwrap(fresh.state.schedules.first?.nextRun)
        await fresh.backgroundPass { due }
        XCTAssertNil(fresh.state.lastWake)
        XCTAssertEqual(probe.count, 0)
        XCTAssertEqual(fresh.state.schedules.first?.nextRun, due)
    }

    func testBackgroundPassPersistsOnceAndExportsBrandedHTML() async throws {
        let first = make()
        let client = try seed(first)
        try first.saveBrand(OpsBrand(company: "Studio & Co", customer: "Public label", author: "Operator",
                                    footer: "<script>", language: .en, accent: .blue, archive: true), for: client.id)
        try first.configure(.webhook, for: client.id, destination: hook)
        let agent = make()
        var sent = 0
        agent.sendAlert = { route, id, alert in
            XCTAssertEqual(route.channel, .webhook)
            XCTAssertEqual(id, client.id)
            XCTAssertEqual(alert?.review, 1)
            sent += 1
        }
        let item = try XCTUnwrap(agent.state.schedules.first)
        let date = try XCTUnwrap(item.nextRun)
        await agent.backgroundPass { date }
        let fresh = make()
        await fresh.backgroundPass { date }
        XCTAssertEqual(probe.count, 3)
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(fresh.state.notices.first?.dispatch?.outcome, .accepted)
        XCTAssertEqual(fresh.run.history.entries.count, 1)
        XCTAssertEqual(fresh.state.lastWake, date)
        let url = try XCTUnwrap(agent.reportFile(client: client.id, schedule: item.id))
        let html = try String(contentsOf: url, encoding: .utf8)
        for value in ["Studio &amp; Co", "Public label", "Server health report", "&lt;script&gt;", "#1754a2", "96%"] {
            XCTAssertTrue(html.contains(value), value)
        }
        for value in [host.name, host.host, client.name, "<script>", "MuseTerm"] { XCTAssertFalse(html.contains(value)) }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        XCTAssertNil(L10n.reportBundle)
    }

    func testOnlySelectedClientReceivesMissedNoticeAndFailureIsRecorded() async throws {
        let service = make()
        let client = try seed(service)
        let other = OpsCustomer(name: "Second")
        try service.saveCustomer(other)
        try service.configure(.webhook, for: other.id, destination: hook)
        var recipients = [UUID]()
        service.sendAlert = { _, id, _ in recipients.append(id); throw OpsFailure.rejected }
        let first = try XCTUnwrap(service.state.schedules.first?.nextRun)
        await service.backgroundPass { first.addingTimeInterval(600) }
        XCTAssertTrue(recipients.isEmpty)
        try service.configure(.webhook, for: client.id, destination: hook)
        let second = try XCTUnwrap(service.state.schedules.first?.nextRun)
        await service.backgroundPass { second.addingTimeInterval(600) }
        XCTAssertEqual(recipients, [client.id])
        XCTAssertEqual(service.state.notices.first?.dispatch?.outcome, .failed)
        XCTAssertEqual(service.state.notices.first?.status, .missed)
        XCTAssertEqual(probe.count, 0)
    }

    func testRouteSecretsAreScopedReplacedAndRemoved() throws {
        let service = make()
        let client = try seed(service)
        try service.configure(.webhook, for: client.id, destination: hook)
        let original = try XCTUnwrap(service.state.customer(client.id)?.route)
        XCTAssertEqual(try original.credentials(for: client.id).secret, hook.secret)
        XCTAssertThrowsError(try original.credentials(for: UUID()))
        XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("notify.invalid"))
        XCTAssertThrowsError(try service.configure(.slack, for: client.id, destination: hook))
        XCTAssertEqual(service.state.customer(client.id)?.route, original)
        try service.configure(.webhook, for: client.id, destination: hook)
        XCTAssertThrowsError(try original.credentials(for: client.id))
        let route = try XCTUnwrap(service.state.customer(client.id)?.route)
        try service.configure(nil, for: client.id, destination: .init())
        XCTAssertThrowsError(try route.credentials(for: client.id))
        XCTAssertNil(service.state.customer(client.id)?.route)
    }

    func testUnsentNoticeDoesNotFollowRouteChange() async throws {
        let service = make()
        let client = try seed(service)
        try service.configure(.webhook, for: client.id, destination: hook)
        service.sendAlert = { _, _, _ in XCTFail("Should not use an obsolete route") }
        let due = try XCTUnwrap(service.state.schedules.first?.nextRun)
        service.poll(at: due.addingTimeInterval(600))
        try service.configure(nil, for: client.id, destination: .init())
        await service.drain()
        XCTAssertEqual(service.state.notices.first?.dispatch?.outcome, .unconfirmed)
    }

    func testProviderPayloadsContainOnlyApprovedSummary() throws {
        let notice = OpsNotice(date: Date(), status: .review, scheduleID: UUID(), snapshotID: UUID(),
                               customerID: UUID(), review: 2)
        let cases: [(OpsChannel, OpsDestination, String)] = [
            (.webhook, hook, "notify.invalid"),
            (.slack, .init(secret: "https://hooks.slack.com/services/example"), "hooks.slack.com"),
            (.telegram, .init(secret: "1:fixture", recipient: "-42"), "api.telegram.org"),
            (.email, .init(secret: "fixture", recipient: "ops@example.invalid", sender: "team@example.invalid"),
             "api.resend.com")
        ]
        for (channel, destination, host) in cases {
            let request = try destination.request(channel, notice: notice)
            XCTAssertEqual(request.url?.host, host)
            XCTAssertEqual(request.httpMethod, "POST")
            let data = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertTrue((json["text"] as? String)?.contains(notice.message) == true)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization") != nil, channel == .email)
            for id in [notice.scheduleID, notice.snapshotID, notice.customerID].compactMap({ $0 }) {
                XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(id.uuidString))
            }
        }
    }

    func testRejectMalformedOrMisdirectedChannels() {
        for url in ["http://hook.invalid", "file:///tmp", "https://name@hook.invalid", "https://hook.invalid/#secret"] {
            XCTAssertThrowsError(try OpsDestination(secret: url).request(.webhook, notice: nil))
        }
        XCTAssertThrowsError(try OpsDestination(secret: "https://hooks.slack.com.other.invalid/services/test")
            .request(.slack, notice: nil))
        XCTAssertThrowsError(try OpsDestination(secret: "1:fixture/path", recipient: "123").request(.telegram, notice: nil))
        XCTAssertThrowsError(try OpsDestination(secret: "fixture", recipient: "a@b.example\n", sender: "a@b.example")
            .request(.email, notice: nil))
        XCTAssertFalse(OpsExternal.accepted(Data(#"{"ok":false}"#.utf8), by: .telegram))
        XCTAssertTrue(OpsExternal.accepted(Data(#"{"ok":true}"#.utf8), by: .telegram))
        XCTAssertTrue(OpsExternal.accepted(Data("ok".utf8), by: .slack))
        XCTAssertFalse(OpsExternal.accepted(Data("{}".utf8), by: .email))
    }

    func testLogoIsReencodedAndReportLanguageIsScoped() throws {
        let service = make()
        let client = try seed(service)
        let logo = root.appendingPathComponent("logo.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try (png + Data("metadata".utf8)).write(to: logo)
        let icon = try OpsBrand.thumbnail(logo)
        XCTAssertNil(icon.range(of: Data("metadata".utf8)))
        XCTAssertThrowsError(try OpsBrand.thumbnail(file))
        let brand = OpsBrand(company: "Studio", logo: icon, language: .zh)
        try service.saveBrand(brand, for: client.id)
        let snapshot = OpsSnapshot(id: UUID(), startedAt: Date(), finishedAt: Date(), hosts: [], customerID: client.id)
        let html = OpsDelivery(comparison: .init(snapshot, baseline: nil), details: brand.details, advice: []).html
        XCTAssertTrue(html.contains("data:image/png;base64,"))
        XCTAssertTrue(html.contains("巡检报告"))
        XCTAssertNil(L10n.reportBundle)
        XCTAssertThrowsError(try service.saveBrand(.init(company: String(repeating: "a", count: 101)), for: client.id))
        XCTAssertEqual(make().state.customer(client.id)?.brand, brand)
    }
}
