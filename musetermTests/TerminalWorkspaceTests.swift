import XCTest
@testable import museterm

final class TerminalWorkspaceTests: XCTestCase {
    private final class RecordingTabCloseConfirmer: TerminalTabCloseConfirming {
        var shouldAllowClose = true
        private(set) var requestedTabTitles: [String] = []

        func shouldClose(tab: TerminalSession) -> Bool {
            requestedTabTitles.append(tab.tabTitle)
            return shouldAllowClose
        }
    }

    private final class ReentrantTabCloseConfirmer: TerminalTabCloseConfirming {
        var reenter: (() -> Void)?
        private(set) var requestedTabTitles: [String] = []
        private var didReenter = false

        func shouldClose(tab: TerminalSession) -> Bool {
            requestedTabTitles.append(tab.tabTitle)
            guard !didReenter else { return true }
            didReenter = true
            reenter?()
            return true
        }
    }

    func testWorkspaceCreatesAndSelectsTabs() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)

        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertNotEqual(firstTab.id, secondTab.id)
        XCTAssertEqual(workspace.selectedID, secondTab.id)
    }

    func testDetachTabRemovesFromTabsWithoutTerminating() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        XCTAssertEqual(workspace.tabs.count, 2)

        let detached = try XCTUnwrap(workspace.detachTab(secondTab))

        XCTAssertEqual(detached.id, secondTab.id)
        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertFalse(workspace.tabs.contains { $0.id == secondTab.id })
        // 分离后当前选中回落到剩余标签，而非清空。
        XCTAssertEqual(workspace.selectedID, firstTab.id)
    }

    func testDetachingOnlyTabSpawnsFreshTabToKeepMainWindowAlive() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let onlyTab = try XCTUnwrap(workspace.selectedTab)

        let detached = try XCTUnwrap(workspace.detachTab(onlyTab))

        XCTAssertEqual(detached.id, onlyTab.id)
        // 主窗口不能空着：应补一个全新的标签（非被分离的那个）。
        XCTAssertEqual(workspace.tabs.count, 1)
        let replacement = try XCTUnwrap(workspace.selectedTab)
        XCTAssertNotEqual(replacement.id, onlyTab.id)
    }

    func testReattachTabAddsSessionBackAndSelectsIt() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        let detached = try XCTUnwrap(workspace.detachTab(secondTab))
        XCTAssertEqual(workspace.selectedID, firstTab.id)

        XCTAssertTrue(workspace.reattachTab(detached))

        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertTrue(workspace.tabs.contains { $0.id == secondTab.id })
        XCTAssertEqual(workspace.selectedID, secondTab.id)
    }

    func testReattachTabAlreadyPresentIsIgnored() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertFalse(workspace.reattachTab(firstTab))
        XCTAssertEqual(workspace.tabs.count, 1)
    }

    func testBlacklistedQuickPathIsExcludedAndNotReAdded() throws {
        let dirA = try makeTemporaryDirectory()
        let dirB = try makeTemporaryDirectory()
        let storeDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: dirA)
            try? FileManager.default.removeItem(at: dirB)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let tab = try XCTUnwrap(workspace.selectedTab)
        // 交替 cd 使 dirA 累计 5 次访问 → 既是最近、也够常用阈值。
        for _ in 0..<5 {
            tab.currentDirectory = dirB.path
            tab.currentDirectory = dirA.path
        }
        XCTAssertTrue(workspace.recentQuickPaths.contains { $0.path == dirA.path })
        XCTAssertTrue(workspace.frequentQuickPaths(limit: 10).contains { $0.path == dirA.path })

        workspace.blacklistQuickPath(dirA.path)

        XCTAssertFalse(workspace.recentQuickPaths.contains { $0.path == dirA.path })
        XCTAssertFalse(workspace.frequentQuickPaths(limit: 10).contains { $0.path == dirA.path })
        XCTAssertTrue(workspace.blacklistedQuickPaths.contains(dirA.path))
        XCTAssertTrue(TerminalQuickPathBlacklistStore.load().contains(dirA.path))

        // 拉黑后再次 cd 到 dirA，也不该把它加回最近列表。
        tab.currentDirectory = dirB.path
        tab.currentDirectory = dirA.path
        XCTAssertFalse(workspace.recentQuickPaths.contains { $0.path == dirA.path })
    }

    func testQuickPathBlacklistStoreRoundTrips() throws {
        let storeDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: storeDirectory) }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        XCTAssertTrue(TerminalQuickPathBlacklistStore.load().isEmpty)
        TerminalQuickPathBlacklistStore.save(["/tmp/alpha", "/tmp/beta"])
        XCTAssertEqual(TerminalQuickPathBlacklistStore.load(), ["/tmp/alpha", "/tmp/beta"])
    }

    func testLearnedCommandBlacklistStoreRoundTrips() throws {
        let storeDirectory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: storeDirectory) }
        let previous = LearnedCommandStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = LearnedCommandStore._setTestDirectoryOverride(previous) }

        XCTAssertTrue(LearnedCommandBlacklistStore.load().isEmpty)
        LearnedCommandBlacklistStore.save(["git status", "ls -la"])
        XCTAssertEqual(LearnedCommandBlacklistStore.load(), ["git status", "ls -la"])
    }

    func testNewLocalTabInheritsSelectedLocalTabDirectory() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        firstTab.currentDirectory = directory.path

        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertEqual(secondTab.currentDirectory, directory.path)
        XCTAssertEqual(secondTab.launchConfiguration.localStartDirectory, directory.path)
    }

    func testNewLocalTabDoesNotInheritSelectedSSHTabDirectory() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.openSSH(profile: SSHConnectionProfile(host: "example.com"))
        let sshTab = try XCTUnwrap(workspace.selectedTab)
        sshTab.currentDirectory = directory.path

        workspace.newTab()
        let localTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertNil(localTab.currentDirectory)
        XCTAssertNil(localTab.launchConfiguration.localStartDirectory)
    }

    func testExplicitNewLocalTabDirectoryOverridesSelectedTabDirectory() throws {
        let selectedDirectory = try makeTemporaryDirectory()
        let explicitDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: selectedDirectory)
            try? FileManager.default.removeItem(at: explicitDirectory)
        }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        firstTab.currentDirectory = selectedDirectory.path

        workspace.newTab(startDirectory: explicitDirectory.path)
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertEqual(secondTab.currentDirectory, explicitDirectory.path)
        XCTAssertEqual(secondTab.launchConfiguration.localStartDirectory, explicitDirectory.path)
    }

    func testWorkspaceTracksRecentLocalQuickPaths() throws {
        let firstDirectory = try makeTemporaryDirectory()
        let secondDirectory = try makeTemporaryDirectory()
        let storeDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let tab = try XCTUnwrap(workspace.selectedTab)

        tab.currentDirectory = firstDirectory.path
        tab.currentDirectory = firstDirectory.path
        tab.currentDirectory = secondDirectory.path

        XCTAssertEqual(Set(workspace.recentQuickPaths.map(\.path)), Set([firstDirectory.path, secondDirectory.path]))
        XCTAssertTrue(workspace.frequentQuickPaths(limit: 3).isEmpty)
        XCTAssertEqual(workspace.quickPathRecords.first { $0.path == firstDirectory.path }?.visitCount, 1)
        workspace.flushQuickPathRecordsForTests()
        XCTAssertEqual(Set(TerminalQuickPathStore.load().map(\.path)), Set([firstDirectory.path, secondDirectory.path]))
    }

    func testWorkspaceDoesNotTrackSSHQuickPaths() throws {
        let directory = try makeTemporaryDirectory()
        let storeDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.openSSH(profile: SSHConnectionProfile(host: "example.com"))
        let sshTab = try XCTUnwrap(workspace.selectedTab)

        sshTab.currentDirectory = directory.path

        XCTAssertTrue(workspace.quickPathRecords.isEmpty)
        XCTAssertTrue(TerminalQuickPathStore.load().isEmpty)
    }

    func testOpenQuickPathCreatesLocalTabAtDirectory() throws {
        let directory = try makeTemporaryDirectory()
        let storeDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.openQuickPath(directory.path)
        let tab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertEqual(tab.currentDirectory, directory.path)
        XCTAssertEqual(tab.launchConfiguration.localStartDirectory, directory.path)
        XCTAssertEqual(workspace.quickPathRecords.first?.path, directory.path)
    }

    func testManualQuickPathAddPersistsDirectory() throws {
        let directory = try makeTemporaryDirectory()
        let storeDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: storeDirectory)
        }
        let previous = TerminalQuickPathStore._setTestDirectoryOverride(storeDirectory)
        defer { _ = TerminalQuickPathStore._setTestDirectoryOverride(previous) }

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let record = try XCTUnwrap(workspace.addQuickPath(directory.path))

        XCTAssertEqual(record.path, directory.path)
        XCTAssertEqual(record.visitCount, 1)
        XCTAssertTrue(workspace.frequentQuickPaths(limit: 3).isEmpty)
        XCTAssertEqual(TerminalQuickPathStore.load().map(\.path), [directory.path])

        let updated = try XCTUnwrap(workspace.addQuickPath(directory.path))
        XCTAssertEqual(updated.visitCount, 2)
    }

    func testQuickPathDisplayNameUsesDeepestDirectoryName() {
        let record = TerminalQuickPathRecord(
            path: "/Users/rocky/Downloads/client-project/reports/",
            lastVisitedAt: Date(timeIntervalSince1970: 10),
            visitCount: 1
        )

        XCTAssertEqual(record.displayName, "reports")
    }

    func testQuickPathDisplayNameAddsContextForGenericLeafDirectory() {
        let record = TerminalQuickPathRecord(
            path: "/Users/rocky/Downloads",
            lastVisitedAt: Date(timeIntervalSince1970: 10),
            visitCount: 1
        )

        XCTAssertEqual(record.displayName, "rocky / Downloads")
    }

    func testQuickPathStoreSortsFrequentPathsByVisitsThenRecency() throws {
        let firstDirectory = try makeTemporaryDirectory()
        let secondDirectory = try makeTemporaryDirectory()
        let thirdDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
            try? FileManager.default.removeItem(at: thirdDirectory)
        }

        let records = [
            TerminalQuickPathRecord(path: firstDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 10), visitCount: 5),
            TerminalQuickPathRecord(path: secondDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 30), visitCount: 6),
            TerminalQuickPathRecord(path: thirdDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 20), visitCount: 6)
        ]

        XCTAssertEqual(
            TerminalQuickPathStore.frequent(records, limit: 3).map(\.path),
            [secondDirectory.path, thirdDirectory.path, firstDirectory.path]
        )
        XCTAssertEqual(
            TerminalQuickPathStore.recent(records, limit: 2).map(\.path),
            [secondDirectory.path, thirdDirectory.path]
        )
    }

    func testQuickPathStoreRequiresFiveVisitsForFrequentPaths() throws {
        let firstDirectory = try makeTemporaryDirectory()
        let secondDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
        }

        let records = [
            TerminalQuickPathRecord(path: firstDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 10), visitCount: 4),
            TerminalQuickPathRecord(path: secondDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 20), visitCount: 5)
        ]

        XCTAssertEqual(
            TerminalQuickPathStore.frequent(records, limit: 3).map(\.path),
            [secondDirectory.path]
        )
    }

    func testQuickPathStoreExcludesRecentPathsFromFrequentPaths() throws {
        let firstDirectory = try makeTemporaryDirectory()
        let secondDirectory = try makeTemporaryDirectory()
        let thirdDirectory = try makeTemporaryDirectory()
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
            try? FileManager.default.removeItem(at: thirdDirectory)
        }

        let records = [
            TerminalQuickPathRecord(path: firstDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 30), visitCount: 9),
            TerminalQuickPathRecord(path: secondDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 20), visitCount: 8),
            TerminalQuickPathRecord(path: thirdDirectory.path, lastVisitedAt: Date(timeIntervalSince1970: 10), visitCount: 7)
        ]

        XCTAssertEqual(
            TerminalQuickPathStore.frequent(records, limit: 3, excludingPaths: [firstDirectory.path]).map(\.path),
            [secondDirectory.path, thirdDirectory.path]
        )
    }

    func testShortcutNewTabDeduplicatesDoubleDispatch() {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)

        workspace.newTabFromShortcut(eventTimestamp: 100)
        workspace.newTabFromShortcut(eventTimestamp: 100)

        XCTAssertEqual(workspace.tabs.count, 2)

        workspace.newTabFromShortcut(eventTimestamp: 101)
        XCTAssertEqual(workspace.tabs.count, 3)
    }

    func testShortcutCloseTabDeduplicatesDoubleDispatch() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        workspace.closeSelectedTabFromShortcut(eventTimestamp: 200)
        workspace.closeSelectedTabFromShortcut(eventTimestamp: 200)

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    func testShortcutCloseTabDeduplicatesCancelledCloseAttempt() throws {
        let confirmer = RecordingTabCloseConfirmer()
        confirmer.shouldAllowClose = false
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        workspace.newTab()
        let selectedTab = try XCTUnwrap(workspace.selectedTab)

        workspace.closeSelectedTabFromShortcut(eventTimestamp: 200)
        workspace.closeSelectedTabFromShortcut(eventTimestamp: 200)

        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedID, selectedTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)

        confirmer.shouldAllowClose = true
        workspace.closeSelectedTabFromShortcut(eventTimestamp: 201)

        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 2)
    }

    func testShortcutCloseTabIgnoresReentrantCloseDuringConfirmation() throws {
        let confirmer = ReentrantTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        confirmer.reenter = { [weak workspace] in
            _ = workspace?.closeSelectedTabFromShortcut(eventTimestamp: 301)
        }
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        workspace.closeSelectedTabFromShortcut(eventTimestamp: 300)

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles, [secondTab.tabTitle])
    }

    func testCloseSelectedTabIgnoresDirectReentrantCloseDuringConfirmation() throws {
        let confirmer = ReentrantTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        confirmer.reenter = { [weak workspace] in
            _ = workspace?.closeSelectedTab()
        }
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)
        workspace.select(secondTab)

        workspace.closeSelectedTab()

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles, [secondTab.tabTitle])
    }

    func testCloseSelectedTabRemovesOnlyCurrentTab() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)

        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)

        workspace.select(secondTab)
        workspace.closeSelectedTab()

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id, thirdTab.id])
        XCTAssertEqual(workspace.selectedID, thirdTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    func testCloseSelectedTabCanBeCancelledByConfirmer() throws {
        let confirmer = RecordingTabCloseConfirmer()
        confirmer.shouldAllowClose = false
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        workspace.newTab()
        let selectedTab = try XCTUnwrap(workspace.selectedTab)

        workspace.closeSelectedTab()

        XCTAssertEqual(workspace.tabs.count, 2)
        XCTAssertEqual(workspace.selectedID, selectedTab.id)
        XCTAssertEqual(confirmer.requestedTabTitles.count, 1)
    }

    func testCloseCanExplicitlySkipConfirmation() throws {
        let confirmer = RecordingTabCloseConfirmer()
        confirmer.shouldAllowClose = false
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        let firstTab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        XCTAssertTrue(workspace.close(secondTab, skipConfirmation: true))

        XCTAssertEqual(workspace.tabs.map(\.id), [firstTab.id])
        XCTAssertEqual(confirmer.requestedTabTitles, [])
    }

    func testClosingLastTabEmptiesWorkspaceAndNotifiesHost() throws {
        let confirmer = RecordingTabCloseConfirmer()
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        var allTabsClosedCount = 0
        workspace.onAllTabsClosed = { allTabsClosedCount += 1 }
        XCTAssertNotNil(workspace.selectedTab)

        XCTAssertTrue(workspace.closeSelectedTab())

        XCTAssertTrue(workspace.tabs.isEmpty)
        XCTAssertNil(workspace.selectedTab)
        XCTAssertNil(workspace.selectedID)
        XCTAssertEqual(allTabsClosedCount, 1)
    }

    func testCancelledLastTabCloseDoesNotNotifyHost() throws {
        let confirmer = RecordingTabCloseConfirmer()
        confirmer.shouldAllowClose = false
        let workspace = TerminalWorkspace(
            automaticallyStartProcesses: false,
            tabCloseConfirmer: confirmer
        )
        var allTabsClosedCount = 0
        workspace.onAllTabsClosed = { allTabsClosedCount += 1 }

        XCTAssertFalse(workspace.closeSelectedTab())

        XCTAssertEqual(workspace.tabs.count, 1)
        XCTAssertEqual(allTabsClosedCount, 0)
    }

    func testCycleFollowsProjectRowsAfterCreatingTabBeforeRecoveredGroup() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let first = try XCTUnwrap(workspace.selectedTab)
        let normal = try XCTUnwrap(workspace.projectLayout.selectedProjectID)
        _ = try workspace.createProject(name: "Recovered")
        let recovered = try XCTUnwrap(workspace.selectedTab)
        workspace.selectProject(normal)
        workspace.newTab()
        let added = try XCTUnwrap(workspace.selectedTab)
        workspace.select(first)
        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, added.id)
        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, recovered.id)
        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, first.id)
        workspace.selectPreviousTab()
        XCTAssertEqual(workspace.selectedID, recovered.id)
        workspace.collapsedProjectIDs.insert(normal)
        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, recovered.id)
    }

    func testCycleTreatsSplitAsOneRowAndSkipsHiddenTerminals() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let first = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let hidden = try XCTUnwrap(workspace.selectedTab)
        hidden.runtimeRestoreHidden = true
        workspace.newTab()
        let last = try XCTUnwrap(workspace.selectedTab)
        let pane = try workspace.splitTerminal(first.id, axis: .horizontal)
        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, last.id)
        workspace.selectPreviousTab()
        XCTAssertEqual(workspace.selectedID, pane.id)
    }

    func testWorkspaceCyclesTabsWithKeyboardActions() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let firstTab = try XCTUnwrap(workspace.selectedTab)

        workspace.newTab()
        let secondTab = try XCTUnwrap(workspace.selectedTab)

        workspace.newTab()
        let thirdTab = try XCTUnwrap(workspace.selectedTab)

        workspace.selectNextTab()
        XCTAssertEqual(workspace.selectedID, firstTab.id)

        workspace.selectPreviousTab()
        XCTAssertEqual(workspace.selectedID, thirdTab.id)

        workspace.selectTab(at: 1)
        XCTAssertEqual(workspace.selectedID, secondTab.id)

        workspace.selectTab(at: 99)
        XCTAssertEqual(workspace.selectedID, secondTab.id)
    }

    func testTabTitleHidesLocalUserHostTitle() {
        let tab = TerminalSession(sequence: 1)
        tab.title = "\(NSUserName())@\(ProcessInfo.processInfo.hostName):~"
        tab.currentDirectory = FileManager.default.homeDirectoryForCurrentUser.path

        XCTAssertNotEqual(tab.tabTitle, tab.title)
        XCTAssertEqual(tab.tabTitle, FileManager.default.homeDirectoryForCurrentUser.lastPathComponent)
        XCTAssertNil(tab.tabSubtitle)

        tab.currentDirectory = "file:///tmp/muchtoken"
        XCTAssertEqual(tab.tabTitle, "muchtoken")
        XCTAssertNil(tab.tabSubtitle)
    }

    func testTabTitleKeepsRemoteUserHostTitle() {
        let tab = TerminalSession(sequence: 1)
        tab.title = "deploy@production-box:/srv/app"
        tab.currentDirectory = "/srv/app"

        XCTAssertEqual(tab.tabTitle, "deploy@production-box")
        XCTAssertEqual(tab.tabSubtitle, "app")
    }

    func testTerminalShortcutRecorderProtectsEchoOffInput() throws {
        let started = Date(timeIntervalSince1970: 100)
        let recorder = TerminalShortcutRecorder(startedAt: started)

        recorder.record(data: Array("ls\n".utf8), echoEnabled: true, now: started.addingTimeInterval(0.2))
        recorder.record(data: Array("secret\n".utf8), echoEnabled: false, now: started.addingTimeInterval(0.5))

        let shortcut = try XCTUnwrap(recorder.finish(title: "Deploy", finishedAt: started.addingTimeInterval(1)))
        XCTAssertEqual(shortcut.events.count, 2)
        XCTAssertFalse(shortcut.events[0].requiresEchoOff)
        XCTAssertTrue(shortcut.events[1].requiresEchoOff)
        XCTAssertTrue(shortcut.hasProtectedInput)
        XCTAssertEqual(shortcut.events[1].bytes, [])
        XCTAssertEqual(shortcut.events[1].transientProtectedBytes, Array("secret\n".utf8))
    }

    private func makeTemporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-workspace-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func testTerminalShortcutRecorderCoalescesInputUntilNewline() throws {
        let started = Date(timeIntervalSince1970: 200)
        let recorder = TerminalShortcutRecorder(startedAt: started)

        recorder.record(data: Array("g".utf8), echoEnabled: true, now: started.addingTimeInterval(0.1))
        recorder.record(data: Array("it ".utf8), echoEnabled: true, now: started.addingTimeInterval(0.2))
        recorder.record(data: Array("status\npwd\n".utf8), echoEnabled: true, now: started.addingTimeInterval(0.3))

        let shortcut = try XCTUnwrap(recorder.finish(title: "Shell", finishedAt: started.addingTimeInterval(1)))
        XCTAssertEqual(shortcut.events.count, 2)
        XCTAssertEqual(shortcut.events.map(\.requiresEchoOff), [false, false])
        XCTAssertEqual(String(bytes: shortcut.events[0].bytes, encoding: .utf8), "git status\n")
        XCTAssertEqual(String(bytes: shortcut.events[1].bytes, encoding: .utf8), "pwd\n")
    }

    func testTerminalShortcutJSONUsesEscapedTextAndStringBytes() throws {
        let event = TerminalShortcutEvent(delayMilliseconds: 25, bytes: Array("ls -la\n".utf8))
        let data = try JSONEncoder().encode(event)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(object["text"] as? String, "ls -la\\n")
        XCTAssertEqual(object["bytes"] as? String, "ls -la\\n")

        let decoded = try JSONDecoder().decode(TerminalShortcutEvent.self, from: data)
        XCTAssertEqual(decoded.bytes, Array("ls -la\n".utf8))
    }

    func testShortcutDraftBuildsEventsAndAppendsReturn() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let shortcut = try TerminalShortcutDraft.make(
            title: " Deploy ",
            steps: [
                TerminalShortcutStep(text: "git status", delayMilliseconds: 500, sendReturn: nil),
                TerminalShortcutStep(text: "pwd", delayMilliseconds: 200, sendReturn: false)
            ],
            replacing: nil,
            existingTitles: [],
            requiresUserAuthentication: nil,
            allowsAutomationPlayback: nil,
            now: now
        )

        XCTAssertEqual(shortcut.title, "Deploy")
        XCTAssertEqual(shortcut.events.count, 2)
        XCTAssertEqual(shortcut.events.map(\.delayMilliseconds), [0, 200])
        XCTAssertEqual(String(bytes: shortcut.events[0].bytes, encoding: .utf8), "git status\r")
        XCTAssertEqual(String(bytes: shortcut.events[1].bytes, encoding: .utf8), "pwd")
        XCTAssertFalse(shortcut.hasProtectedInput)
        XCTAssertFalse(shortcut.requiresUserAuthentication)
        XCTAssertTrue(shortcut.allowsAutomationPlayback)
        XCTAssertEqual(shortcut.durationMilliseconds, 200)
    }

    func testShortcutDraftRejectsDuplicateTitleAndKeepsFlagsWhenReplacing() throws {
        let original = shortcutFixture(title: "Deploy", protected: false)

        XCTAssertThrowsError(
            try TerminalShortcutDraft.make(
                title: "deploy",
                steps: [TerminalShortcutStep(text: "pwd", delayMilliseconds: nil, sendReturn: nil)],
                replacing: nil,
                existingTitles: ["Deploy"],
                requiresUserAuthentication: nil,
                allowsAutomationPlayback: nil
            )
        ) { error in
            XCTAssertEqual(error as? TerminalShortcutDraftError, .duplicateTitle("deploy"))
        }

        let replaced = try TerminalShortcutDraft.make(
            title: "Ship",
            steps: [TerminalShortcutStep(text: "git push", delayMilliseconds: nil, sendReturn: true)],
            replacing: original,
            existingTitles: [],
            requiresUserAuthentication: nil,
            allowsAutomationPlayback: nil
        )
        XCTAssertEqual(replaced.id, original.id)
        XCTAssertEqual(replaced.createdAt, original.createdAt)
        XCTAssertTrue(replaced.requiresUserAuthentication)
        XCTAssertFalse(replaced.allowsAutomationPlayback)
    }

    func testShortcutDraftRefusesProtectedTargetAndOutOfRangeInput() throws {
        let protected = shortcutFixture(title: "Password", protected: true)
        XCTAssertThrowsError(
            try TerminalShortcutDraft.make(
                title: "Password",
                steps: [TerminalShortcutStep(text: "x", delayMilliseconds: nil, sendReturn: nil)],
                replacing: protected,
                existingTitles: [],
                requiresUserAuthentication: nil,
                allowsAutomationPlayback: nil
            )
        ) { error in
            XCTAssertEqual(error as? TerminalShortcutDraftError, .protectedTarget("Password"))
        }

        XCTAssertThrowsError(
            try TerminalShortcutDraft.make(
                title: "Wait",
                steps: [TerminalShortcutStep(text: "x", delayMilliseconds: 300_001, sendReturn: nil)],
                replacing: nil,
                existingTitles: [],
                requiresUserAuthentication: nil,
                allowsAutomationPlayback: nil
            )
        ) { error in
            XCTAssertEqual(error as? TerminalShortcutDraftError, .delayOutOfRange(300_000))
        }

        XCTAssertThrowsError(
            try TerminalShortcutDraft.make(
                title: "Empty",
                steps: [],
                replacing: nil,
                existingTitles: [],
                requiresUserAuthentication: nil,
                allowsAutomationPlayback: nil
            )
        ) { error in
            XCTAssertEqual(error as? TerminalShortcutDraftError, .noSteps)
        }

        let oversized = String(repeating: "a", count: TerminalShortcutDraft.maxStepBytes + 1)
        XCTAssertThrowsError(
            try TerminalShortcutDraft.make(
                title: "Big",
                steps: [TerminalShortcutStep(text: oversized, delayMilliseconds: nil, sendReturn: false)],
                replacing: nil,
                existingTitles: [],
                requiresUserAuthentication: nil,
                allowsAutomationPlayback: nil
            )
        ) { error in
            XCTAssertEqual(error as? TerminalShortcutDraftError, .stepTooLarge(TerminalShortcutDraft.maxStepBytes))
        }
    }

    private func shortcutFixture(title: String, protected: Bool) -> TerminalShortcut {
        TerminalShortcut(
            id: UUID(),
            title: title,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20),
            durationMilliseconds: 100,
            events: [
                TerminalShortcutEvent(
                    delayMilliseconds: 0,
                    bytes: protected ? [] : Array("echo\n".utf8),
                    requiresEchoOff: protected,
                    protectedBytesReference: protected ? "secret" : nil
                )
            ],
            hasProtectedInput: protected,
            requiresUserAuthentication: true,
            allowsAutomationPlayback: false
        )
    }

    func testTerminalShortcutPlaybackNormalizesLineFeedToCarriageReturn() {
        let bytes = Array("ssh host\npwd\r\nwhoami\r".utf8)
        let normalized = TerminalShortcutEvent.terminalPlaybackBytes(from: bytes)

        XCTAssertEqual(
            TerminalShortcutTextCodec.escapedText(from: normalized),
            "ssh host\\rpwd\\rwhoami\\r"
        )
    }

    func testTerminalShortcutDecodesLegacyNumericBytes() throws {
        let id = UUID()
        let json = """
        {
          "id": "\(id.uuidString)",
          "delayMilliseconds": 0,
          "bytes": [108, 115, 10],
          "requiresEchoOff": false
        }
        """

        let decoded = try JSONDecoder().decode(TerminalShortcutEvent.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.bytes, Array("ls\n".utf8))
    }

    @MainActor
    func testTerminalShortcutStorePersistsProtectedInputInVault() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-shortcut-test-\(UUID().uuidString)", isDirectory: true)
        let previous = TerminalShortcutStore._setTestDirectoryOverride(directory)
        defer {
            _ = TerminalShortcutStore._setTestDirectoryOverride(previous)
            try? FileManager.default.removeItem(at: directory)
        }

        let shortcut = TerminalShortcut(
            id: UUID(),
            title: "Password",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            durationMilliseconds: 100,
            events: [
                TerminalShortcutEvent(
                    delayMilliseconds: 0,
                    bytes: [],
                    requiresEchoOff: true,
                    transientProtectedBytes: Array("secret\n".utf8)
                )
            ],
            hasProtectedInput: true
        )

        TerminalShortcutStore.save([shortcut])
        let loaded = try XCTUnwrap(TerminalShortcutStore.load().first)
        var cache: [String: [UInt8]] = [:]

        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("vault.key").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("vault.json").path))
        XCTAssertEqual(loaded.events.first?.resolvedBytes(cache: &cache), Array("secret\n".utf8))
    }

    @MainActor
    func testTerminalShortcutStoreListsNamedProtectedInputs() throws {
        let eventID = UUID()
        let shortcutID = UUID()
        let shortcut = TerminalShortcut(
            id: shortcutID,
            title: "Deploy",
            createdAt: Date(timeIntervalSince1970: 1),
            updatedAt: Date(timeIntervalSince1970: 2),
            durationMilliseconds: 100,
            events: [
                TerminalShortcutEvent(
                    id: eventID,
                    delayMilliseconds: 0,
                    bytes: [],
                    requiresEchoOff: true,
                    protectedBytesReference: "prod-password"
                )
            ],
            hasProtectedInput: true
        )

        let input = try XCTUnwrap(TerminalShortcutStore.protectedInputs(in: [shortcut]).first)

        XCTAssertEqual(input.shortcutID, shortcutID)
        XCTAssertEqual(input.shortcutTitle, "Deploy")
        XCTAssertEqual(input.eventID, eventID)
        XCTAssertEqual(input.eventIndex, 0)
        XCTAssertEqual(input.account, "prod-password")
        XCTAssertFalse(input.usesDefaultAccount)
    }

    @MainActor
    func testTerminalShortcutStoreUpdatesNamedProtectedInput() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-shortcut-password-test-\(UUID().uuidString)", isDirectory: true)
        let previous = TerminalShortcutStore._setTestDirectoryOverride(directory)
        defer {
            _ = TerminalShortcutStore._setTestDirectoryOverride(previous)
            try? FileManager.default.removeItem(at: directory)
        }

        let account = "deploy-password-\(UUID().uuidString)"
        XCTAssertFalse(TerminalShortcutStore.protectedInputHasValue(account: account))

        XCTAssertTrue(TerminalShortcutStore.saveProtectedInput("secret", account: account, appendingReturn: true))
        XCTAssertTrue(TerminalShortcutStore.protectedInputHasValue(account: account))

        let event = TerminalShortcutEvent(
            delayMilliseconds: 0,
            bytes: [],
            requiresEchoOff: true,
            protectedBytesReference: account,
            appendedReturn: true
        )
        var cache: [String: [UInt8]] = [:]
        XCTAssertEqual(event.resolvedBytes(cache: &cache), Array("secret".utf8) + [0x0D])

        TerminalShortcutStore.deleteProtectedInput(account: account)
        XCTAssertFalse(TerminalShortcutStore.protectedInputHasValue(account: account))
    }

    @MainActor
    func testAutomationPlaybookValidatesVariablesAndRendersCommands() throws {
        let playbook = TerminalAutomationPlaybook(
            title: "Disk check",
            variables: ["threshold": "80"],
            steps: [TerminalAutomationPlaybookStep(
                name: "Check disk",
                command: "df -h | awk '{print $5}' | grep -E '\\(8[0-9]|9[0-9]|100\\)%'",
                delayMilliseconds: 250
            )]
        )

        XCTAssertNoThrow(try playbook.validate())
        XCTAssertEqual(
            playbook.renderedCommand("echo {{ threshold }}"),
            "echo 80"
        )
        let shortcut = try playbook.terminalShortcut()
        XCTAssertEqual(shortcut.events.count, 1)
        XCTAssertEqual(shortcut.events[0].delayMilliseconds, 0)
        XCTAssertEqual(shortcut.events[0].bytes.last, 0x0D)
    }

    @MainActor
    func testAutomationPlaybookRejectsInvalidVariableName() {
        let playbook = TerminalAutomationPlaybook(
            title: "Invalid",
            variables: ["bad-name": "value"],
            steps: [TerminalAutomationPlaybookStep(command: "echo ok")]
        )

        XCTAssertThrowsError(try playbook.validate()) { error in
            XCTAssertEqual(error as? TerminalAutomationPlaybookError, .invalidVariable("bad-name"))
        }
    }

    @MainActor
    func testAutomationPlaybookAnsibleExportAndImportRoundTrip() throws {
        let original = TerminalAutomationPlaybook(
            title: "Deploy check",
            summary: "Verify the service",
            targets: [.selectedTab, .sshProfileName("staging")],
            variables: ["service": "api"],
            steps: [
                TerminalAutomationPlaybookStep(
                    name: "Status",
                    command: "systemctl status {{service}}",
                    delayMilliseconds: 120,
                    continueOnError: true
                )
            ]
        )
        let yaml = try TerminalAutomationPlaybookAnsibleCodec.exportYAML(original)
        let imported = try TerminalAutomationPlaybookAnsibleCodec.importYAML(yaml)
        XCTAssertEqual(imported.title, original.title)
        XCTAssertEqual(imported.variables, original.variables)
        XCTAssertEqual(imported.targets, original.targets)
        XCTAssertEqual(imported.steps.map(\.command), original.steps.map(\.command))
        XCTAssertEqual(imported.steps.first?.continueOnError, true)
        XCTAssertEqual(imported.steps.first?.delayMilliseconds, 120)
    }

    @MainActor
    func testAutomationPlaybookRequiresConfirmationForMutatingAndProductionTargets() throws {
        let productionProfile = SSHConnectionProfile(
            name: "Production",
            host: "production.example.com",
            environment: .production
        )
        let readOnlyPlaybook = TerminalAutomationPlaybook(
            title: "Production read-only check",
            targets: [.sshProfile(productionProfile.id)],
            steps: [TerminalAutomationPlaybookStep(command: "pwd")]
        )
        let readOnlyReport = TerminalAutomationPlaybookRunner.test(
            readOnlyPlaybook,
            sshProfiles: [productionProfile]
        )
        XCTAssertTrue(TerminalAutomationPlaybookRunner.requiresConfirmation(
            readOnlyPlaybook,
            report: readOnlyReport,
            sshProfiles: [productionProfile],
            selectedTabEnvironment: .local
        ))

        let mutatingPlaybook = TerminalAutomationPlaybook(
            title: "Mutating check",
            targets: [.selectedTab],
            steps: [TerminalAutomationPlaybookStep(command: "mkdir -p /tmp/museterm")]
        )
        let mutatingReport = TerminalAutomationPlaybookRunner.test(
            mutatingPlaybook,
            sshProfiles: []
        )
        XCTAssertTrue(TerminalAutomationPlaybookRunner.requiresConfirmation(
            mutatingPlaybook,
            report: mutatingReport,
            sshProfiles: [],
            selectedTabEnvironment: .development
        ))

        let safeReport = TerminalAutomationPlaybookRunner.test(
            TerminalAutomationPlaybook(
                title: "Safe check",
                targets: [.selectedTab],
                steps: [TerminalAutomationPlaybookStep(command: "pwd")]
            ),
            sshProfiles: []
        )
        XCTAssertFalse(TerminalAutomationPlaybookRunner.requiresConfirmation(
            TerminalAutomationPlaybook(
                title: "Safe check",
                targets: [.selectedTab],
                steps: [TerminalAutomationPlaybookStep(command: "pwd")]
            ),
            report: safeReport,
            sshProfiles: [],
            selectedTabEnvironment: .development
        ))
    }

    @MainActor
    func testAutomationPlaybookRequiresConfirmationForCommandSequences() {
        let playbook = TerminalAutomationPlaybook(
            title: "Read then mutate",
            targets: [.selectedTab],
            steps: [TerminalAutomationPlaybookStep(command: "pwd; touch /tmp/issue118-marker")]
        )
        let report = TerminalAutomationPlaybookRunner.test(playbook, sshProfiles: [])

        XCTAssertEqual(report.risks.first?.level, .unknown)
        XCTAssertTrue(report.risks.first?.reasons.contains(.multiCommandSequence) == true)
        XCTAssertTrue(TerminalAutomationPlaybookRunner.requiresConfirmation(
            playbook,
            report: report,
            sshProfiles: [],
            selectedTabEnvironment: .development
        ))
    }

    @MainActor
    func testAutomationPlaybookDoesNotFallbackMissingAnsibleTargetToSelectedTab() throws {
        let yaml = """
        - name: Production check
          hosts:
            - production
          tasks:
            - name: Status
              ansible.builtin.shell: pwd
        """

        let imported = try TerminalAutomationPlaybookAnsibleCodec.importYAML(yaml)
        XCTAssertEqual(imported.targets, [.sshProfileName("production")])

        let report = TerminalAutomationPlaybookRunner.test(imported, sshProfiles: [])
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.errors.contains(L10n.string("automation.playbook.test.missing_profile")))
    }

    @MainActor
    func testAutomationPlaybookRejectsAmbiguousAnsibleTarget() throws {
        let yaml = """
        - name: Staging check
          hosts:
            - staging.example.com
          tasks:
            - name: Status
              ansible.builtin.shell: pwd
        """
        let imported = try TerminalAutomationPlaybookAnsibleCodec.importYAML(yaml)
        let first = SSHConnectionProfile(name: "staging-a", host: "staging.example.com")
        let second = SSHConnectionProfile(name: "staging-b", host: "staging.example.com")

        let report = TerminalAutomationPlaybookRunner.test(imported, sshProfiles: [first, second])
        XCTAssertFalse(report.isValid)
        XCTAssertTrue(report.errors.contains(L10n.string("automation.playbook.test.missing_profile")))
    }

    @MainActor
    func testAutomationPlaybookStorePersistsInIsolatedDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-playbook-test-\(UUID().uuidString)", isDirectory: true)
        let previous = TerminalAutomationPlaybookStore._setTestDirectoryOverride(directory)
        defer {
            _ = TerminalAutomationPlaybookStore._setTestDirectoryOverride(previous)
            try? FileManager.default.removeItem(at: directory)
        }

        let playbook = TerminalAutomationPlaybook(
            title: "Persisted",
            steps: [TerminalAutomationPlaybookStep(command: "pwd")]
        )
        let saved = try TerminalAutomationPlaybookStore.upsert(playbook)
        XCTAssertEqual(saved.first?.title, "Persisted")
        XCTAssertEqual(TerminalAutomationPlaybookStore.load().first?.steps.first?.command, "pwd")
        XCTAssertEqual(try Data(contentsOf: TerminalAutomationPlaybookStore.fileURL).isEmpty, false)
    }
}
