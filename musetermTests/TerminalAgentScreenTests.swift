import AppKit
import SwiftTerm
import XCTest
@testable import museterm

@MainActor
final class TerminalAgentScreenTests: XCTestCase {
    func testLiveTailIgnoresUserScrollPosition() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 80, rows: 24))
        terminal.feed(text: "Do you want to proceed?\r\n❯ 1. Yes\r\n2. No\r\n")
        for index in 0..<80 { terminal.feed(text: "ordinary log \(index)\r\n") }
        terminal.buffer.yDisp = 0
        let live = TerminalAgentScreenReader.liveTail(terminal)
        XCTAssertTrue(live.contains("ordinary log 79"))
        XCTAssertFalse(live.contains("Do you want to proceed?"))
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .claude, screen: live).activity, .unknown)
        XCTAssertEqual(terminal.buffer.yDisp, 0, "classification must not scroll the user's terminal")
    }

    func testLiveTailFindsApprovalInAlternateScreen() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 100, rows: 24))
        terminal.feed(text: "\u{1B}[?1049h\u{1B}[20;1HDo you want to proceed?\r\n❯ 1. Yes\r\n2. No\r\n")
        let live = TerminalAgentScreenReader.liveTail(terminal)
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .claude, screen: live).blockReason, .approval)
    }

    func testLiveTailHandlesTrimmedHistoryAndBoundsPayload() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 120, rows: 24))
        terminal.changeScrollback(30)
        for index in 0..<500 { terminal.feed(text: "bounded log \(index)\r\n") }
        XCTAssertGreaterThan(terminal.buffer.totalLinesTrimmed, 0)
        let live = TerminalAgentScreenReader.liveTail(terminal)
        XCTAssertTrue(live.contains("bounded log 499"))
        XCTAssertLessThanOrEqual(live.count, TerminalAgentScreenRules.maximumCharacters)
        XCTAssertLessThanOrEqual(live.split(separator: "\n").count, TerminalAgentScreenRules.maximumLines)
    }

    func testLiveTailWorksForEmptySmallTerminal() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 10, rows: 2))
        XCTAssertTrue(TerminalAgentScreenReader.liveTail(terminal).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func testLiveTailFindsAgyMCPToolApprovalInTallTerminal() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 120, rows: 40))
        terminal.feed(text: agyMCPApprovalScreen.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n")
        let live = TerminalAgentScreenReader.liveTail(terminal)
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: live).blockReason, .approval, live)
    }

    func testLiveTailFindsAgyMCPToolApprovalInTallViewWithTrailingBlankRows() {
        let view = FocusableLocalProcessTerminalView(frame: .init(x: 0, y: 0, width: 800, height: 600))
        view.feed(text: agyMCPApprovalScreen.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n")
        view.feed(text: String(repeating: "\r\n", count: 12))
        let live = TerminalAgentScreenReader.liveTail(view)
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: live).blockReason, .approval, live)
    }

    func testLiveTailDropsAgyMCPApprovalAfterLiveLogsPushItAway() {
        let terminal = Terminal(delegate: AgentScreenDelegate(), options: TerminalOptions(cols: 120, rows: 24))
        terminal.feed(text: agyMCPApprovalScreen.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n")
        for index in 0..<60 { terminal.feed(text: "ordinary log \(index)\r\n") }
        let live = TerminalAgentScreenReader.liveTail(terminal)
        XCTAssertEqual(TerminalAgentScreenRules.detect(kind: .agy, screen: live).activity, .unknown, live)
    }

    private var agyMCPApprovalScreen: String {
        """
        museterm/read_screen

        Allow calling this tool?
        > 1. Yes, allow tool call
          2. Yes, and always allow tool 'museterm/read_screen' in this conversation
          3. Yes, and always allow tool 'museterm/read_screen' (Persist to settings.json)
          4. No, deny tool call
          5. No, and always deny tool 'museterm/read_screen' in this conversation
          6. No, and always deny tool 'museterm/read_screen' (Persist to settings.json)

        ↑/↓ Navigate · tab Amend
        """
    }
}

private final class AgentScreenDelegate: TerminalDelegate {
    func send(source: Terminal, data: ArraySlice<UInt8>) {}
}
