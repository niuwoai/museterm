import Foundation
@preconcurrency import LocalAuthentication
import Security

nonisolated struct MuseTermSecretEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String

    var reference: String { "muse-secret-ref:\(id.uuidString.lowercased())" }
}

nonisolated enum MuseTermSecretError: Error, Sendable {
    case invalidName, invalidValue, biometricUnavailable, denied, expired, busy, storage(OSStatus)

    var toolCode: String {
        switch self {
        case .invalidName, .invalidValue: "invalid_secret_request"
        case .biometricUnavailable: "secret_touch_id_unavailable"
        case .denied: "secret_approval_denied"
        case .expired: "secret_approval_expired"
        case .busy: "secret_request_busy"
        case .storage(errSecMissingEntitlement): "secret_vault_signing_required"
        case .storage: "secret_vault_unavailable"
        }
    }
}

extension MuseTermSecretError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .invalidName: NSLocalizedString("secrets.error.name", comment: "")
        case .invalidValue: NSLocalizedString("secrets.error.value", comment: "")
        case .biometricUnavailable: NSLocalizedString("secrets.error.biometry", comment: "")
        case .denied: NSLocalizedString("secrets.error.denied", comment: "")
        case .expired: NSLocalizedString("secrets.error.expired", comment: "")
        case .busy: NSLocalizedString("secrets.error.busy", comment: "")
        case .storage(errSecMissingEntitlement): NSLocalizedString("secrets.error.signing", comment: "")
        case .storage(let status): String(format: NSLocalizedString("secrets.error.storage", comment: ""), Int(status))
        }
    }
}

nonisolated enum MuseTermSecretFormat {
    static let prefix = "sk-museterm-"
    static let entropyByteCount = 32
    static let maxNameLength = 64
    static let maxValueByteCount = 16_384

    static func name(_ candidate: String) throws -> String {
        let name = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= maxNameLength,
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              !TerminalSecretBoundary.containsCredential(name) else { throw MuseTermSecretError.invalidName }
        return name
    }

    static func value(_ candidate: String?) throws -> Data {
        if let candidate {
            guard !candidate.isEmpty, candidate.utf8.count <= maxValueByteCount else {
                throw MuseTermSecretError.invalidValue
            }
            return Data(candidate.utf8)
        }
        var bytes = Data(count: entropyByteCount)
        let result = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return errSecAllocate }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, base)
        }
        guard result == errSecSuccess else { throw MuseTermSecretError.storage(result) }
        let body = bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Data((prefix + body).utf8)
    }
}

/// Dedicated data-protection keychain service. There is intentionally no legacy,
/// file-backed, or password-authenticated fallback for this vault.
actor MuseTermSecretKeychain {
    private let service: String

    init(service: String = "im.some.museterm.local-secret-vault") { self.service = service }

    nonisolated static var signedAccessGroup: String? {
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        return SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) as? String
    }

    func list() throws -> [MuseTermSecretEntry] {
        let context = LAContext()
        defer { context.invalidate() }
        context.interactionNotAllowed = true
        var query = try self.query(context: context)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try Self.requireSuccess(status)
        guard let items = result as? [[String: Any]] else { throw MuseTermSecretError.storage(errSecDecode) }
        return items.compactMap { item in
            guard let account = item[kSecAttrAccount as String] as? String,
                  let id = UUID(uuidString: account), let name = item[kSecAttrLabel as String] as? String else { return nil }
            return MuseTermSecretEntry(id: id, name: name)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func add(_ entry: MuseTermSecretEntry, value: Data, authorization: MuseTermSecretAuthorization,
             requestProof: MuseTermSecretRequestProof?) throws {
        var item = try self.query(context: authorization.context, id: entry.id)
        item[kSecAttrLabel as String] = entry.name
        item[kSecValueData as String] = value
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                           .biometryCurrentSet, &error) else {
            _ = error?.takeRetainedValue()
            throw MuseTermSecretError.storage(errSecParam)
        }
        item[kSecAttrAccessControl as String] = access
        try authorization.consume()
        try requestProof?.check()
        try Self.requireSuccess(SecItemAdd(item as CFDictionary, nil))
    }

    func read(_ id: UUID, authorization: MuseTermSecretAuthorization) throws -> String {
        try authorization.consume()
        var query = try self.query(context: authorization.context, id: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try Self.requireSuccess(SecItemCopyMatching(query as CFDictionary, &result))
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            throw MuseTermSecretError.storage(errSecDecode)
        }
        return value
    }

    func update(_ entry: MuseTermSecretEntry, replacement: Data?, authorization: MuseTermSecretAuthorization) throws {
        try authorization.consume()
        var attributes: [String: Any] = [kSecAttrLabel as String: entry.name]
        if let replacement { attributes[kSecValueData as String] = replacement }
        try Self.requireSuccess(SecItemUpdate(try self.query(context: authorization.context, id: entry.id) as CFDictionary,
                                             attributes as CFDictionary))
    }

    func delete(_ id: UUID, authorization: MuseTermSecretAuthorization) throws {
        try authorization.consume()
        try Self.requireSuccess(SecItemDelete(try self.query(context: authorization.context, id: id) as CFDictionary))
    }

    private func query(context: LAContext, id: UUID? = nil) throws -> [String: Any] {
        guard let accessGroup = Self.signedAccessGroup else { throw MuseTermSecretError.storage(errSecMissingEntitlement) }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
            kSecUseAuthenticationContext as String: context
        ]
        if let id { query[kSecAttrAccount as String] = id.uuidString }
        return query
    }

    private static func requireSuccess(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw MuseTermSecretError.storage(status) }
    }
}

// The context is configured before being sent to the keychain actor and used
// for one synchronous Security call. LAContext.invalidate supports cancellation.
nonisolated final class MuseTermSecretAuthorization: @unchecked Sendable {
    let context: LAContext
    private let deadline: ContinuousClock.Instant
    private let lock = NSLock()
    private var consumed = false

    init(context: LAContext, deadline: ContinuousClock.Instant) {
        self.context = context
        self.deadline = deadline
    }

    func consume() throws {
        try Task.checkCancellation()
        lock.lock()
        defer { lock.unlock() }
        guard !consumed else { throw MuseTermSecretError.denied }
        guard ContinuousClock.now < deadline else { throw MuseTermSecretError.expired }
        consumed = true
    }
}

nonisolated struct MuseTermSecretRequestProof: Sendable {
    let file: URL
    let deadline: ContinuousClock.Instant

    func check() throws {
        guard ContinuousClock.now < deadline else { throw MuseTermSecretError.expired }
        guard FileManager.default.fileExists(atPath: file.path) else { throw CancellationError() }
    }
}

@MainActor
struct MuseTermSecretReadSession {
    let context: LAContext
    let entryID: UUID
    let deadline: ContinuousClock.Instant

    func allows(_ requestedEntry: UUID?, at now: ContinuousClock.Instant) -> Bool {
        requestedEntry == entryID && now < deadline
    }
}

@MainActor
final class MuseTermSecretVault {
    static let shared = MuseTermSecretVault()
    static let displayLifetime: Duration = .seconds(15)
    private static let authenticationTimeout: Duration = .seconds(30)
    private static let grantLifetime: Duration = .seconds(5)
    private static let reuseCacheLifetime: Duration = .seconds(60)

    private let keychain = MuseTermSecretKeychain()
    private var authorizing = false
    private var readSession: MuseTermSecretReadSession?
    private var readSessionExpiry: Task<Void, Never>?

    func endReadSession() {
        readSessionExpiry?.cancel()
        readSessionExpiry = nil
        readSession?.context.invalidate()
        readSession = nil
    }

    func list() async throws -> [MuseTermSecretEntry] { try await keychain.list() }

    func create(name: String, importedValue: String? = nil, reason: String,
                requestProof: MuseTermSecretRequestProof? = nil,
                stillAllowed: () -> Bool = { true }) async throws -> MuseTermSecretEntry {
        let entry = MuseTermSecretEntry(id: UUID(), name: try MuseTermSecretFormat.name(name))
        try await authorize(reason: reason) { authorization in
            guard stillAllowed() else { throw MuseTermSecretError.denied }
            try await keychain.add(entry, value: MuseTermSecretFormat.value(importedValue),
                                   authorization: authorization, requestProof: requestProof)
        }
        return entry
    }

    enum ReadPurpose { case reveal, copy }

    func read(_ entry: MuseTermSecretEntry, purpose: ReadPurpose, reason: String) async throws -> String {
        switch purpose {
        case .reveal, .copy:
            return try await authorize(reason: reason, readScope: entry.id) {
                try await keychain.read(entry.id, authorization: $0)
            }
        }
    }

    func update(_ entry: MuseTermSecretEntry, name: String, replacement: String? = nil, rotate: Bool = false) async throws {
        let updated = MuseTermSecretEntry(id: entry.id, name: try MuseTermSecretFormat.name(name))
        try await authorize(reason: L10n.format("secrets.auth.update", entry.name)) { authorization in
            let value = try rotate || replacement != nil ? MuseTermSecretFormat.value(replacement) : nil
            try await keychain.update(updated, replacement: value, authorization: authorization)
        }
    }

    func delete(_ entry: MuseTermSecretEntry) async throws {
        try await authorize(reason: L10n.format("secrets.auth.delete", entry.name)) {
            try await keychain.delete(entry.id, authorization: $0)
        }
    }

    private func authorize<T>(reason: String, readScope: UUID? = nil,
                              perform: (MuseTermSecretAuthorization) async throws -> T) async throws -> T {
        guard !authorizing else { throw MuseTermSecretError.busy }
        authorizing = true
        defer { authorizing = false }

        if let session = readSession, session.allows(readScope, at: .now) {
            let grant = MuseTermSecretAuthorization(context: session.context,
                deadline: min(session.deadline, .now + Self.grantLifetime))
            do { return try await perform(grant) }
            catch { endReadSession(); throw error }
        }
        // Every mutation, automated generation, or change of entry needs a new
        // biometric match; a device-unlock match is never reused.
        endReadSession()
        let context = LAContext()
        defer {
            if readSession?.context !== context { context.invalidate() }
        }
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0

        let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics
        guard context.canEvaluatePolicy(policy, error: nil), context.biometryType == .touchID else {
            throw MuseTermSecretError.biometricUnavailable
        }
        let deadline = ContinuousClock.now + Self.authenticationTimeout
        let timeout = Task {
            await Self.invalidate(context, at: deadline)
        }
        defer { timeout.cancel() }
        let authenticated: Bool
        do {
            authenticated = try await withTaskCancellationHandler {
                try await context.evaluatePolicy(policy, localizedReason: reason)
            } onCancel: {
                context.invalidate()
            }
        } catch {
            try Task.checkCancellation()
            throw ContinuousClock.now >= deadline ? MuseTermSecretError.expired : MuseTermSecretError.denied
        }
        guard ContinuousClock.now < deadline else { throw MuseTermSecretError.expired }
        guard authenticated else { throw MuseTermSecretError.denied }
        try Task.checkCancellation()
        timeout.cancel()

        // Retain this exact authenticated context only for this entry's UI
        // reads. The absolute deadline is never extended by subsequent reads.
        context.interactionNotAllowed = true
        let authenticatedAt = ContinuousClock.now
        let grant = MuseTermSecretAuthorization(context: context, deadline: authenticatedAt + Self.grantLifetime)
        let result = try await perform(grant)
        try Task.checkCancellation()
        if let readScope {
            let deadline = authenticatedAt + Self.reuseCacheLifetime
            if ContinuousClock.now < deadline {
                readSession = MuseTermSecretReadSession(context: context, entryID: readScope, deadline: deadline)
                readSessionExpiry = Task { [weak self] in
                    do { try await ContinuousClock().sleep(until: deadline) }
                    catch { return }
                    guard self?.readSession?.context === context else { return }
                    self?.endReadSession()
                }
            }
        }
        return result
    }

    private static func invalidate(_ context: LAContext, at deadline: ContinuousClock.Instant) async {
        do { try await ContinuousClock().sleep(until: deadline) }
        catch is CancellationError { return }
        catch { context.invalidate(); return }
        context.invalidate()
    }
}
