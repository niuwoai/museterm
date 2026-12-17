import Foundation

nonisolated enum TerminalRuntimeLimits {
    static let protocolVersion = 3
    static let defaultColumns = 80
    static let defaultRows = 24
    static let restartExitedFeature = "restart_exited_v1"
    static let agentToolsFeature = "agent_tools_v1"
    static let bindAgentIfUnboundFeature = "bind_agent_if_unbound_v1"
    static let eventWaitFeature = "event_wait_v1"
    static let commandLifecycleFeature = "command_lifecycle_v1"
    static let terminalAttentionFeature = "terminal_attention_v1"
    static let outputGridFeature = "output_grid_v1"
    static let replayRedrawFeature = "replay_redraw_v1"
    static let executionContextFeature = "execution_context_v1"
    static let secretOperationFeature = "secret_operation_v1"
    static let resumeControlFeature = "resume_control_v1"
    static let resumeEligibilitySeconds: TimeInterval = 1_800
    static let maximumFrameBytes = 131_072
    // Requests stay small; 64 session projections include bounded command,
    // Agent and escaped path metadata, independently of PTY output chunks.
    static let maximumResponseBytes = 1_048_576
    static let maximumOutputBytes = 65_536
    static let maximumSessions = 64
    static let maximumClients = 32
    static let maximumClientQueueBytes = maximumResponseBytes * 2
    static let requestDeadline: TimeInterval = 5
    /// macOS PTY raw input queue accepts ~1022 bytes per non-blocking write;
    /// writing AI payloads in 512-byte chunks lets the runtime interleave
    /// PTY echo reads (POLLIN) and chunked writes (POLLOUT) without tripping
    /// false backpressure or overflowing canonical line buffers.
    static let aiInputChunkBytes = 512
    static let aiInputStallTimeout: TimeInterval = 1.5
    static let defaultAIInputTotalTimeout: TimeInterval = 4.0
    static let maximumAIInputTotalTimeout: TimeInterval = 25.0
    static let leaseSeconds: TimeInterval = 120
    static let subscriptionHeartbeat: TimeInterval = 15
    // AppKit tracking and clipboard operations can temporarily pause the view.
    // RPC latency and a bounded output consumer require different deadlines.
    static let subscriptionWriteDeadline: TimeInterval = 30
    static let defaultConsumerAcknowledgementDeadline: TimeInterval = 30
    #if DEBUG
    /// Tests shorten this so a stuck parse can be observed without a 30 second wait.
    nonisolated(unsafe) static var consumerAcknowledgementDeadlineOverride: TimeInterval?
    #endif
    static var consumerAcknowledgementDeadline: TimeInterval {
        #if DEBUG
        consumerAcknowledgementDeadlineOverride ?? defaultConsumerAcknowledgementDeadline
        #else
        defaultConsumerAcknowledgementDeadline
        #endif
    }
}

nonisolated enum TerminalRuntimeAction: String, Codable {
    case hello, create, list, read, subscribe, inspectInput, input, resize, close, restartExited
    case acquireControl, renewControl, releaseControl, resumeControl
    case listAttention, acknowledgeAttention, readEvents
    case shutdownIfEmpty, diagnostics
    case bindAgent, bindAgentIfUnbound, reportAgent, getAgentState
    case configureReminders, redrawAfterReplayGap
    case addExecutionContexts, observeSSHConnection
    case protectedOperation
}

nonisolated enum TerminalRuntimeInputSource: String, Codable { case human, ai, protocolReply }

nonisolated struct TerminalRuntimeLaunch: Codable, Equatable {
    let executable: String
    var arguments: [String] = []
    var executableName: String? = nil
    var environment: [String: String] = [:]
    let directory: String
    var columns: Int = TerminalRuntimeLimits.defaultColumns
    var rows: Int = TerminalRuntimeLimits.defaultRows
    var reminderPolicy: TerminalReminderPolicy? = nil
    var sshConnectionEvidence: TerminalSSHConnectionEvidence? = nil
}

nonisolated struct TerminalRuntimeSessionInfo: Codable {
    let id: UUID
    let revision: UInt64
    let pid: Int32
    let generation: UUID
    let controlEpoch: UUID
    let directory: String
    let running: Bool
    let exitStatus: Int32?
    let columns: Int
    let rows: Int
    let outputOffset: UInt64
    let controlOwner: String?
    let nextInputSequence: UInt64
    let agent: TerminalAgentSnapshot?
    var controlExpiresAt: Date? = nil
    var outputRevision: Int? = nil
    var commands: [TerminalRuntimeCommandInfo]? = nil
    var reminderPolicy: TerminalReminderPolicy? = nil
    var outputGridSequence: UInt64? = nil
    var executionSafety: TerminalExecutionSafetyState? = nil
    var pendingInputBytes: Int? = nil
    var controlLeaseID: UUID? = nil
    var lastControlReleaseReason: String? = nil
    var lastControlHumanIntervened: Bool? = nil
}

/// Minted only by the authenticated App bridge, never taken from a tool's raw
/// arguments. The runtime reloads the referenced token policy at every write.
nonisolated enum TerminalRuntimeExecutionTransport: String, Codable, Sendable { case stdio, http }
nonisolated enum TerminalRuntimeExecutionPurpose: String, Codable, Sendable {
    case terminal
    case secretUse = "secret_use"
    case secretCapture = "secret_capture"
}

nonisolated struct TerminalRuntimeExecutionIdentity: Codable, Equatable, Sendable {
    let tokenID: UUID
    let policyVersion: Int
    let connectionID: UUID
    var transport: TerminalRuntimeExecutionTransport = .stdio
    var purpose: TerminalRuntimeExecutionPurpose = .terminal
    var recordingID: UUID? = nil
    var recordingDigest: String? = nil

    var owner: String { "mcp-\(tokenID.uuidString.lowercased())-\(connectionID.uuidString.lowercased())" }

    private enum CodingKeys: String, CodingKey {
        case tokenID, policyVersion, connectionID, transport, purpose, recordingID, recordingDigest
    }

    init(tokenID: UUID, policyVersion: Int, connectionID: UUID,
         transport: TerminalRuntimeExecutionTransport = .stdio,
         purpose: TerminalRuntimeExecutionPurpose = .terminal,
         recordingID: UUID? = nil, recordingDigest: String? = nil) {
        self.tokenID = tokenID; self.policyVersion = policyVersion; self.connectionID = connectionID
        self.transport = transport; self.purpose = purpose
        self.recordingID = recordingID; self.recordingDigest = recordingDigest
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        tokenID = try values.decode(UUID.self, forKey: .tokenID)
        policyVersion = try values.decode(Int.self, forKey: .policyVersion)
        connectionID = try values.decode(UUID.self, forKey: .connectionID)
        transport = try values.decodeIfPresent(TerminalRuntimeExecutionTransport.self, forKey: .transport) ?? .stdio
        purpose = try values.decodeIfPresent(TerminalRuntimeExecutionPurpose.self, forKey: .purpose) ?? .terminal
        recordingID = try values.decodeIfPresent(UUID.self, forKey: .recordingID)
        recordingDigest = try values.decodeIfPresent(String.self, forKey: .recordingDigest)
    }
}

/// Secret payload travels only over the authenticated runtime socket and into
/// the child's stdin. It is never an argument, environment value, or PTY byte.
nonisolated struct TerminalRuntimeProtectedRequest: Codable, Equatable, Sendable {
    let operationID: UUID
    let executable: String
    let arguments: [String]
    let directory: String
    let stdinData: Data
    let timeoutSeconds: Double
    /// nil keeps only the fixed status. Listed keys may be projected from a
    /// JSON object on stdout; raw stdout/stderr are never returned.
    var projectedFields: [String]? = nil
}

nonisolated enum TerminalRuntimeProtectedValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool)

    init?(json: Any) {
        if let value = json as? String, value.utf8.count <= 4_096 { self = .string(value) }
        else if let value = json as? Bool { self = .bool(value) }
        else if let value = json as? NSNumber, value.doubleValue.isFinite { self = .number(value.doubleValue) }
        else { return nil }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self), value.isFinite { self = .number(value) }
        else { self = .string(try container.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        }
    }
}

nonisolated struct TerminalRuntimeProtectedResult: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case succeeded, failed, timedOut = "timed_out", invalid, outputRejected = "output_rejected"
    }
    let status: Status
    var fields: [String: TerminalRuntimeProtectedValue]? = nil
}

nonisolated struct TerminalRuntimeRequest: Codable {
    var protocolVersion = TerminalRuntimeLimits.protocolVersion
    var id = UUID()
    let action: TerminalRuntimeAction
    var capability: String? = nil
    var sessionID: UUID? = nil
    var generation: UUID? = nil
    var controlEpoch: UUID? = nil
    var launch: TerminalRuntimeLaunch? = nil
    var after: TerminalRuntimeOutputCursor? = nil
    var includeOutputGrid: Bool? = nil
    var data: Data? = nil
    var columns: Int? = nil
    var rows: Int? = nil
    var owner: String? = nil
    var leaseID: UUID? = nil
    var source: TerminalRuntimeInputSource? = nil
    var inputSequence: UInt64? = nil
    var expectedEchoEnabled: Bool? = nil
    var expectedForegroundPID: Int32? = nil
    var inputTimeout: TimeInterval? = nil
    var expectedAgentRunID: UUID? = nil
    var attentionID: UUID? = nil
    var attentionVersion: Int? = nil
    var reminderPolicy: TerminalReminderPolicy? = nil
    var eventAfter: TerminalEventCursor? = nil
    var eventLimit: Int? = nil
    var agentKind: TerminalAgentKind? = nil
    var agentReport: TerminalAgentReport? = nil
    var commandID: UUID? = nil
    var executionIdentity: TerminalRuntimeExecutionIdentity? = nil
    var assignedExecutionContexts: Set<String>? = nil
    var sshConnectionEvidence: TerminalSSHConnectionEvidence? = nil
    var protectedRequest: TerminalRuntimeProtectedRequest? = nil
}

nonisolated struct TerminalRuntimeResponse: Codable {
    var protocolVersion = TerminalRuntimeLimits.protocolVersion
    var version = AppVersion.value
    let serviceEpoch: UUID
    let id: UUID
    let action: TerminalRuntimeAction
    var ok = true
    var error: String? = nil
    var session: TerminalRuntimeSessionInfo? = nil
    var sessions: [TerminalRuntimeSessionInfo]? = nil
    var data: Data? = nil
    var cursor: TerminalRuntimeOutputCursor? = nil
    var latestOffset: UInt64? = nil
    var outputGrid: TerminalRuntimeGrid? = nil
    var outputFinished: Bool? = nil
    var hasGap: Bool? = nil
    var echoEnabled: Bool? = nil
    var foregroundPID: Int32? = nil
    var attention: [TerminalAttentionItem]? = nil
    var events: TerminalEventBatch? = nil
    var eventHead: TerminalEventCursor? = nil
    var disconnects: [TerminalRuntimeDisconnectDiagnostic]? = nil
    var features: [String]? = nil
    var agentGrant: TerminalAgentGrant? = nil
    var pendingWaits: Int? = nil
    var protectedResult: TerminalRuntimeProtectedResult? = nil
    var resumeDeniedReason: String? = nil

    func encodedTransportFrame(using encoder: JSONEncoder) throws -> Data {
        var bytes = try encoder.encode(self)
        if bytes.count > TerminalRuntimeLimits.maximumResponseBytes {
            var rejected = TerminalRuntimeResponse(serviceEpoch: serviceEpoch, id: id, action: action)
            rejected.ok = false
            rejected.error = "response_too_large"
            bytes = try encoder.encode(rejected)
        }
        bytes.append(0x0A)
        return bytes
    }
}

/// Bounded transport metadata only. Never retain request bodies or capabilities.
nonisolated struct TerminalRuntimeDisconnectDiagnostic: Codable {
    let reason: String
    let lastAction: TerminalRuntimeAction?
    let subscribed: Bool
    let queuedBytes: Int
    let idleSeconds: TimeInterval
}
