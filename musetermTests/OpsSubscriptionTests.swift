import SwiftUI
import XCTest
@testable import museterm

@MainActor
final class OpsSubscriptionTests: XCTestCase {
    private var time = Date(timeIntervalSince1970: 1_800_000_000)
    private var record = OpsLicenseState()
    private var requests = [String]()
    private var storeID = "sto_fixture"
    private var productID = "prod_proMonthly"
    private var mode = "test"
    private var replyCode = 200
    private var expiry: String?
    private var instance = "lki_fixture"
    private var licenseStatus = "active"
    private var deviceStatus = "active"
    private var billingURL: URL?
    private var entitlement: [String: Any] = [:]
    private var storageFailure = false

    private func catalog() throws -> OpsCatalog {
        func product(_ id: String, _ plan: OpsPlanTier, _ annual: Bool) -> OpsCatalog.Product {
            .init(id: id, plan: plan, annual: annual, checkout: URL(string: "https://creem.io/test/product/" + id)!)
        }
        return OpsCatalog(mode: .test, store: "sto_fixture", products: [
            product("prod_proMonthly", .pro, false), product("prod_proYearly", .pro, true),
            product("prod_agencyMonthly", .agency, false), product("prod_agencyYearly", .agency, true)
        ], entitlementURL: billingURL)
    }

    private func make(configured: Bool = true) throws -> OpsSubscription {
        let vault = OpsLicenseStorage(read: { self.record }, write: {
            if self.storageFailure { throw OpsLicenseError.storage }
            self.record = $0
        })
        let api = OpsLicenseAPI(transport: { [self] request in
            XCTAssertNil(request.url?.query)
            XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            let method = try XCTUnwrap(request.url?.lastPathComponent)
            requests.append(method)
            let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            if method == "entitlements" {
                XCTAssertEqual(request.url, billingURL)
                XCTAssertEqual(body, ["license":"lk_fixture"])
                return (200, try JSONSerialization.data(withJSONObject: entitlement))
            }
            XCTAssertEqual(request.url?.host, "test-api.creem.io")
            XCTAssertEqual(request.url?.path, "/v1/client/licenses/" + method)
            XCTAssertEqual(body["key"], "fixture")
            if method == "activate" { XCTAssertTrue(body["instance_name"]?.hasPrefix("MuseTerm-") == true) }
            if method == "deactivate" { XCTAssertEqual(body["instance_id"], "lki_fixture") }
            var json: [String: Any] = [
                "mode": mode, "store_id": storeID, "product_id": productID,
                "id": "lk_fixture", "key": "fixture", "status": licenseStatus
            ]
            json["expires_at"] = expiry
            if method == "validate" && body["instance_id"] == nil {
                if licenseStatus == "active" { json["status"] = "inactive" }
                json["instance"] = NSNull()
            } else {
                json["instance"] = ["id": instance, "mode": mode,
                                    "status": method == "deactivate" ? "deactivated" : deviceStatus]
            }
            return (replyCode, try JSONSerialization.data(withJSONObject: json))
        })
        return OpsSubscription(catalog: configured ? try catalog() : nil, storage: vault, api: api, now: { self.time })
    }

    func testLegacyStateRetainsTrialWithoutSendingOldKey() throws {
        let data = Data(#"{"trialStarted":100,"denied":false,"grant":{"key":"old","variant":1,"store":2}}"#.utf8)
        record = try JSONDecoder().decode(OpsLicenseState.self, from: data)
        let service = try make()
        service.tick()
        XCTAssertNil(service.state.grant)
        XCTAssertNotNil(service.state.trialStarted)
        XCTAssertTrue(requests.isEmpty)
    }

    func testCatalogRequiresDistinctProductsAndExactCreemLinks() throws {
        let valid = try catalog()
        XCTAssertTrue(valid.valid)
        let encoded = String(decoding: try JSONEncoder().encode(valid), as: UTF8.self)
        for (from, to) in [("creem.io","creem.io.invalid"), ("prod_proYearly","prod_proMonthly"), ("test","prod")] {
            let changed = Data(encoded.replacingOccurrences(of: from, with: to).utf8)
            XCTAssertFalse(try JSONDecoder().decode(OpsCatalog.self, from: changed).valid)
        }
    }

    func testWrongEnvironmentNeverActivates() async throws {
        mode = "prod"
        let service = try make()
        await service.activate("fixture")
        XCTAssertEqual(service.error, .invalid)
        XCTAssertEqual(requests, ["validate"])
    }

    func testDeactivatedInstanceIsNotAnActiveLicense() async throws {
        let service = try make()
        await service.activate("fixture")
        deviceStatus = "deactivated"
        await service.refresh()
        XCTAssertEqual(service.plan, .free)
        XCTAssertTrue(record.denied)
    }

    func testRecurringEntitlementLimitsGraceAndHonorsEarlyCancellation() async throws {
        billingURL = URL(string: "https://billing.invalid/v1/entitlements")
        let service = try make()
        entitlement = ["active": true, "product":"prod_agencyYearly", "until": Int64(time.timeIntervalSince1970 + 60) * 1000]
        await service.activate("fixture")
        XCTAssertEqual(service.plan, .agency)
        XCTAssertEqual(requests, ["validate", "entitlements", "activate"])
        time.addTimeInterval(60)
        XCTAssertEqual(service.plan, .free)
        entitlement["until"] = Int64(time.timeIntervalSince1970 + 3600) * 1000
        await service.refresh()
        XCTAssertEqual(service.plan, .agency)
        entitlement = ["active":false]
        await service.refresh()
        XCTAssertTrue(record.denied)
        XCTAssertEqual(service.plan, .free)
    }

    func testRateLimitPreservesGrace() async throws {
        let service = try make()
        await service.activate("fixture")
        replyCode = 429
        await service.refresh()
        XCTAssertEqual(service.plan, .pro)
        XCTAssertEqual(service.error, .rateLimited)
    }

    func testDeviceAlreadyReleasedCanBeRemovedAfterExplicitDenial() async throws {
        let service = try make()
        await service.activate("fixture")
        deviceStatus = "deactivated"
        await service.refresh()
        replyCode = 400
        await service.deactivate()
        XCTAssertNil(record.grant)
        XCTAssertEqual(service.plan, .free)
    }

    func testReleaseStorageErrorDoesNotHideTheFailedWrite() async throws {
        let service = try make()
        await service.activate("fixture")
        storageFailure = true
        await service.deactivate()
        XCTAssertEqual(service.error, .storage)
        XCTAssertEqual(service.plan, .free)
        XCTAssertNotNil(service.state.grant)
    }

    func testOneTrialPersistsAndExpiresWithoutCallingStore() throws {
        let service = try make(configured: false)
        XCTAssertEqual(service.plan, .free)
        service.startTrial()
        let restored = try make(configured: false)
        XCTAssertEqual(restored.plan, .agency)
        time.addTimeInterval(14 * 86400)
        XCTAssertEqual(restored.plan, .free)
        restored.startTrial()
        XCTAssertEqual(restored.error, .trialUsed)
        XCTAssertEqual(restored.plan, .free)
        XCTAssertTrue(requests.isEmpty)
    }

    func testDisabledStoreDoesNotActivateOrExposeCheckout() async throws {
        let service = try make(configured: false)
        await service.activate("fixture")
        XCTAssertNil(service.catalog)
        XCTAssertEqual(service.error, .unavailable)
        XCTAssertEqual(service.plan, .free)
        XCTAssertTrue(requests.isEmpty)
        let host = OpsAutomation(file: nil, history: OpsHistory(file: nil), profiles: { [] })
        let view = NSHostingView(rootView: OpsSubscriptionPanel(subscription: service, automation: host))
        XCTAssertGreaterThan(view.fittingSize.width, 0)
    }

    func testActivationRenewalTierChangeAndRelease() async throws {
        let service = try make()
        await service.activate("fixture")
        XCTAssertEqual(service.plan, .pro)
        XCTAssertEqual(requests, ["validate", "activate"])
        let restored = try make()
        XCTAssertEqual(restored.plan, .pro)
        time.addTimeInterval(600)
        productID = "prod_agencyMonthly"
        await restored.refresh()
        XCTAssertEqual(restored.plan, .agency)
        XCTAssertEqual(record.grant?.verified, time)
        await restored.deactivate()
        XCTAssertEqual(restored.plan, .free)
        XCTAssertNil(record.grant)
        XCTAssertEqual(requests.last, "deactivate")
    }

    func testRejectsOtherStoreOrUnknownProductBeforeActivation() async throws {
        let service = try make()
        storeID = "sto_other"
        await service.activate("fixture")
        XCTAssertEqual(service.error, .invalid)
        storeID = "sto_fixture"
        productID = "prod_other"
        await service.activate("fixture")
        XCTAssertEqual(requests, ["validate", "validate"])
        XCTAssertEqual(service.plan, .free)
    }

    func testExplicitRevocationDoesNotAllowOfflineGrace() async throws {
        let service = try make()
        await service.activate("fixture")
        replyCode = 404
        await service.refresh()
        XCTAssertEqual(service.plan, .free)
        XCTAssertEqual(try make().plan, .free)
        XCTAssertTrue(record.denied)
    }

    func testTransientNetworkFailureHasBoundedGraceAndCanRecover() async throws {
        let service = try make()
        await service.activate("fixture")
        replyCode = 503
        time.addTimeInterval(71 * 3600)
        await service.refresh()
        XCTAssertEqual(service.error, .offline)
        XCTAssertEqual(service.plan, .pro)
        time.addTimeInterval(3600)
        XCTAssertEqual(service.plan, .free)
        replyCode = 200
        await service.refresh()
        XCTAssertEqual(service.plan, .pro)
        instance = "another"
        await service.refresh()
        XCTAssertEqual(service.plan, .free)
    }

    func testSubscriptionExpiryCapsOfflineUse() async throws {
        let service = try make()
        expiry = ISO8601DateFormatter().string(from: time.addingTimeInterval(120))
        await service.activate("fixture")
        XCTAssertEqual(service.plan, .pro)
        time.addTimeInterval(120)
        XCTAssertEqual(service.plan, .free)
    }

    func testLocalWriteFailureReleasesAllocatedSeat() async throws {
        let service = try make()
        storageFailure = true
        await service.activate("fixture")
        XCTAssertEqual(service.error, .storage)
        XCTAssertEqual(service.plan, .free)
        XCTAssertEqual(requests.last, "deactivate")
    }

    func testFreeCountsUniqueEnabledHostsAndKeepsExistingApprovals() throws {
        let profiles = (0...3).map { SSHConnectionProfile(name: "Server \($0)", host: "host\($0).invalid") }
        let service = OpsAutomation(file: nil, history: OpsHistory(file: nil), profiles: { profiles })
        service.subscription = try make(configured: false)
        let first = OpsCustomer(name: "First", members: Set(profiles.prefix(3).map(\.id)))
        let second = OpsCustomer(name: "Second", members: [profiles[3].id])
        try service.saveCustomer(first)
        try service.saveCustomer(second)
        func enable(_ group: OpsCustomer) throws {
            var schedule = OpsSchedule(customerID: group.id)
            schedule.enabled = true
            try service.saveSchedule(schedule, confirmed: group.profiles(in: profiles), productionApproved: true)
        }
        try enable(first)
        try enable(first)
        XCTAssertEqual(service.state.scheduledHosts().count, 3)
        XCTAssertThrowsError(try enable(second)) { XCTAssertEqual($0 as? OpsLicenseError, .capacity) }
        try service.saveBrand(OpsBrand(), for: first.id)
        XCTAssertThrowsError(try service.saveBrand(OpsBrand(), for: second.id))
        service.subscription.startTrial()
        try enable(second)
        try service.saveBrand(OpsBrand(), for: second.id)
        time.addTimeInterval(15 * 86400)
        XCTAssertEqual(service.subscription.plan, .free)
        XCTAssertEqual(service.state.scheduledHosts().count, 4)
        XCTAssertNotNil(service.state.customer(second.id)?.brand)
        try service.saveBrand(nil, for: second.id)
        XCTAssertThrowsError(try service.saveBrand(OpsBrand(), for: second.id))
    }
}
