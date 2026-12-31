import AppKit
import Combine
import Foundation
import UserNotifications

enum TerminalAttentionEventKind {
    case bell
    case commandFinished(TerminalCommandBlock)
    case processExited(Int32?)
}

protocol TerminalAttentionReporting: AnyObject {
    func terminalSession(_ session: TerminalSession, didProduceAttentionEvent event: TerminalAttentionEventKind)
}

enum TerminalNotificationDelivery: Equatable {
    case none
    case tabBadge
    case systemNotification(markTabBadge: Bool)
}

struct TerminalNotificationPolicyInput {
    var event: TerminalAttentionEventKind
    var appIsActive: Bool
    var tabIsSelected: Bool
    /// 标签正被 AI 接管。接管期间后台的任务完成不发系统通知，人在处理时才发。
    var aiControlled: Bool = false
    var notificationsEnabled: Bool
    var showInactiveTabBadges: Bool
    var notifyBells: Bool
    var notifyCommandFailures: Bool
    var notifyLongCommandCompletion: Bool
    var notifyProcessExits: Bool
    var longCommandThresholdSeconds: Double
    var failureMinimumDurationSeconds: Double
}

enum TerminalNotificationPolicy {
    static func delivery(for input: TerminalNotificationPolicyInput) -> TerminalNotificationDelivery {
        guard input.notificationsEnabled, isEligible(input) else { return .none }

        // AI 接管的标签，后台完成任务不打扰人；人在处理时才需要完成通知。
        if input.aiControlled, !input.appIsActive, isCompletion(input.event) { return .none }

        if input.appIsActive {
            guard !input.tabIsSelected else { return .none }
            return input.showInactiveTabBadges ? .tabBadge : .none
        }

        return .systemNotification(markTabBadge: input.showInactiveTabBadges && !input.tabIsSelected)
    }

    /// AI 接管期间，后台的任务完成不发系统通知；人在处理时才发。失败和需要回答的事项不受影响。
    static func shouldDeliverAgentNotification(_ item: TerminalAttentionItem, session: TerminalSession,
                                               appIsActive: Bool) -> Bool {
        if appIsActive { return false }
        return !(item.kind == .completed && session.aiLease != nil)
    }

    /// 任务完成：普通终端里正常结束的命令。失败、响铃和进程退出不是完成。
    static func isCompletion(_ event: TerminalAttentionEventKind) -> Bool {
        switch event {
        case .commandFinished(let block):
            return block.endedAt != nil && block.commandLifecycleState == .succeeded
        case .bell, .processExited:
            return false
        }
    }

    static func isEligible(_ input: TerminalNotificationPolicyInput) -> Bool {
        switch input.event {
        case .bell:
            return input.notifyBells
        case .processExited:
            return input.notifyProcessExits
        case .commandFinished(let block):
            return commandShouldNotify(
                block,
                notifyFailures: input.notifyCommandFailures,
                notifyLongCompletion: input.notifyLongCommandCompletion,
                longThreshold: input.longCommandThresholdSeconds,
                failureMinimumDuration: input.failureMinimumDurationSeconds
            )
        }
    }

    private static func commandShouldNotify(
        _ block: TerminalCommandBlock,
        notifyFailures: Bool,
        notifyLongCompletion: Bool,
        longThreshold: Double,
        failureMinimumDuration: Double
    ) -> Bool {
        guard block.endedAt != nil else { return false }
        let policy = TerminalReminderPolicy(commandFailures: notifyFailures, longCommandCompletion: notifyLongCompletion,
            longCommandSeconds: longThreshold, failureMinimumSeconds: failureMinimumDuration)
        return policy.allowsCommand(state: block.commandLifecycleState,
            duration: Double(block.durationMilliseconds ?? 0) / 1_000,
            isLowInformation: TerminalReminderPolicy.isLowInformationCommand(block.command),
            hasErrorSignal: block.outputSummary?.hasErrorSignal == true)
    }

}

struct TerminalNotificationPayload: Equatable {
    var title: String
    var body: String
    var cooldownKey: String
}

enum TerminalNotificationPayloadBuilder {
    static func payload(
        for event: TerminalAttentionEventKind,
        sessionTitle: String,
        includeCommand: Bool
    ) -> TerminalNotificationPayload {
        switch event {
        case .bell:
            return TerminalNotificationPayload(
                title: L10n.string("notification.bell.title"),
                body: L10n.format("notification.bell.body", sessionTitle),
                cooldownKey: cooldownKey(for: event)
            )
        case .processExited(let exitCode):
            let body: String
            if let exitCode {
                body = L10n.format("notification.process_exited.body_with_exit", sessionTitle, exitCode)
            } else {
                body = L10n.format("notification.process_exited.body", sessionTitle)
            }
            return TerminalNotificationPayload(
                title: L10n.string("notification.process_exited.title"),
                body: body,
                cooldownKey: cooldownKey(for: event)
            )
        case .commandFinished(let block):
            return commandPayload(
                block,
                sessionTitle: sessionTitle,
                includeCommand: includeCommand
            )
        }
    }

    private static func commandPayload(
        _ block: TerminalCommandBlock,
        sessionTitle: String,
        includeCommand: Bool
    ) -> TerminalNotificationPayload {
        let command = sanitizedCommand(block.command)
        let duration = formattedDuration(block.durationMilliseconds)
        let key = cooldownKey(for: .commandFinished(block))
        switch block.commandLifecycleState {
        case .failed:
            let title = L10n.string("notification.command_failed.title")
            let body = includeCommand
                ? L10n.format("notification.command_failed.body_with_command", sessionTitle, duration, command)
                : L10n.format("notification.command_failed.body", sessionTitle, duration)
            return TerminalNotificationPayload(title: title, body: body, cooldownKey: key)
        case .succeeded:
            let title = L10n.string("notification.command_completed.title")
            let body = includeCommand
                ? L10n.format("notification.command_completed.body_with_command", sessionTitle, duration, command)
                : L10n.format("notification.command_completed.body", sessionTitle, duration)
            return TerminalNotificationPayload(title: title, body: body, cooldownKey: key)
        default:
            return TerminalNotificationPayload(
                title: L10n.string("notification.command_finished.title"),
                body: L10n.format("notification.command_finished.body", sessionTitle),
                cooldownKey: key
            )
        }
    }

    private static func cooldownKey(for event: TerminalAttentionEventKind) -> String {
        switch event {
        case .bell:
            return "bell"
        case .processExited:
            return "process-exited"
        case .commandFinished(let block):
            return "command-\(block.commandLifecycleState.rawValue)"
        }
    }

    private static func sanitizedCommand(_ command: String) -> String {
        let redacted = RunbookSensitiveRedactor.redact(command)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard redacted.count > 96 else { return redacted }
        return String(redacted.prefix(93)) + "..."
    }

    private static func formattedDuration(_ milliseconds: Int?) -> String {
        guard let milliseconds else { return L10n.string("notification.duration.unknown") }
        let seconds = Double(milliseconds) / 1_000
        if seconds < 10 {
            return String(format: "%.1fs", seconds)
        }
        return String(format: "%.0fs", seconds)
    }
}

final class TerminalNotificationCoordinator: NSObject, ObservableObject, TerminalAttentionReporting, UNUserNotificationCenterDelegate {
    static let shared = TerminalNotificationCoordinator()

    @Published private(set) var authorizationStatusLabel = L10n.string("notifications.permission.unknown")
    @Published private(set) var authorizationStatusSystemImage = "questionmark.circle"
    @Published private(set) var canRequestAuthorization = true

    private weak var workspace: TerminalWorkspace?
    private weak var preferences: TerminalPreferences?
    private var lastDeliveryDates: [String: Date] = [:]
    private var agentEventObservation: UUID?
    private var pendingHookTasks: [UUID: Task<Void, Never>] = [:]
    private var pendingChannelTasks: [UUID: [TerminalAttentionReminderChannel: Task<Void, Never>]] = [:]
    private var pendingTabItems: [UUID: Set<UUID>] = [:]

    // Test / dependency hooks (default to production implementations).
    var agyReminderDefaults: UserDefaults = .standard
    var pluginProvider: () -> [TerminalPlugin] = { TerminalPluginStore.shared.plugins }
    var nodeExecutableProvider: () -> URL? = {
        let path = UserDefaults.standard.string(forKey: TerminalPluginSettings.nodePathKey) ?? ""
        if !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        let preferred = TerminalPluginRuntime.preferredExecutableURL()
        return FileManager.default.isExecutableFile(atPath: preferred.path) ? preferred : nil
    }
    var sandboxEnabled = true
    var isAuthorizedOverride: Bool?
    var isAppActiveOverride: Bool?
    var notificationSink: ((String, String, String, [AnyHashable: Any]) -> Void)?
    var notificationRemovalSink: (([String]) -> Void)?
    var petAgentEventSink: ((UUID, UUID, String, String, String) -> Void)?
    var petAgentResolvedSink: ((UUID, UUID) -> Void)?
    var petCommandFinishedSink: ((UUID, String, Bool, Double, Int?) -> Void)?

    private override init() {
        super.init()
        refreshAuthorizationStatus()
    }

    static func makeForTesting() -> TerminalNotificationCoordinator {
        let coordinator = TerminalNotificationCoordinator()
        coordinator.sandboxEnabled = false
        return coordinator
    }

    func attach(workspace: TerminalWorkspace, preferences: TerminalPreferences) {
        if let agentEventObservation { self.workspace?.sessionRegistry.events.removeObserver(agentEventObservation) }
        cancelAllPendingReminders()
        self.workspace = workspace
        self.preferences = preferences
        workspace.attentionReporter = self
        if notificationSink == nil {
            UNUserNotificationCenter.current().delegate = self
        }
        let attachedAt = Date()
        agentEventObservation = workspace.sessionRegistry.events.observe { [weak self] event in
            guard let self else { return }
            if event.kind == .closed {
                self.cancelPendingReminders(tabID: event.tabID)
                return
            }
            guard let item = event.attention else { return }
            if event.kind == .attentionResolved {
                self.cancelPendingReminders(itemID: item.id)
                self.removeDeliveredNotification(identifiers: ["agent-\(item.id)", "terminal-\(item.id)"])
                if item.isAgent {
                    self.emitPetAgentAttentionResolved(tabID: item.tabID, attentionID: item.id)
                }
                return
            }
            if event.kind == .attentionUpdated, item.readAt != nil {
                self.cancelPendingReminders(itemID: item.id)
            }
            if item.isAgent {
                if event.kind == .attentionCreated {
                    self.handleAgentAttentionCreated(item)
                }
            } else if [.attentionCreated, .attentionUpdated].contains(event.kind),
                      let session = self.workspace?.sessionRegistry.sessions[item.tabID], session.runtimeOwnsTerminalAttention {
                if self.effectiveAppIsActive && self.workspace?.selectedID == item.tabID {
                    do { try self.workspace?.sessionRegistry.attention.markRead(id: item.id, version: item.version) }
                    catch { NSLog("MuseTerm runtime visible reminder acknowledgement unavailable") }
                } else if event.kind == .attentionCreated && item.createdAt >= attachedAt {
                    self.handleRuntimeTerminalAttentionCreated(item)
                }
            }
        }

        if isAuthorizedOverride == nil {
            refreshAuthorizationStatus()
        }
    }

    private var effectiveAppIsActive: Bool {
        isAppActiveOverride ?? NSApplication.shared.isActive
    }

    private func handleAgentAttentionCreated(_ item: TerminalAttentionItem) {
        let session = workspace?.sessionRegistry.sessions[item.tabID]
        let sessionTitle = session?.tabTitle ?? ""
        let agentKind = session?.agentStatus?.kind
        let agentName = agentKind?.rawValue.uppercased() ?? "Agent"
        let context = TerminalAttentionHookEventContext(
            tabID: item.tabID,
            tabTitle: sessionTitle,
            isAgent: true,
            agentKind: agentKind,
            attentionKind: item.kind,
            requiresAnswer: item.kind.requiresAnswer,
            autoRespondEnabled: preferences?.agentAutoRespondEnabled ?? false,
            requestedChannels: [.notification, .pet]
        )
        let plugins = pluginProvider()
        let hostDecision = TerminalAGYReminderPolicy.decision(
            context: context, plugins: plugins, defaults: agyReminderDefaults
        )
        if hostDecision == .allow,
           TerminalAttentionHookCoordinator.matchingCandidates(context: context, plugins: plugins).isEmpty {
            deliverAgentAttention(item)
            emitPetAgentAttention(item: item, tabTitle: sessionTitle, agentName: agentName)
            return
        }

        scheduleHookedReminders(item: item, context: context, plugins: plugins, hostDecision: hostDecision) { [weak self] channel, liveItem in
            guard let self else { return }
            switch channel {
            case .notification:
                self.deliverAgentAttention(liveItem)
            case .pet:
                let currentSession = self.workspace?.sessionRegistry.sessions[liveItem.tabID]
                let liveTitle = currentSession?.tabTitle ?? sessionTitle
                let liveAgentName = currentSession?.agentStatus?.kind.rawValue.uppercased() ?? agentName
                self.emitPetAgentAttention(item: liveItem, tabTitle: liveTitle, agentName: liveAgentName)
            }
        }
    }

    private func handleRuntimeTerminalAttentionCreated(_ item: TerminalAttentionItem) {
        let session = workspace?.sessionRegistry.sessions[item.tabID]
        let sessionTitle = session?.tabTitle ?? ""
        let context = TerminalAttentionHookEventContext(
            tabID: item.tabID,
            tabTitle: sessionTitle,
            isAgent: false,
            agentKind: session?.agentStatus?.kind,
            attentionKind: item.kind,
            requiresAnswer: item.kind.requiresAnswer,
            autoRespondEnabled: preferences?.agentAutoRespondEnabled ?? false,
            requestedChannels: [.notification]
        )
        let plugins = pluginProvider()
        if TerminalAttentionHookCoordinator.matchingCandidates(context: context, plugins: plugins).isEmpty {
            deliverRuntimeTerminalAttention(item)
            return
        }
        scheduleHookedReminders(item: item, context: context, plugins: plugins) { [weak self] channel, liveItem in
            guard let self, channel == .notification else { return }
            self.deliverRuntimeTerminalAttention(liveItem)
        }
    }

    private func scheduleHookedReminders(
        item: TerminalAttentionItem,
        context: TerminalAttentionHookEventContext,
        plugins: [TerminalPlugin],
        hostDecision: TerminalPluginAttentionHookDecision = .allow,
        deliver: @escaping (TerminalAttentionReminderChannel, TerminalAttentionItem) -> Void
    ) {
        cancelPendingReminders(itemID: item.id)
        pendingTabItems[item.tabID, default: []].insert(item.id)
        let sandbox = sandboxEnabled
        let sandboxContext = sandbox ? TerminalPluginSandbox.context() : nil
        let nodeExecutable = nodeExecutableProvider()

        let task = Task { @MainActor [weak self] in
            let decisions = await TerminalAttentionHookCoordinator.evaluate(
                context: context,
                plugins: plugins,
                nodeExecutable: nodeExecutable,
                sandbox: sandbox,
                sandboxContext: sandboxContext
            )
            guard !Task.isCancelled, let self else { return }
            self.pendingHookTasks.removeValue(forKey: item.id)
            guard let liveItem = self.stillDeliverableItem(item.id) else {
                self.cleanupPendingTrackingIfEmpty(itemID: item.id, tabID: item.tabID)
                return
            }

            for channel in context.requestedChannels {
                let decision = TerminalAttentionHookCoordinator.combine(hostDecision, decisions[channel] ?? .allow)
                switch decision {
                case .suppress:
                    continue
                case .allow:
                    deliver(channel, liveItem)
                case .delay(let milliseconds):
                    guard milliseconds > 0 else {
                        deliver(channel, liveItem)
                        continue
                    }
                    let delayTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(milliseconds))
                        guard !Task.isCancelled, let self else { return }
                        self.pendingChannelTasks[item.id]?.removeValue(forKey: channel)
                        self.cleanupPendingTrackingIfEmpty(itemID: item.id, tabID: item.tabID)
                        guard let currentItem = self.stillDeliverableItem(item.id) else { return }
                        if case .delay = hostDecision, currentItem.isStale,
                           currentItem.source != .integration,
                           self.workspace?.sessionRegistry.sessions[item.tabID]?.agentStatus?.reason == .unrecognizedScreen {
                            // Local AGY stops drawing the menu instead of reporting "working".
                            // Leave its inbox state intact, but don't deliver a stale screen alert.
                            return
                        }
                        deliver(channel, currentItem)
                    }
                    self.pendingChannelTasks[item.id, default: [:]][channel] = delayTask
                }
            }
            self.cleanupPendingTrackingIfEmpty(itemID: item.id, tabID: item.tabID)
        }
        pendingHookTasks[item.id] = task
    }

    private func stillDeliverableItem(_ itemID: UUID) -> TerminalAttentionItem? {
        guard let workspace,
              let liveItem = workspace.sessionRegistry.attention.activeItems.first(where: { $0.id == itemID }),
              liveItem.resolvedAt == nil,
              liveItem.readAt == nil,
              workspace.sessionRegistry.sessions[liveItem.tabID] != nil else {
            return nil
        }
        return liveItem
    }

    private func cleanupPendingTrackingIfEmpty(itemID: UUID, tabID: UUID) {
        if pendingChannelTasks[itemID]?.isEmpty == true {
            pendingChannelTasks.removeValue(forKey: itemID)
        }
        if pendingHookTasks[itemID] == nil && pendingChannelTasks[itemID] == nil {
            pendingTabItems[tabID]?.remove(itemID)
            if pendingTabItems[tabID]?.isEmpty == true {
                pendingTabItems.removeValue(forKey: tabID)
            }
        }
    }

    func cancelPendingReminders(itemID: UUID) {
        pendingHookTasks.removeValue(forKey: itemID)?.cancel()
        if let channelMap = pendingChannelTasks.removeValue(forKey: itemID) {
            for task in channelMap.values {
                task.cancel()
            }
        }
        for (tabID, var ids) in pendingTabItems where ids.contains(itemID) {
            ids.remove(itemID)
            pendingTabItems[tabID] = ids.isEmpty ? nil : ids
        }
    }

    func cancelPendingReminders(tabID: UUID) {
        guard let itemIDs = pendingTabItems.removeValue(forKey: tabID) else { return }
        for itemID in itemIDs {
            pendingHookTasks.removeValue(forKey: itemID)?.cancel()
            if let channelMap = pendingChannelTasks.removeValue(forKey: itemID) {
                for task in channelMap.values {
                    task.cancel()
                }
            }
        }
    }

    private func cancelAllPendingReminders() {
        for task in pendingHookTasks.values { task.cancel() }
        pendingHookTasks.removeAll()
        for channelMap in pendingChannelTasks.values {
            for task in channelMap.values { task.cancel() }
        }
        pendingChannelTasks.removeAll()
        pendingTabItems.removeAll()
    }

    private func emitPetAgentAttention(item: TerminalAttentionItem, tabTitle: String, agentName: String) {
        if let petAgentEventSink {
            petAgentEventSink(item.id, item.tabID, tabTitle, agentName, item.kind.rawValue)
            return
        }
        Task { @MainActor in
            PluginUIEventBus.shared.emitAgentAttention(
                tabID: item.tabID,
                tabTitle: tabTitle,
                agentName: agentName,
                kind: item.kind.rawValue,
                attentionID: item.id
            )
        }
    }

    private func emitPetAgentAttentionResolved(tabID: UUID, attentionID: UUID) {
        if let petAgentResolvedSink {
            petAgentResolvedSink(tabID, attentionID)
            return
        }
        Task { @MainActor in
            PluginUIEventBus.shared.emitAgentAttentionResolved(tabID: tabID, attentionID: attentionID)
        }
    }

    private func emitPetCommandFinished(tabID: UUID, tabTitle: String, succeeded: Bool, durationSeconds: Double, exitCode: Int?) {
        if let petCommandFinishedSink {
            petCommandFinishedSink(tabID, tabTitle, succeeded, durationSeconds, exitCode)
            return
        }
        Task { @MainActor in
            PluginUIEventBus.shared.emitCommandFinished(
                tabID: tabID,
                tabTitle: tabTitle,
                succeeded: succeeded,
                durationSeconds: durationSeconds,
                exitCode: exitCode
            )
        }
    }

    private func postSystemNotification(identifier: String, title: String, body: String, userInfo: [AnyHashable: Any]) {
        if let notificationSink {
            notificationSink(identifier, title, body, userInfo)
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    private func removeDeliveredNotification(identifiers: [String]) {
        if let notificationRemovalSink {
            notificationRemovalSink(identifiers)
            return
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    private func deliverAgentAttention(_ item: TerminalAttentionItem) {
        guard let preferences, let workspace, preferences.notificationsEnabled,
              preferences.notifyAgentAttention, workspace.sessionRegistry.sessions[item.tabID] != nil else { return }
        if item.kind == .completed && !preferences.notifyLongCommandCompletion { return }
        if item.kind == .failed && !preferences.notifyCommandFailures { return }
        guard let session = workspace.sessionRegistry.sessions[item.tabID],
              TerminalNotificationPolicy.shouldDeliverAgentNotification(item, session: session,
                  appIsActive: effectiveAppIsActive) else { return }
        guard isAuthorizedForSystemNotifications else { return }
        let key = "\(item.tabID):agent-\(item.kind.rawValue)"
        let now = Date()
        if let last = lastDeliveryDates[key], now.timeIntervalSince(last) < preferences.notificationCooldownSeconds { return }
        lastDeliveryDates[key] = now
        pruneExpiredDeliveryDates(now: now, cooldownSeconds: preferences.notificationCooldownSeconds)
        postSystemNotification(
            identifier: "agent-\(item.id)",
            title: L10n.string("attention.notification.title"),
            body: L10n.string("attention.kind.\(item.kind.rawValue)"),
            userInfo: [
                "tabID": item.tabID.uuidString,
                "attentionID": item.id.uuidString,
                "attentionVersion": item.version,
            ]
        )
    }

    private func deliverRuntimeTerminalAttention(_ item: TerminalAttentionItem) {
        guard let preferences, let workspace, preferences.notificationsEnabled, !effectiveAppIsActive,
              isAuthorizedForSystemNotifications else { return }
        if item.kind == .commandCompleted,
           workspace.sessionRegistry.sessions[item.tabID]?.aiLease != nil { return }
        let key = "\(item.tabID):terminal-\(item.kind.rawValue)", now = Date()
        if let last = lastDeliveryDates[key], now.timeIntervalSince(last) < preferences.notificationCooldownSeconds { return }
        lastDeliveryDates[key] = now
        pruneExpiredDeliveryDates(now: now, cooldownSeconds: preferences.notificationCooldownSeconds)
        postSystemNotification(
            identifier: "terminal-\(item.id)",
            title: L10n.string("attention.notification.title"),
            body: L10n.string("attention.kind.\(item.kind.rawValue)"),
            userInfo: [
                "tabID": item.tabID.uuidString,
                "attentionID": item.id.uuidString,
                "attentionVersion": item.version,
            ]
        )
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let tab = info["tabID"] as? String
        let item = info["attentionID"] as? String
        let version = info["attentionVersion"] as? Int
        Task { @MainActor [weak self] in
            if let route = TerminalNotificationRoute(tab: tab, item: item, version: version) {
                self?.workspace?.focusAttention(tabID: route.tabID, itemID: route.itemID, version: route.version)
            }
            completionHandler()
        }
    }

    func postOpsNotice(_ notice: OpsNotice) {
        guard isAuthorizedForSystemNotifications else { return }
        postSystemNotification(identifier: "ops-\(notice.id.uuidString)", title: L10n.string("ops.alert.title"),
                               body: notice.message, userInfo: ["opsAlert": true])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let isOps = notification.request.content.userInfo["opsAlert"] as? Bool == true
        completionHandler(isOps ? [.banner, .sound] : [])
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.refreshAuthorizationStatus()
            }
        }
    }

    func openNotificationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }

    func refreshAuthorizationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async {
                self?.applyAuthorizationStatus(settings.authorizationStatus)
            }
        }
    }

    func terminalSession(_ session: TerminalSession, didProduceAttentionEvent event: TerminalAttentionEventKind) {
        guard let workspace, let preferences else { return }
        var petCommandPayload: (tabID: UUID, tabTitle: String, succeeded: Bool, durationSeconds: Double, exitCode: Int?)?
        if case let .commandFinished(block) = event, block.endedAt != nil,
           !TerminalReminderPolicy.isLowInformationCommand(block.command) {
            let succeeded = block.commandLifecycleState == .succeeded
            let failed = block.commandLifecycleState == .failed
            if succeeded || failed {
                petCommandPayload = (
                    tabID: session.id,
                    tabTitle: session.tabTitle,
                    succeeded: succeeded,
                    durationSeconds: Double(block.durationMilliseconds ?? 0) / 1_000,
                    exitCode: block.exitCode.map(Int.init)
                )
            }
        }
        let input = TerminalNotificationPolicyInput(
            event: event,
            appIsActive: effectiveAppIsActive,
            tabIsSelected: workspace.selectedID == session.id,
            aiControlled: session.aiLease != nil,
            notificationsEnabled: preferences.notificationsEnabled,
            showInactiveTabBadges: preferences.showInactiveTabNotificationBadges,
            notifyBells: preferences.notifyTerminalBell,
            notifyCommandFailures: preferences.notifyCommandFailures,
            notifyLongCommandCompletion: preferences.notifyLongCommandCompletion,
            notifyProcessExits: preferences.notifyProcessExits,
            longCommandThresholdSeconds: preferences.longCommandNotificationThresholdSeconds,
            failureMinimumDurationSeconds: preferences.failureNotificationMinimumDurationSeconds
        )

        let item = workspace.sessionRegistry.attention.recordTerminal(event, session: session, input: input)
        let shouldSendSystemNotification: Bool = {
            guard item != nil else { return false }
            if case .systemNotification = TerminalNotificationPolicy.delivery(for: input) {
                return true
            }
            return false
        }()

        guard let item else {
            if let pet = petCommandPayload {
                emitPetCommandFinished(
                    tabID: pet.tabID,
                    tabTitle: pet.tabTitle,
                    succeeded: pet.succeeded,
                    durationSeconds: pet.durationSeconds,
                    exitCode: pet.exitCode
                )
            }
            return
        }

        var channels: [TerminalAttentionReminderChannel] = []
        if shouldSendSystemNotification { channels.append(.notification) }
        if petCommandPayload != nil { channels.append(.pet) }
        guard !channels.isEmpty else { return }

        let context = TerminalAttentionHookEventContext(
            tabID: session.id,
            tabTitle: session.tabTitle,
            isAgent: false,
            agentKind: session.agentStatus?.kind,
            attentionKind: item.kind,
            requiresAnswer: item.kind.requiresAnswer,
            autoRespondEnabled: preferences.agentAutoRespondEnabled,
            requestedChannels: channels
        )
        let plugins = pluginProvider()
        if TerminalAttentionHookCoordinator.matchingCandidates(context: context, plugins: plugins).isEmpty {
            if shouldSendSystemNotification {
                deliverSystemNotification(for: event, session: session, item: item, preferences: preferences)
            }
            if let pet = petCommandPayload {
                emitPetCommandFinished(
                    tabID: pet.tabID,
                    tabTitle: pet.tabTitle,
                    succeeded: pet.succeeded,
                    durationSeconds: pet.durationSeconds,
                    exitCode: pet.exitCode
                )
            }
            return
        }

        scheduleHookedReminders(item: item, context: context, plugins: plugins) { [weak self, weak session] channel, liveItem in
            guard let self, let session, let preferences = self.preferences else { return }
            switch channel {
            case .notification:
                self.deliverSystemNotification(for: event, session: session, item: liveItem, preferences: preferences)
            case .pet:
                if let pet = petCommandPayload {
                    self.emitPetCommandFinished(
                        tabID: pet.tabID,
                        tabTitle: session.tabTitle,
                        succeeded: pet.succeeded,
                        durationSeconds: pet.durationSeconds,
                        exitCode: pet.exitCode
                    )
                }
            }
        }
    }

    private func deliverSystemNotification(
        for event: TerminalAttentionEventKind,
        session: TerminalSession,
        item: TerminalAttentionItem,
        preferences: TerminalPreferences
    ) {
        guard isAuthorizedForSystemNotifications else { return }
        let payload = TerminalNotificationPayloadBuilder.payload(
            for: event,
            sessionTitle: session.tabTitle,
            includeCommand: preferences.includeCommandInNotifications
        )
        let key = "\(session.id.uuidString):\(payload.cooldownKey)"
        let now = Date()
        if let last = lastDeliveryDates[key],
           now.timeIntervalSince(last) < preferences.notificationCooldownSeconds {
            return
        }
        lastDeliveryDates[key] = now
        pruneExpiredDeliveryDates(now: now, cooldownSeconds: preferences.notificationCooldownSeconds)

        postSystemNotification(
            identifier: "terminal-\(item.id)",
            title: payload.title,
            body: payload.body,
            userInfo: [
                "tabID": session.id.uuidString,
                "attentionID": item.id.uuidString,
                "attentionVersion": item.version,
            ]
        )
    }

    // 冷却窗口外的时间戳不再拦截任何通知，长时间运行多标签时定期清掉，避免字典无界增长。
    private func pruneExpiredDeliveryDates(now: Date, cooldownSeconds: Double) {
        guard lastDeliveryDates.count > 64 else { return }
        lastDeliveryDates = lastDeliveryDates.filter {
            now.timeIntervalSince($0.value) < cooldownSeconds
        }
    }

    private var isAuthorizedForSystemNotifications: Bool {
        if let isAuthorizedOverride { return isAuthorizedOverride }
        return canRequestAuthorization == false && authorizationStatusSystemImage == "checkmark.circle.fill"
    }

    private func applyAuthorizationStatus(_ status: UNAuthorizationStatus) {
        switch status {
        case .authorized, .provisional:
            authorizationStatusLabel = L10n.string("notifications.permission.allowed")
            authorizationStatusSystemImage = "checkmark.circle.fill"
            canRequestAuthorization = false
        case .denied:
            authorizationStatusLabel = L10n.string("notifications.permission.denied")
            authorizationStatusSystemImage = "xmark.circle.fill"
            canRequestAuthorization = false
        case .notDetermined:
            authorizationStatusLabel = L10n.string("notifications.permission.not_determined")
            authorizationStatusSystemImage = "exclamationmark.circle"
            canRequestAuthorization = true
        @unknown default:
            authorizationStatusLabel = L10n.string("notifications.permission.unknown")
            authorizationStatusSystemImage = "questionmark.circle"
            canRequestAuthorization = true
        }
    }
}

private extension TerminalOutputSummary {
    var hasErrorSignal: Bool {
        insightKinds.contains(.error)
            || insightKinds.contains(.stackTrace)
            || errorLine?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || stackTraceLine?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }
}
