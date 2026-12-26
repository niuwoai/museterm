import Foundation
import SwiftTerm

enum TerminalAgentScreenReader {
    /// Locate the live end through bounded indexed lookups. getLine(row:) follows yDisp and
    /// would classify old history when the user scrolls; copying the whole history is expensive.
    static func liveTail(_ terminal: Terminal) -> String {
        let start = terminal.buffer.totalLinesTrimmed
        var low = start
        var distance = max(1, terminal.rows)
        var high = start + distance
        while terminal.getScrollInvariantLine(row: high) != nil {
            low = high
            distance *= 2
            high = start + distance
        }
        while low + 1 < high {
            let middle = low + (high - low) / 2
            if terminal.getScrollInvariantLine(row: middle) == nil { high = middle }
            else { low = middle }
        }
        // Read only the live viewport; the 16-line budget is applied to non-empty lines so trailing
        // blank rows in a tall TUI cannot push the approval header or selection out of the window.
        let limit = TerminalAgentScreenRules.maximumLines
        let first = max(start, high - terminal.rows)
        let lines = (first..<high).compactMap {
            terminal.getScrollInvariantLine(row: $0)?.translateToString(trimRight: true)
        }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let text = lines.suffix(limit).joined(separator: "\n")
        return String(text.suffix(TerminalAgentScreenRules.maximumCharacters))
    }

    /// The live tail of a view whose terminal SwiftTerm keeps internal. The content snapshot
    /// numbers rows in the same scroll-invariant space and ignores where the user has scrolled,
    /// so a scrolled-back viewport is not mistaken for the agent's current screen.
    static func liveTail(_ view: TerminalView) -> String {
        let limit = TerminalAgentScreenRules.maximumLines
        // The live viewport only: never scrollback. Blank viewport rows are dropped before the
        // 16-line budget is applied, so a tall terminal with trailing blanks still yields the menu.
        guard let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else {
            return ""
        }
        let live = snapshot.rows
            .filter { $0.absoluteRow >= snapshot.liveTopRow }
            .map { terminalReplacingNulls($0.text) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(limit)
            .joined(separator: "\n")
        return String(live.suffix(TerminalAgentScreenRules.maximumCharacters))
    }

    /// Reads the bottom non-empty rows of the live viewport (never scrollback) with a configurable
    /// line budget so prompt attachment indicators remain visible even above tall TUI footers.
    static func liveViewport(_ view: TerminalView, maxLines: Int = 24) -> String {
        guard maxLines > 0,
              let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else {
            return ""
        }
        let live = snapshot.rows
            .filter { $0.absoluteRow >= snapshot.liveTopRow }
            .map { terminalReplacingNulls($0.text) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .suffix(maxLines)
            .joined(separator: "\n")
        return String(live.suffix(TerminalAgentScreenRules.maximumCharacters))
    }

    /// Reads the top few rows of the live viewport so TUI header bars that show
    /// an explicit session title can be observed without scanning scrollback.
    static func liveTop(_ view: TerminalView, maxLines: Int = 4) -> String {
        guard maxLines > 0,
              let snapshot = view.terminalContentSnapshot(region: .history(maximumScrollbackRows: 0)) else {
            return ""
        }
        let top = snapshot.rows
            .filter { $0.absoluteRow >= snapshot.liveTopRow }
            .prefix(maxLines)
            .map { terminalReplacingNulls($0.text) }
            .joined(separator: "\n")
        return String(top.prefix(1_024))
    }
}

/// The snapshot's row text keeps NUL placeholders for unwritten cells. The line translation the
/// headless reader uses drops them, and the two paths have to agree.
private func terminalReplacingNulls(_ text: String) -> String {
    text.replacingOccurrences(of: "\u{0}", with: "")
}
