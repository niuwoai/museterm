import Foundation

/// Security labels are separate from TerminalExecutionContext (cwd/SSH launch
/// targets). A recording may add labels, never replace or clear them.
nonisolated struct MCPExecutionContextPolicy: Codable, Equatable, Sendable {
    var allowOnly: Set<String>? = nil
    var deny: Set<String> = []

    func validate() throws {
        if let allowOnly { try TerminalExecutionSafetyState.validate(allowOnly) }
        try TerminalExecutionSafetyState.validate(deny)
    }

    func allows(_ state: TerminalExecutionSafetyState, generation: UUID) -> Bool {
        guard (try? validate()) != nil else { return false }
        guard state.generation == generation, state.revision > 0,
              (try? TerminalExecutionSafetyState.validate(state.labels)) != nil else { return false }
        if !deny.isDisjoint(with: state.labels) { return false }
        let restricted = allowOnly != nil || !deny.isEmpty
        if restricted && state.knowledge != .known { return false }
        if let allowOnly, !state.labels.isSubset(of: allowOnly) { return false }
        return true
    }
}

nonisolated enum TerminalExecutionSafetyError: Error, Equatable {
    case denied, invalidLabel, staleContext, staleApproval
}

nonisolated struct TerminalExecutionSafetyState: Codable, Equatable, Sendable {
    enum Knowledge: String, Codable, Sendable { case unknown, known }

    let tabID: UUID
    let authorityID: UUID
    private(set) var generation: UUID
    private(set) var revision: UInt64 = 1
    private(set) var knowledge: Knowledge = .unknown
    private(set) var labels: Set<String> = []

    init(tabID: UUID, generation: UUID) {
        self.tabID = tabID
        self.authorityID = UUID()
        self.generation = generation
    }

    /// Process replacement/reconnect cannot make a previously production tab
    /// safe. Keep its labels and require fresh local classification of unknowns.
    mutating func observeGeneration(_ generation: UUID) {
        guard self.generation != generation else { return }
        self.generation = generation
        knowledge = .unknown
        revision &+= 1
    }

    /// Newly created or recovered durable state is explicitly unknown; only a
    /// local classification makes it known (possibly known-empty).
    mutating func markDurableUnknown() {
        knowledge = .unknown
        revision &+= 1
    }

    /// Only an explicit local-user action may call this API. It is not a tool
    /// action, recording property, token option, or automation approval path.
    mutating func classifyLocally(labels: Set<String>, expectedGeneration: UUID,
                                  expectedRevision: UInt64) throws {
        guard generation == expectedGeneration, revision == expectedRevision else {
            throw TerminalExecutionSafetyError.staleContext
        }
        try Self.validate(labels)
        self.labels = labels
        knowledge = .known
        revision &+= 1
    }

    mutating func addRecordingLabels(_ additions: Set<String>) throws {
        try Self.validate(additions)
        let combined = labels.union(additions)
        try Self.validate(combined)
        if combined != labels {
            labels = combined
            revision &+= 1
        }
        // Even an ordinary recording cannot turn unknown into known-safe.
    }

    static func validate(_ labels: Set<String>) throws {
        guard labels.count <= 32, labels.allSatisfy({ label in
            !label.isEmpty && label.utf8.count <= 64 && label.utf8.allSatisfy {
                (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
            }
        }) else { throw TerminalExecutionSafetyError.invalidLabel }
    }
}

nonisolated struct MCPExecutionApproval: Equatable, Sendable {
    let principalID: String
    let policyVersion: Int
    let tabID: UUID
    let generation: UUID
    let controlEpoch: UUID
    let contextRevision: UInt64
    let contextAuthorityID: UUID
    let recordingID: UUID
    let recordingVersion: Date
}

#if !MUSETERM_RUNTIME
extension MCPPrincipal {
    var executionPolicy: MCPExecutionContextPolicy {
        switch self {
        case .legacy: return .init()
        case .token(let record): return record.executionContexts ?? .init()
        }
    }

    private var executionPolicyVersion: Int {
        switch self {
        case .legacy: return 0
        case .token(let record): return record.policyVersion
        }
    }

    /// Callers must resolve the principal again for every execution boundary;
    /// retaining an earlier token record cannot detect subsequent revocation.
    func allowsExecution(in state: TerminalExecutionSafetyState, generation: UUID,
                         now: Date = Date()) -> Bool {
        if case .token(let record) = self, !record.isActive(now: now) { return false }
        return executionPolicy.allows(state, generation: generation)
    }

    /// Atomic state transition for a future recording executor: check both the
    /// existing and proposed context, then mark BEFORE issuing an approval for
    /// the first byte. No executor is opened merely by defining this primitive.
    func prepareRecordingExecution(state: inout TerminalExecutionSafetyState, generation: UUID,
                                   controlEpoch: UUID, recordingID: UUID, recordingVersion: Date,
                                   adding labels: Set<String>, now: Date = Date(),
                                   persist: (TerminalExecutionSafetyState) throws -> Void) throws -> MCPExecutionApproval {
        guard allows(recording: recordingID, access: .play),
              allowsExecution(in: state, generation: generation, now: now) else {
            throw TerminalExecutionSafetyError.denied
        }
        var proposed = state
        try proposed.addRecordingLabels(labels)
        guard allowsExecution(in: proposed, generation: generation, now: now) else {
            throw TerminalExecutionSafetyError.denied
        }
        try persist(proposed)
        state = proposed
        return MCPExecutionApproval(principalID: id, policyVersion: executionPolicyVersion,
            tabID: state.tabID, generation: generation, controlEpoch: controlEpoch, contextRevision: state.revision,
            contextAuthorityID: state.authorityID, recordingID: recordingID, recordingVersion: recordingVersion)
    }

    /// Use after approval waits and before every queued step, with the freshly
    /// resolved principal, current recording revision and current target state.
    func validateRecordingExecution(_ approval: MCPExecutionApproval,
                                    state: TerminalExecutionSafetyState, generation: UUID, controlEpoch: UUID,
                                    recordingID: UUID, recordingVersion: Date,
                                    now: Date = Date()) throws {
        guard approval.principalID == id, approval.policyVersion == executionPolicyVersion,
              approval.tabID == state.tabID, approval.generation == generation,
              approval.controlEpoch == controlEpoch,
              approval.contextRevision == state.revision, approval.contextAuthorityID == state.authorityID,
              approval.recordingID == recordingID, approval.recordingVersion == recordingVersion else {
            throw TerminalExecutionSafetyError.staleApproval
        }
        guard allows(recording: recordingID, access: .play),
              allowsExecution(in: state, generation: generation, now: now) else {
            throw TerminalExecutionSafetyError.denied
        }
    }
}
#endif
