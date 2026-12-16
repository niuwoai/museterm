import Combine
import XCTest
@testable import museterm

@MainActor
final class TerminalSessionEventTests: XCTestCase {
    func testReplayIsBoundedAndPaginatedForIndependentReaders() throws {
        let store = TerminalSessionEventStore(capacity: 3)
        let start = store.cursor
        for _ in 0..<3 { store.publish(tabID: UUID(), kind: .registered) }
        let first = try store.read(after: start, limit: 2)
        XCTAssertEqual(first.events.map(\.cursor.sequence), [1, 2])
        XCTAssertTrue(first.hasMore)
        XCTAssertEqual(try store.read(after: first.nextCursor).events.map(\.cursor.sequence), [3])
        XCTAssertEqual(try store.read(after: start).events.count, 3)
        store.publish(tabID: UUID(), kind: .closed)
        XCTAssertEqual(store.events.count, 3)
        XCTAssertThrowsError(try store.read(after: start)) { XCTAssertEqual($0 as? TerminalEventReadError, .cursorExpired) }
        XCTAssertEqual(try store.read(after: TerminalEventCursor(appEpoch: store.appEpoch, sequence: 1)).events.count, 3)
    }

    func testEpochAndFutureCursorAreDistinctFailures() {
        let store = TerminalSessionEventStore()
        XCTAssertThrowsError(try store.read(after: TerminalEventCursor(appEpoch: UUID(), sequence: 0))) {
            XCTAssertEqual($0 as? TerminalEventReadError, .appRestarted)
        }
        XCTAssertThrowsError(try store.read(after: TerminalEventCursor(appEpoch: store.appEpoch, sequence: 1))) {
            XCTAssertEqual($0 as? TerminalEventReadError, .futureCursor)
        }
    }

    func testObserversReceiveNestedEventsInOrderAndCanUnsubscribe() {
        let store = TerminalSessionEventStore()
        var first: [UInt64] = []
        var second: [UInt64] = []
        let one = store.observe { event in
            first.append(event.cursor.sequence)
            if event.cursor.sequence == 1 { store.publish(tabID: event.tabID, kind: .closed) }
        }
        let two = store.observe { second.append($0.cursor.sequence) }
        store.publish(tabID: UUID(), kind: .registered)
        XCTAssertEqual(first, [1, 2])
        XCTAssertEqual(second, [1, 2])
        store.removeObserver(one)
        store.removeObserver(two)
        XCTAssertEqual(store.observerCount, 0)
        store.publish(tabID: UUID(), kind: .closed)
        XCTAssertEqual(first, [1, 2])
    }

    func testDetachReattachKeepsOneRegisteredSessionAndExactUUIDLookup() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let tab = try XCTUnwrap(workspace.selectedTab)
        workspace.newTab()
        let original = workspace.sessionRegistry.sessions.count
        _ = workspace.detachTab(tab)
        XCTAssertEqual(workspace.sessionRegistry.sessions.count, original)
        XCTAssertEqual(workspace.sessionRegistry.locations[tab.id], .detached)
        XCTAssertTrue(try workspace.toolTab(matching: tab.id.uuidString) === tab)
        XCTAssertTrue(workspace.reattachTab(tab))
        XCTAssertEqual(workspace.sessionRegistry.locations[tab.id], .mainWindow)
        XCTAssertEqual(workspace.sessionRegistry.events.events.filter { $0.tabID == tab.id && $0.kind == .registered }.count, 1)
    }

    func testDetachedTerminationRemovesSessionExactlyOnce() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let tab = try XCTUnwrap(workspace.selectedTab)
        _ = workspace.detachTab(tab)
        tab.terminate()
        tab.terminate()
        XCTAssertNil(workspace.sessionRegistry.sessions[tab.id])
        XCTAssertNil(workspace.sessionRegistry.locations[tab.id])
        XCTAssertEqual(workspace.sessionRegistry.events.events.filter { $0.tabID == tab.id && $0.kind == .closed }.count, 1)
        XCTAssertThrowsError(try workspace.toolTab(matching: tab.id.uuidString))
    }

    func testRegistrationExcludesUnadoptedPreheatedSessions() {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let unused = TerminalSession(sequence: 100)
        unused.observeAgentLaunch(command: "codex", runID: UUID())
        XCTAssertEqual(workspace.sessionRegistry.sessions.count, 1)
        XCTAssertNil(unused.eventStore)
    }

    func testCommandOutputSummaryReusesIdenticalWindowAndRefreshesChangedOutput() throws {
        let session = TerminalSession(sequence: 1)
        let history = "prompt\n"
        session.startShellIntegratedCommand(command: "build", historySnapshot: history)

        let first = "ERROR old\n"
        session.observeProcessOutput(historySnapshot: history + first)
        let initial = try XCTUnwrap(session.commandBlocks.last)
        session.observeProcessOutput(historySnapshot: history + first)
        XCTAssertEqual(session.commandBlocks.last?.outputSummary, initial.outputSummary)
        XCTAssertEqual(session.commandBlocks.last?.outputTail, first)

        let replacement = "ERROR new\n"
        XCTAssertEqual(replacement.count, first.count)
        session.observeProcessOutput(historySnapshot: history + replacement)
        XCTAssertEqual(session.commandBlocks.last?.outputSummary?.errorLine, "ERROR new")

        let rolled = String(repeating: "普通输出\n", count: 14_000)
        session.observeProcessOutput(historySnapshot: history + replacement + rolled)
        XCTAssertNil(session.commandBlocks.last?.outputSummary)
        XCTAssertEqual(session.commandBlocks.last?.outputCharacterCount, replacement.count + rolled.count)
        var completion: TerminalCommandBlock?
        session.commandCompletionHandler = { _, block in completion = block }
        let final = "warning: final"
        session.finishActiveCommand(exitCode: 0, completionSource: .shellIntegration,
                                    historySnapshot: history + rolled + final)
        XCTAssertEqual(completion?.outputSummary?.warningLine, final)
        XCTAssertEqual(completion?.exitCode, 0)

        session.startShellIntegratedCommand(command: "next", historySnapshot: history)
        session.observeProcessOutput(historySnapshot: history + rolled + final)
        XCTAssertEqual(session.commandBlocks.last?.outputSummary?.warningLine, final)
    }

    func testObserveProcessOutputBoundsLargeActiveRedactionAndSkipsDuplicateSnapshots() throws {
        let session = TerminalSession(sequence: 1)
        let history = "prompt\n"
        session.startShellIntegratedCommand(command: "long-job", historySnapshot: history)

        let prefix = String(repeating: "tokenhub status ok line\n", count: 4_000) // ~96 KB
        let tailSecret = "API_KEY=super-secret-value\nERROR failed at /srv/app/main.swift:12\n"
        let fullSnapshot = history + prefix + tailSecret

        session.observeProcessOutput(historySnapshot: fullSnapshot)
        let block = try XCTUnwrap(session.commandBlocks.last)
        XCTAssertTrue(block.outputTail.contains("API_KEY=[REDACTED]"))
        XCTAssertFalse(block.outputTail.contains("super-secret-value"))
        XCTAssertEqual(block.outputSummary?.errorLine, "ERROR failed at /srv/app/main.swift:12")
        XCTAssertEqual(block.outputSummary?.filePath, "/srv/app/main.swift:12")
        XCTAssertEqual(
            block.outputCharacterCount,
            prefix.count + "API_KEY=[REDACTED]\nERROR failed at /srv/app/main.swift:12\n".count
        )

        var publishedCount = 0
        let cancellable = session.$commandBlocks.dropFirst().sink { _ in publishedCount += 1 }
        defer { cancellable.cancel() }

        // Identical snapshot should be a no-op and avoid redundant @Published notifications.
        session.observeProcessOutput(historySnapshot: fullSnapshot)
        XCTAssertEqual(publishedCount, 0)
    }

    func testCommandsAndProcessExitProduceMetadataEvents() throws {
        let registry = TerminalSessionRegistry()
        let session = TerminalSession(sequence: 1)
        registry.register(session)
        session.startShellIntegratedCommand(command: "codex", historySnapshot: "")
        let block = try XCTUnwrap(session.commandBlocks.last)
        XCTAssertEqual(session.agentStatus?.runID, block.id)
        session.finishActiveCommand(exitCode: 0, completionSource: .shellIntegration, historySnapshot: "")
        let finished = try XCTUnwrap(registry.events.events.last { $0.kind == .commandFinished })
        XCTAssertEqual(finished.commandID, block.id)
        XCTAssertEqual(finished.commandState, .succeeded)
        XCTAssertEqual(session.agentStatus?.lastResult, .unknown)
        session.state = .exited(0)
        session.state = .exited(0)
        XCTAssertEqual(registry.events.events.filter { $0.kind == .processExited }.count, 1)
        let text = String(decoding: try JSONEncoder().encode(registry.events.events), as: UTF8.self)
        XCTAssertFalse(text.contains("command\":"))
        XCTAssertFalse(text.contains("history"))
    }
}
