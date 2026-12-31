import AppKit
import Combine
import Darwin
import Foundation

protocol TerminalTabCloseConfirming {
    func shouldClose(tab: TerminalSession) -> Bool
}

struct SystemTerminalTabCloseConfirmer: TerminalTabCloseConfirming {
    // 「关闭前台任务仍在运行的标签」时的「不再询问」开关。分离面板共用同一把钥匙。
    static let skipRunningTabCloseConfirmationKey = "terminal.skipRunningTabCloseConfirmation"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func shouldClose(tab: TerminalSession) -> Bool {
        guard tab.hasForegroundProcess else { return true }
        guard defaults.bool(forKey: Self.skipRunningTabCloseConfirmationKey) == false else {
            return true
        }

        let alert = NSAlert()
        alert.messageText = L10n.string("tab.close_running.title")
        alert.informativeText = L10n.format("tab.close_running.message", tab.tabTitle)
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.string("tab.close_running.action"))
        alert.addButton(withTitle: L10n.string("action.cancel"))
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = L10n.string("tab.close_running.do_not_ask_again")

        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if alert.suppressionButton?.state == .on {
            defaults.set(true, forKey: Self.skipRunningTabCloseConfirmationKey)
        }
        return true
    }
}

enum TerminalContextExecutionError: LocalizedError {
    case directoryUnavailable(String)
    case localProfileUnavailable(String)
    case sshProfileUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .directoryUnavailable(let directory):
            return L10n.format("learned_command.error.directory_unavailable", directory)
        case .localProfileUnavailable(let profile):
            return L10n.format("learned_command.error.local_profile_unavailable", profile)
        case .sshProfileUnavailable(let profile):
            return L10n.format("learned_command.error.ssh_profile_unavailable", profile)
        }
    }
}

final class TerminalWorkspace: ObservableObject {
    let operations = OperationsRun()
    let runtimeWorkspaceID: UUID
    var onRuntimePersistenceNeeded: (() -> Void)?
    var onRuntimeCreationPersistence: (() throws -> Void)?
    var onRuntimeOutputRendered: (() -> Void)?
    var onRuntimeRecordRemovalNeeded: (() -> Void)?
    var pendingRestoredDetachedIDs: [UUID] = []
    @Published var runtimeRecoveryIssue = false
    @Published var runtimeDiscoveryInProgress = false
    private(set) var runtimeSessionReopenedNoticeDismissed = false
    let sessionRegistry = TerminalSessionRegistry()
    private(set) var projectLayoutRevision: UInt64 = 0
    @Published var projectLayout = TerminalProjectLayout() {
        didSet {
            if oldValue != projectLayout { projectLayoutRevision += 1; onRuntimePersistenceNeeded?() }
        }
    }
    @Published var collapsedProjectIDs: Set<UUID> = []
    private var projectEventObservation: UUID?
    var suppressAttentionAutoRead = false
    @Published private(set) var tabs: [TerminalSession] = [] {
        didSet { reconcileProjectLayout() }
    }
    @Published var selectedID: TerminalSession.ID? {
        didSet {
            guard oldValue != selectedID else { return }
            if let selectedID { selectProjectTerminal(selectedID) }
            // 切换选中标签 → 新标签的继承目录变化，按新目录重排预热会话。
            refreshPrewarmIfStale()
            if let selectedID, !suppressAttentionAutoRead { sessionRegistry.attention.markViewed(tabID: selectedID) }
        }
    }
    @Published private(set) var shortcuts: [TerminalShortcut] = TerminalShortcutStore.load()
    @Published private(set) var shortcutPlaybackError: String?
    // Memory-only drafts never enter automation snapshots before a successful save.
    @Published private(set) var unsavedShortcuts: [TerminalShortcut] = []
    @Published private(set) var quickPathRecords: [TerminalQuickPathRecord] = TerminalQuickPathStore.load()
    @Published private(set) var learnedCommands: [LearnedCommandRecord] = []
    @Published private(set) var sessionTunnelPresets: [SessionTunnelPreset] = SessionTunnelPresetStore.load()
    // 被「拉黑」的路径 / 命令：进不了最近·常用列表，也不再被自动记录/学习。
    @Published private(set) var blacklistedQuickPaths: Set<String> = TerminalQuickPathBlacklistStore.load()
    @Published private(set) var blacklistedCommands: Set<String> = LearnedCommandBlacklistStore.load()
    weak var attentionReporter: TerminalAttentionReporting? {
        didSet {
            tabs.forEach { $0.attentionReporter = attentionReporter }
            preparedTab?.attentionReporter = attentionReporter
        }
    }
    // 最后一个标签被关闭后触发；宿主窗口据此关闭自身，未绑定时工作区保持空标签状态。
    var onAllTabsClosed: (() -> Void)?
    // 本地终端 Profile 存储；由 ContentView 注入。未注入时「+」等入口回落系统默认行为。
    weak var profileStore: TerminalProfileStore? {
        didSet {
            // Profile 列表变化（尤其是默认 Profile 被切换）后，预热会话可能烘焙的是旧默认
            // 的 shell：订阅变更（跳过订阅时的首帧当前值），按新默认重排预热。
            profileStoreCancellable = profileStore?.$profiles
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.refreshPrewarmIfStale()
                }
        }
    }
    // 终端偏好；由 ContentView 注入。预热离屏 shell 时用它确定字体/列数等几何，未注入则用默认。
    weak var preferences: TerminalPreferences?

    private let automaticallyStartProcesses: Bool
    private let tabCloseConfirmer: TerminalTabCloseConfirming
    private var nextSequence = 1
    private var preparedTab: TerminalSession?
    // 预热会话已在此目录 spawn 了 shell（rc 已在该目录下跑过）。开标签时只有继承目录与之
    // 完全一致才复用，保证工作目录/rc 副作用（direnv 等）正确，绝不靠事后 cd 兜底。
    private var preparedTabWarmDirectory: String?
    // 预热会话按此 Profile spawn（nil = 系统默认 shell）。开标签时只有请求的 effective
    // profile 与之同一（id 相等）才复用，保证 fish/zsh 等 shell 与 rc 副作用一致。
    private var preparedTabWarmProfile: TerminalProfile?
    private var prewarmRearmWorkItem: DispatchWorkItem?
    private var profileStoreCancellable: AnyCancellable?
    private var isPreparingNextTab = false
    private var lastShortcutNewTabUptime: TimeInterval = -.infinity
    private var lastShortcutNewTabEventTimestamp: TimeInterval?
    private var lastShortcutCloseTabUptime: TimeInterval = -.infinity
    private var lastShortcutCloseTabEventTimestamp: TimeInterval?
    private var quickPathCancellables: [TerminalSession.ID: AnyCancellable] = [:]
    private var lastRecordedQuickPathByTab: [TerminalSession.ID: String] = [:]
    private var pendingQuickPathSaveWorkItem: DispatchWorkItem?
    private var pendingLearnedCommandSaveWorkItem: DispatchWorkItem?
    private var learnedCommandIndex: LearnedCommandIndex
    private var blacklistNotificationCancellable: AnyCancellable?
    private var isClosingTab = false

    init(
        automaticallyStartProcesses: Bool = true,
        tabCloseConfirmer: TerminalTabCloseConfirming = SystemTerminalTabCloseConfirmer(),
        profileStore: TerminalProfileStore? = .shared,
        restoringRuntimeRecord: TerminalRuntimeWorkspaceRecord? = nil,
        deferInitialTab: Bool = false
    ) {
        let recovery = restoringRuntimeRecord.flatMap { record -> TerminalRuntimeWorkspaceRecord? in
            do { try record.validate(); return record } catch { return nil }
        }
        runtimeWorkspaceID = recovery?.workspaceID ?? UUID()
        let loadedLearnedCommands = LearnedCommandStore.load()
        learnedCommandIndex = LearnedCommandIndex(records: loadedLearnedCommands)
        learnedCommands = learnedCommandIndex.records
        self.automaticallyStartProcesses = automaticallyStartProcesses
        self.tabCloseConfirmer = tabCloseConfirmer
        // 设置页撤销拉黑后广播，运行中的工作区据此重载黑名单并刷新最近/常用列表。
        blacklistNotificationCancellable = NotificationCenter.default
            .publisher(for: .recommendationBlacklistChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.blacklistedQuickPaths = TerminalQuickPathBlacklistStore.load()
                self?.blacklistedCommands = LearnedCommandBlacklistStore.load()
            }
        // 必须在首个 newTab() 之前注入 store：否则启动首个标签读不到默认 Profile，
        // 只能回落系统登录 shell（zsh），而 ContentView 的 onAppear 注入来得太晚。
        // 默认取共享单例（与 ContentView 注入的是同一实例）；测试可显式传 nil。
        self.profileStore = profileStore
        projectEventObservation = sessionRegistry.events.observe { [weak self] event in
            if [.closed, .locationChanged].contains(event.kind) { self?.reconcileProjectLayout() }
            if event.kind == .closed, self?.sessionRegistry.sessions.isEmpty == true { self?.onRuntimeRecordRemovalNeeded?() }
            if [.agentChanged, .attentionCreated, .attentionUpdated, .attentionResolved].contains(event.kind) {
                self?.objectWillChange.send()
            }
        }
        if let recovery { installRuntimeRecord(recovery) }
        else {
            runtimeRecoveryIssue = restoringRuntimeRecord != nil
            if !deferInitialTab { newTab() }
        }
    }

    deinit {
        if let projectEventObservation { sessionRegistry.events.removeObserver(projectEventObservation) }
        flushPendingQuickPathSave()
        flushPendingLearnedCommandSave()
        preparedTab?.terminate()
    }

    var selectedTab: TerminalSession? {
        guard let selectedID else { return nil }
        return tabs.first { $0.id == selectedID } ?? tabs.first
    }

    @discardableResult
    func newTab(startDirectory: String? = nil, profile: TerminalProfile? = nil) -> TerminalSession {
        // profile 显式传入时用它，否则回落默认 profile（未注入 store 时为 nil = 系统默认）。
        let effectiveProfile = (profile ?? profileStore?.defaultProfile)?.normalized
        let resolvedStartDirectory = resolvedNewLocalTabStartDirectory(
            explicitStartDirectory: startDirectory,
            profile: effectiveProfile
        )
        // 预热快路径：继承目录与请求 Profile 都与预热会话一致才复用已就绪的 warm shell
        // （近似秒开）；任一对不上则老实冷建，绝不靠事后 cd / 换 shell 兜底。
        let tab: TerminalSession
        if let warmTab = takePreparedTabIfMatches(
            directory: canonicalNewTabDirectory(resolvedStartDirectory),
            profile: effectiveProfile
        ) {
            tab = warmTab
        } else {
            let profileForConfig = (effectiveProfile?.isSystemEquivalent ?? true) ? nil : effectiveProfile
            tab = makeTab(
                launchConfiguration: .localShell(startDirectory: resolvedStartDirectory, profile: profileForConfig)
            )
        }
        tab.attentionReporter = attentionReporter
        tabs.append(tab)
        sessionRegistry.register(tab)
        trackQuickPaths(for: tab)
        selectedID = tab.id
        tab.clearUnreadAttention()
        if automaticallyStartProcesses {
            DispatchQueue.main.async {
                tab.startProcessIfNeeded()
            }
        }
        schedulePrepareNextTab()
        return tab
    }

    /// A mobile request can create only a plain system shell at home. Its stable
    /// ID makes a repeated request return the existing terminal without selecting it.
    @discardableResult
    func newMobileTab(id: UUID) -> TerminalSession {
        if let existing = sessionRegistry.sessions[id] { return existing }
        let tab = makeTab(
            launchConfiguration: .localShell(startDirectory: FileManager.default.homeDirectoryForCurrentUser.path),
            id: id
        )
        let previousFocus = projectLayout.focusedTerminalID
        tabs.append(tab)
        // Reconciliation adds a layout tab and selects it. Restore the actual
        // canvas focus as well as leaving selectedID unchanged.
        if let previousFocus { selectProjectTerminal(previousFocus) }
        else if selectedID == nil { selectedID = tab.id }
        sessionRegistry.register(tab)
        trackQuickPaths(for: tab)
        if automaticallyStartProcesses {
            DispatchQueue.main.async { tab.startProcessIfNeeded() }
        }
        return tab
    }

    private func resolvedNewLocalTabStartDirectory(
        explicitStartDirectory: String?,
        profile: TerminalProfile?
    ) -> String? {
        if explicitStartDirectory != nil {
            return TerminalWorkingDirectory.normalizedExistingDirectory(explicitStartDirectory)
        }

        // profile 指定了默认工作目录时优先使用，其次继承当前本地标签目录。
        if let directory = profile?.workingDirectory, !directory.isEmpty,
           let normalized = TerminalWorkingDirectory.normalizedExistingDirectory(directory) {
            return normalized
        }

        guard let selectedTab,
              case .localShell(let launchStartDirectory, _) = selectedTab.launchConfiguration else {
            return nil
        }

        return TerminalWorkingDirectory.normalizedExistingDirectory(selectedTab.currentDirectory)
            ?? TerminalWorkingDirectory.normalizedExistingDirectory(launchStartDirectory)
    }

    @discardableResult
    func openSSH(profile: SSHConnectionProfile, forOperations: Bool = false) -> TerminalSession {
        let tab = makeTab(launchConfiguration: .ssh(profile))
        tab.usesOperationsSSHConfig = forOperations
        tab.attentionReporter = attentionReporter
        tabs.append(tab)
        sessionRegistry.register(tab)
        trackQuickPaths(for: tab)
        selectedID = tab.id
        tab.clearUnreadAttention()
        if automaticallyStartProcesses {
            DispatchQueue.main.async {
                tab.startProcessIfNeeded()
            }
        }
        return tab
    }

    func saveSnapshot() throws {
        guard !sessionRegistry.sessions.values.contains(where: \.runtimeAttachOnly) else {
            throw TerminalWorkspaceSnapshotError.unsupportedTab
        }
        let snapshotTabs = sessionRegistry.sessions.values.sorted { $0.sequence < $1.sequence }.map { tab -> TerminalWorkspaceSnapshot.Tab in
            var saved: TerminalWorkspaceSnapshot.Tab
            switch tab.launchConfiguration {
            case .localShell(let startDirectory, let profile):
                saved = .local(directory: tab.currentDirectory ?? startDirectory, profile: profile)
            case .ssh(let profile):
                saved = .ssh(profile: profile)
            }
            saved.terminalID = tab.id
            return saved
        }

        guard !snapshotTabs.isEmpty else {
            throw TerminalWorkspaceSnapshotError.emptyWorkspace
        }

        let selectedIndex = selectedTab.flatMap { selected in
            tabs.firstIndex { $0.id == selected.id }
        } ?? 0

        let snapshot = TerminalWorkspaceSnapshot(
            selectedIndex: min(max(selectedIndex, 0), snapshotTabs.count - 1),
            tabs: snapshotTabs, projectLayout: projectLayout
        )
        try TerminalWorkspaceSnapshotStore.save(snapshot)
    }

    func runtimeWorkspaceRecord() throws -> TerminalRuntimeWorkspaceRecord {
        let sessions = sessionRegistry.sessions.values.sorted { $0.sequence < $1.sequence }
        let saved = sessions.map { session -> TerminalWorkspaceSnapshot.Tab in
            var tab: TerminalWorkspaceSnapshot.Tab
            switch session.launchConfiguration {
            case .localShell(let directory, let profile):
                var reference = profile
                reference?.environment = [:]
                reference?.startupCommands = []
                reference?.customPrompt = ""
                tab = .local(directory: session.currentDirectory ?? directory, profile: reference)
            case .ssh(var profile):
                profile.extraOptions = []
                profile.startupCommands = []
                tab = .ssh(profile: profile)
            }
            tab.terminalID = session.id
            tab.runtimeGeneration = session.runtimeInfo?.generation ?? session.runtimeGenerationToRestore
            tab.runtimeRequiresExisting = session.runtimeRequiresExisting || tab.runtimeGeneration != nil
            tab.runtimePendingCreationEpoch = session.runtimePendingCreationEpoch
            tab.runtimeRenderedCursor = session.runtimeRenderedCursor
            tab.runtimeAttachOnly = session.runtimeAttachOnly ? true : nil
            tab.appliedShortcutTags = session.appliedShortcutTags.isEmpty ? nil : session.appliedShortcutTags
            return tab
        }
        let selected = selectedID.flatMap { id in sessions.firstIndex { $0.id == id } } ?? 0
        let snapshot = TerminalWorkspaceSnapshot(selectedIndex: selected, tabs: saved, projectLayout: projectLayout)
        let record = TerminalRuntimeWorkspaceRecord(workspaceID: runtimeWorkspaceID, snapshot: snapshot,
            detachedIDs: Set(sessionRegistry.locations.filter { $0.value == .detached }.map(\.key) + pendingRestoredDetachedIDs)
                .sorted { $0.uuidString < $1.uuidString })
        try record.validate()
        return record
    }

    private func installRuntimeRecord(_ record: TerminalRuntimeWorkspaceRecord) {
        let ids = record.snapshot.tabs.compactMap(\.terminalID)
        guard let layout = try? record.snapshot.restoredProjectLayout(terminalIDs: ids, defaultName: L10n.string("project.default")) else { return }
        let restored = restoredSessions(from: record)
        tabs = restored
        projectLayout = layout
        restored.forEach { sessionRegistry.register($0); trackQuickPaths(for: $0) }
        pendingRestoredDetachedIDs = record.detachedIDs
        selectedID = layout.focusedTerminalID ?? restored.first?.id
    }

    private func restoredSessions(from record: TerminalRuntimeWorkspaceRecord) -> [TerminalSession] {
        let ids = record.snapshot.tabs.compactMap(\.terminalID)
        let sshProfiles = SSHConnectionStore().profiles
        return zip(record.snapshot.tabs, ids).map { saved, id -> TerminalSession in
            let configuration: TerminalLaunchConfiguration
            var missingProfile = false
            if let profile = saved.sshProfile, saved.kind == .ssh {
                let current = sshProfiles.first { $0.id == profile.id }
                missingProfile = current == nil
                configuration = .ssh((current ?? profile).normalized)
            } else {
                let current = saved.localProfile.flatMap { profileStore?.profile(id: $0.id) }
                missingProfile = saved.localProfile != nil && current == nil
                configuration = .localShell(startDirectory: saved.localDirectory, profile: (current ?? saved.localProfile)?.normalized)
            }
            let session = makeTab(launchConfiguration: configuration, id: id)
            session.runtimeGenerationToRestore = saved.runtimeGeneration
            session.runtimePendingCreationEpoch = saved.runtimePendingCreationEpoch
            session.runtimeRenderedCursorToRestore = saved.runtimeRenderedCursor
            session.runtimeAttachOnly = saved.runtimeAttachOnly == true
            if let shortcutTags = saved.appliedShortcutTags, !shortcutTags.isEmpty {
                session.recordAppliedShortcutTags(shortcutTags)
            }
            if session.runtimeAttachOnly { session.title = L10n.string("runtime.recovered_terminal") }
            session.runtimeRequiresExisting = saved.runtimeRequiresExisting == true || saved.runtimeGeneration != nil || missingProfile
            session.runtimeRestoresLocalShell = saved.kind == .local && !missingProfile && !session.runtimeAttachOnly
                && configuration.localProfile?.shell != .custom
            return session
        }
    }

    /// A second saved workspace can outlive the single window that owned it. Fold
    /// its terminals and layout into this workspace so they stay visible in the
    /// app and in the phone's terminal directory instead of being reserved
    /// forever by a record no window will ever open.
    @discardableResult
    func mergeRuntimeRecord(_ record: TerminalRuntimeWorkspaceRecord, root: URL) -> Bool {
        let ids = record.snapshot.tabs.compactMap(\.terminalID)
        guard ids.count == record.snapshot.tabs.count,
              Set(ids).count == ids.count,
              ids.allSatisfy({ sessionRegistry.sessions[$0] == nil }),
              let foreign = try? record.snapshot.restoredProjectLayout(
                terminalIDs: ids, defaultName: L10n.string("project.default"))
        else { return false }
        let restored = restoredSessions(from: record)
        var merged = projectLayout
        merged.projects.append(contentsOf: foreign.projects)
        do { try merged.validate() } catch {
            restored.forEach { $0.terminate() }
            return false
        }
        restored.forEach {
            $0.runtimeRecoveryRoot = root
            sessionRegistry.register($0)
            trackQuickPaths(for: $0)
        }
        tabs.append(contentsOf: restored)
        projectLayout = merged
        onRuntimePersistenceNeeded?()
        if automaticallyStartProcesses {
            restored.forEach { session in DispatchQueue.main.async { session.startProcessIfNeeded() } }
        }
        return true
    }

    /// Lost layout/configuration cannot be reconstructed from a PTY PID. Keep
    /// these terminals attach-only rather than guessing a local/SSH profile.
    func adoptRuntimeOrphans(_ infos: [TerminalRuntimeSessionInfo], root: URL) throws {
        let available = infos.filter { sessionRegistry.sessions[$0.id] == nil }
        guard !available.isEmpty else { return }
        var layout = projectLayout
        let project = try layout.addProject(name: L10n.string("runtime.recovered_project"))
        let recovered = available.map { info -> TerminalSession in
            let session = makeTab(launchConfiguration: .localShell(startDirectory: nil), id: info.id)
            session.runtimeRequiresExisting = true
            session.runtimeGenerationToRestore = info.generation
            session.runtimeRenderedCursorToRestore = .init(generation: info.generation, offset: info.outputOffset)
            session.runtimeAttachOnly = true
            session.runtimeRecoveryRoot = root
            session.title = L10n.string("runtime.recovered_terminal")
            return session
        }
        for session in recovered { try layout.addTab(terminal: session.id, projectID: project) }
        let wasEmpty = tabs.isEmpty
        if !wasEmpty { layout.selectedProjectID = projectLayout.selectedProjectID }
        recovered.forEach { sessionRegistry.register($0) }
        tabs.append(contentsOf: recovered)
        projectLayout = layout
        if wasEmpty { selectedID = recovered.first?.id }
        onRuntimePersistenceNeeded?()
        if automaticallyStartProcesses {
            recovered.forEach { session in DispatchQueue.main.async { session.startProcessIfNeeded() } }
        }
    }

    func dismissRuntimeSessionReopenedNotice() {
        runtimeSessionReopenedNoticeDismissed = true
        for session in sessionRegistry.sessions.values where session.runtimeSessionWasReopened {
            session.runtimeSessionWasReopened = false
        }
        for session in tabs where session.runtimeSessionWasReopened {
            session.runtimeSessionWasReopened = false
        }
    }

    func detachRuntimeForApplicationExit() {
        prewarmRearmWorkItem?.cancel()
        preparedTab?.terminate()
        preparedTab = nil
        isPreparingNextTab = false
        for session in sessionRegistry.sessions.values { session.detachForApplicationExit() }
    }

    func restoreSnapshot() throws {
        let snapshot = try TerminalWorkspaceSnapshotStore.load()
        guard !snapshot.tabs.isEmpty else {
            throw TerminalWorkspaceSnapshotError.emptyWorkspace
        }

        let restoredTabs = try snapshot.tabs.map { tabSnapshot -> TerminalSession in
            switch tabSnapshot.kind {
            case .local:
                // 恢复时优先按 id 取回最新 profile（用户可能已改），取不到再用快照内嵌副本。
                let snapshotProfile = tabSnapshot.localProfile?.normalized
                let resolvedProfile = snapshotProfile.flatMap { profileStore?.profile(id: $0.id)?.normalized } ?? snapshotProfile
                return makeTab(
                    launchConfiguration: .localShell(
                        startDirectory: TerminalWorkingDirectory.normalizedExistingDirectory(tabSnapshot.localDirectory),
                        profile: (resolvedProfile?.isSystemEquivalent ?? true) ? nil : resolvedProfile
                    )
                )
            case .ssh:
                guard let profile = tabSnapshot.sshProfile else {
                    throw TerminalWorkspaceSnapshotError.unsupportedTab
                }
                return makeTab(launchConfiguration: .ssh(profile.normalized))
            }
        }

        let restoredLayout = try snapshot.restoredProjectLayout(terminalIDs: restoredTabs.map(\.id), defaultName: L10n.string("project.default"))

        preparedTab?.terminate()
        preparedTab = nil
        preparedTabWarmDirectory = nil
        preparedTabWarmProfile = nil
        prewarmRearmWorkItem?.cancel()
        isPreparingNextTab = false
        tabs.forEach { $0.terminate() }
        quickPathCancellables.removeAll()
        lastRecordedQuickPathByTab.removeAll()
        tabs = restoredTabs
        projectLayout = restoredLayout
        tabs.forEach { sessionRegistry.register($0) }
        tabs.forEach { $0.attentionReporter = attentionReporter }
        tabs.forEach(trackQuickPaths)

        let selectedIndex = min(max(snapshot.selectedIndex, 0), tabs.count - 1)
        selectedID = restoredLayout.focusedTerminalID ?? tabs[selectedIndex].id
        tabs[selectedIndex].clearUnreadAttention()

        if automaticallyStartProcesses {
            let tabsToStart = tabs
            DispatchQueue.main.async {
                tabsToStart.forEach { $0.startProcessIfNeeded() }
            }
        }

        schedulePrepareNextTab()
    }

    func newTabFromShortcut(eventTimestamp: TimeInterval? = nil) {
        if let eventTimestamp {
            guard eventTimestamp != lastShortcutNewTabEventTimestamp else { return }
            lastShortcutNewTabEventTimestamp = eventTimestamp
            newTab()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastShortcutNewTabUptime > 0.2 else { return }
        lastShortcutNewTabUptime = now
        newTab()
    }

    func openQuickPath(_ record: TerminalQuickPathRecord) {
        openQuickPath(record.path)
    }

    @discardableResult
    func addQuickPath(_ path: String) -> TerminalQuickPathRecord? {
        guard let normalizedPath = TerminalWorkingDirectory.normalizedExistingDirectory(path) else {
            return nil
        }
        quickPathRecords = TerminalQuickPathStore.record(directory: normalizedPath, in: quickPathRecords)
        flushPendingQuickPathSave()
        return quickPathRecords.first { $0.path == normalizedPath }
    }

    func openQuickPath(_ path: String) {
        guard let normalizedPath = TerminalWorkingDirectory.normalizedExistingDirectory(path) else {
            removeQuickPath(path)
            return
        }
        newTab(startDirectory: normalizedPath)
    }

    var recentQuickPaths: [TerminalQuickPathRecord] {
        TerminalQuickPathStore.recent(
            quickPathRecords.filter { !blacklistedQuickPaths.contains($0.path) },
            limit: 3
        )
    }

    func frequentQuickPaths(limit: Int, excludingPaths: Set<String> = []) -> [TerminalQuickPathRecord] {
        TerminalQuickPathStore.frequent(
            quickPathRecords,
            limit: limit,
            excludingPaths: excludingPaths.union(blacklistedQuickPaths)
        )
    }

    /// 拉黑路径：加入黑名单并从记录中移除。之后无论访问多频繁都不再出现在最近/常用里。
    func blacklistQuickPath(_ path: String) {
        guard let normalizedPath = TerminalWorkingDirectory.normalizedExistingDirectory(path)
            ?? path.nonEmptyTrimmed else { return }
        blacklistedQuickPaths.insert(normalizedPath)
        TerminalQuickPathBlacklistStore.save(blacklistedQuickPaths)
        quickPathRecords.removeAll { $0.path == normalizedPath }
        scheduleQuickPathSave()
    }

    @discardableResult
    func closeSelectedTabFromShortcut(eventTimestamp: TimeInterval? = nil) -> Bool {
        guard !isClosingTab else { return false }
        guard shouldHandleCloseTabShortcut(eventTimestamp: eventTimestamp) else { return false }
        return closeSelectedTab()
    }

    func select(_ tab: TerminalSession) {
        selectedID = tab.id
        if !suppressAttentionAutoRead { tab.clearUnreadAttention() }
    }

    func selectNextTab() {
        selectRelativeTab(offset: 1)
    }

    func selectPreviousTab() {
        selectRelativeTab(offset: -1)
    }

    func selectTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        selectedID = tabs[index].id
        tabs[index].clearUnreadAttention()
    }

    @discardableResult
    func closeSelectedTab() -> Bool {
        guard let selectedTab else { return false }
        return close(selectedTab)
    }

    @discardableResult
    func close(_ tab: TerminalSession, skipConfirmation: Bool = false) -> Bool {
        guard !isClosingTab else { return false }
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return false }
        isClosingTab = true
        defer { isClosingTab = false }

        guard skipConfirmation || tabCloseConfirmer.shouldClose(tab: tab) else { return false }

        tab.terminate()
        tabs.remove(at: index)
        quickPathCancellables[tab.id] = nil
        lastRecordedQuickPathByTab[tab.id] = nil

        guard !tabs.isEmpty else {
            selectedID = nil
            onAllTabsClosed?()
            return true
        }

        if selectedID == tab.id {
            selectedID = projectLayout.focusedTerminalID ?? tabs[min(index, tabs.count - 1)].id
            if !suppressAttentionAutoRead { selectedTab?.clearUnreadAttention() }
        }

        return true
    }

    /// 分离标签：把 session 从工作区摘出，但**不终止**其进程（top / tail -f 继续跑），
    /// 交给悬浮面板继续托管渲染。若摘出后主窗口会一个标签不剩，则补一个新标签避免空窗关窗。
    /// 返回被摘出的 session；未找到或正处于关闭流程中返回 nil。
    @discardableResult
    func detachTab(_ tab: TerminalSession) -> TerminalSession? {
        guard !isClosingTab else { return nil }
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
        isClosingTab = true
        defer { isClosingTab = false }

        sessionRegistry.move(tab.id, to: .detached)
        tabs.remove(at: index)
        quickPathCancellables[tab.id] = nil
        lastRecordedQuickPathByTab[tab.id] = nil

        if tabs.isEmpty {
            // 主窗口不能空着（空标签会触发 onAllTabsClosed 关窗），补一个新标签；
            // 被分离的 session 已交给面板，绝不在此终止。
            newTab()
        } else if selectedID == tab.id {
            let fallbackIndex = min(index, tabs.count - 1)
            selectedID = tabs[fallbackIndex].id
            tabs[fallbackIndex].clearUnreadAttention()
        }
        return tab
    }

    /// 收回分离标签：把悬浮面板托管的 session 塞回工作区并选中。已在工作区中则忽略。
    @discardableResult
    func reattachTab(_ tab: TerminalSession) -> Bool {
        guard !tabs.contains(where: { $0.id == tab.id }) else { return false }
        tab.attentionReporter = attentionReporter
        tabs.append(tab)
        sessionRegistry.register(tab)
        trackQuickPaths(for: tab)
        selectedID = tab.id
        tab.clearUnreadAttention()
        return true
    }

    private func shouldHandleCloseTabShortcut(eventTimestamp: TimeInterval?) -> Bool {
        if let eventTimestamp {
            guard eventTimestamp != lastShortcutCloseTabEventTimestamp else { return false }
            lastShortcutCloseTabEventTimestamp = eventTimestamp
            lastShortcutCloseTabUptime = ProcessInfo.processInfo.systemUptime
            return true
        }

        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastShortcutCloseTabUptime > 0.2 else { return false }
        lastShortcutCloseTabUptime = now
        return true
    }

    var isRecording: Bool {
        tabs.contains { $0.isRecording }
    }

    func startRecordingSelectedTab() {
        guard !isRecording, let selectedTab else { return }
        selectedTab.startProcessIfNeeded()
        selectedTab.startRecording()
        objectWillChange.send()
    }

    func stopRecording() {
        guard let tab = tabs.first(where: { $0.isRecording }) else { return }
        guard let shortcut = tab.stopRecording() else {
            objectWillChange.send()
            return
        }
        saveRecordedShortcut(shortcut)
        objectWillChange.send()
    }

    func saveRecordedShortcut(_ shortcut: TerminalShortcut) {
        if upsertShortcut(shortcut) {
            unsavedShortcuts.removeAll { $0.id == shortcut.id }
            TerminalPluginRecording.notify(shortcut)
        } else {
            unsavedShortcuts.removeAll { $0.id == shortcut.id }
            unsavedShortcuts.append(shortcut)
        }
    }

    func retryUnsavedShortcuts() {
        // Iterate over a snapshot: failed drafts remain intact while successful
        // drafts are retired individually. A later successful save cannot erase them.
        for shortcut in unsavedShortcuts { saveRecordedShortcut(shortcut) }
    }

    func playShortcut(_ shortcut: TerminalShortcut) {
        guard !isRecording else { return }
        shortcutPlaybackError = nil
        selectedTab?.playShortcut(shortcut) { [weak self] error in
            self?.shortcutPlaybackError = error.localizedDescription
        }
        objectWillChange.send()
    }

    func setShortcutRequiresUserAuthentication(_ enabled: Bool, id: UUID) {
        updateShortcut(id: id) { $0.requiresUserAuthentication = enabled }
    }

    func setShortcutAllowsAutomationPlayback(_ enabled: Bool, id: UUID) {
        updateShortcut(id: id) { $0.allowsAutomationPlayback = enabled }
    }

    private func updateShortcut(id: UUID, mutate: (inout TerminalShortcut) -> Void) {
        do {
            shortcuts = try TerminalShortcutStore.updateStoredShortcut(id: id) { shortcut in
                mutate(&shortcut)
            }
            notifySecretLibraryChanged()
        } catch {
            NSLog("MuseTerm shortcut update failed: %@", error.localizedDescription)
        }
    }

    var discoverableLearnedCommands: [LearnedCommandRecord] {
        learnedCommands.filter { $0.isDiscoverable && !blacklistedCommands.contains($0.command) }
    }

    /// 拉黑命令：加入黑名单并移除该记录。之后无论执行多少次都不再作为常用命令建议。
    func blacklistLearnedCommand(id: String) {
        guard let record = learnedCommands.first(where: { $0.id == id }) else { return }
        blacklistedCommands.insert(record.command)
        LearnedCommandBlacklistStore.save(blacklistedCommands)
        removeLearnedCommand(id: id)
    }

    func executeLearnedCommand(
        _ record: LearnedCommandRecord,
        sshProfiles: [SSHConnectionProfile]
    ) throws {
        let tab = try newTab(for: record.context, sshProfiles: sshProfiles)
        learnedCommandIndex.markExecuted(id: record.id)
        publishLearnedCommands()
        tab.execute(command: record.command, in: record.context)
    }

    func playShortcutInRecordedContext(
        _ shortcut: TerminalShortcut,
        sshProfiles: [SSHConnectionProfile]
    ) throws {
        guard let context = shortcut.executionContext else {
            playShortcut(shortcut)
            return
        }
        let tab = try newTab(for: context, sshProfiles: sshProfiles)
        tab.execute(shortcut: shortcut, in: context)
    }

    /// 本人在界面里发起的回放。需要验证时先弹 Touch ID，通过后才播放。
    func playUserShortcut(
        _ shortcut: TerminalShortcut,
        sshProfiles: [SSHConnectionProfile],
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        TerminalShortcutPlayback.begin(shortcut: shortcut, origin: .user, invalidateAfter: nil) { [weak self] result in
            guard let self else {
                completion(.failure(TerminalShortcutPlaybackError.authenticationCancelled))
                return
            }
            switch result {
            case .success:
                do {
                    try self.playShortcutInRecordedContext(shortcut, sshProfiles: sshProfiles)
                    completion(.success(()))
                } catch {
                    completion(.failure(error))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func setLearnedCommandPinned(_ pinned: Bool, id: String) {
        learnedCommandIndex.setPinned(pinned, id: id)
        publishLearnedCommands()
    }

    func dismissLearnedCommand(id: String) {
        learnedCommandIndex.dismiss(id: id)
        publishLearnedCommands()
    }

    func removeLearnedCommand(id: String) {
        learnedCommandIndex.remove(id: id)
        publishLearnedCommands()
    }

    func startZModemUpload(fileURLs: [URL]) {
        selectedTab?.startZModemUpload(fileURLs: fileURLs)
        objectWillChange.send()
    }

    func startZModemDownload(remotePath: String, destinationFile: URL) {
        selectedTab?.startZModemDownload(remotePath: remotePath, destinationFile: destinationFile)
        objectWillChange.send()
    }

    func cancelFileTransfer() {
        selectedTab?.cancelFileTransfer()
        objectWillChange.send()
    }

    func renameShortcut(id: UUID, title: String) {
        do {
            shortcuts = try TerminalShortcutStore.updateStoredShortcut(id: id) { shortcut in
                shortcut.title = title
            }
            notifySecretLibraryChanged()
        } catch {
            NSLog("MuseTerm shortcut rename failed: %@", error.localizedDescription)
        }
    }

    func deleteShortcut(id: UUID) {
        do {
            shortcuts = try TerminalShortcutStore.mutateStoredShortcuts { recordings in
                recordings.removeAll { $0.id == id }
            }
            notifySecretLibraryChanged()
        } catch {
            NSLog("MuseTerm shortcut delete failed: %@", error.localizedDescription)
        }
    }

    private func reloadShortcutsFromDisk() {
        guard let stored = try? TerminalShortcutStore.storedShortcutsForEditing() else { return }
        shortcuts = stored
    }

    func shortcutForEditing(id: UUID) throws -> TerminalShortcut {
        guard let shortcut = try TerminalShortcutStore.storedShortcutsForEditing().first(where: { $0.id == id }) else {
            throw TerminalShortcutExternalDraftError.missingRecording
        }
        return shortcut
    }

    func setShortcutTags(_ tags: [String], replacing originalTags: [String], id: UUID) throws {
        shortcuts = try TerminalShortcutStore.updateStoredShortcut(id: id, touchUpdatedAt: false) { shortcut in
            guard shortcut.tags == originalTags else { throw TerminalShortcutExternalDraftError.changedRecording }
            shortcut.tags = TerminalShortcutTag.normalized(tags)
        }
        notifySecretLibraryChanged()
    }

    func applyExternalShortcutEdit(_ draft: TerminalShortcutExternalDraft) throws {
        guard let shortcutID = draft.shortcutID else {
            throw TerminalShortcutExternalDraftError.missingRecording
        }
        shortcuts = try TerminalShortcutStore.updateStoredShortcut(id: shortcutID) { shortcut in
            try draft.apply(to: &shortcut)
        }
        notifySecretLibraryChanged()
    }

    func shortcutsForExternalEditing() throws -> [TerminalShortcut] {
        try TerminalShortcutStore.storedShortcutsForEditing()
    }

    func applyShortcutLibraryDraft(_ draft: TerminalShortcutExternalDraft) throws {
        let current = try TerminalShortcutStore.storedShortcutsForEditing()
        let edited = try draft.editedLibrary(replacing: current)
        shortcuts = try TerminalShortcutStore.replaceStoredShortcuts(edited, expected: current)
        notifySecretLibraryChanged()
    }

    func editableShortcutsText() throws -> String {
        TerminalShortcutStore.editableText(for: try TerminalShortcutStore.storedShortcutsForEditing())
    }

    func saveEditableShortcutsText(_ text: String, passwordChanges: [TerminalShortcutJSONStepID: TerminalShortcutJSONPasswordChange] = [:]) throws {
        let current = try TerminalShortcutStore.storedShortcutsForEditing()
        var edited = try TerminalShortcutStore.decodeEditableText(text)
        for (stepID, change) in passwordChanges {
            guard current.first(where: { $0.id == stepID.recordingID })?.events.contains(where: {
                $0.id == stepID.eventID && $0.requiresEchoOff
            }) == true else { throw TerminalShortcutExternalDraftError.changedRecording }
            guard let recordingIndex = edited.firstIndex(where: { $0.id == stepID.recordingID }),
                  let eventIndex = edited[recordingIndex].events.firstIndex(where: { $0.id == stepID.eventID && $0.requiresEchoOff }) else {
                throw TerminalShortcutExternalDraftError.changedRecording
            }
            switch change {
            case .set(let bytes, let appendingReturn):
                guard !bytes.isEmpty else { throw MuseTermSecretError.invalidValue }
                edited[recordingIndex].events[eventIndex].protectedBytesReference = nil
                edited[recordingIndex].events[eventIndex].transientProtectedBytes = Array(bytes) + (appendingReturn ? [0x0D] : [])
                edited[recordingIndex].events[eventIndex].appendedReturn = false
            case .bind(let entry, let appendingReturn):
                edited[recordingIndex].events[eventIndex].protectedBytesReference = entry.reference
                edited[recordingIndex].events[eventIndex].transientProtectedBytes = []
                edited[recordingIndex].events[eventIndex].appendedReturn = appendingReturn
            case .unlink:
                edited[recordingIndex].events.remove(at: eventIndex)
                edited[recordingIndex].hasProtectedInput = edited[recordingIndex].events.contains(where: \.requiresEchoOff)
            }
        }
        shortcuts = try TerminalShortcutStore.replaceStoredShortcuts(edited, expected: current)
        notifySecretLibraryChanged()
    }

    func isHiddenInSidebar(_ tab: TerminalProjectTab) -> Bool {
        tab.layout.terminalIDs.contains { sessionRegistry.sessions[$0]?.runtimeRestoreHidden == true }
    }

    private func selectRelativeTab(offset: Int) {
        let rows = projectLayout.projects.flatMap { project in
            project.tabs.map { (project.id, $0) }
        }
        guard !rows.isEmpty else { return }
        // Keep the current position even when its project has just been collapsed.
        let current = rows.firstIndex { $0.1.id == projectLayout.selectedTab?.id }
        let start = current ?? (offset > 0 ? -1 : 0)
        let attached = Set(tabs.map(\.id))
        for distance in 1...rows.count {
            let index = (start + distance * offset + rows.count) % rows.count
            let (projectID, tab) = rows[index]
            guard !collapsedProjectIDs.contains(projectID), !isHiddenInSidebar(tab),
                  attached.contains(tab.focusedTerminalID),
                  let session = sessionRegistry.sessions[tab.focusedTerminalID] else { continue }
            if session.id != selectedID { select(session) }
            return
        }
    }

    func toolSnapshots(maxHistoryCharacters: Int) -> [TerminalToolTabSnapshot] {
        tabs.enumerated().map { offset, tab in
            tab.controller.toolSnapshot(
                index: offset + 1,
                isSelected: selectedTab?.id == tab.id,
                maxHistoryCharacters: maxHistoryCharacters
            )
        }
    }

    func sendToolInput(to selector: String?, bytes: [UInt8], owner: String? = nil) throws -> TerminalSession {
        let tab = try toolTab(matching: selector)
        try tab.authorizeAIInput(owner: owner)
        tab.startProcessIfNeeded()
        if tab.controller.runtimeHandle != nil {
            // The runtime ACK comes back on the main queue, so waiting for it
            // here would deadlock the caller. Hand the bytes to the input queue
            // and let its completion report the result.
            let lease = try tab.runtimeToolInputOwner(requested: owner)
            try tab.controller.enqueueRuntimeToolInput(bytes, owner: lease.owner,
                afterSettled: lease.releaseAfterWrite ? { [weak tab] in
                    if tab?.aiLease?.owner == lease.owner { tab?.releaseAIControl(reason: "assistant_filled") }
                } : nil)
        } else {
            try tab.controller.sendToolInput(bytes: bytes, owner: owner)
            if let owner, tab.aiLease != nil { try tab.renewAIControl(owner: owner) }
        }
        return tab
    }

    func startToolSessionTunnel(
        configuration: SessionTunnelConfiguration,
        in selector: String?,
        owner: String? = nil
    ) throws -> TerminalSession {
        let tab = try toolTab(matching: selector)
        try tab.authorizeAIInput(owner: owner)
        try tab.startSessionTunnel(configuration: configuration, owner: owner)
        sessionTunnelPresets = SessionTunnelPresetStore.record(configuration)
        objectWillChange.send()
        return tab
    }

    func recordSessionTunnelPreset(_ configuration: SessionTunnelConfiguration) {
        sessionTunnelPresets = SessionTunnelPresetStore.record(configuration)
    }

    func stopToolSessionTunnel(in selector: String?, owner: String? = nil) throws -> TerminalSession {
        let tab = try toolTab(matching: selector)
        if let aiLease = tab.aiLease, aiLease.owner != owner {
            throw TerminalAIControlError.owned
        }
        guard tab.sessionTunnelStatus != nil else {
            throw TerminalToolError.sessionTunnelNotActive
        }
        tab.stopSessionTunnel()
        objectWillChange.send()
        return tab
    }

    func playToolShortcut(_ shortcut: TerminalShortcut, in selector: String?,
                          validateStep: (@MainActor () throws -> Void)? = nil,
                          executionIdentity: TerminalRuntimeExecutionIdentity? = nil) throws -> TerminalSession {
        let tab = try toolTab(matching: selector)
        tab.startProcessIfNeeded()
        tab.playShortcut(shortcut, validateStep: validateStep, executionIdentity: executionIdentity)
        objectWillChange.send()
        return tab
    }

    /// MCP / CLI 回放。先过自动化门禁，再按需要等本人按指纹，最后才播放。
    func playAutomationShortcut(
        _ shortcut: TerminalShortcut,
        in selector: String?,
        wait: TimeInterval,
        validateStep: (@MainActor () throws -> Void)? = nil,
        executionIdentity: TerminalRuntimeExecutionIdentity? = nil,
        completion: @escaping (Result<TerminalSession, TerminalShortcutPlaybackError>) -> Void
    ) {
        // Pin the target before any approval wait: selected/index/title can
        // change while Touch ID is on screen.
        guard let pinnedTab = try? toolTab(matching: selector) else {
            completion(.failure(.notPlayable)); return
        }
        let pinnedID = pinnedTab.id
        TerminalShortcutPlayback.begin(
            shortcut: shortcut,
            origin: .automation,
            invalidateAfter: wait
        ) { [weak self] result in
            guard let self else {
                completion(.failure(.authenticationCancelled))
                return
            }
            switch result {
            case .success:
                do { try validateStep?() } catch {
                    completion(.failure(.notPlayable)); return
                }
                do {
                    let tab = try self.playToolShortcut(shortcut, in: pinnedID.uuidString,
                                                        validateStep: validateStep, executionIdentity: executionIdentity)
                    guard tab.id == pinnedID else { completion(.failure(.notPlayable)); return }
                    completion(.success(tab))
                } catch {
                    completion(.failure(.notPlayable))
                }
            case .failure(let error):
                completion(.failure(error))
            }
        }
    }

    func toolTab(matching selector: String?) throws -> TerminalSession {
        let cleaned = selector?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cleaned, !cleaned.isEmpty, cleaned != "selected" else {
            if let selectedTab { return selectedTab }
            if let first = tabs.first { return first }
            throw TerminalToolError.tabNotFound("selected")
        }

        // Detached sessions remain addressable by exact UUID or unique 4-char shortID;
        // visible indexes keep their meaning.
        if let id = UUID(uuidString: cleaned), let session = sessionRegistry.sessions[id] { return session }

        if let shortCandidate = TabShortID.normalizedCandidate(cleaned) {
            let matches = sessionRegistry.sessions.values.filter { $0.shortID == shortCandidate }
            if matches.count == 1, let only = matches.first {
                return only
            }
        }

        if let index = Int(cleaned), tabs.indices.contains(index - 1) {
            return tabs[index - 1]
        }

        if let exact = tabs.first(where: { $0.id.uuidString == cleaned }) {
            return exact
        }

        if let prefix = tabs.first(where: { $0.id.uuidString.lowercased().hasPrefix(cleaned.lowercased()) }) {
            return prefix
        }

        if let titled = tabs.first(where: { $0.tabTitle == cleaned || $0.displayTitle == cleaned }) {
            return titled
        }

        throw TerminalToolError.tabNotFound(cleaned)
    }

    private var canonicalHomeDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    // 一个默认新标签实际会落到的目录：解析后的继承目录，为 nil 时 shell 回落到 home。
    private func canonicalNewTabDirectory(_ resolvedStartDirectory: String?) -> String {
        resolvedStartDirectory ?? canonicalHomeDirectory
    }

    /// 仅当预热会话正是在 `directory` 里、且用同一 `profile` spawn 的才取用；否则返回 nil 让调用方冷建。
    private func takePreparedTabIfMatches(directory: String, profile: TerminalProfile?) -> TerminalSession? {
        guard let preparedTab,
              preparedTabWarmDirectory == directory,
              preparedTabWarmProfile?.id == profile?.id else { return nil }
        self.preparedTab = nil
        preparedTabWarmDirectory = nil
        preparedTabWarmProfile = nil
        preparedTab.attentionReporter = attentionReporter
        preparedTab.adoptFromPrewarm()
        return preparedTab
    }

    private func makeTab(launchConfiguration: TerminalLaunchConfiguration = .localShell(), id: UUID = UUID()) -> TerminalSession {
        let tab = TerminalSession(sequence: nextSequence, launchConfiguration: launchConfiguration, id: id)
        tab.onRuntimeIdentityChanged = { [weak self] in self?.onRuntimePersistenceNeeded?() }
        tab.onRuntimeCreationChanged = { [weak self] in try self?.onRuntimeCreationPersistence?() }
        tab.onRuntimeOutputRendered = { [weak self] in self?.onRuntimeOutputRendered?() }
        tab.onNewLocalTerminal = { [weak self, weak tab] in
            _ = self?.newTab(startDirectory: tab?.launchConfiguration.localStartDirectory)
        }
        tab.onDismissRuntimeSessionReopened = { [weak self] in
            self?.dismissRuntimeSessionReopenedNotice()
        }
        tab.shouldSuppressRuntimeSessionReopenedNotice = { [weak self] in
            self?.runtimeSessionReopenedNoticeDismissed == true
        }
        tab.attentionReporter = attentionReporter
        tab.commandCompletionHandler = { [weak self] session, block in
            self?.observeCompletedCommand(block, in: session)
        }
        nextSequence += 1
        return tab
    }

    private func newTab(
        for context: TerminalExecutionContext,
        sshProfiles: [SSHConnectionProfile]
    ) throws -> TerminalSession {
        switch context.targetKind {
        case .local:
            if let directory = context.normalizedDirectory,
               TerminalWorkingDirectory.normalizedExistingDirectory(directory) == nil {
                throw TerminalContextExecutionError.directoryUnavailable(directory)
            }
            let profile = context.targetID.flatMap { profileStore?.profile(id: $0) }
            if context.targetID != nil, profile == nil {
                throw TerminalContextExecutionError.localProfileUnavailable(context.displayTarget)
            }
            return newTab(startDirectory: context.normalizedDirectory, profile: profile)
        case .ssh:
            guard let profile = sshProfiles.first(where: {
                context.targetID == $0.id
                    && context.targetFingerprint == TerminalExecutionContext.sshFingerprint($0)
            }) else {
                throw TerminalContextExecutionError.sshProfileUnavailable(context.displayTarget)
            }
            var executionProfile = profile
            executionProfile.remoteShellIntegrationEnabled = true
            return openSSH(profile: executionProfile)
        }
    }

    private func observeCompletedCommand(_ block: TerminalCommandBlock, in session: TerminalSession) {
        let context = block.executionContext ?? session.executionContext
        // 已拉黑的命令不再学习/记录（与 record.command 同源的归一化形式比对）。
        guard !blacklistedCommands.contains(LearnedCommandEligibility.normalizedCommand(block.command)) else { return }
        guard learnedCommandIndex.observe(block: block, context: context) != nil else { return }
        publishLearnedCommands()
    }

    private func publishLearnedCommands() {
        learnedCommands = learnedCommandIndex.records
        pendingLearnedCommandSaveWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.flushPendingLearnedCommandSave()
        }
        pendingLearnedCommandSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: workItem)
    }

    private func flushPendingLearnedCommandSave() {
        pendingLearnedCommandSaveWorkItem?.cancel()
        pendingLearnedCommandSaveWorkItem = nil
        LearnedCommandStore.saveAsync(learnedCommands)
    }

    private func schedulePrepareNextTab() {
        guard automaticallyStartProcesses, !TerminalRuntimeService.isEnabled else { return }
        guard preparedTab == nil, !isPreparingNextTab else { return }
        isPreparingNextTab = true

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.prepareNextTab()
        }
    }

    private func prepareNextTab() {
        defer { isPreparingNextTab = false }
        guard preparedTab == nil, !TerminalRuntimeService.isEnabled else { return }

        // 预热跟随默认 Profile：默认是 fish 就预热 fish、是系统默认就预热登录 shell，
        // 让「点 + / 快捷键开默认标签」这条最高频路径无论用哪种 shell 都能秒开。
        let warmProfile = profileStore?.defaultProfile.normalized
        // 把「此刻一个默认新标签会继承到的目录」烘焙进预热会话（含 Profile 自带 workingDirectory），
        // 令 warm shell 直接在该目录起。
        let warmDirectory = canonicalNewTabDirectory(
            resolvedNewLocalTabStartDirectory(explicitStartDirectory: nil, profile: warmProfile)
        )
        let profileForConfig = (warmProfile?.isSystemEquivalent ?? true) ? nil : warmProfile
        let tab = makeTab(launchConfiguration: .localShell(startDirectory: warmDirectory, profile: profileForConfig))
        tab.prewarm(preferences: preferences)
        preparedTab = tab
        preparedTabWarmDirectory = warmDirectory
        preparedTabWarmProfile = warmProfile
    }

    /// 当前选中标签的目录变化后，预热会话烘焙的目录可能已过期：丢弃并按新目录重排一个。
    /// 防抖，避免用户连续 cd 时反复 spawn shell。
    func refreshPrewarmIfStale() {
        guard automaticallyStartProcesses else { return }
        prewarmRearmWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let warmProfile = self.profileStore?.defaultProfile.normalized
            let desired = self.canonicalNewTabDirectory(
                self.resolvedNewLocalTabStartDirectory(explicitStartDirectory: nil, profile: warmProfile)
            )
            // 已有预热且目录、默认 Profile 都仍匹配：无需动作。
            if self.preparedTab != nil,
               self.preparedTabWarmDirectory == desired,
               self.preparedTabWarmProfile?.id == warmProfile?.id { return }
            // 目录或默认 Profile 过期：拆掉旧预热，重新按新目录 / Profile 预热。
            self.preparedTab?.terminate()
            self.preparedTab = nil
            self.preparedTabWarmDirectory = nil
            self.preparedTabWarmProfile = nil
            self.isPreparingNextTab = false
            self.schedulePrepareNextTab()
        }
        prewarmRearmWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: workItem)
    }

    private func notifySecretLibraryChanged() {
        NotificationCenter.default.post(name: .museTermSecretVaultDidChange, object: nil)
    }

    @discardableResult
    func upsertShortcut(_ shortcut: TerminalShortcut) -> Bool {
        do {
            let normalized = shortcut.normalized
            // Return the committed snapshot from the same transaction. A second
            // read could fail after persistence and incorrectly report failure.
            shortcuts = try TerminalShortcutStore.mutateStoredShortcuts { current in
                if let index = current.firstIndex(where: { $0.id == normalized.id }) {
                    current[index] = normalized
                } else {
                    current.append(normalized)
                }
            }
            shortcutPlaybackError = nil
            notifySecretLibraryChanged()
            return true
        } catch {
            shortcutPlaybackError = error.localizedDescription
            NSLog("MuseTerm shortcut save failed: %@", error.localizedDescription)
            return false
        }
    }

    private func trackQuickPaths(for tab: TerminalSession) {
        guard case .localShell = tab.launchConfiguration else { return }
        recordQuickPath(tab.currentDirectory, for: tab)
        quickPathCancellables[tab.id] = tab.$currentDirectory
            .dropFirst()
            .sink { [weak self, weak tab] directory in
                guard let self, let tab else { return }
                self.recordQuickPath(directory, for: tab)
                // 选中标签的目录变了 → 新标签的继承目录随之改变，按新目录重排预热会话。
                if tab.id == self.selectedID {
                    self.refreshPrewarmIfStale()
                }
            }
    }

    private func recordQuickPath(_ directory: String?, for tab: TerminalSession) {
        guard let path = TerminalWorkingDirectory.normalizedExistingDirectory(directory) else { return }
        // 已拉黑的路径不再自动记录，杜绝「删了又因为再次 cd 冒出来」。
        guard !blacklistedQuickPaths.contains(path) else { return }
        guard lastRecordedQuickPathByTab[tab.id] != path else { return }
        lastRecordedQuickPathByTab[tab.id] = path
        quickPathRecords = TerminalQuickPathStore.record(directory: path, in: quickPathRecords)
        scheduleQuickPathSave()
    }

    func removeQuickPath(_ path: String) {
        guard let normalizedPath = TerminalWorkingDirectory.normalizedExistingDirectory(path) ?? path.nonEmptyTrimmed else {
            return
        }
        quickPathRecords.removeAll { $0.path == normalizedPath }
        scheduleQuickPathSave()
    }

    func flushQuickPathRecordsForTests() {
        flushPendingQuickPathSave()
    }

    private func scheduleQuickPathSave() {
        pendingQuickPathSaveWorkItem?.cancel()
        let records = quickPathRecords
        let workItem = DispatchWorkItem {
            TerminalQuickPathStore.saveAsync(records)
        }
        pendingQuickPathSaveWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.75, execute: workItem)
    }

    private func flushPendingQuickPathSave() {
        pendingQuickPathSaveWorkItem?.cancel()
        pendingQuickPathSaveWorkItem = nil
        TerminalQuickPathStore.save(quickPathRecords)
    }
}

private extension String {
    var nonEmptyTrimmed: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
