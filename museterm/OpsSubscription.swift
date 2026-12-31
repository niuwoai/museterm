import Combine
import Foundation
import Security
import LocalAuthentication

struct OpsLicenseState: Codable {
    // Preserve the original trial date. Never deserialize a former provider's key as a Creem grant.
    enum CodingKeys: String, CodingKey { case trialStarted, grant = "creemGrant", denied }
    var trialStarted: Date?
    var grant: OpsGrant?
    var denied = false

    static let trialLength: TimeInterval = 14 * 86400
    var trialEnd: Date? { trialStarted?.addingTimeInterval(Self.trialLength) }

    func product(at now: Date, catalog: OpsCatalog?) -> OpsCatalog.Product? {
        guard !denied, let grant, grant.verified <= now, now < grant.validUntil,
              let catalog, grant.matches(catalog) else { return nil }
        return catalog.products.first { $0.id == grant.product }
    }

    func tier(at now: Date, catalog: OpsCatalog?) -> OpsPlanTier {
        if let item = product(at: now, catalog: catalog) { return item.plan }
        guard grant == nil, let start = trialStarted, let end = trialEnd,
              start <= now, now < end else { return .free }
        return .agency
    }
}

struct OpsLicenseStorage {
    var read: () throws -> OpsLicenseState
    var write: (OpsLicenseState) throws -> Void

    private static let service = "im.some.museterm.ops-licensing"
    private static var query: [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                kSecAttrAccount as String: "subscription-v1", kSecUseAuthenticationContext as String: context]
    }

    static let local = OpsLicenseStorage(read: {
        var data: Data
        if MuseTermKeychain.isUsingInMemoryTestStorage {
            let text = MuseTermKeychain.load(account: "subscription-v1", serviceName: service)
            if text.isEmpty { return OpsLicenseState() }
            data = Data(text.utf8)
        } else {
            var lookup = query
            lookup[kSecReturnData as String] = true
            var result: CFTypeRef?
            let status = SecItemCopyMatching(lookup as CFDictionary, &result)
            if status == errSecItemNotFound { return OpsLicenseState() }
            guard status == errSecSuccess, let item = result as? Data else { throw OpsLicenseError.storage }
            data = item
        }
        return try JSONDecoder().decode(OpsLicenseState.self, from: data)
    }, write: { state in
        let data = try JSONEncoder().encode(state)
        if MuseTermKeychain.isUsingInMemoryTestStorage {
            try MuseTermKeychain.save(String(decoding: data, as: UTF8.self), account: "subscription-v1", serviceName: service)
            return
        }
        let values = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecSuccess { return }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard status == errSecItemNotFound, SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
            throw OpsLicenseError.storage
        }
    })
}

@MainActor
final class OpsSubscription: ObservableObject {
    static let shared = OpsSubscription(catalog: OpsCatalog.bundled(), storage: .local)
    static let freeLimit = 3
    @Published private(set) var state = OpsLicenseState()
    @Published private(set) var error: OpsLicenseError?
    @Published private(set) var busy = false
    @Published private var clock = Date()
    let catalog: OpsCatalog?
    private let storage: OpsLicenseStorage
    private let api: OpsLicenseAPI
    private let now: () -> Date
    private var retryAfter = Date.distantPast
    var plan: OpsPlanTier { state.tier(at: now(), catalog: catalog) }

    init(catalog: OpsCatalog?, storage: OpsLicenseStorage, api: OpsLicenseAPI? = nil,
         now: @escaping () -> Date = Date.init) {
        self.catalog = catalog?.valid == true ? catalog : nil
        self.storage = storage
        self.api = api ?? OpsLicenseAPI()
        self.now = now
        clock = now()
        reload()
    }

    func reload() {
        guard !busy else { return }
        do {
            var loaded = try storage.read()
            if let grant = loaded.grant, let catalog, !grant.matches(catalog) {
                loaded.grant = nil
                loaded.denied = false
            }
            state = loaded
            error = nil
        }
        catch { self.error = .storage; state = OpsLicenseState() }
    }

    private func save(_ value: OpsLicenseState) throws {
        do { try storage.write(value); state = value; error = nil }
        catch { throw OpsLicenseError.storage }
    }

    func startTrial() {
        guard !busy else { return }
        reload()
        guard error == nil else { return }
        guard state.trialStarted == nil, state.grant == nil else { error = .trialUsed; return }
        do { try save(OpsLicenseState(trialStarted: now())); clock = now(); ProductUsage.shared.record(.trial) }
        catch { self.error = .storage }
    }

    // Foreground only. No network calls unless the user activated a license.
    func tick() {
        let date = now()
        if state.tier(at: clock, catalog: catalog) != plan { clock = date }
        guard !busy, let grant = state.grant, !state.denied, catalog != nil, date >= retryAfter,
              date.timeIntervalSince(grant.verified) >= 24 * 3600 ||
                (grant.expires.map { $0 <= date } ?? false) else { return }
        retryAfter = date.addingTimeInterval(3600)
        Task { await refresh() }
    }

    func activate(_ key: String) async {
        guard !busy, state.grant == nil, error != .storage else { return }
        await verify(key.trimmingCharacters(in: .whitespacesAndNewlines), instance: nil)
    }

    func refresh() async {
        guard !busy, let grant = state.grant else { return }
        await verify(grant.key, instance: grant.instance)
    }

    private func verify(_ key: String, instance: String?) async {
        guard let catalog else { error = .unavailable; return }
        busy = true
        defer { busy = false }
        do {
            let grant = try await api.verify(key, instance: instance, catalog: catalog, now: now())
            var updated = state
            updated.grant = grant
            updated.denied = false
            do {
                try save(updated)
                clock = now()
                if instance == nil && catalog.mode == .prod { ProductUsage.shared.record(.license) }
            }
            catch {
                if instance == nil {
                    // Best effort release of a newly allocated seat on local write failure.
                    do { try await api.release(grant, catalog: catalog) }
                    catch { self.error = .storage }
                }
                self.error = .storage
            }
        } catch OpsLicenseError.invalid {
            if instance != nil {
                state.denied = true
                do { try save(state) } catch { self.error = .storage; return }
            }
            error = .invalid
        } catch let issue as OpsLicenseError {
            error = issue
        } catch { self.error = .offline }
    }

    func deactivate() async {
        guard !busy, let grant = state.grant, let catalog, grant.matches(catalog) else { return }
        busy = true
        defer { busy = false }
        do {
            try await api.release(grant, catalog: catalog)
        } catch OpsLicenseError.invalid {
            guard state.denied else { error = .invalid; return }
        } catch let issue as OpsLicenseError {
            error = issue
            return
        } catch { self.error = .offline; return }
        var cleared = state
        cleared.grant = nil
        cleared.denied = false
        do { try save(cleared) }
        catch {
            state.denied = true
            self.error = .storage
        }
    }
}

extension OpsAutomationState {
    func scheduledHosts(replacing draft: OpsSchedule? = nil) -> Set<UUID> {
        let all = schedules.filter { $0.id != draft?.id } + (draft.map { [$0] } ?? [])
        return all.filter(\.enabled).reduce(into: Set<UUID>()) { result, item in
            if let group = customer(item.customerID) { result.formUnion(group.members) }
        }
    }

    func authorize(_ draft: OpsSchedule, plan: OpsPlanTier) throws {
        guard plan == .free, draft.enabled else { return }
        let updated = scheduledHosts(replacing: draft)
        if updated.count > OpsSubscription.freeLimit && !updated.isSubset(of: scheduledHosts()) {
            throw OpsLicenseError.capacity
        }
    }

    func authorizeBrand(for id: UUID, plan: OpsPlanTier) throws {
        if plan != .agency && customer(id)?.brand == nil &&
            customers.contains(where: { $0.id != id && $0.brand != nil }) { throw OpsLicenseError.branding }
    }
}
