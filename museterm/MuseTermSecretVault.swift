import CryptoKit
import Foundation
@preconcurrency import LocalAuthentication

extension Notification.Name {
    static let museTermSecretVaultDidChange = Notification.Name("museTermSecretVaultDidChange")
}

nonisolated enum MuseTermSecretSource: String, Codable, Equatable, Sendable {
    case manual, recording, legacyRecording
}

nonisolated enum MuseTermSecretValueType: String, Codable, Equatable, Sendable {
    case text, protectedInput
}

nonisolated struct MuseTermSecretRecordingReference: Equatable, Sendable {
    let recordingID: UUID
    let title: String
    let eventCount: Int
}

nonisolated struct MuseTermSecretEntry: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    var source: MuseTermSecretSource = .manual
    var valueType: MuseTermSecretValueType = .text
    var references: [MuseTermSecretRecordingReference] = []

    var reference: String { "muse-secret-ref:\(id.uuidString.lowercased())" }
}

nonisolated enum MuseTermSecretError: Error, Sendable {
    enum StorageFailure: Sendable, Equatable {
        case unavailable, corrupt, missingKey, unsafePermissions, unsupportedVersion, inUse, notFound, conflict, tooLarge
        case commitUncertain, referenced, protectedInput, legacyImportFailed
    }

    case invalidName, invalidValue, biometricUnavailable, denied, expired, busy, storage(StorageFailure)

    var toolCode: String {
        switch self {
        case .invalidName, .invalidValue: "invalid_secret_request"
        case .biometricUnavailable: "secret_touch_id_unavailable"
        case .denied: "secret_approval_denied"
        case .expired: "secret_approval_expired"
        case .busy: "secret_request_busy"
        case .storage: "secret_vault_unavailable"
        }
    }
}

extension MuseTermSecretError: LocalizedError {
    var errorDescription: String? {
        let key: String
        switch self {
        case .invalidName: key = "secrets.error.name"
        case .invalidValue: key = "secrets.error.value"
        case .biometricUnavailable: key = "secrets.error.biometry"
        case .denied: key = "secrets.error.denied"
        case .expired: key = "secrets.error.expired"
        case .busy: key = "secrets.error.busy"
        case .storage(.corrupt): key = "secrets.error.corrupt"
        case .storage(.missingKey): key = "secrets.error.missing_key"
        case .storage(.unsafePermissions): key = "secrets.error.permissions"
        case .storage(.unsupportedVersion): key = "secrets.error.version"
        case .storage(.inUse): key = "secrets.error.in_use"
        case .storage(.notFound): key = "secrets.error.not_found"
        case .storage(.tooLarge): key = "secrets.error.too_large"
        case .storage(.commitUncertain): key = "secrets.error.commit_uncertain"
        case .storage(.referenced): key = "secrets.error.referenced"
        case .storage(.protectedInput): key = "secrets.error.protected_input"
        case .storage(.legacyImportFailed): key = "secrets.error.legacy_import"
        case .storage: key = "secrets.error.storage"
        }
        return NSLocalizedString(key, comment: "")
    }
}

nonisolated enum MuseTermSecretFormat {
    static let prefix = "sk-museterm-"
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
        let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let body = bytes.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return Data((prefix + body).utf8)
    }
}

/// In-process approval for a single operation. It does not unlock the files on disk.
nonisolated final class MuseTermSecretAuthorization: @unchecked Sendable {
    private let deadline: ContinuousClock.Instant
    private let lock = NSLock()
    private var consumed = false

    init(deadline: ContinuousClock.Instant) { self.deadline = deadline }

    func consume() throws {
        lock.lock()
        defer { lock.unlock() }
        try checkDeadline()
        guard !consumed else { throw MuseTermSecretError.denied }
        consumed = true
    }

    func checkDeadline() throws {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline else { throw MuseTermSecretError.expired }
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
final class MuseTermSecretVault {
    static let shared = MuseTermSecretVault()
    static let displayLifetime: Duration = .seconds(15)
    private static let authenticationTimeout: Duration = .seconds(30)
    private static let grantLifetime: Duration = .seconds(5)

    private static let readApprovalLifetime: Duration = .seconds(60)
    private let store: MuseTermLocalSecretStore
    private let authenticate: @MainActor (String) async throws -> Void
    private let now: @MainActor () -> ContinuousClock.Instant
    private var authorizing = false
    private var readApproval: (entryID: UUID, expiresAt: ContinuousClock.Instant)?
    private var readApprovalRevision: UInt64 = 0

    init(store: MuseTermLocalSecretStore = MuseTermLocalSecretStore(),
         authenticate: (@MainActor (String) async throws -> Void)? = nil,
         now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }) {
        self.store = store
        self.authenticate = authenticate ?? Self.authenticateFresh
        self.now = now
    }

    func invalidateReadApproval() {
        readApproval = nil
        readApprovalRevision &+= 1
    }

    func list() async throws -> [MuseTermSecretEntry] { try await store.list() }

    func copySettingsSelection(_ value: String, entryID: UUID, write: (String) throws -> Void) throws {
        do {
            guard !authorizing else { throw MuseTermSecretError.busy }
            guard let approval = readApproval, approval.entryID == entryID,
                  now() < approval.expiresAt else { throw MuseTermSecretError.expired }
            try write(value)
        } catch {
            invalidateReadApproval()
            throw error
        }
    }

    func create(name: String, importedValue: String? = nil, reason: String,
                requestProof: MuseTermSecretRequestProof? = nil,
                stillAllowed: () -> Bool = { true }) async throws -> MuseTermSecretEntry {
        invalidateReadApproval()
        let entry = MuseTermSecretEntry(id: UUID(), name: try MuseTermSecretFormat.name(name))
        let saved = try await authorize(reason: reason) { authorization in
            guard stillAllowed() else { throw MuseTermSecretError.denied }
            return try await store.add(entry, value: MuseTermSecretFormat.value(importedValue),
                                       authorization: authorization, requestProof: requestProof)
        }
        publishChange()
        // Return metadata from the write transaction, without a second read.
        return saved
    }

    func read(_ entry: MuseTermSecretEntry, reason: String) async throws -> String {
        try await authorize(reason: reason) { try await store.read(entry.id, authorization: $0) }
    }

    /// Only settings reveal/copy may reuse this entry's in-process approval.
    /// No secret bytes or single-use storage grants are kept in the cache.
    func readForSettings(_ entry: MuseTermSecretEntry, reason: String) async throws -> String {
        try await authorize(reason: reason, reusableReadEntry: entry.id) {
            try await store.read(entry.id, authorization: $0)
        }
    }

    func update(_ entry: MuseTermSecretEntry, name: String, replacement: String? = nil,
                rotate: Bool = false) async throws -> MuseTermSecretEntry {
        invalidateReadApproval()
        let updated = MuseTermSecretEntry(id: entry.id, name: try MuseTermSecretFormat.name(name))
        let saved = try await authorize(reason: L10n.format("secrets.auth.update", entry.name)) { authorization in
            let value = try rotate || replacement != nil ? MuseTermSecretFormat.value(replacement) : nil
            return try await store.update(updated, replacement: value, authorization: authorization)
        }
        publishChange()
        return saved
    }

    func delete(_ entry: MuseTermSecretEntry) async throws {
        try await authorize(reason: L10n.format("secrets.auth.delete", entry.name)) {
            try await store.delete(entry.id, authorization: $0)
        }
        publishChange()
    }

    private func publishChange() {
        NotificationCenter.default.post(name: .museTermSecretVaultDidChange, object: nil)
    }

    private func authorize<T>(reason: String, reusableReadEntry: UUID? = nil,
                              perform: (MuseTermSecretAuthorization) async throws -> T) async throws -> T {
        guard !authorizing else { throw MuseTermSecretError.busy }
        try Task.checkCancellation()
        authorizing = true
        defer { authorizing = false }
        let cached = readApproval.flatMap { approval in
            approval.entryID == reusableReadEntry && now() < approval.expiresAt ? approval.expiresAt : nil
        }
        if cached == nil { invalidateReadApproval() }
        let revision = readApprovalRevision
        do {
            if cached == nil { try await authenticate(reason) }
            try Task.checkCancellation()
            let expiresAt = cached ?? (now() + Self.readApprovalLifetime)
            if reusableReadEntry != nil {
                guard revision == readApprovalRevision else { throw MuseTermSecretError.denied }
                guard now() < expiresAt else { throw MuseTermSecretError.expired }
            }
            let lifetime = reusableReadEntry == nil ? Self.grantLifetime
                : min(Self.grantLifetime, now().duration(to: expiresAt))
            let grant = MuseTermSecretAuthorization(deadline: ContinuousClock.now + lifetime)
            let result = try await perform(grant)
            try Task.checkCancellation()
            if let entryID = reusableReadEntry {
                guard revision == readApprovalRevision else { throw MuseTermSecretError.denied }
                guard now() < expiresAt else { throw MuseTermSecretError.expired }
                readApproval = (entryID, expiresAt)
            }
            return result
        } catch {
            invalidateReadApproval()
            throw error
        }
    }

    private static func authenticateFresh(reason: String) async throws {
        let context = LAContext()
        defer { context.invalidate() }
        context.localizedFallbackTitle = ""
        context.touchIDAuthenticationAllowableReuseDuration = 0
        let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics
        guard context.canEvaluatePolicy(policy, error: nil), context.biometryType == .touchID else {
            throw MuseTermSecretError.biometricUnavailable
        }
        let deadline = ContinuousClock.now + Self.authenticationTimeout
        let timeout = Task { await Self.invalidate(context, at: deadline) }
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
        context.invalidate()
    }

    private static func invalidate(_ context: LAContext, at deadline: ContinuousClock.Instant) async {
        do { try await ContinuousClock().sleep(until: deadline) }
        catch is CancellationError { return }
        catch { context.invalidate(); return }
        context.invalidate()
    }
}
