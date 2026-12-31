import Foundation
import os

@MainActor
final class TabOpsTransport: OpsTransport {
    private static let poll: Duration = .milliseconds(60)
    private let tab: TerminalSession
    private let target: OpsTarget
    private let rules: String
    private weak var workspace: TerminalWorkspace?
    private weak var store: SSHConnectionStore?
    private var generation: UUID?
    private var epoch: UUID?
    private var startupRun: UUID?

    init(target: OpsTarget, health: Bool, workspace: TerminalWorkspace, store: SSHConnectionStore,
         approvedRules: String) throws {
        self.target = target
        self.workspace = workspace
        self.store = store
        self.rules = approvedRules
        guard (workspace.preferences?.customDangerousCommandRules ?? "") == rules else { throw OpsFailure.changed }
        if var profile = target.profile {
            guard store.profiles.contains(profile) else { throw OpsFailure.changed }
            guard profile.remoteShellIntegrationEnabled,
                  workspace.preferences?.sshRemoteCommandTrackingEnabled != false else { throw OpsFailure.tracking }
            // A reconnect is a different execution environment. Never resume a batch there.
            profile.automaticReconnectEnabled = false
            profile.startupCommands = []
            profile.portForwards = []
            if health {
                guard profile.extraOptions.allSatisfy(Self.supportedOption) else { throw OpsFailure.invalid }
            }
            tab = workspace.openSSH(profile: profile, forOperations: true)
            // Background tabs may never be mounted by SwiftUI during a batch.
            if !TerminalRuntimeService.isEnabled {
                tab.controller.prewarm(preferences: workspace.preferences)
            }
        } else {
            guard let selected = workspace.sessionRegistry.sessions[target.id],
                  selected.processRunID == target.generation else { throw OpsFailure.changed }
            tab = selected
        }
    }

    static func supportedOption(_ line: String) -> Bool {
        guard !line.contains(where: { $0.isNewline }),
              let name = line.split(whereSeparator: { $0.isWhitespace || $0 == "=" }).first else { return false }
        return ["batchmode", "connecttimeout", "connectionattempts", "identityagent", "userknownhostsfile",
                "globalknownhostsfile", "stricthostkeychecking", "addressfamily", "serveraliveinterval",
                "serveralivecountmax", "identitiesonly", "compression"].contains(name.lowercased())
    }

    private var settingsMatch: Bool {
        guard let workspace, workspace.sessionRegistry.sessions[tab.id] === tab,
              (workspace.preferences?.customDangerousCommandRules ?? "") == rules else { return false }
        guard let profile = target.profile else {
            return target.identity == tab.playbookChannel.identity &&
                target.inputRevision == tab.playbookChannel.inputRevision && target.environment == tab.environment
        }
        return store?.profiles.contains(profile) == true && workspace.preferences?.sshRemoteCommandTrackingEnabled != false
    }

    func prepare(timeout: Duration) async throws {
        let deadline = ContinuousClock.now + timeout
        while true {
            try Task.checkCancellation()
            guard settingsMatch else { throw OpsFailure.changed }
            guard case .running = tab.state else { throw OpsFailure.disconnected }
            if tab.runtimeInfo != nil || tab.hasRunningProcess {
                if let startupRun, startupRun != tab.processRunID { throw OpsFailure.changed }
                startupRun = tab.processRunID
            }
            if tab.playbookAvailable && tab.playbookChannel.ready { break }
            guard target.profile != nil, ContinuousClock.now < deadline else { throw OpsFailure.notReady }
            try await Task.sleep(for: Self.poll)
        }
        guard target.generation == nil || target.generation == tab.processRunID else { throw OpsFailure.changed }
        try tab.reservePlaybook()
        do { try tab.playbookChannel.reserve() }
        catch { tab.releasePlaybook(); throw error }
        generation = tab.processRunID
        epoch = tab.runtimeInfo?.controlEpoch
    }

    private func check() throws {
        guard tab.playbookAvailable else { throw OpsFailure.disconnected }
        guard tab.processRunID == generation, tab.runtimeInfo?.controlEpoch == epoch,
              settingsMatch else { throw OpsFailure.changed }
        if let failure = tab.playbookChannel.failure { throw failure }
    }

    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        try Task.checkCancellation()
        try check()
        let deadline = ContinuousClock.now + timeout
        let channel = tab.playbookChannel
        try channel.begin(command.id)
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try tab.controller.sendPlaybookStep(command) { [weak self] in
                guard let self, !cancelled.withLock({ $0 }), ContinuousClock.now < deadline,
                      channel.accepts(command.id) else { return false }
                do { try self.check(); return true } catch { return false }
            }
            while true {
                try Task.checkCancellation()
                try check()
                guard ContinuousClock.now < deadline else { throw OpsFailure.timeout }
                if let result = channel.completed { return result }
                try await Task.sleep(for: Self.poll)
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    func release() {
        guard generation != nil else { return }
        tab.releasePlaybook()
        generation = nil
    }
}
