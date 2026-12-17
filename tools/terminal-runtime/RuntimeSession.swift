import Darwin
import Foundation

enum RuntimeFailure: String, Error {
    case invalidRequest = "invalid_request", invalidCapability = "invalid_capability"
    case unavailable, generationChanged = "generation_changed", controlChanged = "control_changed"
    case controlOwned = "control_owned", resourceLimit = "resource_limit", processLaunchFailed = "process_launch_failed"
    case writeFailed = "write_failed", resizeFailed = "resize_failed"
    case inputEchoChanged = "input_echo_changed", inputForegroundChanged = "input_foreground_changed"
    case replayRedrawUnavailable = "replay_redraw_unavailable"
    case contextDenied = "execution_context_denied"
    case inputBackpressure = "pty_backpressure"
}

struct RuntimeResumeDenied: Error {
    let reason: String
}

final class RuntimeSession {
    let id: UUID
    let pid: Int32
    let directory: String
    var fd: Int32
    var journal: TerminalRuntimeOutputJournal
    var controlEpoch = UUID()
    var owner: String?
    var leaseID: UUID?
    var leaseDeadline: TimeInterval = 0
    var leaseExpiresAt: Date?
    var lastReleaseReason: String?
    var lastControlHumanIntervened = false
    private struct ResumeEligibility {
        let owner: String
        let leaseID: UUID
        let generation: UUID
        let executionIdentity: TerminalRuntimeExecutionIdentity?
        let deadlineUptime: TimeInterval
    }
    private var resumeEligibility: ResumeEligibility?
    private var leaseExecutionIdentity: TerminalRuntimeExecutionIdentity?
    private var lastExecutionPolicyCheck: TimeInterval = 0
    let executionSecurity: RuntimeExecutionSecurity
    var columns: Int
    var rows: Int
    var exitStatus: Int32?
    var pendingInput = Data()
    var nextInputSequence: UInt64 = 1
    private var revision: UInt64 = 1
    private(set) var outputRevision = 0
    let nativeAgentContext = TerminalNativeAgentContext()
    var agentMonitor = TerminalAgentMonitor()
    let commandLedger = TerminalRuntimeCommandLedger()
    private let bellParser = TerminalBellParser()
    private let attention: TerminalAttentionStore
    private(set) var reminderPolicy: TerminalReminderPolicy
    private let events: TerminalSessionEventStore
    private struct ReplayRedraw {
        static let settleTime: TimeInterval = 0.3
        static let maximumWait: TimeInterval = 1.25
        let grid: TerminalRuntimeGrid
        let offset: UInt64
        let startedAt: TimeInterval
    }
    struct PendingAIInput {
        let requestID: UUID
        let clientFD: Int32
        let executionScope: String
        let owner: String
        let startedEmpty: Bool
        let initialEchoEnabled: Bool
        let startedAt: TimeInterval
        var lastProgressAt: TimeInterval
        let stallTimeout: TimeInterval
        let totalTimeout: TimeInterval
    }
    struct SettledAIInput {
        let requestID: UUID
        let clientFD: Int32
        let executionScope: String
        let result: Result<Bool, RuntimeFailure>
    }
    enum InputOutcome {
        case immediate(Bool)
        case deferred
    }
    private static let canonicalInputHighWater = 256
    private var replayRedraw: ReplayRedraw?
    private var willDeepForeground: (runID: UUID, group: pid_t)?
    private var pendingAIInput: PendingAIInput?
    private var settledAIInputs: [SettledAIInput] = []

    init(id: UUID, launch: TerminalRuntimeLaunch, nativeRoot: URL, events: TerminalSessionEventStore,
         attention: TerminalAttentionStore) throws {
        self.events = events
        self.attention = attention
        reminderPolicy = launch.reminderPolicy ?? TerminalReminderPolicy()
        guard reminderPolicy.isValid else { throw RuntimeFailure.invalidRequest }
        journal = try TerminalRuntimeOutputJournal(initialGrid: .init(columns: launch.columns, rows: launch.rows))
        executionSecurity = try RuntimeExecutionSecurity(id: id, generation: journal.generation, launch: launch,
                                                         root: nativeRoot.deletingLastPathComponent())
        let strings = [launch.executable, launch.directory, launch.executableName ?? ""]
            + launch.arguments + launch.environment.map { "\($0.key)=\($0.value)" }
        guard launch.executable.hasPrefix("/"), launch.directory.hasPrefix("/"),
              launch.directory.utf8.count < Int(PATH_MAX),
              launch.arguments.count <= 256, launch.environment.count <= 512,
              launch.executableName?.isEmpty != true,
              strings.allSatisfy({ !$0.utf8.contains(0) }),
              strings.reduce(0, { $0 + $1.utf8.count }) <= TerminalRuntimeLimits.maximumFrameBytes / 2,
              launch.environment.keys.allSatisfy({ !$0.isEmpty && !$0.contains("=") }),
              (1...1000).contains(launch.columns), (1...1000).contains(launch.rows) else {
            throw RuntimeFailure.invalidRequest
        }
        var process: pid_t = 0
        let arguments = [launch.executableName ?? launch.executable] + launch.arguments
        let contextFile = try nativeAgentContext.prepare(tabID: id, root: nativeRoot)
        var childEnvironment = launch.environment
        childEnvironment["MUSETERM_AGENT_CONTEXT"] = contextFile.path
        // Compatibility with already installed WillDeep clients.
        childEnvironment["QTERM_AGENT_CONTEXT"] = contextFile.path
        let environment = childEnvironment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        let childFD = try Self.withStrings(arguments) { argv in
            try Self.withStrings(environment) { envp in
                let result = museterm_pty_spawn(launch.executable, argv, envp, launch.directory,
                                            Int32(launch.columns), Int32(launch.rows), &process)
                guard result >= 0 else { throw RuntimeFailure.processLaunchFailed }
                return result
            }
        }
        self.id = id; pid = process; directory = launch.directory; fd = childFD
        columns = launch.columns; rows = launch.rows
    }

    private static func withStrings<T>(_ strings: [String], body: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T) throws -> T {
        var pointers = strings.map { strdup($0) }
        defer { for pointer in pointers { free(pointer) } }
        guard pointers.allSatisfy({ $0 != nil }) else { throw RuntimeFailure.resourceLimit }
        pointers.append(nil)
        return try pointers.withUnsafeMutableBufferPointer { try body($0.baseAddress!) }
    }

    var running: Bool { exitStatus == nil }
    var hasPendingAIInput: Bool { pendingAIInput != nil }
    var pendingAIInputClientFD: Int32? { pendingAIInput?.clientFD }
    var isCanonicalInputBackpressured: Bool {
        guard fd >= 0, museterm_pty_canonical(fd) == 1 else { return false }
        return museterm_pty_unread_input(fd) >= Self.canonicalInputHighWater
    }
    var wantsPollOut: Bool {
        !pendingInput.isEmpty && !(pendingAIInput != nil && isCanonicalInputBackpressured)
    }
    var info: TerminalRuntimeSessionInfo {
        .init(id: id, revision: revision, pid: pid, generation: journal.generation, controlEpoch: controlEpoch,
              directory: directory, running: running, exitStatus: exitStatus, columns: columns, rows: rows,
              outputOffset: journal.cursor.offset, controlOwner: owner, nextInputSequence: nextInputSequence,
              agent: agentMonitor.snapshot,
            controlExpiresAt: leaseExpiresAt, outputRevision: outputRevision,
            commands: Array(commandLedger.commands.suffix(TerminalRuntimeCommandLedger.maximumProjectedCommands)),
            reminderPolicy: reminderPolicy, outputGridSequence: journal.head(includingGrid: true).gridSequence,
            executionSafety: executionSecurity.state, pendingInputBytes: pendingInput.count,
            controlLeaseID: leaseID,
            lastControlReleaseReason: lastReleaseReason,
            lastControlHumanIntervened: lastControlHumanIntervened)
    }

    func refresh() {
        updateAgent { $0.expire(now: Date()) }
        if running, fd >= 0, let fg = willDeepForeground, fg.group > 0, fg.group != pid,
           agentMonitor.snapshot?.runID == fg.runID, agentMonitor.snapshot?.activity != .exited,
           Darwin.kill(-fg.group, 0) != 0 && errno == ESRCH {
            willDeepForeground = nil
            updateAgent { $0.exit(reason: .processExited, now: Date()) }
        }
        if owner != nil && ProcessInfo.processInfo.systemUptime >= leaseDeadline { releaseControl(reason: "lease_expired") }
        let uptime = ProcessInfo.processInfo.systemUptime
        if uptime - lastExecutionPolicyCheck >= 0.25 {
            lastExecutionPolicyCheck = uptime
            revokeConflictingExecutionLease()
        }
        if running {
            var result: Int32 = 0
            let status = museterm_pty_poll_exit(pid, &result)
            if status == 1 {
                // Drain final markers before interpreting process exit as unknown completion.
                do { try readOutput() }
                catch { NSLog("MuseTerm runtime final output drain failed: %@", String(describing: error)) }
                exitStatus = result; pendingInput.removeAll(); revision += 1
                failPendingAIInput(.unavailable)
                if fd < 0, let command = commandLedger.finish() { publishCommand(command) }
                if owner != nil { releaseControl(reason: "process_exited") }
                else if resumeEligibility != nil {
                    resumeEligibility = nil
                    lastReleaseReason = "process_exited"
                }
                updateAgent { $0.exit(now: Date()) }
                events.publish(tabID: id, kind: .processExited)
                recordProcessExit(result)
                nativeAgentContext.invalidate()
            }
            else if status < 0 && errno == ECHILD {
                exitStatus = -1; pendingInput.removeAll(); revision += 1
                failPendingAIInput(.unavailable)
                if fd < 0, let command = commandLedger.finish() { publishCommand(command) }
                if owner != nil { releaseControl(reason: "process_exited") }
                else if resumeEligibility != nil {
                    resumeEligibility = nil
                    lastReleaseReason = "process_exited"
                }
                recordProcessExit(nil)
            }
        }
    }

    @discardableResult
    func updateAgent<T>(_ operation: (inout TerminalAgentMonitor) throws -> T) rethrows -> T {
        let previous = agentMonitor.snapshot
        let value = try operation(&agentMonitor)
        if previous != agentMonitor.snapshot { revision += 1 }
        if !TerminalAgentSnapshot.sameEvidence(previous, agentMonitor.snapshot) {
            events.publish(tabID: id, kind: .agentChanged, agent: agentMonitor.snapshot)
        }
        return value
    }

    func bindAgent(kind: TerminalAgentKind, commandID: UUID? = nil, onlyIfUnbound: Bool = false) throws -> TerminalAgentGrant {
        let group = fd >= 0 && kind == .willdeep ? tcgetpgrp(fd) : 0
        let grant = try updateAgent {
            try $0.bind(kind: kind, commandID: commandID, onlyIfUnbound: onlyIfUnbound, now: Date())
        }
        willDeepForeground = group > 0 ? (grant.runID, group) : nil
        if owner != nil {
            releaseControl(reason: "agent_attached")
            events.publish(tabID: id, kind: .controlChanged)
        } else if resumeEligibility != nil {
            resumeEligibility = nil
            lastReleaseReason = "agent_attached"
            revision += 1
            events.publish(tabID: id, kind: .controlChanged)
        }
        return grant
    }

    func validate(_ request: TerminalRuntimeRequest, control: Bool = false) throws {
        guard request.generation == journal.generation else { throw RuntimeFailure.generationChanged }
        if control && request.controlEpoch != controlEpoch { throw RuntimeFailure.controlChanged }
    }

    func updateControl(_ request: TerminalRuntimeRequest) throws {
        try validate(request, control: true)
        guard running else { throw RuntimeFailure.unavailable }
        if request.action == .releaseControl {
            guard request.owner == nil || owner == nil || request.owner == owner else { throw RuntimeFailure.controlOwned }
            releaseControl(reason: request.owner == nil ? "human_unlock" : "released"); return
        }
        try validateExecutionIdentity(request)
        guard let requested = request.owner, !requested.isEmpty, requested.utf8.count <= 128,
              requested.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) else {
            throw RuntimeFailure.invalidRequest
        }
        if request.action == .renewControl {
            guard owner == requested else { throw RuntimeFailure.controlChanged }
            if leaseID == nil { leaseID = UUID() }
        } else {
            guard owner == nil || owner == requested else { throw RuntimeFailure.controlOwned }
            let previousOwner = owner
            if owner == nil { releaseControl(reason: nil) }
            if previousOwner != requested || leaseID == nil { leaseID = UUID() }
        }
        owner = requested
        lastReleaseReason = nil
        lastControlHumanIntervened = false
        resumeEligibility = nil
        leaseExecutionIdentity = request.executionIdentity
        leaseDeadline = ProcessInfo.processInfo.systemUptime + TerminalRuntimeLimits.leaseSeconds
        leaseExpiresAt = Date().addingTimeInterval(TerminalRuntimeLimits.leaseSeconds)
        revision += 1
    }

    func resumeControl(_ request: TerminalRuntimeRequest) throws {
        try validate(request, control: false)
        guard running else { throw RuntimeResumeDenied(reason: "process_exited") }
        guard let requested = request.owner, !requested.isEmpty, requested.utf8.count <= 128,
              requested.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) else {
            throw RuntimeFailure.invalidRequest
        }
        if let currentOwner = owner {
            throw RuntimeResumeDenied(reason: currentOwner == requested ? "already_controlled" : "other_owner")
        }
        if lastControlHumanIntervened {
            throw RuntimeResumeDenied(reason: lastReleaseReason == "human_unlock" ? "human_unlock" : "human_input")
        }
        guard lastReleaseReason == "lease_expired" else {
            throw RuntimeResumeDenied(reason: lastReleaseReason ?? "not_expired")
        }
        guard let eligibility = resumeEligibility else {
            throw RuntimeResumeDenied(reason: "already_consumed")
        }
        guard ProcessInfo.processInfo.systemUptime < eligibility.deadlineUptime else {
            resumeEligibility = nil
            throw RuntimeResumeDenied(reason: "resume_expired")
        }
        guard eligibility.generation == journal.generation else {
            resumeEligibility = nil
            throw RuntimeResumeDenied(reason: "generation_changed")
        }
        guard eligibility.owner == requested else {
            throw RuntimeResumeDenied(reason: "owner_mismatch")
        }
        if let requestedLeaseID = request.leaseID, requestedLeaseID != eligibility.leaseID {
            throw RuntimeResumeDenied(reason: "lease_mismatch")
        }
        if let requiredIdentity = eligibility.executionIdentity {
            guard let identity = request.executionIdentity,
                  identity.tokenID == requiredIdentity.tokenID,
                  identity.connectionID == requiredIdentity.connectionID,
                  identity.transport == requiredIdentity.transport,
                  identity.owner == requested,
                  executionSecurity.allows(identity) else {
                throw RuntimeResumeDenied(reason: "context_revoked")
            }
        } else if let identity = request.executionIdentity {
            guard identity.owner == requested, executionSecurity.allows(identity) else {
                throw RuntimeResumeDenied(reason: "context_revoked")
            }
        }
        resumeEligibility = nil
        owner = requested
        leaseID = UUID()
        controlEpoch = UUID()
        lastReleaseReason = nil
        lastControlHumanIntervened = false
        leaseExecutionIdentity = request.executionIdentity
        nextInputSequence = 1
        leaseDeadline = ProcessInfo.processInfo.systemUptime + TerminalRuntimeLimits.leaseSeconds
        leaseExpiresAt = Date().addingTimeInterval(TerminalRuntimeLimits.leaseSeconds)
        revision += 1
        events.publish(tabID: id, kind: .controlChanged)
    }

    func changeExecutionContext(_ request: TerminalRuntimeRequest) throws {
        // SSH profile evidence is submitted asynchronously right after launch
        // and must not fail just because an AI takeover bumped controlEpoch.
        try validate(request, control: request.action != .observeSSHConnection)
        guard running else { throw RuntimeFailure.unavailable }
        switch request.action {
        case .addExecutionContexts:
            guard let labels = request.assignedExecutionContexts else { throw RuntimeFailure.invalidRequest }
            if request.executionIdentity != nil { try validateExecutionIdentity(request) }
            else { guard request.source == .human else { throw RuntimeFailure.invalidRequest } }
            try executionSecurity.addContexts(labels, identity: request.executionIdentity)
        case .observeSSHConnection:
            // Connection evidence can only be submitted by the native App's
            // configured target path, never by an AI/MCP request body.
            guard request.source == .human, request.executionIdentity == nil,
                  let target = request.sshConnectionEvidence else { throw RuntimeFailure.invalidRequest }
            try executionSecurity.observeSSH(target)
        default: throw RuntimeFailure.invalidRequest
        }
        revision += 1
        revokeConflictingExecutionLease()
        events.publish(tabID: id, kind: .controlChanged)
    }

    func validateExecutionIdentity(_ request: TerminalRuntimeRequest) throws {
        if let bound = leaseExecutionIdentity, request.executionIdentity != bound {
            throw RuntimeFailure.contextDenied
        }
        if let identity = request.executionIdentity {
            guard request.owner == identity.owner, executionSecurity.allows(identity) else {
                throw RuntimeFailure.contextDenied
            }
        }
    }

    /// Protected operations need no terminal lease, but must still prove the
    /// current token policy, purpose and unbound-or-matching lease identity.
    func authorizeProtectedOperation(_ identity: TerminalRuntimeExecutionIdentity?) throws {
        guard let identity, executionSecurity.allows(identity) else {
            throw RuntimeFailure.contextDenied
        }
        if let bound = leaseExecutionIdentity, bound != identity {
            throw RuntimeFailure.contextDenied
        }
    }

    private func revokeConflictingExecutionLease() {
        if let identity = leaseExecutionIdentity, !executionSecurity.allows(identity) {
            releaseControl(reason: "context_revoked")
            events.publish(tabID: id, kind: .controlChanged)
        } else if let eligibility = resumeEligibility,
                  let identity = eligibility.executionIdentity,
                  !executionSecurity.allows(identity) {
            resumeEligibility = nil
            lastReleaseReason = "context_revoked"
            revision += 1
            events.publish(tabID: id, kind: .controlChanged)
        }
    }

    func releaseControl(reason: String? = nil) {
        let previousOwner = owner
        let previousLeaseID = leaseID
        let previousIdentity = leaseExecutionIdentity
        if let reason { lastReleaseReason = reason }
        if reason == "lease_expired", let previousOwner, let previousLeaseID, !previousOwner.hasPrefix("assistant-") {
            resumeEligibility = ResumeEligibility(
                owner: previousOwner,
                leaseID: previousLeaseID,
                generation: journal.generation,
                executionIdentity: previousIdentity,
                deadlineUptime: ProcessInfo.processInfo.systemUptime + TerminalRuntimeLimits.resumeEligibilitySeconds
            )
            lastControlHumanIntervened = false
        } else {
            resumeEligibility = nil
            if reason == "human_unlock" {
                lastControlHumanIntervened = true
            } else if reason != nil {
                lastControlHumanIntervened = false
            }
        }
        owner = nil; leaseID = nil; leaseDeadline = 0; leaseExpiresAt = nil; controlEpoch = UUID()
        leaseExecutionIdentity = nil
        nextInputSequence = 1
        revision += 1
        // Queued AI bytes must not outlive a human reclaim or expired lease.
        pendingInput.removeAll()
        if pendingAIInput != nil {
            let failure: RuntimeFailure
            switch reason {
            case "context_revoked": failure = .contextDenied
            case "process_exited": failure = .unavailable
            default: failure = .controlChanged
            }
            failPendingAIInput(failure)
        }
    }

    func takeSettledAIInputs() -> [SettledAIInput] {
        guard !settledAIInputs.isEmpty else { return [] }
        let items = settledAIInputs
        settledAIInputs.removeAll()
        return items
    }

    private func failPendingAIInput(_ failure: RuntimeFailure) {
        guard let pending = pendingAIInput else { return }
        pendingAIInput = nil
        settledAIInputs.append(.init(
            requestID: pending.requestID,
            clientFD: pending.clientFD,
            executionScope: pending.executionScope,
            result: .failure(failure)
        ))
    }

    func beginInput(_ request: TerminalRuntimeRequest, clientFD: Int32, executionScope: String) throws -> InputOutcome {
        try validate(request, control: request.source != .protocolReply)
        guard running, fd >= 0 else { throw RuntimeFailure.unavailable }
        guard let data = request.data, !data.isEmpty, data.count <= TerminalRuntimeLimits.maximumOutputBytes,
              data.count + pendingInput.count <= TerminalRuntimeLimits.maximumFrameBytes else {
            throw RuntimeFailure.resourceLimit
        }
        switch request.source {
        case .human: guard owner == nil else { throw RuntimeFailure.controlOwned }
        case .ai: guard owner != nil && owner == request.owner else { throw RuntimeFailure.controlChanged }
        case .protocolReply:
            guard TerminalRuntimeReplyPolicy.allows(data) else { throw RuntimeFailure.invalidRequest }
        case nil: throw RuntimeFailure.invalidRequest
        }
        if request.source != .protocolReply {
            try validateExecutionIdentity(request)
            let previousRevision = executionSecurity.state.revision
            try executionSecurity.observeInput(data)
            if previousRevision != executionSecurity.state.revision {
                revision += 1
                revokeConflictingExecutionLease()
            }
            try validateExecutionIdentity(request)
        }
        guard request.inputSequence == nextInputSequence, nextInputSequence < UInt64.max else {
            throw RuntimeFailure.controlChanged
        }
        if let expected = request.expectedEchoEnabled {
            let echo = museterm_pty_echo(fd)
            guard echo >= 0, (echo == 1) == expected else { throw RuntimeFailure.inputEchoChanged }
        }
        if let expected = request.expectedForegroundPID {
            guard expected > 0, tcgetpgrp(fd) == expected else { throw RuntimeFailure.inputForegroundChanged }
        }
        if request.source == .ai {
            guard pendingAIInput == nil else { throw RuntimeFailure.inputBackpressure }
            if !pendingInput.isEmpty {
                try flushInput()
                if !pendingInput.isEmpty {
                    throw RuntimeFailure.inputBackpressure
                }
            }
        }
        // Drain any pending PTY echo before writing so the slave output queue
        // does not stall the remote shell or local ssh process.
        try readOutput()
        guard running, fd >= 0 else { throw RuntimeFailure.unavailable }
        // Reserve before any write, including a partial failure. Even after the
        // bounded request cache evicts an ACK, an old input cannot execute twice.
        nextInputSequence += 1
        if request.source == .ai {
            leaseDeadline = ProcessInfo.processInfo.systemUptime + TerminalRuntimeLimits.leaseSeconds
            leaseExpiresAt = Date().addingTimeInterval(TerminalRuntimeLimits.leaseSeconds)
        } else if request.source == .human, resumeEligibility != nil || lastReleaseReason == "lease_expired" {
            resumeEligibility = nil
            lastControlHumanIntervened = true
        }
        revision += 1
        let wasEmpty = pendingInput.isEmpty
        pendingInput.append(data)
        let echoed = museterm_pty_echo(fd) == 1
        if request.source != .ai {
            try flushInput()
            // Never record input whose actual write is deferred or echo is unknown.
            return .immediate(wasEmpty && pendingInput.isEmpty && echoed)
        }
        if !isCanonicalInputBackpressured {
            try flushInput(chunkLimit: TerminalRuntimeLimits.aiInputChunkBytes)
        }
        if pendingInput.isEmpty {
            return .immediate(wasEmpty && echoed && fd >= 0 && museterm_pty_echo(fd) == 1)
        }
        // Paced event-loop delivery: keep draining PTY echo (POLLIN) and writing
        // 512-byte chunks (POLLOUT) until all bytes are delivered or the PTY stalls.
        // On any stall, disconnect, or control change, unwritten bytes are discarded
        // immediately so nothing can silently replay later.
        let requestedTimeout = request.inputTimeout.flatMap { $0.isFinite ? $0 : nil }
        let totalTimeout = min(
            TerminalRuntimeLimits.maximumAIInputTotalTimeout,
            max(1.0, requestedTimeout ?? TerminalRuntimeLimits.defaultAIInputTotalTimeout)
        )
        let stallTimeout = min(TerminalRuntimeLimits.aiInputStallTimeout, totalTimeout)
        let now = ProcessInfo.processInfo.systemUptime
        pendingAIInput = PendingAIInput(
            requestID: request.id,
            clientFD: clientFD,
            executionScope: executionScope,
            owner: request.owner ?? "",
            startedEmpty: wasEmpty,
            initialEchoEnabled: echoed,
            startedAt: now,
            lastProgressAt: now,
            stallTimeout: stallTimeout,
            totalTimeout: totalTimeout
        )
        return .deferred
    }

    @discardableResult
    func maintainPendingAIInput(clientConnected: Bool) throws -> Int {
        guard let pending = pendingAIInput else { return 0 }
        guard clientConnected else {
            pendingInput.removeAll()
            pendingAIInput = nil
            revision += 1
            return 0
        }
        guard running, fd >= 0 else {
            pendingInput.removeAll()
            revision += 1
            failPendingAIInput(.unavailable)
            return 0
        }
        guard owner == pending.owner else {
            pendingInput.removeAll()
            revision += 1
            failPendingAIInput(.controlChanged)
            return 0
        }
        if !pendingInput.isEmpty && museterm_pty_canonical(fd) == 1 && !isCanonicalInputBackpressured {
            let written = try flushInput()
            if written > 0 || pendingAIInput == nil { return written }
        }
        guard let active = pendingAIInput else { return 0 }
        let now = ProcessInfo.processInfo.systemUptime
        if now - active.lastProgressAt >= active.stallTimeout || now - active.startedAt >= active.totalTimeout {
            // Never retain unwritten AI bytes that could silently replay once
            // a stalled SSH/PTY drains later.
            pendingInput.removeAll()
            revision += 1
            failPendingAIInput(.inputBackpressure)
        }
        return 0
    }

    @discardableResult
    func flushInput(chunkLimit: Int? = nil) throws -> Int {
        guard !pendingInput.isEmpty, fd >= 0 else { return 0 }
        if let identity = leaseExecutionIdentity, !executionSecurity.allows(identity) {
            releaseControl(reason: "context_revoked")
            throw RuntimeFailure.contextDenied
        }
        if pendingAIInput != nil && isCanonicalInputBackpressured {
            return 0
        }
        let limit = chunkLimit ?? (pendingAIInput != nil ? TerminalRuntimeLimits.aiInputChunkBytes : pendingInput.count)
        let writeLength = min(pendingInput.count, limit)
        let count = pendingInput.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, writeLength) }
        if count > 0 {
            pendingInput.removeFirst(count)
            if var pending = pendingAIInput {
                let now = ProcessInfo.processInfo.systemUptime
                pending.lastProgressAt = now
                pendingAIInput = pending
                leaseDeadline = now + TerminalRuntimeLimits.leaseSeconds
                leaseExpiresAt = Date().addingTimeInterval(TerminalRuntimeLimits.leaseSeconds)
                if pendingInput.isEmpty {
                    let echoed = pending.startedEmpty && pending.initialEchoEnabled && museterm_pty_echo(fd) == 1
                    pendingAIInput = nil
                    revision += 1
                    settledAIInputs.append(.init(
                        requestID: pending.requestID,
                        clientFD: pending.clientFD,
                        executionScope: pending.executionScope,
                        result: .success(echoed)
                    ))
                }
            }
            return count
        } else if count < 0 && errno != EAGAIN && errno != EINTR {
            pendingInput.removeAll()
            failPendingAIInput(.writeFailed)
            throw RuntimeFailure.writeFailed
        }
        return 0
    }

    func readOutput() throws {
        guard fd >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 16_384)
        // Yield to other terminals and clients even if this PTY writes continuously.
        for _ in 0..<4 {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                let offset = journal.cursor.offset
                try journal.append(Data(buffer.prefix(count)))
                let bells = bellParser.accept(buffer.prefix(count))
                let semanticItem = attention.activeItems.contains { $0.tabID == id && $0.isAgent && $0.source == .integration }
                if bells > 0, reminderPolicy.allowsBell(agent: agentMonitor.snapshot, hasSemanticItem: semanticItem) {
                    var context = TerminalAttentionTerminalContext(kind: .bell, eventID: journal.generation,
                        commandID: nil, exitCode: nil, failed: false)
                    context.occurrences = bells
                    _ = attention.recordTerminal(context, tabID: id)
                }
                for command in commandLedger.accept(buffer.prefix(count), at: offset, generation: journal.generation) {
                    publishCommand(command)
                }
                revision += 1; outputRevision += 1
                events.publish(tabID: id, kind: .outputChanged, revision: outputRevision)
            }
            else if count == 0 || (count < 0 && errno != EAGAIN && errno != EINTR) {
                Darwin.close(fd); fd = -1
                if pendingAIInput != nil {
                    pendingInput.removeAll()
                    failPendingAIInput(.unavailable)
                }
                if !running, let command = commandLedger.finish() { publishCommand(command) }
                break
            } else { break }
        }
    }

    func resize(_ request: TerminalRuntimeRequest) throws {
        try validate(request)
        guard let columns = request.columns, let rows = request.rows,
              (1...1000).contains(columns), (1...1000).contains(rows), running, fd >= 0 else {
            throw RuntimeFailure.resizeFailed
        }
        if columns != self.columns || rows != self.rows {
            try readOutput()
            try applyGrid(.init(columns: columns, rows: rows))
        }
        // A real layout request wins even if it matches the temporary grid.
        replayRedraw = nil
    }

    func redrawAfterReplayGap(_ request: TerminalRuntimeRequest) throws {
        guard replayRedraw == nil, running, fd >= 0 else { throw RuntimeFailure.replayRedrawUnavailable }
        // Drain output first: a shell marker can end the WillDeep run.
        try readOutput()
        let head = journal.head(includingGrid: true)
        guard fd >= 0, owner == nil, let agent = agentMonitor.snapshot,
              agent.kind == .willdeep, agent.source == .integration, agent.runID == request.expectedAgentRunID,
              agent.activity != .exited, agent.reason != .expired,
              let replayed = request.after, replayed.generation == head.generation,
              replayed.gridSequence == head.gridSequence, replayed.offset <= head.offset,
              request.columns == columns, request.rows == rows,
              let foreground = request.expectedForegroundPID, foreground > 0,
              let binding = willDeepForeground, binding.runID == agent.runID, binding.group == foreground,
              tcgetpgrp(fd) == foreground, museterm_pty_echo(fd) == 0,
              try journal.read(after: nil, limit: 1, includingGrid: true).hasGap else {
            throw RuntimeFailure.replayRedrawUnavailable
        }
        // Vary rows, not columns, to avoid reflowing shell scrollback.
        let grid = TerminalRuntimeGrid(columns: columns, rows: rows)
        let temporaryRows = rows == 1_000 ? rows - 1 : rows + 1
        try applyGrid(.init(columns: columns, rows: temporaryRows))
        replayRedraw = .init(grid: grid, offset: head.offset, startedAt: ProcessInfo.processInfo.systemUptime)
    }

    func restoreReplayRedrawIfDue() {
        guard let redraw = replayRedraw else { return }
        guard running, fd >= 0 else { replayRedraw = nil; return }
        let elapsed = ProcessInfo.processInfo.systemUptime - redraw.startedAt
        guard elapsed >= ReplayRedraw.maximumWait ||
            (elapsed >= ReplayRedraw.settleTime && journal.cursor.offset > redraw.offset) else { return }
        // The runtime owns both changes, even if the viewer detached after the
        // first resize. Successful ordinary resize requests clear this state.
        replayRedraw = nil
        do {
            try readOutput()
            guard fd >= 0 else { return }
            try applyGrid(redraw.grid)
        } catch {
            NSLog("MuseTerm runtime could not restore the terminal grid after replay redraw: %@", String(describing: error))
        }
    }

    private func applyGrid(_ grid: TerminalRuntimeGrid) throws {
        guard fd >= 0, museterm_pty_resize(fd, Int32(grid.columns), Int32(grid.rows)) == 0 else {
            throw RuntimeFailure.resizeFailed
        }
        journal.recordResize(grid)
        columns = grid.columns; rows = grid.rows
        revision += 1
    }

    func close() {
        refresh()
        if let command = commandLedger.finish() { publishCommand(command) }
        // Only signal the child while waitpid still proves it is our live child.
        if running { _ = kill(pid, SIGHUP) }
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        pendingInput.removeAll()
        failPendingAIInput(.unavailable)
        nativeAgentContext.invalidate()
        updateAgent { $0.exit(now: Date(), close: true) }
    }

    deinit { if fd >= 0 { Darwin.close(fd) } }

    private func publishCommand(_ command: TerminalRuntimeCommandInfo) {
        revision += 1
        events.publish(tabID: id, kind: command.endedAt == nil ? .commandStarted : .commandFinished,
                       commandID: command.id, commandState: command.state)
        if command.endedAt != nil {
            recordCommandReminder(command)
            updateAgent { $0.endObservedRun(command.id, now: Date()) }
        }
    }

    func configureReminders(_ policy: TerminalReminderPolicy) throws {
        guard policy.isValid else { throw RuntimeFailure.invalidRequest }
        if reminderPolicy != policy { reminderPolicy = policy; revision += 1 }
    }

    private func recordProcessExit(_ code: Int32?) {
        guard reminderPolicy.processExits else { return }
        _ = attention.recordTerminal(.init(kind: .processExited, eventID: journal.generation, commandID: nil,
            exitCode: code, failed: code != nil && code != 0), tabID: id)
    }

    private func recordCommandReminder(_ command: TerminalRuntimeCommandInfo) {
        guard let ended = command.endedAt, let evidence = commandLedger.evidence[command.id] else { return }
        let duration = max(0, ended.timeIntervalSince(command.startedAt))
        guard reminderPolicy.allowsCommand(state: command.state, duration: duration,
            isLowInformation: evidence.isLowInformation, hasErrorSignal: evidence.hasErrorSignal) else { return }
        _ = attention.recordTerminal(.init(kind: .commandFinished, eventID: command.id, commandID: command.id,
            exitCode: command.exitCode, failed: command.state == .failed), tabID: id)
    }
}
