import AppKit
import Combine
import Darwin
import Foundation

enum TerminalLaunchConfiguration: Equatable {
    case localShell(startDirectory: String? = nil, profile: TerminalProfile? = nil)
    case ssh(SSHConnectionProfile)

    var connectionLabel: String? {
        switch self {
        case .localShell:
            return nil
        case .ssh(let profile):
            return profile.displayName
        }
    }

    var connectionSubtitle: String? {
        switch self {
        case .localShell:
            return nil
        case .ssh(let profile):
            let clean = profile.normalized
            if clean.jumpHosts.isEmpty {
                return clean.target
            }
            return L10n.format("ssh.tab.subtitle_with_jumps", clean.target, clean.jumpHosts.count)
        }
    }

    var environment: TerminalEnvironmentKind {
        switch self {
        case .localShell:
            return .local
        case .ssh(let profile):
            return profile.normalized.environment
        }
    }

    var safetyPolicy: SSHSafetyConfirmationPolicy {
        switch self {
        case .localShell:
            return .inherit
        case .ssh(let profile):
            return profile.normalized.safetyPolicy
        }
    }

    var localStartDirectory: String? {
        guard case .localShell(let startDirectory, _) = self else { return nil }
        return startDirectory
    }

    var localProfile: TerminalProfile? {
        guard case .localShell(_, let profile) = self else { return nil }
        return profile
    }
}

enum TerminalCommandCompletionSource: String, Codable, Equatable {
    case shellIntegration
    case processExit
    case userInterrupt
    case superseded
    case unknown

    var contextLabel: String {
        switch self {
        case .shellIntegration:
            return "shellIntegration"
        case .processExit:
            return "processExit"
        case .userInterrupt:
            return "userInterrupt"
        case .superseded:
            return "superseded"
        case .unknown:
            return "unknown"
        }
    }
}

enum TerminalCommandStartSource: String, Codable, Equatable {
    case userInput
    case shellIntegration
    case unknown

    var contextLabel: String {
        switch self {
        case .userInput:
            return "userInput"
        case .shellIntegration:
            return "shellIntegration"
        case .unknown:
            return "unknown"
        }
    }
}

enum TerminalCommandBoundaryConfidence: String, Codable, Equatable {
    case high
    case medium
    case low

    var contextLabel: String {
        rawValue
    }
}

enum TerminalCommandBoundaryReason: String, Codable, Equatable {
    case shellIntegrationStart = "shell_integration_start"
    case userInputStart = "user_input_start"
    case missingStartSource = "missing_start_source"
    case unknownStartSource = "unknown_start_source"
    case shellIntegrationCompletion = "shell_integration_completion"
    case processExitCompletion = "process_exit_completion"
    case userInterruptCompletion = "user_interrupt_completion"
    case supersededCompletion = "superseded_completion"
    case commandStillRunning = "command_still_running"
    case missingCompletionSource = "missing_completion_source"
    case unknownCompletionSource = "unknown_completion_source"

    var contextLabel: String {
        rawValue
    }
}

struct TerminalCommandBlock: Codable, Equatable, Identifiable {
    var id: UUID
    var command: String
    var workingDirectory: String?
    var startedAt: Date
    var endedAt: Date?
    var exitCode: Int32?
    var outputTail: String
    var outputCharacterCount: Int
    var outputSummary: TerminalOutputSummary?
    var isInteractive: Bool
    var commandStartSource: TerminalCommandStartSource?
    var completionSource: TerminalCommandCompletionSource?
    var executionContext: TerminalExecutionContext? = nil

    var durationMilliseconds: Int? {
        guard let endedAt else { return nil }
        return max(0, Int(endedAt.timeIntervalSince(startedAt) * 1000))
    }

    var commandBoundaryConfidence: TerminalCommandBoundaryConfidence {
        switch (commandStartSource, completionSource) {
        case (.shellIntegration?, .shellIntegration?):
            return .high
        case (.shellIntegration?, .processExit?),
             (.shellIntegration?, .userInterrupt?),
             (.userInput?, .shellIntegration?):
            return .medium
        default:
            return .low
        }
    }

    var commandLifecycleState: TerminalCommandLifecycleState {
        if endedAt == nil {
            return .running
        }
        if completionSource == .userInterrupt {
            return .interrupted
        }
        if completionSource == .superseded {
            return .superseded
        }
        if let exitCode {
            return exitCode == 0 ? .succeeded : .failed
        }
        return .completedUnknownStatus
    }

    var commandRiskProfile: TerminalCommandRiskProfile {
        TerminalCommandRiskAnalyzer.profile(for: command)
    }

    var commandBoundaryReasons: [TerminalCommandBoundaryReason] {
        var reasons: [TerminalCommandBoundaryReason] = []

        switch commandStartSource {
        case .shellIntegration:
            reasons.append(.shellIntegrationStart)
        case .userInput:
            reasons.append(.userInputStart)
        case .unknown:
            reasons.append(.unknownStartSource)
        case nil:
            reasons.append(.missingStartSource)
        }

        if endedAt == nil, completionSource == nil {
            reasons.append(.commandStillRunning)
            return reasons
        }

        switch completionSource {
        case .shellIntegration:
            reasons.append(.shellIntegrationCompletion)
        case .processExit:
            reasons.append(.processExitCompletion)
        case .userInterrupt:
            reasons.append(.userInterruptCompletion)
        case .superseded:
            reasons.append(.supersededCompletion)
        case .unknown:
            reasons.append(.unknownCompletionSource)
        case nil:
            reasons.append(.missingCompletionSource)
        }

        return reasons
    }

    var statusText: String {
        if let exitCode {
            return exitCode == 0 ? "ok" : "exit(\(exitCode))"
        }
        return endedAt == nil ? "running" : "done"
    }

    var searchableText: String {
        [
            command,
            workingDirectory ?? "",
            outputTail,
            outputSummary?.searchableText ?? "",
            statusText,
            commandLifecycleState.contextLabel,
            commandRiskProfile.level.contextLabel,
            commandRiskProfile.reasons.map(\.contextLabel).joined(separator: " "),
            commandStartSource?.contextLabel ?? "",
            completionSource?.contextLabel ?? "",
            commandBoundaryConfidence.contextLabel,
            commandBoundaryReasons.map(\.contextLabel).joined(separator: " ")
        ].joined(separator: "\n")
    }

    var aiContextText: String {
        aiContextText(includeOutput: true)
    }

    func aiContextText(includeOutput: Bool) -> String {
        var lines: [String] = []
        lines.append("Command: \(command)")
        if let workingDirectory {
            lines.append("Directory: \(workingDirectory)")
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        lines.append("Started: \(formatter.string(from: startedAt))")
        if let commandStartSource {
            lines.append("Command source: \(commandStartSource.contextLabel)")
        }
        if let endedAt {
            lines.append("Ended: \(formatter.string(from: endedAt))")
        }
        if let durationMilliseconds {
            lines.append("Duration: \(durationMilliseconds) ms")
        }
        lines.append("Status: \(statusText)")
        lines.append("Lifecycle state: \(commandLifecycleState.contextLabel)")
        lines.append("Risk level: \(commandRiskProfile.level.contextLabel)")
        lines.append("Risk reasons: \(commandRiskProfile.reasons.map(\.contextLabel).joined(separator: ", "))")
        if let completionSource {
            lines.append("Completion source: \(completionSource.contextLabel)")
        }
        lines.append("Command boundary confidence: \(commandBoundaryConfidence.contextLabel)")
        lines.append("Command boundary reasons: \(commandBoundaryReasons.map(\.contextLabel).joined(separator: ", "))")
        if let outputSummary, !outputSummary.isEmpty {
            lines.append("")
            lines.append("Output summary:")
            lines.append(outputSummary.aiContextText)
        }
        if includeOutput, !outputTail.isEmpty {
            lines.append("")
            lines.append("Output tail:")
            lines.append(outputTail)
        }
        return lines.joined(separator: "\n")
    }
}

final class TerminalSession: ObservableObject, Identifiable {
    enum State {
        case running
        case exited(Int32?)
    }

    let id: UUID
    var shortID: String { TabShortID.encode(id) }
    let sequence: Int
    let createdAt = Date()
    let launchConfiguration: TerminalLaunchConfiguration

    /// Secrets explicitly trusted by the user for this tab session (in-memory only;
    /// cleared immediately on tab close, vault modification, or app exit).
    private var trustedSecretValuesForSession: [UUID: String] = [:]
    private var secretVaultObserver: NSObjectProtocol?

    func trustedSessionSecretValue(for id: UUID) -> String? {
        trustedSecretValuesForSession[id]
    }

    func trustSessionSecret(id: UUID, value: String) {
        if secretVaultObserver == nil {
            secretVaultObserver = NotificationCenter.default.addObserver(
                forName: .museTermSecretVaultDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.clearTrustedSessionSecrets()
                }
            }
        }
        trustedSecretValuesForSession[id] = value
    }

    func clearTrustedSessionSecrets() {
        trustedSecretValuesForSession.removeAll()
        if let observer = secretVaultObserver {
            NotificationCenter.default.removeObserver(observer)
            secretVaultObserver = nil
        }
    }

    @Published var title: String {
        didSet {
            if title != oldValue {
                updateSidebarPresentation()
                invalidateLeaseIfSSHContextChanged()
            }
        }
    }
    @Published var currentDirectory: String? {
        didSet { if currentDirectory != oldValue { updateSidebarPresentation() } }
    }
    @Published private(set) var shellName: String? {
        didSet { sidebarRow.update(\.shellName, to: shellName) }
    }
    @Published var state: State = .running {
        didSet {
            sidebarRow.update { value in
                value.isRunning = sidebarShowsRunning
                value.canManuallyReconnectSSH = canManuallyReconnectSSH
            }
            if case .exited = state {
                if aiResumeEligibility != nil {
                    aiResumeEligibility = nil
                    if lastAILeaseReleaseReason == "lease_expired" {
                        lastAILeaseReleaseReason = "process_exited"
                    }
                }
                if !runtimeOwnsAgent { updateAgent { $0.exit(now: Date()) } }
                if case .running = oldValue { eventStore?.publish(tabID: id, kind: .processExited) }
            }
        }
    }
    @Published private(set) var activeRecordingStartedAt: Date?
    @Published private(set) var isPlayingShortcut = false
    let playbookChannel = PlaybookChannel()
    weak var inspection: TerminalInspection?
    var usesOperationsSSHConfig = false

    var playbookAvailable: Bool {
        guard case .running = state else { return false }
        return !sessionWasClosed && didFinishStartupCommands && hasRunningProcess &&
            aiLease == nil && !isRecording && !runtimeHasActiveAgent &&
            fileTransferStatus?.isActive != true && sessionTunnelStatus?.occupiesTerminal != true &&
            controller.runtimeHandle?.connected != false && runtimeInfo?.controlOwner == nil
    }

    func reservePlaybook() throws {
        guard playbookAvailable, !isPlayingShortcut else { throw OpsFailure.busy }
        isPlayingShortcut = true
    }

    func releasePlaybook() {
        playbookChannel.clearPending()
        isPlayingShortcut = false
    }
    @Published private(set) var fileTransferStatus: TerminalFileTransferStatus?
    @Published private(set) var sessionTunnelStatus: SessionTunnelStatus? {
        didSet {
            if let configuration = sessionTunnelStatus?.configuration {
                lastSessionTunnelConfiguration = configuration
            }
            sidebarRow.update(\.hasActiveTunnel, to: sessionTunnelStatus?.occupiesTerminal == true)
        }
    }
    @Published private(set) var lastSessionTunnelConfiguration: SessionTunnelConfiguration?
    @Published var autoReconnectSessionTunnel = true
    /// The narrow image column for this tab. It stays empty, and takes no width, until a program
    /// inside the tab announces that it speaks the gallery protocol.
    let gallery = TerminalGalleryState()
    @Published private(set) var commandBlocks: [TerminalCommandBlock] = []
    @Published private(set) var historySearchSnapshot = ""
    @Published private(set) var hasUnreadAttention = false {
        didSet { sidebarRow.update(\.hasUnreadAttention, to: hasUnreadAttention) }
    }
    private(set) var processRunID = UUID()
    weak var attentionStore: TerminalAttentionStore?
    let nativeAgentContext = TerminalNativeAgentContext()
    @Published private(set) var runtimeInfo: TerminalRuntimeSessionInfo?
    @Published var runtimeConnectionIssue: TerminalRuntimePresentationIssue? {
        didSet {
            sidebarRow.update(\.canManuallyReconnectSSH, to: canManuallyReconnectSSH)
        }
    }
    @Published var runtimeSessionWasReopened = false
    /// Only ordinary local shells restored from a known workspace may be opened
    /// anew after the service confirms the saved process no longer exists.
    var runtimeRestoresLocalShell = false
    var onNewLocalTerminal: (() -> Void)?
    var onDismissRuntimeSessionReopened: (() -> Void)?
    var shouldSuppressRuntimeSessionReopenedNotice: (() -> Bool)?

    func markRuntimeSessionReopened() {
        guard shouldSuppressRuntimeSessionReopenedNotice?() != true else { return }
        runtimeSessionWasReopened = true
    }

    func dismissRuntimeSessionReopened() {
        runtimeSessionWasReopened = false
        onDismissRuntimeSessionReopened?()
    }
    /// Hidden only for the current app run after a restored Runtime session fails to reconnect.
    /// It is intentionally not persisted so the next launch can retry recovery.
    @Published var runtimeRestoreHidden = false
    private(set) var runtimeOwnsAgent = false
    private var lastRuntimeAgentSnapshot: TerminalAgentSnapshot?
    /// True only while the runtime still holds a live (non-exited) bound agent.
    /// Once a runtime-bound agent like WillDeep exits, local foreground observation
    /// resumes so switching to another CLI agent (e.g. agy/claude/codex) updates the badge.
    var runtimeHasActiveAgent: Bool {
        runtimeOwnsAgent && lastRuntimeAgentSnapshot != nil && lastRuntimeAgentSnapshot?.activity != .exited
    }
    var runtimeOwnsTerminalAttention = false
    var runtimeGenerationToRestore: UUID?
    var runtimeAttachOnly = false
    var runtimeRecoveryRoot: URL?
    var runtimeRenderedCursorToRestore: TerminalRuntimeOutputCursor?
    var runtimeRenderedCursor: TerminalRuntimeOutputCursor? {
        (didCreateController ? controller.runtimeHandle?.renderedCursor : nil) ?? runtimeRenderedCursorToRestore
    }
    var runtimeRequiresExisting = false
    var runtimePendingCreationEpoch: UUID?
    var onRuntimeCreationChanged: (() throws -> Void)?
    var onRuntimeIdentityChanged: (() -> Void)?
    var onRuntimeOutputRendered: (() -> Void)?

    func applyRuntimeInfo(_ info: TerminalRuntimeSessionInfo) {
        guard info.id == id else { return }
        // Agent replies and subscription/control updates can arrive through
        // different callbacks. An older reply must not revoke an acknowledged
        // lease, restore a released lease, or roll a renewed deadline back.
        if let current = runtimeInfo, current.generation == info.generation,
           info.revision < current.revision { return }
        let identityChanged = runtimeInfo?.generation != info.generation
        if runtimeRenderedCursorToRestore?.generation != info.generation { runtimeRenderedCursorToRestore = nil }
        runtimeGenerationToRestore = info.generation
        runtimePendingCreationEpoch = nil
        runtimeInfo = info
        processRunID = info.generation
        applyRuntimeControl(info)
        if identityChanged { onRuntimeIdentityChanged?() }
        if info.agent != nil || runtimeOwnsAgent {
            runtimeOwnsAgent = true
            let runtimeAgentChanged = info.agent != lastRuntimeAgentSnapshot
            lastRuntimeAgentSnapshot = info.agent
            let runtimeIsActive = info.agent != nil && info.agent?.activity != .exited
            // Never let repeated heartbeats carrying an already-exited runtime agent
            // clobber a newer foreground-observed agent (e.g. exiting willdeep and launching agy).
            let shouldAdoptRuntimeAgent = runtimeIsActive
                || (runtimeAgentChanged && (agentStatus == nil || agentStatus?.source == .integration || agentStatus?.instanceID == info.agent?.instanceID))
            if shouldAdoptRuntimeAgent {
                let previous = agentStatus
                agentStatus = info.agent
                if !TerminalAgentSnapshot.sameEvidence(previous, info.agent) {
                    eventStore?.publish(tabID: id, kind: .agentChanged, agent: info.agent)
                }
            }
        }
        updateSidebarPresentation()
    }
    var onPaneFocus: (() -> Void)?
    @Published private(set) var executionContext: TerminalExecutionContext
    @Published private(set) var appliedShortcutTags: [String] = [] {
        didSet { if appliedShortcutTags != oldValue { updateSidebarPresentation() } }
    }
    private var observedAgentScreenTitle: String? {
        didSet { if observedAgentScreenTitle != oldValue { updateSidebarPresentation() } }
    }
    private var resolvedWillDeepSessionTitle: String? {
        didSet { if resolvedWillDeepSessionTitle != oldValue { updateSidebarPresentation() } }
    }
    @Published private(set) var aiLease: TerminalAILease? {
        didSet {
            sidebarRow.update(\.isAIControlled, to: aiLease != nil)
            if let owner = aiLease?.owner, oldValue == nil, owner != assistantLeaseOwner,
               !owner.hasPrefix("assistant-") { ProductUsage.shared.record(.mcp) }
        }
    }
    @Published private(set) var lastAILeaseReleaseReason: String?
    @Published private(set) var lastAILeaseHumanIntervened = false
    @Published private(set) var agentStatus: TerminalAgentSnapshot? {
        didSet {
            if agentStatus != oldValue {
                if agentStatus?.activity == .working {
                    if agentStatus?.kind == .claude { ProductUsage.shared.record(.claude) }
                    if agentStatus?.kind == .codex { ProductUsage.shared.record(.codex) }
                }
                if agentStatus == nil || agentStatus?.activity == .exited {
                    observedAgentScreenTitle = nil
                    resolvedWillDeepSessionTitle = nil
                } else {
                    refreshWillDeepSessionTitleIfNeeded()
                }
                updateSidebarPresentation()
                invalidateLeaseIfAgentAttached(previous: oldValue, current: agentStatus)
            }
        }
    }
    private var agentMonitor = TerminalAgentMonitor()
    weak var eventStore: TerminalSessionEventStore?
    var onSessionClosed: ((UUID) -> Void)?
    private var sessionWasClosed = false
    private(set) var lastOutputRevision = 0

    func recordOutputRevision(_ revision: Int) {
        lastOutputRevision = revision
        eventStore?.publish(tabID: id, kind: .outputChanged, revision: revision)
    }

    @discardableResult
    func updateAgent<T>(_ operation: (inout TerminalAgentMonitor) throws -> T) rethrows -> T {
        let previous = agentStatus
        let result = try operation(&agentMonitor)
        if agentStatus != agentMonitor.snapshot { agentStatus = agentMonitor.snapshot }
        if !TerminalAgentSnapshot.sameEvidence(previous, agentStatus) {
            eventStore?.publish(tabID: id, kind: .agentChanged, agent: agentStatus)
        }
        return result
    }

    func sampleAgentIfControllerExists(force: Bool = false) {
        if didCreateController, eventStore != nil { controller.sampleAgentForeground(force: force) }
    }
    private var aiArchive: TerminalAIArchive?
    private var aiExpiryTask: DispatchWorkItem?
    private(set) var aiRequiresTakeover = false
    /// Set when a fill took a lease of its own. The backend confirms the release
    /// after the write, and a subscription frame can put the lease back locally
    /// before that confirmation lands, so the next fill must replace it instead
    /// of writing under an owner the service has already dropped.
    private var assistantLeaseOwner: String?
    private var leaseRemoteIdentity: String?
    private var pendingLocalReleaseReason: String?
    private struct AIControlResumeEligibility {
        let owner: String
        let leaseID: UUID
        let processRunID: UUID
        let remoteIdentity: String?
        let expiresAt: Date
    }
    private var aiResumeEligibility: AIControlResumeEligibility?

    func noteHumanInputAfterLeaseExpiry() {
        if aiResumeEligibility != nil || lastAILeaseReleaseReason == "lease_expired" {
            aiResumeEligibility = nil
            lastAILeaseHumanIntervened = true
        }
    }

    private func invalidateLeaseIfSSHContextChanged() {
        if let aiLease, aiLease.owner != assistantLeaseOwner,
           let pinnedRemote = leaseRemoteIdentity,
           remoteIdentity != pinnedRemote {
            releaseAIControl(reason: "ssh_context_changed")
            return
        }
        if let eligibility = aiResumeEligibility, eligibility.remoteIdentity != remoteIdentity {
            aiResumeEligibility = nil
            if lastAILeaseReleaseReason == "lease_expired" {
                lastAILeaseReleaseReason = "ssh_context_changed"
            }
        }
    }

    private func invalidateLeaseIfAgentAttached(previous: TerminalAgentSnapshot?, current: TerminalAgentSnapshot?) {
        let wasActive = previous != nil && previous?.activity != .exited
        let isActive = current != nil && current?.activity != .exited
        guard !wasActive && isActive else { return }
        if let aiLease, aiLease.owner != assistantLeaseOwner {
            releaseAIControl(reason: "agent_attached")
            return
        }
        if aiResumeEligibility != nil {
            aiResumeEligibility = nil
            if lastAILeaseReleaseReason == "lease_expired" {
                lastAILeaseReleaseReason = "agent_attached"
            }
        }
    }

    private func retakeError() -> TerminalAIControlError {
        if let reason = lastAILeaseReleaseReason ?? runtimeInfo?.lastControlReleaseReason {
            return .retakeWithReason(reason)
        }
        return .retake
    }

    func takeAIControl(owner: String, now: Date = Date(), archiveDirectory: URL = TerminalAIArchive.directory) throws {
        guard runtimeInfo == nil, !didCreateController || controller.runtimeHandle == nil else { throw TerminalAIControlError.busy }
        expireAIControlIfNeeded(now: now)
        guard aiLease == nil || aiLease?.owner == owner else {
            throw TerminalAIControlError.owned
        }
        guard case .running = state else { throw TerminalToolError.processUnavailable }
        guard !isPlayingShortcut, sessionTunnelStatus?.occupiesTerminal != true,
              fileTransferStatus?.isActive != true else { throw TerminalAIControlError.busy }
        if aiArchive == nil { aiArchive = try TerminalAIArchive(tabID: id, directory: archiveDirectory) }
        aiRequiresTakeover = true
        lastAILeaseReleaseReason = nil
        lastAILeaseHumanIntervened = false
        aiResumeEligibility = nil
        pendingLocalReleaseReason = nil
        let previousLeaseID = aiLease?.owner == owner ? aiLease?.id : nil
        if aiLease?.owner != owner { leaseRemoteIdentity = remoteIdentity }
        aiLease = TerminalAILease(
            id: previousLeaseID ?? UUID(),
            owner: owner,
            expiresAt: now.addingTimeInterval(TerminalAILease.duration)
        )
        eventStore?.publish(tabID: id, kind: .controlChanged)
        scheduleAIExpiry()
    }

    func resumeAIControl(
        owner: String,
        leaseID: UUID? = nil,
        now: Date = Date(),
        archiveDirectory: URL = TerminalAIArchive.directory
    ) throws {
        guard runtimeInfo == nil, !didCreateController || controller.runtimeHandle == nil else {
            throw TerminalAIControlError.busy
        }
        expireAIControlIfNeeded(now: now)
        guard case .running = state else { throw TerminalAIControlError.resumeDenied("process_exited") }
        guard !isPlayingShortcut, sessionTunnelStatus?.occupiesTerminal != true,
              fileTransferStatus?.isActive != true else {
            throw TerminalAIControlError.resumeDenied("busy")
        }
        if let aiLease {
            throw TerminalAIControlError.resumeDenied(aiLease.owner == owner ? "already_controlled" : "other_owner")
        }
        if lastAILeaseHumanIntervened {
            throw TerminalAIControlError.resumeDenied(
                lastAILeaseReleaseReason == "human_unlock" ? "human_unlock" : "human_input"
            )
        }
        guard lastAILeaseReleaseReason == "lease_expired" else {
            throw TerminalAIControlError.resumeDenied(lastAILeaseReleaseReason ?? "not_expired")
        }
        guard let eligibility = aiResumeEligibility else {
            throw TerminalAIControlError.resumeDenied("already_consumed")
        }
        guard now < eligibility.expiresAt else {
            aiResumeEligibility = nil
            throw TerminalAIControlError.resumeDenied("resume_expired")
        }
        guard eligibility.processRunID == processRunID else {
            aiResumeEligibility = nil
            throw TerminalAIControlError.resumeDenied("generation_changed")
        }
        guard eligibility.remoteIdentity == remoteIdentity else {
            aiResumeEligibility = nil
            throw TerminalAIControlError.resumeDenied("ssh_context_changed")
        }
        guard eligibility.owner == owner else {
            throw TerminalAIControlError.resumeDenied("owner_mismatch")
        }
        if let leaseID, leaseID != eligibility.leaseID {
            throw TerminalAIControlError.resumeDenied("lease_mismatch")
        }
        // Single-use atomic consumption before granting the new lease.
        aiResumeEligibility = nil
        if aiArchive == nil {
            let archive = try TerminalAIArchive(tabID: id, directory: archiveDirectory)
            try archive.event("resumed")
            aiArchive = archive
        }
        aiRequiresTakeover = true
        lastAILeaseReleaseReason = nil
        lastAILeaseHumanIntervened = false
        pendingLocalReleaseReason = nil
        leaseRemoteIdentity = remoteIdentity
        aiLease = TerminalAILease(
            id: UUID(),
            owner: owner,
            expiresAt: now.addingTimeInterval(TerminalAILease.duration)
        )
        eventStore?.publish(tabID: id, kind: .controlChanged)
        scheduleAIExpiry()
    }

    func aiControlResumeDiagnostics(
        forOwner owner: String?,
        leaseID: UUID? = nil,
        now: Date = Date()
    ) -> TerminalAIControlResumeDiagnostics {
        expireAIControlIfNeeded(now: now)
        let releaseReason = lastAILeaseReleaseReason ?? runtimeInfo?.lastControlReleaseReason
        let humanIntervened = lastAILeaseHumanIntervened || (runtimeInfo?.lastControlHumanIntervened == true)
        let eligibility = aiResumeEligibility
        let ownerMatches = (owner != nil && eligibility?.owner == owner)
        if let aiLease {
            let denied = aiLease.owner == owner ? "already_controlled" : "other_owner"
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: false,
                humanIntervened: humanIntervened,
                canAutoReacquire: false,
                deniedReason: denied
            )
        }
        if case .exited = state {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason ?? "process_exited",
                previousOwnerMatches: ownerMatches,
                humanIntervened: humanIntervened,
                canAutoReacquire: false,
                deniedReason: "process_exited"
            )
        }
        if let runtimeInfo, !runtimeInfo.running {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason ?? "process_exited",
                previousOwnerMatches: ownerMatches,
                humanIntervened: humanIntervened,
                canAutoReacquire: false,
                deniedReason: "process_exited"
            )
        }
        if isPlayingShortcut || sessionTunnelStatus?.occupiesTerminal == true || fileTransferStatus?.isActive == true {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: humanIntervened,
                canAutoReacquire: false,
                deniedReason: "busy"
            )
        }
        if humanIntervened {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: true,
                canAutoReacquire: false,
                deniedReason: releaseReason == "human_unlock" ? "human_unlock" : "human_input"
            )
        }
        guard releaseReason == "lease_expired" else {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: releaseReason ?? "not_expired"
            )
        }
        guard let eligibility else {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: false,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "already_consumed"
            )
        }
        if now >= eligibility.expiresAt {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "resume_expired"
            )
        }
        if eligibility.processRunID != processRunID {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "generation_changed"
            )
        }
        if eligibility.remoteIdentity != remoteIdentity {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: ownerMatches,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "ssh_context_changed"
            )
        }
        guard ownerMatches else {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: false,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "owner_mismatch"
            )
        }
        if let leaseID, leaseID != eligibility.leaseID {
            return TerminalAIControlResumeDiagnostics(
                releaseReason: releaseReason,
                previousOwnerMatches: true,
                humanIntervened: false,
                canAutoReacquire: false,
                deniedReason: "lease_mismatch"
            )
        }
        return TerminalAIControlResumeDiagnostics(
            releaseReason: releaseReason,
            previousOwnerMatches: true,
            humanIntervened: false,
            canAutoReacquire: true,
            deniedReason: nil
        )
    }

    func renewAIControl(owner: String, now: Date = Date()) throws {
        guard runtimeInfo == nil, !didCreateController || controller.runtimeHandle == nil else { throw TerminalAIControlError.busy }
        expireAIControlIfNeeded(now: now)
        guard aiLease?.owner == owner else { throw retakeError() }
        aiLease?.expiresAt = now.addingTimeInterval(TerminalAILease.duration)
        scheduleAIExpiry()
    }

    /// The owner the runtime will accept for an AI write. A caller that already
    /// names one keeps it; the assistant panel does not, and a runtime-backed
    /// session rejects ownerless input, so the panel takes its own short lease.
    /// The returned flag says the lease belongs to this fill and must be given
    /// back once the write is acknowledged, so the keyboard is not left locked.
    func runtimeToolInputOwner(requested owner: String?, now: Date = Date()) throws -> (owner: String, releaseAfterWrite: Bool) {
        expireAIControlIfNeeded(now: now)
        if let aiLease, aiLease.owner != assistantLeaseOwner { return (aiLease.owner, false) }
        if let owner {
            // A lease owned by someone else was returned above. Reaching here
            // means there is no lease, or only the one a previous fill took and
            // is still releasing, which this write replaces.
            if runtimeInfo != nil {
                changeAIControl(action: .acquireControl, owner: owner) { [weak self] result in
                    if case .failure = result { self?.runtimeConnectionIssue = .inputRejected }
                }
            }
            return (owner, false)
        }
        let owner = "assistant-" + UUID().uuidString.lowercased()
        assistantLeaseOwner = owner
        // This lease exists only to let one fill through. It must not arm the
        // retake gate, or the next fill is rejected for lacking a takeover.
        aiRequiresTakeover = false
        if runtimeInfo != nil {
            changeAIControl(action: .acquireControl, owner: owner) { [weak self] result in
                if case .failure = result { self?.runtimeConnectionIssue = .inputRejected }
            }
        }
        return (owner, true)
    }

    func authorizeAIInput(owner: String?, archiveDirectory: URL = TerminalAIArchive.directory) throws {
        if playbookChannel.reserved { throw TerminalAIControlError.busy }
        expireAIControlIfNeeded()
        if let aiLease {
            guard aiLease.owner == owner else { throw TerminalAIControlError.owned }
        } else if aiRequiresTakeover {
            throw retakeError()
        }
        if runtimeInfo != nil, aiLease != nil, aiArchive == nil {
            let archive = try TerminalAIArchive(tabID: id, directory: archiveDirectory)
            try archive.event("viewer_reattached")
            aiArchive = archive
        }
    }

    func authorizeAIControlInput(owner: String?) throws {
        try authorizeAIInput(owner: owner)
        guard let owner, aiLease?.owner == owner else { throw retakeError() }
    }

    func archiveAIInput(_ bytes: [UInt8], echoEnabled: Bool) throws {
        try aiArchive?.record(bytes, echoEnabled: echoEnabled)
    }

    func releaseAIControl(reason: String) {
        if runtimeInfo != nil, didCreateController, controller.runtimeHandle != nil,
           !["terminal_closed", "process_exited", "tab_closed"].contains(reason) {
            pendingLocalReleaseReason = reason
            changeAIControl(action: .releaseControl, owner: nil) { [weak self] result in
                if case .failure = result {
                    self?.pendingLocalReleaseReason = nil
                    self?.runtimeConnectionIssue = .inputRejected
                }
            }
            return
        }
        finishAIControl(reason: reason)
    }

    private func finishAIControl(reason: String, now: Date = Date()) {
        let previousLease = aiLease
        let previousAssistantOwner = assistantLeaseOwner
        let previousRemoteIdentity = leaseRemoteIdentity
        let hadLease = previousLease != nil
        aiExpiryTask?.cancel()
        aiExpiryTask = nil
        do {
            try aiArchive?.flush()
            try aiArchive?.event(reason)
        } catch {
            NSLog("MuseTerm AI archive could not be finalized: %@", error.localizedDescription)
        }
        aiArchive = nil
        aiLease = nil
        assistantLeaseOwner = nil
        leaseRemoteIdentity = nil
        pendingLocalReleaseReason = nil
        if reason == "lease_expired", let previousLease, previousLease.owner != previousAssistantOwner {
            aiResumeEligibility = AIControlResumeEligibility(
                owner: previousLease.owner,
                leaseID: previousLease.id,
                processRunID: processRunID,
                remoteIdentity: previousRemoteIdentity ?? remoteIdentity,
                expiresAt: now.addingTimeInterval(TerminalRuntimeLimits.resumeEligibilitySeconds)
            )
            lastAILeaseHumanIntervened = false
        } else {
            aiResumeEligibility = nil
            if reason == "human_unlock" {
                lastAILeaseHumanIntervened = true
            } else if hadLease {
                lastAILeaseHumanIntervened = false
            }
        }
        if hadLease || lastAILeaseReleaseReason == nil {
            lastAILeaseReleaseReason = reason
        }
        if hadLease { eventStore?.publish(tabID: id, kind: .controlChanged) }
    }

    func expireAIControlIfNeeded(now: Date = Date()) {
        guard runtimeInfo == nil else { return } // The service owns lease expiry.
        if let aiLease, now >= aiLease.expiresAt { finishAIControl(reason: "lease_expired", now: now) }
    }

    private func applyRuntimeControl(_ info: TerminalRuntimeSessionInfo) {
        aiExpiryTask?.cancel(); aiExpiryTask = nil
        if let owner = info.controlOwner, let expiresAt = info.controlExpiresAt {
            let previousOwner = aiLease?.owner
            lastAILeaseReleaseReason = nil
            lastAILeaseHumanIntervened = false
            aiResumeEligibility = nil
            pendingLocalReleaseReason = nil
            if previousOwner != owner { leaseRemoteIdentity = remoteIdentity }
            let leaseID = info.controlLeaseID ?? (previousOwner == owner ? (aiLease?.id ?? UUID()) : UUID())
            aiLease = TerminalAILease(id: leaseID, owner: owner, expiresAt: expiresAt)
            // A lease the fill took for itself is released once the write lands.
            // The subscription reports it before that release is confirmed, and
            // treating it as a takeover would make the next fill demand a retake.
            if owner != assistantLeaseOwner { aiRequiresTakeover = true }
            if previousOwner != owner { eventStore?.publish(tabID: id, kind: .controlChanged) }
        } else if aiLease != nil {
            let reason = pendingLocalReleaseReason ?? info.lastControlReleaseReason ?? "backend_released"
            finishAIControl(reason: reason)
            if info.lastControlHumanIntervened == true {
                aiResumeEligibility = nil
                lastAILeaseHumanIntervened = true
            }
        } else {
            if info.lastControlHumanIntervened == true {
                aiResumeEligibility = nil
                lastAILeaseHumanIntervened = true
            }
            if let backendReason = info.lastControlReleaseReason {
                if backendReason != "lease_expired" {
                    aiResumeEligibility = nil
                }
                if lastAILeaseReleaseReason == nil || lastAILeaseReleaseReason != backendReason {
                    lastAILeaseReleaseReason = backendReason
                }
            }
        }
    }

    func changeAIControl(action: TerminalRuntimeAction, owner: String?,
                         leaseID: UUID? = nil,
                         executionIdentity: TerminalRuntimeExecutionIdentity? = nil,
                         archiveDirectory: URL = TerminalAIArchive.directory,
                         completion: @escaping (Result<Void, Error>) -> Void) {
        do {
            guard [.acquireControl, .renewControl, .releaseControl, .resumeControl].contains(action) else { throw TerminalAIControlError.inputRejected }
            guard let runtimeInfo else {
                guard !didCreateController || controller.runtimeHandle == nil else { throw TerminalToolError.processUnavailable }
                if action == .acquireControl, let owner { try takeAIControl(owner: owner, archiveDirectory: archiveDirectory) }
                else if action == .renewControl, let owner { try renewAIControl(owner: owner) }
                else if action == .resumeControl, let owner {
                    try resumeAIControl(owner: owner, leaseID: leaseID, archiveDirectory: archiveDirectory)
                }
                else if action == .releaseControl { releaseAIControl(reason: "released") }
                else { throw TerminalAIControlError.retake }
                completion(.success(())); return
            }
            guard didCreateController, let handle = controller.runtimeHandle, handle.connected, runtimeInfo.running else {
                throw TerminalToolError.processUnavailable
            }
            guard !isPlayingShortcut, sessionTunnelStatus?.occupiesTerminal != true,
                  fileTransferStatus?.isActive != true else {
                throw action == .resumeControl ? TerminalAIControlError.resumeDenied("busy") : TerminalAIControlError.busy
            }
            let archive = (action == .acquireControl || action == .resumeControl) && aiArchive == nil
                ? try TerminalAIArchive(tabID: id, directory: archiveDirectory) : nil
            handle.control(action, owner: owner, leaseID: leaseID, executionIdentity: executionIdentity) { [weak self] result in
                switch result {
                case .success:
                    if let archive {
                        if action == .resumeControl { try? archive.event("resumed") }
                        self?.aiArchive = archive
                    }
                    completion(.success(()))
                case .failure(let error):
                    if let denied = TerminalAIControlError.resumeDeniedReason(from: error) {
                        completion(.failure(TerminalAIControlError.resumeDenied(denied)))
                    } else {
                        completion(.failure(error))
                    }
                }
            }
        } catch { completion(.failure(error)) }
    }

    private func scheduleAIExpiry() {
        aiExpiryTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.expireAIControlIfNeeded() }
        aiExpiryTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + TerminalAILease.duration, execute: task)
    }

    private var didCreateController = false
    lazy var controller: TerminalHostController = {
        didCreateController = true
        return TerminalHostController(session: self)
    }()
    private var recorder: TerminalShortcutRecorder?
    private var pendingCommandBytes: [UInt8] = []
    private var activeCommandBlockID: UUID?
    private var activeCommandOutputStartIndex = 0
    private var lastOutputSummarySource: String?
    private var lastObservedOutputHistory: (blockID: UUID, startIndex: Int, snapshot: String)?
    private let maxCommandBlocks = 200
    private let maxCommandOutputTailCharacters = 12_000
    private let maxOutputSummaryScanCharacters = 65_536
    private let commandOutputRedactionOverlap = 4_096
    private let maxHistorySearchCharacters = 240_000
    private var latestReportedContext: TerminalShellReportedContext?
    private var didFinishStartupCommands = false
    private var pendingContextAction: PendingContextAction?
    weak var attentionReporter: TerminalAttentionReporting?
    var commandCompletionHandler: ((TerminalSession, TerminalCommandBlock) -> Void)?

    init(sequence: Int, launchConfiguration: TerminalLaunchConfiguration = .localShell(), id: UUID = UUID()) {
        self.id = id
        self.sequence = sequence
        self.launchConfiguration = launchConfiguration
        title = launchConfiguration.connectionLabel ?? L10n.format("tab.default_title", sequence)
        currentDirectory = launchConfiguration.localStartDirectory
        executionContext = TerminalExecutionContext.inferred(
            launchConfiguration: launchConfiguration,
            currentDirectory: launchConfiguration.localStartDirectory,
            shellName: nil
        )
    }

    var environment: TerminalEnvironmentKind {
        launchConfiguration.environment
    }

    var safetyPolicy: SSHSafetyConfirmationPolicy {
        launchConfiguration.safetyPolicy
    }

    func prepareController() {
        _ = controller
    }

    /// 后台预热：让 shell 进程在离屏窗口里先跑起来，跑完 rc。仅本地 shell 适用。
    func prewarm(preferences: TerminalPreferences?) {
        guard case .localShell = launchConfiguration else { return }
        controller.prewarm(preferences: preferences)
    }

    /// 从预热态取用：把容器交还给真窗口领养。
    func adoptFromPrewarm() {
        controller.adoptFromPrewarm()
    }

    func startProcessIfNeeded() {
        controller.ensureProcessStarted()
    }

    var canManuallyReconnectSSH: Bool {
        guard case .ssh = launchConfiguration,
              runtimeConnectionIssue != .sessionEnded,
              case .exited = state else {
            return false
        }
        return !hasRunningProcess
    }

    func reconnectSSH() {
        guard canManuallyReconnectSSH else { return }
        controller.reconnectSSH()
    }

    func updateUnreadAttention(_ unread: Bool) {
        guard hasUnreadAttention != unread else { return }
        hasUnreadAttention = unread
    }

    func beginProcessRun() {
        playbookChannel.invalidate()
        processRunID = UUID()
    }

    func clearUnreadAttention() {
        attentionStore?.markViewed(tabID: id)
    }

    func reportBellAttention() {
        attentionReporter?.terminalSession(self, didProduceAttentionEvent: .bell)
    }

    func reportProcessExitAttention(exitCode: Int32?) {
        attentionReporter?.terminalSession(self, didProduceAttentionEvent: .processExited(exitCode))
    }

    func terminate() {
        guard !sessionWasClosed else { return }
        inspection?.cancel()
        sessionWasClosed = true
        clearTrustedSessionSecrets()
        nativeAgentContext.invalidate()
        updateAgent { $0.exit(now: Date(), close: true) }
        releaseAIControl(reason: "tab_closed")
        cancelRecording()
        controller.terminate()
        onSessionClosed?(id)
    }

    func detachForApplicationExit() {
        clearTrustedSessionSecrets()
        cancelRecording()
        do { try aiArchive?.flush(); try aiArchive?.event("viewer_detached") }
        catch { NSLog("MuseTerm could not flush detached input archive") }
        guard didCreateController else { return }
        controller.terminate(preservingRuntime: true)
    }

    var hasRunningProcess: Bool {
        didCreateController && controller.isProcessRunning
    }

    var hasForegroundProcess: Bool {
        didCreateController && controller.hasForegroundProcess
    }

    var isRecording: Bool {
        recorder != nil
    }

    func startRecording() {
        guard recorder == nil else { return }
        let now = Date()
        recorder = TerminalShortcutRecorder(startedAt: now)
        activeRecordingStartedAt = now
        PluginUIEventBus.shared.emitRecordingUsed()
    }

    func stopRecording(defaultTitle: String? = nil) -> TerminalShortcut? {
        let finishedAt = Date()
        defer {
            recorder = nil
            activeRecordingStartedAt = nil
        }
        let title = defaultTitle ?? L10n.format(
            "shortcut.generated_title",
            Self.shortcutTitleFormatter.string(from: finishedAt)
        )
        return recorder?.finish(
            title: title,
            executionContext: executionContext,
            finishedAt: finishedAt
        )
    }

    func cancelRecording() {
        recorder = nil
        activeRecordingStartedAt = nil
    }

    func recordInputIfNeeded(data: [UInt8], echoEnabled: Bool) {
        guard !isPlayingShortcut else { return }
        recorder?.record(data: data, echoEnabled: echoEnabled)
    }

    // historySnapshot 用 @autoclosure 惰性求值：全量历史快照开销大（全 buffer 扫描），
    // 普通按键不需要它，只有回车提交命令或 Ctrl-C 中断时才真正取一次。
    func observeProcessInput(
        data: [UInt8],
        echoEnabled: Bool,
        historySnapshot: @autoclosure () -> String
    ) {
        guard echoEnabled, !data.isEmpty else { return }

        var cachedSnapshot: String?
        func snapshot() -> String {
            if let cachedSnapshot { return cachedSnapshot }
            let fresh = historySnapshot()
            cachedSnapshot = fresh
            return fresh
        }

        for byte in data {
            switch byte {
            case 0x0D, 0x0A:
                submitPendingCommand(historySnapshot: snapshot())
            case 0x7F, 0x08:
                if !pendingCommandBytes.isEmpty {
                    pendingCommandBytes.removeLast()
                }
            case 0x03:
                finishActiveCommand(
                    exitCode: 130,
                    completionSource: .userInterrupt,
                    historySnapshot: snapshot()
                )
                pendingCommandBytes.removeAll(keepingCapacity: true)
            default:
                if byte == 0x09 || byte >= 0x20 {
                    pendingCommandBytes.append(byte)
                    if pendingCommandBytes.count > 8_192 {
                        pendingCommandBytes.removeFirst(pendingCommandBytes.count - 8_192)
                    }
                }
            }
        }
    }

    func startShellIntegratedCommand(command: String, historySnapshot: String, commandID: UUID? = nil) {
        startCommand(
            command: command,
            startSource: .shellIntegration,
            historySnapshot: historySnapshot,
            commandID: commandID
        )
    }

    func observeProcessOutput(historySnapshot: String) {
        updateHistorySearchSnapshot(historySnapshot)
        guard let activeCommandBlockID,
              let index = commandBlocks.firstIndex(where: { $0.id == activeCommandBlockID }) else {
            return
        }
        if let last = lastObservedOutputHistory,
           last.blockID == activeCommandBlockID,
           last.startIndex == activeCommandOutputStartIndex,
           last.snapshot.utf8.count == historySnapshot.utf8.count,
           last.snapshot.utf8.elementsEqual(historySnapshot.utf8) {
            return
        }
        lastObservedOutputHistory = (
            blockID: activeCommandBlockID,
            startIndex: activeCommandOutputStartIndex,
            snapshot: historySnapshot
        )

        let rawOutput = historySuffix(from: activeCommandOutputStartIndex, in: historySnapshot)
        let retainWindow = max(maxCommandOutputTailCharacters, maxOutputSummaryScanCharacters)
        let candidateLimit = retainWindow + commandOutputRedactionOverlap
        let redactedWindow: String
        let characterCount: Int
        let redactedWindowCharacterCount: Int

        // Bound redaction to the tail window actually needed for `outputTail` and `outputSummary`
        // (with overlap so secrets straddling the boundary are still caught), instead of
        // re-scanning unbounded scrollback on every throttled tick.
        if rawOutput.utf8.count > candidateLimit {
            let rawCharacterCount = rawOutput.count
            if rawCharacterCount > candidateLimit {
                let candidate = String(rawOutput.suffix(candidateLimit))
                let redacted = TerminalSecretBoundary.redact(candidate)
                redactedWindow = redacted
                redactedWindowCharacterCount = redacted.count
                characterCount = (rawCharacterCount - candidateLimit) + redactedWindowCharacterCount
            } else {
                let redacted = TerminalSecretBoundary.redact(String(rawOutput))
                redactedWindow = redacted
                redactedWindowCharacterCount = redacted.count
                characterCount = redactedWindowCharacterCount
            }
        } else {
            let redacted = TerminalSecretBoundary.redact(String(rawOutput))
            redactedWindow = redacted
            redactedWindowCharacterCount = redacted.count
            characterCount = redactedWindowCharacterCount
        }

        var block = commandBlocks[index]
        block.outputCharacterCount = characterCount
        block.outputTail = redactedWindowCharacterCount > maxCommandOutputTailCharacters
            ? String(redactedWindow.suffix(maxCommandOutputTailCharacters))
            : redactedWindow
        // The summary follows the current tail window, including when old lines roll out.
        let summarySource = redactedWindowCharacterCount > maxOutputSummaryScanCharacters
            ? String(redactedWindow.suffix(maxOutputSummaryScanCharacters))
            : redactedWindow
        // Regexes can distinguish canonically equivalent Swift strings. Compare the actual bytes.
        if lastOutputSummarySource?.utf8.elementsEqual(summarySource.utf8) != true {
            block.outputSummary = TerminalOutputInsightAnalyzer.outputSummary(in: summarySource)
            lastOutputSummarySource = summarySource
        }
        if block != commandBlocks[index] {
            commandBlocks[index] = block
        }
    }

    func updateShellName(_ rawShellName: String?) {
        shellName = Self.normalizedShellName(rawShellName)
        refreshExecutionContext()
    }

    func markStartupCommandsStarted() {
        didFinishStartupCommands = false
    }

    func markStartupCommandsFinished() {
        didFinishStartupCommands = true
        attemptPendingContextAction()
    }

    func updateExecutionContext(_ report: TerminalShellReportedContext) {
        guard !report.isEmpty else { return }
        latestReportedContext = report
        if let directory = report.workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !directory.isEmpty {
            currentDirectory = directory
        }
        if let reportedShell = report.shell {
            shellName = Self.normalizedShellName(reportedShell)
        }
        executionContext = TerminalExecutionContext.observed(
            launchConfiguration: launchConfiguration,
            currentDirectory: currentDirectory,
            shellName: shellName,
            report: report
        )
        attemptPendingContextAction()
    }

    func execute(command: String, in expectedContext: TerminalExecutionContext) {
        pendingContextAction = .command(command: command, context: expectedContext, didRequestDirectory: false)
        startProcessIfNeeded()
        attemptPendingContextAction()
    }

    func execute(shortcut: TerminalShortcut, in expectedContext: TerminalExecutionContext) {
        pendingContextAction = .shortcut(shortcut: shortcut, context: expectedContext, didRequestDirectory: false)
        startProcessIfNeeded()
        attemptPendingContextAction()
    }

    func playShortcut(_ shortcut: TerminalShortcut, onError: ((Error) -> Void)? = nil,
                      validateStep: (@MainActor () throws -> Void)? = nil,
                      executionIdentity: TerminalRuntimeExecutionIdentity? = nil,
                      completion: ((Result<Void, Error>) -> Void)? = nil) {
        guard aiLease == nil, case .running = state,
              shortcut.isPlayable, !isRecording, !isPlayingShortcut else {
            completion?(.failure(TerminalAIControlError.busy)); return
        }
        isPlayingShortcut = true
        Task { [weak self] in
            var protectedBytesCache: [String: [UInt8]] = [:]
            var outcome: Result<Void, Error> = .success(())
            var pinnedGeneration: UUID?
            do {
                guard let self else { throw TerminalToolError.processUnavailable }
                let generation = self.runtimeInfo?.generation ?? self.processRunID
                pinnedGeneration = generation
                try await MainActor.run { try validateStep?() }
                if !shortcut.assignedSafetyContexts.isEmpty {
                    try TerminalExecutionSafetyState.validate(shortcut.assignedSafetyContexts)
                    guard let handle = self.controller.runtimeHandle else {
                        throw TerminalRuntimeConnectionError.rejected("execution_context_unavailable")
                    }
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        handle.assignExecutionContexts(shortcut.assignedSafetyContexts, executionIdentity: executionIdentity) {
                            continuation.resume(with: $0)
                        }
                    }
                }
                if !shortcut.tags.isEmpty {
                    await MainActor.run {
                        self.recordAppliedShortcutTags(shortcut.tags)
                    }
                }
                if let executionIdentity {
                    guard let handle = self.controller.runtimeHandle, handle.info?.generation == generation else {
                        throw TerminalToolError.processUnavailable
                    }
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        handle.control(.acquireControl, owner: executionIdentity.owner, executionIdentity: executionIdentity) {
                            continuation.resume(with: $0.map { _ in () })
                        }
                    }
                }
                var lastRenewal = ProcessInfo.processInfo.systemUptime
                for event in shortcut.events {
                    let delayEnd = ContinuousClock.now + .milliseconds(max(0, event.delayMilliseconds))
                    while ContinuousClock.now < delayEnd {
                        try await Task.sleep(for: min(.seconds(1), ContinuousClock.now.duration(to: delayEnd)))
                        try validateStep?()
                        if let executionIdentity, ProcessInfo.processInfo.systemUptime - lastRenewal >= 60 {
                            guard let handle = self.controller.runtimeHandle else { throw TerminalToolError.processUnavailable }
                            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                                handle.control(.renewControl, owner: executionIdentity.owner, executionIdentity: executionIdentity) {
                                    continuation.resume(with: $0.map { _ in () })
                                }
                            }
                            lastRenewal = ProcessInfo.processInfo.systemUptime
                        }
                    }

                    let shouldContinue = await MainActor.run {
                        guard !self.sessionWasClosed, (self.runtimeInfo?.generation ?? self.processRunID) == generation,
                              (self.aiLease == nil || self.aiLease?.owner == executionIdentity?.owner),
                              case .running = self.state else { return false }
                        // Re-check at every step after an approval wait or delay.
                        do { try validateStep?() } catch { return false }
                        if event.requiresEchoOff, self.controller.terminalEchoEnabled { return false }
                        return true
                    }
                    if !shouldContinue { throw MuseTermSecretError.storage(.protectedInput) }

                    let resolved = try event.resolvedBytesOrThrow(cache: &protectedBytesCache)
                    let bytes = event.requiresEchoOff
                        ? resolved
                        : TerminalShortcutEvent.terminalPlaybackBytes(from: resolved)
                    guard !bytes.isEmpty else { throw MuseTermSecretError.storage(.notFound) }
                    try await MainActor.run {
                        try validateStep?()
                        guard !self.sessionWasClosed, (self.runtimeInfo?.generation ?? self.processRunID) == generation,
                              (self.aiLease == nil || self.aiLease?.owner == executionIdentity?.owner),
                              case .running = self.state else {
                            throw TerminalAIControlError.inputRejected
                        }
                        if executionIdentity == nil { self.controller.sendProcessInput(bytes: bytes) }
                    }
                    if let executionIdentity {
                        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                            self.controller.sendToolInput(bytes: bytes, owner: executionIdentity.owner) {
                                continuation.resume(with: $0)
                            }
                        }
                        lastRenewal = ProcessInfo.processInfo.systemUptime
                    }
                }
            } catch is CancellationError {
                outcome = .failure(CancellationError())
            } catch {
                outcome = .failure(error)
                await MainActor.run { onError?(error) }
            }
            if let self, let executionIdentity, let handle = self.controller.runtimeHandle,
               handle.info?.generation == pinnedGeneration,
               handle.info?.controlOwner == executionIdentity.owner {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    handle.control(.releaseControl, owner: executionIdentity.owner, executionIdentity: executionIdentity) { _ in
                        continuation.resume()
                    }
                }
            }
            await MainActor.run {
                self?.isPlayingShortcut = false
                completion?(outcome)
            }
        }
    }

    func startZModemUpload(fileURLs: [URL]) {
        guard case .running = state else { return }
        startProcessIfNeeded()
        controller.startZModemUpload(fileURLs: fileURLs)
        PluginUIEventBus.shared.emitFileTransferUsed()
    }

    func startZModemDownload(remotePath: String, destinationFile: URL) {
        guard case .running = state else { return }
        startProcessIfNeeded()
        controller.startZModemDownload(remotePath: remotePath, destinationFile: destinationFile)
        PluginUIEventBus.shared.emitFileTransferUsed()
    }

    func cancelFileTransfer() {
        controller.requestUserCancelZModemTransfer()
    }

    var canStartSessionTunnel: Bool {
        guard case .running = state,
              sessionTunnelStatus?.occupiesTerminal != true,
              fileTransferStatus?.isActive != true else {
            return false
        }
        return true
    }

    func startSessionTunnel(configuration: SessionTunnelConfiguration, owner: String? = nil) throws {
        PluginUIEventBus.shared.emitSessionTunnelUsed()
        if let aiLease {
            guard let owner, aiLease.owner == owner else {
                throw owner == nil ? TerminalAIControlError.busy : TerminalAIControlError.owned
            }
        }
        guard canStartSessionTunnel else {
            if sessionTunnelStatus?.occupiesTerminal == true {
                throw SessionTunnelStartError.tunnelAlreadyActive
            }
            if fileTransferStatus?.isActive == true {
                throw SessionTunnelStartError.fileTransferActive
            }
            throw SessionTunnelStartError.processUnavailable
        }
        startProcessIfNeeded()
        try controller.startSessionTunnel(configuration: configuration.validated(), owner: owner)
    }

    func stopSessionTunnel() {
        controller.stopSessionTunnel()
    }

    func dismissSessionTunnelInspector() {
        controller.cancelPendingSessionTunnelAutoReconnect()
        lastSessionTunnelConfiguration = nil
        sessionTunnelStatus = nil
    }

    func updateSessionTunnelStatus(_ status: SessionTunnelStatus?) {
        sessionTunnelStatus = status
    }

    func updateFileTransferStatus(_ status: TerminalFileTransferStatus?) {
        fileTransferStatus = status
        if status?.phase == .completed { ProductUsage.shared.record(.transfer) }
    }

    func finishActiveCommand(
        exitCode: Int32?,
        completionSource: TerminalCommandCompletionSource = .unknown,
        historySnapshot: String
    ) {
        observeProcessOutput(historySnapshot: historySnapshot)
        guard let activeCommandBlockID,
              let index = commandBlocks.firstIndex(where: { $0.id == activeCommandBlockID }) else {
            return
        }
        commandBlocks[index].endedAt = Date()
        commandBlocks[index].exitCode = exitCode
        commandBlocks[index].completionSource = completionSource
        let finishedBlock = commandBlocks[index]
        updateAgent { $0.endObservedRun(finishedBlock.id, now: Date()) }
        eventStore?.publish(tabID: id, kind: .commandFinished, commandID: finishedBlock.id,
                            commandState: finishedBlock.commandLifecycleState)
        self.activeCommandBlockID = nil
        lastOutputSummarySource = nil
        lastObservedOutputHistory = nil
        activeCommandOutputStartIndex = historySnapshot.count
        attentionReporter?.terminalSession(self, didProduceAttentionEvent: .commandFinished(finishedBlock))
        commandCompletionHandler?(self, finishedBlock)
    }

    func recordAppliedShortcutTags(_ tags: [String]) {
        let normalized = TerminalShortcutTag.normalized(tags)
        guard !normalized.isEmpty else { return }
        var combined = appliedShortcutTags
        var seen = Set(combined.map { $0.lowercased() })
        for tag in normalized {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                combined.append(tag)
            }
        }
        if combined != appliedShortcutTags {
            appliedShortcutTags = combined
        }
    }

    func setObservedAgentScreenTitle(_ screenTitle: String?) {
        let cleaned = screenTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = cleaned?.isEmpty == false ? cleaned : nil
        if observedAgentScreenTitle != normalized {
            observedAgentScreenTitle = normalized
        }
    }

    /// Context tags displayed on the tab row: combines shortcut tags applied to
    /// this tab with runtime execution safety labels (e.g. SSH context hooks or
    /// recording safety labels), deduplicated case-insensitively.
    var displayContextTags: [String] {
        var result: [String] = []
        var seen = Set<String>()
        for tag in appliedShortcutTags {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                result.append(tag)
            }
        }
        if let safetyLabels = runtimeInfo?.executionSafety?.labels, !safetyLabels.isEmpty {
            for label in safetyLabels.sorted() {
                let key = label.lowercased()
                if seen.insert(key).inserted {
                    result.append(label)
                }
            }
        }
        return result
    }

    func refreshWillDeepSessionTitleIfNeeded(sessionsDirectory: URL = WillDeepSessionTitleLookup.defaultSessionsDirectory) {
        guard let status = agentStatus, status.kind == .willdeep, status.activity != .exited else {
            if resolvedWillDeepSessionTitle != nil { resolvedWillDeepSessionTitle = nil }
            return
        }
        let reported = status.context?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !reported.isEmpty {
            if resolvedWillDeepSessionTitle != nil { resolvedWillDeepSessionTitle = nil }
            return
        }
        guard let sessionID = status.context?.sessionID else {
            if resolvedWillDeepSessionTitle != nil { resolvedWillDeepSessionTitle = nil }
            return
        }
        let lookedUp = WillDeepSessionTitleLookup.title(for: sessionID, sessionsDirectory: sessionsDirectory)
        if resolvedWillDeepSessionTitle != lookedUp {
            resolvedWillDeepSessionTitle = lookedUp
        }
    }

    var agentSessionTitle: String? {
        TerminalAgentSessionTitleParser.resolve(
            agentStatus: agentStatus,
            terminalTitle: title,
            observedScreenTitle: observedAgentScreenTitle,
            externalSessionTitle: resolvedWillDeepSessionTitle,
            currentDirectoryLabel: directoryLabel
        )
    }

    private(set) lazy var sidebarRow = TerminalSidebarRowState(
        id: id,
        environment: environment,
        value: .init(
            labels: sidebarLabels,
            shellName: shellName,
            agent: agentStatus.map(TerminalAgentBadge.Presentation.init),
            agentSessionTitle: agentSessionTitle,
            contextTags: displayContextTags,
            isRunning: sidebarShowsRunning,
            hasUnreadAttention: hasUnreadAttention,
            hasActiveTunnel: sessionTunnelStatus?.occupiesTerminal == true,
            isAIControlled: aiLease != nil,
            canManuallyReconnectSSH: canManuallyReconnectSSH
        )
    )

    private var sidebarLabels: TerminalSidebarRowState.Labels {
        .init(title: tabTitle, subtitle: tabSubtitle)
    }

    private func updateSidebarPresentation() {
        let nextLabels = sidebarLabels
        let nextAgent = agentStatus.map(TerminalAgentBadge.Presentation.init)
        let nextAgentTitle = agentSessionTitle
        let nextContextTags = displayContextTags
        sidebarRow.update { value in
            value.labels = nextLabels
            value.agent = nextAgent
            value.agentSessionTitle = nextAgentTitle
            value.contextTags = nextContextTags
        }
    }

    private var sidebarShowsRunning: Bool {
        if case .running = state { return true }
        return false
    }

    var displayTitle: String {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return L10n.format("tab.default_title", sequence)
        }
        return title
    }

    var tabTitle: String {
        if let connectionLabel = launchConfiguration.connectionLabel {
            return connectionLabel
        }

        if let remoteIdentity {
            return remoteIdentity
        }

        let directory = directoryLabel
        if directory != "~" {
            return directory
        }

        return L10n.format("tab.default_title", sequence)
    }

    var tabSubtitle: String? {
        if let connectionSubtitle = launchConfiguration.connectionSubtitle {
            return connectionSubtitle
        }

        if remoteIdentity != nil {
            return directoryLabel
        }

        let fallback = L10n.format("tab.default_title", sequence)
        if tabTitle != fallback {
            return nil
        }

        return directoryLabel
    }

    var directoryLabel: String {
        guard let currentDirectory, !currentDirectory.isEmpty else {
            return "~"
        }

        if let url = URL(string: currentDirectory), url.isFileURL {
            return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        }

        let url = URL(fileURLWithPath: currentDirectory)
        return url.lastPathComponent.isEmpty ? currentDirectory : url.lastPathComponent
    }

    var toolStateText: String {
        switch state {
        case .running:
            return "running"
        case .exited(let code):
            if let code {
                return "exited(\(code))"
            }
            return "exited"
        }
    }

    private var remoteIdentity: String? {
        guard let identity = Self.identity(in: title) else { return nil }
        return Self.isLocalIdentity(identity) ? nil : identity
    }

    private static func normalizedShellName(_ rawShellName: String?) -> String? {
        guard var shellName = rawShellName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !shellName.isEmpty else {
            return nil
        }

        shellName = shellName.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if shellName.contains("/") {
            shellName = URL(fileURLWithPath: shellName).lastPathComponent
        }
        while shellName.hasPrefix("-") {
            shellName.removeFirst()
        }
        guard !shellName.isEmpty else { return nil }
        return shellName.lowercased()
    }

    private static func identity(in title: String) -> String? {
        guard let regex = identityRegex else { return nil }

        let range = NSRange(title.startIndex..<title.endIndex, in: title)
        guard let match = regex.firstMatch(in: title, range: range), match.numberOfRanges >= 3 else {
            return nil
        }

        guard
            let userRange = Range(match.range(at: 1), in: title),
            let hostRange = Range(match.range(at: 2), in: title)
        else {
            return nil
        }

        return "\(title[userRange])@\(title[hostRange])"
    }

    private static func isLocalIdentity(_ identity: String) -> Bool {
        let parts = identity.split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return false }

        let user = parts[0]
        let host = normalizedHost(parts[1])
        guard user == NSUserName() else { return false }

        return localHostNames.contains { localHost in
            host == localHost || host.hasPrefix(localHost) || localHost.hasPrefix(host)
        }
    }

    nonisolated private static let identityRegex = try? NSRegularExpression(
        pattern: #"(?:^|[\s:/])([A-Za-z0-9._-]+)@([A-Za-z0-9._-]+)"#
    )

    nonisolated private static let localHostNames: Set<String> = {
        var names = [ProcessInfo.processInfo.hostName]
        var hostnameBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if gethostname(&hostnameBuffer, hostnameBuffer.count) == 0 {
            names.append(String(cString: hostnameBuffer))
        }

        return Set(
            names
                .map(normalizedHost)
                .filter { !$0.isEmpty }
        )
    }()

    nonisolated private static func normalizedHost(_ host: String) -> String {
        host
            .lowercased()
            .replacingOccurrences(of: ".local", with: "")
            .split(separator: ".")
            .first
            .map(String.init) ?? host.lowercased()
    }

    private static let shortcutTitleFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private func submitPendingCommand(historySnapshot: String) {
        guard let command = String(bytes: pendingCommandBytes, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !command.isEmpty else {
            pendingCommandBytes.removeAll(keepingCapacity: true)
            return
        }

        startCommand(
            command: command,
            startSource: .userInput,
            historySnapshot: historySnapshot
        )
        pendingCommandBytes.removeAll(keepingCapacity: true)
    }

    private func startCommand(
        command: String,
        startSource: TerminalCommandStartSource,
        historySnapshot: String,
        commandID: UUID? = nil
    ) {
        let cleanCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCommand.isEmpty else { return }
        ProductUsage.shared.record(executionContext.targetKind == .ssh ? .ssh : .local)

        if activeCommandBlockID != nil {
            if startSource == .shellIntegration,
               let index = activeCommandBlockIndex,
               commandBlocks[index].endedAt == nil,
               normalizedCommand(commandBlocks[index].command) == normalizedCommand(cleanCommand) {
                commandBlocks[index].command = String(cleanCommand.prefix(4_000))
                commandBlocks[index].commandStartSource = .shellIntegration
                if let commandID, commandBlocks[index].id != commandID {
                    commandBlocks[index].id = commandID
                    activeCommandBlockID = commandID
                    eventStore?.publish(tabID: id, kind: .commandStarted, commandID: commandID, commandState: .running)
                }
                activeCommandOutputStartIndex = historySnapshot.count
                lastObservedOutputHistory = nil
                pendingCommandBytes.removeAll(keepingCapacity: true)
                observeAgentLaunch(command: cleanCommand, runID: commandBlocks[index].id)
                return
            }

            finishActiveCommand(
                exitCode: nil,
                completionSource: .superseded,
                historySnapshot: historySnapshot
            )
        }

        let block = TerminalCommandBlock(
            id: commandID ?? UUID(),
            command: String(cleanCommand.prefix(4_000)),
            workingDirectory: currentDirectory,
            startedAt: Date(),
            endedAt: nil,
            exitCode: nil,
            outputTail: "",
            outputCharacterCount: 0,
            outputSummary: nil,
            isInteractive: false,
            commandStartSource: startSource,
            completionSource: nil,
            executionContext: executionContext
        )
        commandBlocks.append(block)
        if commandBlocks.count > maxCommandBlocks {
            commandBlocks.removeFirst(commandBlocks.count - maxCommandBlocks)
        }
        activeCommandBlockID = block.id
        activeCommandOutputStartIndex = historySnapshot.count
        lastOutputSummarySource = nil
        lastObservedOutputHistory = nil
        eventStore?.publish(tabID: id, kind: .commandStarted, commandID: block.id, commandState: .running)
        if startSource == .shellIntegration { observeAgentLaunch(command: cleanCommand, runID: block.id) }

        if Self.entersUnobservedExecutionContext(cleanCommand) {
            latestReportedContext = nil
            refreshExecutionContext()
        }
    }

    private var activeCommandBlockIndex: Int? {
        guard let activeCommandBlockID else { return nil }
        return commandBlocks.firstIndex { $0.id == activeCommandBlockID }
    }

    private func normalizedCommand(_ command: String) -> String {
        command
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private static func entersUnobservedExecutionContext(_ command: String) -> Bool {
        let tokens = command
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased() }
        guard let first = tokens.first else { return false }
        let executable = URL(fileURLWithPath: first).lastPathComponent
        if ["ssh", "mosh", "su"].contains(executable) { return true }
        guard executable == "sudo" else { return false }
        return tokens.dropFirst().contains { ["-i", "--login", "-s", "--shell"].contains($0) }
    }

    private func historySuffix(from startIndex: Int, in historySnapshot: String) -> Substring {
        guard startIndex > 0 else { return historySnapshot[...] }
        // Fast reject: character count can never exceed UTF-8 byte count.
        guard historySnapshot.utf8.count > startIndex else { return ""[...] }
        guard let index = historySnapshot.index(
            historySnapshot.startIndex,
            offsetBy: startIndex,
            limitedBy: historySnapshot.endIndex
        ) else {
            return ""[...]
        }
        return historySnapshot[index...]
    }

    private func updateHistorySearchSnapshot(_ historySnapshot: String) {
        let nextSnapshot: String
        if historySnapshot.utf8.count > maxHistorySearchCharacters,
           historySnapshot.count > maxHistorySearchCharacters {
            nextSnapshot = String(historySnapshot.suffix(maxHistorySearchCharacters))
        } else {
            nextSnapshot = historySnapshot
        }
        guard historySearchSnapshot != nextSnapshot else { return }
        historySearchSnapshot = nextSnapshot
    }

    private enum PendingContextAction {
        case command(command: String, context: TerminalExecutionContext, didRequestDirectory: Bool)
        case shortcut(shortcut: TerminalShortcut, context: TerminalExecutionContext, didRequestDirectory: Bool)

        var context: TerminalExecutionContext {
            switch self {
            case .command(_, let context, _), .shortcut(_, let context, _): return context
            }
        }

        var didRequestDirectory: Bool {
            switch self {
            case .command(_, _, let value), .shortcut(_, _, let value): return value
            }
        }

        func requestingDirectory() -> PendingContextAction {
            switch self {
            case .command(let command, let context, _): return .command(command: command, context: context, didRequestDirectory: true)
            case .shortcut(let shortcut, let context, _): return .shortcut(shortcut: shortcut, context: context, didRequestDirectory: true)
            }
        }
    }

    private func refreshExecutionContext() {
        if let latestReportedContext {
            executionContext = TerminalExecutionContext.observed(
                launchConfiguration: launchConfiguration,
                currentDirectory: currentDirectory,
                shellName: shellName,
                report: latestReportedContext
            )
        } else {
            executionContext = TerminalExecutionContext.inferred(
                launchConfiguration: launchConfiguration,
                currentDirectory: currentDirectory,
                shellName: shellName
            )
        }
    }

    private func attemptPendingContextAction() {
        guard didFinishStartupCommands,
              let report = latestReportedContext,
              let action = pendingContextAction,
              action.context.matchesTarget(of: launchConfiguration) else { return }

        let expected = action.context
        let reportedUser = report.user?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let expectedUser = expected.normalizedUser,
           let reportedUser,
           expectedUser != reportedUser {
            guard case .command(let command, _, _) = action else {
                pendingContextAction = nil
                NSSound.beep()
                return
            }
            pendingContextAction = nil
            controller.sendProcessInput(bytes: Array(Self.privilegedCommand(command, context: expected).utf8))
            return
        }

        if !expected.matchesReportedContext(report),
           let directory = expected.normalizedDirectory,
           !action.didRequestDirectory {
            pendingContextAction = action.requestingDirectory()
            controller.sendProcessInput(bytes: Array("cd -- \(Self.shellQuoted(directory))\r".utf8))
            return
        }
        guard expected.matchesReportedContext(report) else { return }

        pendingContextAction = nil
        switch action {
        case .command(let command, _, _):
            controller.sendProcessInput(bytes: Array((command + "\r").utf8))
        case .shortcut(let shortcut, _, _):
            playShortcut(shortcut)
        }
    }

    static func privilegedCommand(_ command: String, context: TerminalExecutionContext) -> String {
        let directoryCommand = context.normalizedDirectory.map { "cd -- \(Self.shellQuoted($0)) && " } ?? ""
        let payload = directoryCommand + command
        return "sudo -iu \(Self.shellQuoted(context.normalizedUser ?? "root")) sh -lc \(Self.shellQuoted(payload))\r"
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
