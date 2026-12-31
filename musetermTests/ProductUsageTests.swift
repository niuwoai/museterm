import XCTest
@testable import museterm

final class ProductUsageTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private let v = "1.296.0"

    @MainActor
    func testFirstLaunchHintIsLimitedToTheOnboardingRun() throws {
        let suite = "ProductUsageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let guide = PluginGuidePreferences(defaults: defaults)
        XCTAssertFalse(guide.didScheduleFirstLaunchModalThisRun)
        guide.hasShownFirstLaunchModal = true
        XCTAssertTrue(guide.didScheduleFirstLaunchModalThisRun)
        let restarted = PluginGuidePreferences(defaults: defaults)
        XCTAssertTrue(restarted.hasShownFirstLaunchModal)
        XCTAssertFalse(restarted.didScheduleFirstLaunchModalThisRun)
    }

    func testFirstOpenIsOneShotEvenAfterUpgrade() throws {
        var state = UsageLedger()
        XCTAssertFalse(state.sharesInstallation)
        XCTAssertTrue(state.needsNotice)
        XCTAssertNil(state.id)
        XCTAssertNil(state.next)
        state.consentToInstallation(fresh: true, now: t, release: v)
        let request = try XCTUnwrap(state.next)
        XCTAssertEqual(request.events, [UsageDay(day: UsageDay.utc(t), version: v, name: .firstOpen, channel: .unknown)])
        XCTAssertFalse(state.enabled)
        state.confirm(request)
        state = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(state))
        state.resume(now: t.addingTimeInterval(86400), release: "1.298.0")
        state.consentToInstallation(fresh: false, now: t, release: v)
        XCTAssertNil(state.next)
        XCTAssertFalse(state.needsNotice)
    }

    func testExistingInstallationNeverQueuesDailyEventsByDefault() {
        var state = UsageLedger()
        state.consentToInstallation(fresh: false, now: t, release: v)
        for feature: UsageFeature in [.active, .upgrade, .local, .ssh, .transfer, .claude, .codex,
                                      .mcp, .playbook, .check, .report, .trial, .checkout, .license] {
            XCTAssertFalse(state.record(feature, now: t, release: v))
        }
        XCTAssertEqual(state.next?.events?.map(\.name), [.existing])
    }

    func testNoResponseAcrossRestartsNeverEnablesReporting() throws {
        var state = UsageLedger()
        for days in [0, 1, 8, 120] {
            state = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(state))
            state.resume(now: t.addingTimeInterval(Double(days) * 86400), release: v)
            XCTAssertTrue(state.needsNotice)
            XCTAssertFalse(state.sharesInstallation)
            XCTAssertNil(state.id)
            XCTAssertNil(state.next)
        }
    }

    func testTimerBasedPreviewCannotReplayUnapprovedInstall() throws {
        let payload = """
        {"decided":true,"enabled":false,"installationEnabled":true,"deleting":false,
         "source":"unknown","id":"\(UUID().uuidString)","version":"1.298.0","day":"","seen":[],
         "pending":[{"day":"\(UsageDay.utc(t))","name":"first_open","version":"1.298.0","channel":"unknown"}]}
        """
        var state = try JSONDecoder().decode(UsageLedger.self, from: Data(payload.utf8))
        XCTAssertNil(state.next)
        state.resume(now: t, release: v)
        XCTAssertFalse(state.sharesInstallation)
        XCTAssertTrue(state.pending.isEmpty)
        state.stop(erase: true)
        let deletion = try XCTUnwrap(state.next)
        XCTAssertNil(deletion.events)
    }

    func testInstallReportExcludesRegionAndDetailedEvents() throws {
        var state = UsageLedger()
        state.consentToInstallation(fresh: true, now: t, release: v)
        let request = try XCTUnwrap(state.next)
        let body = try JSONEncoder().encode(request)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["events", "install_id"])
        let events = try XCTUnwrap(payload["events"] as? [[String: String]])
        XCTAssertEqual(events, [["day": UsageDay.utc(t), "version": v, "name": "first_open", "channel": "unknown"]])
    }

    func testTurnOffDuringNoticeSurvivesRestart() throws {
        var state = UsageLedger()
        state.stop(erase: false)
        state = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(state.sharesInstallation)
        XCTAssertFalse(state.needsNotice)
        XCTAssertNil(state.id)
        XCTAssertNil(state.next)
    }

    func testReleaseDiscardsOldBehaviorQueueAndRetainsDeletion() throws {
        let id = UUID()
        let payload = """
        {"decided":true,"enabled":true,"deleting":false,"source":"github","id":"\(id)",
         "version":"1.297.0","day":"","seen":["ssh"],"pending":[
         {"day":"\(UsageDay.utc(t))","name":"active","version":"1.297.0","channel":"github"},
         {"day":"\(UsageDay.utc(t))","name":"first_open","version":"1.297.0","channel":"github"}]}
        """
        var state = try JSONDecoder().decode(UsageLedger.self, from: Data(payload.utf8))
        for days in [0, 1, 7, 30] {
            let now = t.addingTimeInterval(Double(days) * 86400)
            state.resumeForCurrentRelease(now: now, release: AppVersion.value)
            XCTAssertFalse(state.enabled)
            XCTAssertFalse(state.sharesInstallation)
            XCTAssertFalse(state.record(.ssh, now: now, release: AppVersion.value))
            XCTAssertTrue(state.pending.isEmpty)
            XCTAssertNil(state.next)
            state = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(state))
        }
        state.stop(erase: true)
        state.resumeForCurrentRelease(now: t, release: AppVersion.value)
        let deletion = try XCTUnwrap(state.next)
        XCTAssertEqual(deletion.install_id, id)
        XCTAssertNil(deletion.events)
        XCTAssertTrue(deletion.allowedInCurrentRelease)
    }

    func testReleaseOnlyAllowsOneUnattributedInstallationOrDeletion() throws {
        XCTAssertFalse(UsagePolicy.detailedReporting)
        var state = UsageLedger()
        state.consentToInstallation(fresh: true, now: t, release: v)
        let first = try XCTUnwrap(state.next)
        XCTAssertTrue(first.allowedInCurrentRelease)
        state.enroll(fresh: false, channel: .website, now: t, release: v)
        XCTAssertFalse(try XCTUnwrap(state.next).allowedInCurrentRelease)
        for (name, source) in [(UsageFeature.active, UsageSource.unknown), (.existing, .github), (.ssh, .unknown)] {
            let event = UsageDay(day: UsageDay.utc(t), version: v, name: name, channel: source)
            XCTAssertFalse(UsageRequest(install_id: first.install_id, events: [event]).allowedInCurrentRelease)
        }
        state.resumeForCurrentRelease(now: t, release: AppVersion.value)
        XCTAssertEqual(state.next?.events, first.events)
        state.confirm(first)
        state.resumeForCurrentRelease(now: t.addingTimeInterval(86400), release: AppVersion.value)
        XCTAssertNil(state.next)
    }

    func testLegacyChoicesArePreserved() throws {
        for allowed in [true, false] {
            let payload = """
            {"decided":true,"enabled":\(allowed),"deleting":false,"source":"unknown",
             "id":"\(UUID().uuidString)","version":"1.297.0","pending":[],"day":"","seen":[]}
            """
            var state = try JSONDecoder().decode(UsageLedger.self, from: Data(payload.utf8))
            state.resume(now: t, release: "1.298.0")
            XCTAssertFalse(state.needsNotice)
            XCTAssertEqual(state.enabled, allowed)
            XCTAssertEqual(state.sharesInstallation, allowed)
            XCTAssertEqual(state.pending.map(\.name), allowed ? [.upgrade, .active] : [])
        }
    }

    func testTurningOffDetailsRetainsOnlyPendingInstallation() throws {
        var state = UsageLedger()
        state.consentToInstallation(fresh: false, now: t, release: v)
        let first = try XCTUnwrap(state.next)
        state.enroll(fresh: false, channel: .homebrew, now: t, release: v)
        state.record(.ssh, now: t, release: v)
        XCTAssertEqual(state.pending.map(\.name), [.existing, .active, .ssh])
        state.stopDetails()
        XCTAssertEqual(state.next?.events, first.events)
        XCTAssertEqual(state.next?.install_id, first.install_id)
        state.stop(erase: false)
        XCTAssertNil(state.next)
        state.consentToInstallation(fresh: false, now: t, release: v)
        XCTAssertNil(state.next)
    }

    func testDeletingInstallOnlyDoesNotReenrollOnNextLaunch() throws {
        var state = UsageLedger()
        state.consentToInstallation(fresh: false, now: t, release: v)
        state.stop(erase: true)
        let deletion = try XCTUnwrap(state.next)
        XCTAssertNil(deletion.events)
        state.confirm(deletion)
        XCTAssertNil(state.id)
        XCTAssertFalse(state.sharesInstallation)
        XCTAssertFalse(state.needsNotice)
    }

    func testDetailsDefaultOffAndNoBackfill() {
        var state = UsageLedger()
        XCTAssertFalse(state.record(.local, now: t, release: v))
        XCTAssertNil(state.next)
        XCTAssertNil(state.id)
        state.stop(erase: false)
        state.enroll(fresh: true, channel: .unknown, now: t, release: v)
        XCTAssertEqual(state.pending.map(\.name), [.existing, .active])
    }

    func testFreshAndUpgradeAcrossRestart() throws {
        var state = UsageLedger()
        state.enroll(fresh: true, channel: .homebrew, now: t, release: "1.295.0")
        XCTAssertEqual(state.pending.map(\.name), [.firstOpen, .active])
        let sent = try XCTUnwrap(state.next)
        state = try JSONDecoder().decode(UsageLedger.self, from: JSONEncoder().encode(state))
        state.resume(now: t, release: v)
        state.confirm(sent)
        state.resume(now: t, release: v)
        XCTAssertEqual(state.pending.map(\.name), [.upgrade])
        XCTAssertEqual(state.pending.first?.channel, .homebrew)
        XCTAssertEqual(state.id, sent.install_id)
    }

    func testDedupAndAcknowledgementPreserveNewEvents() throws {
        var state = UsageLedger()
        state.enroll(fresh: false, channel: .website, now: t, release: v)
        let sent = try XCTUnwrap(state.next)
        for _ in 0..<100 { state.record(.ssh, now: t, release: v) }
        state.confirm(sent)
        XCTAssertEqual(state.pending.map(\.name), [.ssh])
        state.record(.ssh, now: t.addingTimeInterval(86400), release: v)
        XCTAssertEqual(state.pending.count, 2)
        state.prune(t.addingTimeInterval(8 * 86400))
        XCTAssertEqual(state.pending.count, 1)
    }

    func testStopEraseAndDelayedResponse() throws {
        var state = UsageLedger()
        state.enroll(fresh: true, channel: .github, now: t, release: v)
        let old = try XCTUnwrap(state.next)
        state.stop(erase: false)
        XCTAssertNil(state.next)
        XCTAssertTrue(state.pending.isEmpty)
        state.stop(erase: true)
        let deletion = try XCTUnwrap(state.next)
        XCTAssertNil(deletion.events)
        state.confirm(old)
        state.enroll(fresh: false, channel: .unknown, now: t, release: v)
        XCTAssertFalse(state.enabled)
        state.confirm(deletion)
        XCTAssertNil(state.id)
        state.enroll(fresh: true, channel: .unknown, now: t, release: v)
        state.confirm(deletion)
        XCTAssertNotNil(state.id)
        XCTAssertNotEqual(state.id, old.install_id)
        XCTAssertEqual(state.pending.first?.name, .existing)
    }

    func testStrictAckAndWireKeys() throws {
        var state = UsageLedger()
        state.enroll(fresh: true, channel: .unknown, now: t, release: v)
        let request = try XCTUnwrap(state.next)
        let body = try JSONEncoder().encode(request)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(payload.keys), ["events","install_id"])
        let event = try XCTUnwrap((payload["events"] as? [[String:String]])?.first)
        XCTAssertEqual(Set(event.keys), ["name","day","version","channel"])
        XCTAssertEqual(event["name"], "first_open")
        let ack = Data(#"{"code":0,"data":{"stored":true,"deleted":false}}"#.utf8)
        XCTAssertTrue(request.accepted(status: 200, body: ack))
        XCTAssertFalse(request.accepted(status: 503, body: ack))
        XCTAssertFalse(request.accepted(status: 200, body: Data()))
        state.stop(erase: true)
        XCTAssertFalse(try XCTUnwrap(state.next).accepted(status: 200, body: ack))
    }
}
