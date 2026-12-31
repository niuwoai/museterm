import Foundation

enum OpsPlanTier: String, Codable, CaseIterable {
    case free, pro, agency
    var title: String { L10n.string("ops.plan." + rawValue) }
}

enum OpsLicenseError: String, LocalizedError {
    case invalid, offline, storage, trialUsed, capacity, branding, unavailable, activationLimit, rateLimited, pending
    nonisolated var errorDescription: String? { L10n.string("ops.plan.error." + rawValue) }
}

// Only public IDs and hosted checkout links are bundled, never a merchant credential.
struct OpsCatalog: Codable {
    enum Mode: String, Codable {
        case test, prod
        var host: String { self == .prod ? "api.creem.io" : "test-api.creem.io" }
    }

    struct Product: Codable {
        let id: String
        let plan: OpsPlanTier
        let annual: Bool
        let checkout: URL
    }
    let mode: Mode
    let store: String
    let products: [Product]

    // The recurring access endpoint receives license IDs only. No private Creem key.
    let entitlementURL: URL?

    static let billingPortal = URL(string: "https://creem.io/portal/login")!

    var valid: Bool {
        if let url = entitlementURL {
            guard url.scheme == "https", url.host?.isEmpty == false, url.path == "/v1/entitlements",
                  url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil
            else { return false }
        } else if mode == .prod { return false }
        guard store.range(of: #"\Asto_[A-Za-z0-9_-]{1,96}\z"#, options: .regularExpression) != nil,
              products.count == 4, Set(products.map(\.id)).count == products.count,
              Set(products.map { $0.plan.rawValue + String($0.annual) }).count == products.count
        else { return false }
        return products.allSatisfy { item in
            guard item.plan != .free,
                  item.id.range(of: #"\Aprod_[A-Za-z0-9_-]{1,96}\z"#, options: .regularExpression) != nil
            else { return false }
            let path = mode == .prod ? "/" : "/test/"
            return ["creem.io", "www.creem.io"].contains { host in
                ["product", "payment"].contains { route in
                    item.checkout.absoluteString == "https://" + host + path + route + "/" + item.id
                }
            }
        }
    }

    static func bundled() -> Self? {
        guard let url = Bundle.main.url(forResource: "OpsCatalog", withExtension: "json"),
              let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(Self.self, from: data),
              value.valid else { return nil }
        #if !DEBUG
        guard value.mode == .prod else { return nil }
        #endif
        return value
    }
}

struct OpsGrant: Codable {
    let key: String
    let instance: String
    let mode: OpsCatalog.Mode
    let store: String
    let product: String
    let verified: Date
    let expires: Date?
    var validUntil: Date { min(expires ?? .distantFuture, verified.addingTimeInterval(72 * 3600)) }

    func matches(_ catalog: OpsCatalog) -> Bool {
        mode == catalog.mode && store == catalog.store
    }
}

struct OpsLicenseAPI {
    enum Action: String { case activate, validate, deactivate }
    struct Response: Decodable {
        struct Instance: Decodable {
            let id: String
            let mode: String
            let status: String
        }
        let id: String
        let mode: String
        let store_id: String
        let product_id: String
        let key: String
        let status: String
        let expires_at: String?
        let instance: Instance?
    }

    var transport: (URLRequest) async throws -> (Int, Data) = { request in
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: OpsNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OpsLicenseError.offline }
        return (http.statusCode, data)
    }

    private func request(_ action: Action, catalog: OpsCatalog, key: String,
                         instance: String? = nil) async throws -> Response {
        guard catalog.valid, let url = URL(string: "https://\(catalog.mode.host)/v1/client/licenses/" + action.rawValue)
        else { throw OpsLicenseError.unavailable }
        guard !key.isEmpty, key.utf8.count <= 256,
              key.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil
        else { throw OpsLicenseError.invalid }

        var fields = ["key": key]
        if action == .activate { fields["instance_name"] = "MuseTerm-" + UUID().uuidString }
        else { fields["instance_id"] = instance }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(fields)
        let (status, data) = try await transport(request)
        if status == 429 { throw OpsLicenseError.rateLimited }
        if status == 404 { throw OpsLicenseError.invalid }
        if status == 400 && action != .validate {
            struct Problem: Decodable { let message: [String] }
            if action == .activate, let error = try? JSONDecoder().decode(Problem.self, from: data),
               error.message.contains("Activation limit reached") { throw OpsLicenseError.activationLimit }
            throw OpsLicenseError.invalid
        }
        guard status == 200, let reply = try? JSONDecoder().decode(Response.self, from: data)
        else { throw OpsLicenseError.offline }
        guard reply.key == key, reply.mode == catalog.mode.rawValue, reply.store_id == catalog.store,
              !reply.id.isEmpty, catalog.products.contains(where: { $0.id == reply.product_id })
        else { throw OpsLicenseError.invalid }
        return reply
    }

    private func expiry(_ response: Response, now: Date) throws -> Date? {
        guard let text = response.expires_at else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text), date > now
        else { throw OpsLicenseError.invalid }
        return date
    }

    func verify(_ key: String, instance: String?, catalog: OpsCatalog, now: Date) async throws -> OpsGrant {
        let check = try await request(.validate, catalog: catalog, key: key, instance: instance)
        // A never-activated Creem license is inactive. Only preflight may accept that state.
        guard check.status == "active" || (instance == nil && check.status == "inactive")
        else { throw OpsLicenseError.invalid }
        let originalExpiry = try expiry(check, now: now)
        let billing = try await subscription(check, catalog: catalog, now: now)
        let reply = instance == nil ? try await request(.activate, catalog: catalog, key: key) : check
        guard reply.id == check.id, reply.product_id == check.product_id, reply.status == "active",
              let device = reply.instance, device.mode == reply.mode, device.status == "active",
              !device.id.isEmpty, instance == nil || instance == device.id
        else { throw OpsLicenseError.invalid }
        return OpsGrant(key: key, instance: device.id, mode: catalog.mode, store: catalog.store,
                        product: billing?.product ?? reply.product_id, verified: now,
                        expires: try [originalExpiry, expiry(reply, now: now), billing?.end].compactMap { $0 }.min())
    }

    private struct Entitlement: Decodable {
        let active: Bool
        let product: String?
        let until: Int64?
        var end: Date? { until.map { Date(timeIntervalSince1970: Double($0) / 1000) } }
    }

    private func subscription(_ license: Response, catalog: OpsCatalog, now: Date) async throws -> Entitlement? {
        guard let url = catalog.entitlementURL else { return nil } // isolated test catalog only
        var check = URLRequest(url: url, timeoutInterval: 12)
        check.httpMethod = "POST"
        check.setValue("application/json", forHTTPHeaderField: "Content-Type")
        check.httpBody = try JSONEncoder().encode(["license": license.id])
        let (status, data) = try await transport(check)
        if status == 404 { throw OpsLicenseError.pending }
        guard status == 200, let result = try? JSONDecoder().decode(Entitlement.self, from: data)
        else { throw OpsLicenseError.offline }
        guard result.active, let end = result.end, end > now,
              catalog.products.contains(where: { $0.id == result.product }) else { throw OpsLicenseError.invalid }
        return result
    }

    func release(_ grant: OpsGrant, catalog: OpsCatalog) async throws {
        guard grant.matches(catalog) else { throw OpsLicenseError.unavailable }
        let reply = try await request(.deactivate, catalog: catalog, key: grant.key, instance: grant.instance)
        guard let device = reply.instance, device.id == grant.instance, device.mode == reply.mode,
              device.status == "deactivated" else { throw OpsLicenseError.invalid }
    }
}
