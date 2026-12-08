import Foundation

/// Runtime-owned context and policy evaluation. The App capability authenticates
/// the sender; MCP arguments never supply this identity directly. Persisted token
/// policy is reloaded here, so an old queued UI request cannot retain authority.
final class RuntimeExecutionSecurity {
    private static let maximumRegistryBytes = 1_048_576
    private static let maximumRulesBytes = 65_536
    private let root: URL
    private let store: TerminalExecutionSafetyStore
    private(set) var state: TerminalExecutionSafetyState
    private var sshTarget: TerminalSSHConnectionEvidence?
    private var commandPrefix = Data()

    init(id: UUID, generation: UUID, launch: TerminalRuntimeLaunch, root: URL) throws {
        self.root = root
        let directory = root.appendingPathComponent("execution-contexts", isDirectory: true)
        store = TerminalExecutionSafetyStore(directory: directory)
        let existed = FileManager.default.fileExists(atPath: directory.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json").path)
        state = store.state(tabID: id, generation: generation)
        // Only a newly created local shell is positively known empty. Restored,
        // custom, SSH, nested and otherwise unproven launch targets stay unknown.
        if !existed, launch.sshConnectionEvidence == nil,
           ["/bin/sh", "/bin/bash", "/bin/zsh", "/usr/bin/fish", "/opt/homebrew/bin/fish"].contains(launch.executable) {
            var next = state
            try next.classifyLocally(labels: [], expectedGeneration: generation, expectedRevision: state.revision)
            try commit(next)
        }
        if let target = launch.sshConnectionEvidence { try observeSSH(target) }
    }

    func allows(_ identity: TerminalRuntimeExecutionIdentity, now: Date = Date()) -> Bool {
        guard let records: [TokenPolicy] = try? decode(root.deletingLastPathComponent().appendingPathComponent("Tools/mcp-principals.json"),
                                                      maximum: Self.maximumRegistryBytes),
              records.count <= 256, Set(records.map(\.id)).count == records.count else { return false }
        guard let record = records.first(where: { $0.id == identity.tokenID }) else { return false }
        let policy = record.executionContexts ?? .init()
        let purposeAllowed: Bool
        switch identity.purpose {
        case .secretUse:
            purposeAllowed = record.permissions.contains("secret.use")
                && identity.recordingID == nil && identity.recordingDigest == nil
        case .secretCapture:
            purposeAllowed = record.permissions.contains("secret.capture")
                && identity.recordingID == nil && identity.recordingDigest == nil
        case .terminal:
            if let recordingID = identity.recordingID {
                purposeAllowed = record.permissions.contains("recording.playback")
                    && identity.recordingDigest?.utf8.count == 64
                    && record.recordings?.allows(recordingID) == true
            } else {
                purposeAllowed = identity.recordingDigest == nil && record.permissions.contains("terminal.control")
            }
        }
        return record.revokedAt == nil && now < record.expiresAt
            && record.policyVersion == identity.policyVersion && purposeAllowed
            && record.transports.contains(identity.transport.rawValue)
            && policy.allows(state, generation: state.generation)
    }

    func addContexts(_ labels: Set<String>, identity: TerminalRuntimeExecutionIdentity?) throws {
        if let identity, !allows(identity) { throw RuntimeFailure.contextDenied }
        var next = state
        try next.addRecordingLabels(labels)
        if let identity {
            let previous = state
            state = next
            let permitted = allows(identity)
            state = previous
            guard permitted else { throw RuntimeFailure.contextDenied }
        }
        try commit(next)
        audit(source: "recording", rules: [], contexts: labels, decision: "marked")
    }

    func observeSSH(_ target: TerminalSSHConnectionEvidence) throws {
        sshTarget = target
        let rules: [TerminalExecutionHookRule] = (try? decode(root.appendingPathComponent("execution-hooks.json"),
                                                           maximum: Self.maximumRulesBytes)) ?? []
        let decision = TerminalExecutionContextHooks.evaluate(target, rules: rules)
        var next = state
        try next.addRecordingLabels(decision.contexts)
        // A verified match may add labels, but it does not certify any nested
        // shell or clear earlier unknown evidence without an explicit local act.
        if !decision.isKnownTarget { next.markDurableUnknown() }
        try commit(next)
        audit(source: "ssh_hook", rules: decision.matchedRuleIDs, contexts: decision.contexts,
              decision: decision.isKnownTarget ? "matched" : "unknown_or_unmatched")
    }

    /// Before a raw write, recognize only that a shell transition may occur.
    /// We do not guess a host from prompt/output text or claim shell parsing is
    /// a sandbox. Actual configured targets are matched by observeSSH above.
    func observeInput(_ data: Data) throws {
        guard !data.isEmpty else { return }
        let maximumCommandBytes = 4096
        for byte in data {
            if byte == 10 || byte == 13 {
                let text = String(decoding: commandPrefix, as: UTF8.self).lowercased()
                commandPrefix.removeAll(keepingCapacity: false)
                let words = text.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-./")).inverted)
                if words.contains(where: { ["ssh", "/usr/bin/ssh", "mosh", "tmux", "screen", "telnet"].contains($0) }) {
                    var next = state
                    next.markDurableUnknown()
                    try commit(next)
                    audit(source: "unverified_shell_transition", rules: [], contexts: [], decision: "unknown")
                }
            } else if byte == 127 || byte == 8 {
                if !commandPrefix.isEmpty { commandPrefix.removeLast() }
            } else if byte == 21 {
                commandPrefix.removeAll(keepingCapacity: false)
            } else if commandPrefix.count < maximumCommandBytes {
                commandPrefix.append(byte)
            } else {
                var next = state
                next.markDurableUnknown()
                try commit(next)
                commandPrefix.removeAll(keepingCapacity: false)
            }
        }
    }

    private func commit(_ next: TerminalExecutionSafetyState) throws {
        try store.commit(next, replacing: state)
        state = next
    }

    private func decode<T: Decodable>(_ url: URL, maximum: Int) throws -> T {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: maximum + 1), data.count <= maximum else {
            throw RuntimeFailure.contextDenied
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func audit(source: String, rules: [UUID], contexts: Set<String>, decision: String) {
        let record = Audit(timestamp: Date(), tabID: state.tabID, generation: state.generation,
                           source: source, rules: rules, contexts: contexts.sorted(), decision: decision)
        do {
            let file = root.appendingPathComponent("execution-context-audit.jsonl")
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { throw RuntimeFailure.unavailable }
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: JSONEncoder().encode(record) + Data([10]))
        } catch { NSLog("MuseTerm runtime execution context audit could not be saved") }
    }

    private struct TokenPolicy: Decodable {
        let id: UUID
        let expiresAt: Date
        let revokedAt: Date?
        let permissions: Set<String>
        let transports: Set<String>
        let executionContexts: MCPExecutionContextPolicy?
        let recordings: RecordingPolicy?
        let policyVersion: Int
    }

    private struct RecordingPolicy: Decodable {
        let mode: String
        let allow: Set<UUID>
        let deny: Set<UUID>
        func allows(_ id: UUID) -> Bool {
            guard !deny.contains(id) else { return false }
            switch mode {
            case "allowOnly": return allow.contains(id)
            case "allExcept": return true
            default: return false
            }
        }
    }

    private struct Audit: Encodable {
        let timestamp: Date
        let tabID: UUID
        let generation: UUID
        let source: String
        let rules: [UUID]
        let contexts: [String]
        let decision: String
    }
}
