import CryptoKit
import Foundation
import Security

/// A caller identity for the local tool bridge. Legacy pairing keeps exactly the
/// tools it had; an MCP token carries an explicit, reviewable policy.
nonisolated enum MCPPrincipal: Equatable, Sendable {
    case legacy(clientID: String)
    case token(MCPTokenRecord)

    var id: String {
        switch self {
        case .legacy(let clientID): return "legacy:\(clientID)"
        case .token(let record): return "token:\(record.id.uuidString.lowercased())"
        }
    }

    var permissions: Set<MCPToolPermission> {
        switch self {
        case .legacy: return MCPToolPermission.legacyDefaults
        case .token(let record): return record.permissions
        }
    }

    var recordingPolicy: MCPRecordingPolicy? {
        switch self {
        case .legacy: return nil // No new restriction for the existing stdio clients.
        case .token(let record): return record.recordings
        }
    }

    func allows(tool: MCPToolPermission) -> Bool { permissions.contains(tool) }

    func allows(recording id: UUID, access: MCPRecordingAccess) -> Bool {
        guard allows(tool: access.permission) else { return false }
        guard let recordingPolicy else { return true }
        return recordingPolicy.allows(id)
    }
}

nonisolated enum MCPTransport: String, Codable, CaseIterable, Sendable {
    case stdio, http
}

nonisolated enum MCPToolPermission: String, Codable, CaseIterable, Sendable {
    case tabMetadata = "tab.metadata"
    case tabContent = "tab.content"
    case terminalControl = "terminal.control"
    case recordingMetadata = "recording.metadata"
    case recordingSteps = "recording.steps"
    case recordingPlayback = "recording.playback"
    case recordingEdit = "recording.edit"
    case playbookDraft = "playbook.draft"
    case secretGenerate = "secret.generate"
    case secretList = "secret.list"
    case secretRequest = "secret.request"
    case secretRunInTab = "secret.run_in_tab"
    case secretUse = "secret.use"
    case secretCapture = "secret.capture"

    /// Everything the pre-token stdio bridge could do, plus the human-approved
    /// vault metadata / request / tab-injection collaboration tools.
    /// `secretUse` and `secretCapture` remain deliberately absent: an old
    /// pairing must not silently gain template-executor or K8s capture access.
    static let legacyDefaults: Set<MCPToolPermission> = [
        .tabMetadata, .tabContent, .terminalControl,
        .recordingMetadata, .recordingSteps, .recordingPlayback, .recordingEdit,
        .secretGenerate, .secretList, .secretRequest, .secretRunInTab
    ]

    static func required(forAction action: String) -> Set<MCPToolPermission>? {
        switch action {
        // Composite routes (e.g. project_layout) intentionally have no blanket
        // grant: each suboperation needs a separate policy at execution.
        case "help", "skill":
            return []
        case "list_tabs", "get_agent_state", "list_attention",
             "list_session_tunnels", "list_session_tunnel_presets":
            return [.tabMetadata]
        case "read_screen", "read_history", "read_commands", "read_session_events",
             "wait_session", "cancel_wait", "cancel_all_waits":
            return [.tabContent]
        case "send_text", "send_key", "send_mouse", "input":
            return [.terminalControl]
        case "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab", "create_tab",
             "open_ssh_profile", "start_session_tunnel", "stop_session_tunnel",
             "bind_agent", "report_agent_state", "bind_native_agent",
             TerminalAgentToolService.mobileBindAction, "preview":
            return [.terminalControl]
        case "list_shortcuts":
            return [.recordingMetadata]
        case "play_shortcut":
            return [.recordingPlayback]
        case "save_shortcut":
            return [.recordingEdit]
        case PlaybookDraftTool.action:
            return [.playbookDraft]
        case "secret_generate":
            return [.secretGenerate]
        case "secret_list":
            return [.secretList]
        case "secret_request":
            return [.secretRequest]
        case "secret_run_in_tab":
            return [.secretRunInTab]
        case "secret_use":
            return [.secretUse]
        case "secret_capture_kubernetes":
            return [.secretCapture]
        default:
            return nil
        }
    }
}

nonisolated enum MCPRecordingAccess: String, Codable, CaseIterable, Sendable {
    case discover, readSteps, play, edit

    var permission: MCPToolPermission {
        switch self {
        case .discover: return .recordingMetadata
        case .readSteps: return .recordingSteps
        case .play: return .recordingPlayback
        case .edit: return .recordingEdit
        }
    }
}

/// UUID-based recording scope. Explicit deny always wins over allow, so a name
/// change or a new recording can never inherit an approval it did not receive.
nonisolated struct MCPRecordingPolicy: Codable, Equatable, Sendable {
    enum Mode: String, Codable, Sendable {
        case none, allowOnly, allExcept
    }

    var mode: Mode = .none
    var allow: Set<UUID> = []
    var deny: Set<UUID> = []
    var version = 1

    func allows(_ id: UUID) -> Bool {
        if deny.contains(id) { return false }
        switch mode {
        case .none: return false
        case .allowOnly: return allow.contains(id)
        case .allExcept: return true
        }
    }
}

nonisolated struct MCPTokenRecord: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String
    let digest: String
    let createdAt: Date
    var expiresAt: Date
    var revokedAt: Date?
    var transports: Set<MCPTransport>
    var permissions: Set<MCPToolPermission>
    var recordings: MCPRecordingPolicy
    var executionContexts: MCPExecutionContextPolicy? = nil
    var policyVersion: Int
    var lastUsedAt: Date?

    func isActive(now: Date) -> Bool {
        revokedAt == nil && now < expiresAt
    }

    static func digest(of token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

nonisolated struct MCPTokenGrant: Equatable, Sendable {
    let record: MCPTokenRecord
    /// Returned exactly once at creation; only its digest is persisted.
    let token: String
}

nonisolated enum MCPPrincipalStoreError: Error, Equatable {
    case corrupt, invalidToken
}

/// Small file-backed registry. Tokens are random 256-bit values; the file holds
/// digests plus policy only, never a value that can be replayed from the list.
final class MCPPrincipalStore {
    private static let maximumRecords = 256
    private static let maximumRegistryBytes = 1_048_576
    private static let tokenByteCount = 32
    private static let lock = NSLock()
    private let file: URL
    private let directory: URL

    init(directory: URL = TerminalToolPaths.rootDirectory) {
        self.directory = directory
        self.file = directory.appendingPathComponent("mcp-principals.json")
    }

    func list() throws -> [MCPTokenRecord] {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try load().sorted { $0.createdAt > $1.createdAt }
    }

    @discardableResult
    func create(name: String, expiresAt: Date, transports: Set<MCPTransport> = [.stdio, .http],
                permissions: Set<MCPToolPermission>, recordings: MCPRecordingPolicy,
                executionContexts: MCPExecutionContextPolicy = .init(),
                now: Date = Date()) throws -> MCPTokenGrant {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80,
              trimmed.rangeOfCharacter(from: .controlCharacters) == nil,
              expiresAt.timeIntervalSince1970.isFinite, expiresAt > now, !transports.isEmpty else {
            throw MCPPrincipalStoreError.invalidToken
        }
        try executionContexts.validate()
        var bytes = [UInt8](repeating: 0, count: Self.tokenByteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw MCPPrincipalStoreError.invalidToken
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        let record = MCPTokenRecord(id: UUID(), name: trimmed, digest: MCPTokenRecord.digest(of: token),
            createdAt: now, expiresAt: expiresAt, revokedAt: nil, transports: transports,
            permissions: permissions, recordings: recordings, executionContexts: executionContexts,
            policyVersion: 1, lastUsedAt: nil)
        Self.lock.lock(); defer { Self.lock.unlock() }
        var records = try load()
        guard records.count < Self.maximumRecords else { throw MCPPrincipalStoreError.invalidToken }
        records.append(record)
        try save(records)
        return MCPTokenGrant(record: record, token: token)
    }

    func revoke(id: UUID, now: Date = Date()) throws {
        try mutate(id: id) { record in record.revokedAt = now; record.policyVersion += 1 }
    }

    func updatePolicy(id: UUID, permissions: Set<MCPToolPermission>? = nil,
                      recordings: MCPRecordingPolicy? = nil,
                      executionContexts: MCPExecutionContextPolicy? = nil) throws {
        try executionContexts?.validate()
        try mutate(id: id) { record in
            if let permissions { record.permissions = permissions }
            if let recordings { record.recordings = recordings }
            if let executionContexts { record.executionContexts = executionContexts }
            record.policyVersion += 1
        }
    }

    func recordUse(id: UUID, now: Date = Date()) throws {
        try mutate(id: id) { record in record.lastUsedAt = now }
    }

    /// The identity a client claims when its credential does not validate.
    func record(id: UUID) -> MCPTokenRecord? {
        Self.lock.lock(); defer { Self.lock.unlock() }
        return try? load().first { $0.id == id }
    }

    /// Resolves a presented bearer value. An expired or revoked record returns
    /// nil, so a caller cannot fall back to legacy pairing with the same string.
    func record(forToken token: String, transport: MCPTransport, now: Date = Date()) -> MCPTokenRecord? {
        guard token.utf8.count == Self.tokenByteCount * 2,
              token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        let digest = Array(MCPTokenRecord.digest(of: token).utf8)
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard let records = try? load() else { return nil }
        var match: MCPTokenRecord?
        for record in records {
            let difference = zip(record.digest.utf8, digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) }
            if difference == 0 { match = record }
        }
        guard let record = match, record.isActive(now: now), record.transports.contains(transport) else {
            return nil
        }
        return record
    }

    private func mutate(id: UUID, _ change: (inout MCPTokenRecord) -> Void) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var records = try load()
        guard let index = records.firstIndex(where: { $0.id == id }) else {
            throw MCPPrincipalStoreError.invalidToken
        }
        change(&records[index])
        try save(records)
    }

    private func load() throws -> [MCPTokenRecord] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maximumRegistryBytes + 1),
              data.count <= Self.maximumRegistryBytes else { throw MCPPrincipalStoreError.corrupt }
        do {
            let records = try JSONDecoder().decode([MCPTokenRecord].self, from: data)
            guard records.count <= Self.maximumRecords,
                  Set(records.map(\.id)).count == records.count,
                  Set(records.map(\.digest)).count == records.count,
                  records.allSatisfy({ $0.digest.utf8.count == Self.tokenByteCount * 2 }) else {
                throw MCPPrincipalStoreError.corrupt
            }
            return records
        } catch { throw MCPPrincipalStoreError.corrupt }
    }

    private func save(_ records: [MCPTokenRecord]) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(records)
        guard data.count <= Self.maximumRegistryBytes else { throw MCPPrincipalStoreError.invalidToken }
        try TerminalToolPrivateWriter.write(data, to: file)
    }
}

extension MCPPrincipal {
    /// Legacy stdio pairing wins only when no MCP token record claims the
    /// presented identity. A record with a stale or revoked secret is rejected.
    static func resolve(clientID: String?, scopedTokenID: UUID?, token: String?, transport: MCPTransport,
                        store: MCPPrincipalStore, now: Date = Date()) -> MCPPrincipal? {
        guard let token, !token.isEmpty else {
            // Only the App's HTTP pipeline may forward the authenticated token ID
            // without the bearer. A stdio scoped request must present it.
            guard transport == .http, let scopedTokenID, clientID == nil,
                  let record = store.record(id: scopedTokenID),
                  record.isActive(now: now), record.transports.contains(transport) else { return nil }
            return .token(record)
        }
        if let record = store.record(forToken: token, transport: transport, now: now) {
            // A caller that names a different ID is not this token's identity.
            if let scopedTokenID, scopedTokenID != record.id { return nil }
            return .token(record)
        }
        // A scoped/HTTP credential that does not match a live record must fail;
        // it may never fall back to the legacy keychain pairing.
        if transport == .http || scopedTokenID != nil { return nil }
        guard TerminalToolAccess.authorizes(clientID: clientID, token: token) else { return nil }
        let normalized = clientID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? TerminalToolAccess.builtInClientID
        return .legacy(clientID: normalized.isEmpty ? TerminalToolAccess.builtInClientID : normalized)
    }

    func denies(action: String) -> Bool {
        guard case .token = self else { return false }
        guard let required = MCPToolPermission.required(forAction: action) else { return true }
        return !required.isSubset(of: permissions)
    }

    /// Derived only from the App's authenticated token record, never a raw tool
    /// argument. The runtime reloads this token's policy on every write.
    func runtimeExecutionIdentity(connectionID: UUID, transport: TerminalRuntimeExecutionTransport = .stdio,
                                  purpose: TerminalRuntimeExecutionPurpose = .terminal,
                                  recording: TerminalShortcut? = nil) throws -> TerminalRuntimeExecutionIdentity? {
        guard case .token(let record) = self else { return nil }
        return .init(tokenID: record.id, policyVersion: record.policyVersion, connectionID: connectionID,
                     transport: transport, purpose: purpose,
                     recordingID: recording?.id, recordingDigest: try recording?.executionFingerprint())
    }
}
