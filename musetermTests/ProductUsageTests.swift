import XCTest
@testable import museterm

final class ProductUsageTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)
    private let v = "1.296.0"

    func testDefaultOffAndNoBackfill() {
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
