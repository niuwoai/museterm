import Foundation

nonisolated enum TerminalAgentKind: String, Codable { case claude, codex, willdeep, agy }
nonisolated enum TerminalAgentActivity: String, Codable { case unknown, working, idle, blocked, exited }
nonisolated enum TerminalAgentBlockReason: String, Codable { case approval, question, other }
nonisolated enum TerminalAgentResult: String, Codable { case completed, failed, interrupted, unknown }
nonisolated enum TerminalAgentSource: String, Codable { case integration, foregroundProcess, shellCommand }
nonisolated enum TerminalAgentConfidence: String, Codable { case high, medium, low }
nonisolated enum TerminalAgentReason: String, Codable {
    case bound, reported, launched, foregroundDetected, screenApproval, screenQuestion, screenWorking
    case pluginScreen
    case unrecognizedScreen, expired, processExited, commandEnded, foregroundLost
}

nonisolated struct TerminalAgentSnapshot: Codable, Equatable {
    let instanceID: UUID
    let runID: UUID
    let kind: TerminalAgentKind
    var activity: TerminalAgentActivity
    var blockReason: TerminalAgentBlockReason?
    var lastResult: TerminalAgentResult?
    var source: TerminalAgentSource
    var confidence: TerminalAgentConfidence
    var reason: TerminalAgentReason
    var updatedAt: Date
    var expiresAt: Date?
    var reportSequence: UInt64
    let ruleVersion: Int
    var context: TerminalAgentReportedContext? = nil
}

nonisolated struct TerminalAgentReportedContext: Codable, Equatable {
    let sessionID: UUID
    var taskID: String? = nil
    var gateID: String? = nil
    var title: String? = nil

    var isValid: Bool {
        let identifiersValid = [taskID, gateID].allSatisfy { value in
            value == nil || (!value!.isEmpty && value!.utf8.count <= 256
                && value!.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_:./ ".unicodeScalars.contains($0) })
        }
        guard identifiersValid else { return false }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, title.utf8.count <= 256 else { return false }
            let hasControlOrNewline = title.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0)
            }
            guard !hasControlOrNewline else { return false }
        }
        return true
    }
}

/// Returned only when an explicitly paired client binds a status reporter. Never in snapshots/events.
nonisolated struct TerminalAgentGrant: Codable {
    let instanceID: UUID
    let runID: UUID
    let token: String
}

nonisolated struct TerminalAgentReport: Codable {
    let instanceID: UUID
    let runID: UUID
    let token: String
    let sequence: UInt64
    let activity: TerminalAgentActivity
    var blockReason: TerminalAgentBlockReason? = nil
    var result: TerminalAgentResult? = nil
    var context: TerminalAgentReportedContext? = nil
}

nonisolated enum TerminalAgentReportError: String, Error {
    case invalidCapability, staleSequence, invalidState, unavailable
    case alreadyBound = "agent_already_bound"
}

/// Pure reducer: callers supply time. Silence never becomes success or idle.
nonisolated struct TerminalAgentMonitor {
    static let reportLifetime: TimeInterval = 120
    static let observedLifetime: TimeInterval = 15
    private(set) var snapshot: TerminalAgentSnapshot?
    private var capability: String?
    private var boundCommandID: UUID?
    private var isClosed = false
    private var retiredObservedRunIDs: Set<UUID> = []

    mutating func bind(kind: TerminalAgentKind, commandID: UUID? = nil, onlyIfUnbound: Bool = false,
                       now: Date) throws -> TerminalAgentGrant {
        guard !isClosed else { throw TerminalAgentReportError.unavailable }
        // A mobile bind must preserve observed and historical state as well as active reporters.
        if onlyIfUnbound, snapshot != nil { throw TerminalAgentReportError.alreadyBound }
        let grant = TerminalAgentGrant(instanceID: UUID(), runID: UUID(),
                                       token: UUID().uuidString + UUID().uuidString)
        capability = grant.token
        boundCommandID = commandID
        snapshot = TerminalAgentSnapshot(instanceID: grant.instanceID, runID: grant.runID,
            kind: kind, activity: .unknown, source: .integration, confidence: .high,
            reason: .bound, updatedAt: now, expiresAt: now.addingTimeInterval(Self.reportLifetime),
            reportSequence: 0, ruleVersion: TerminalAgentScreenRules.version)
        return grant
    }

    mutating func report(_ report: TerminalAgentReport, now: Date) throws {
        guard !isClosed, var current = snapshot, current.activity != .exited,
              current.instanceID == report.instanceID, current.runID == report.runID,
              capability == report.token, capability != nil else {
            throw TerminalAgentReportError.invalidCapability
        }
        guard report.sequence > current.reportSequence else { throw TerminalAgentReportError.staleSequence }
        guard report.context?.isValid != false,
              (report.activity == .blocked) == (report.blockReason != nil),
              report.result == nil || report.activity == .idle || report.activity == .exited else {
            throw TerminalAgentReportError.invalidState
        }
        current.activity = report.activity
        if var nextContext = report.context {
            let incomingTitle = nextContext.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            if (incomingTitle == nil || incomingTitle!.isEmpty),
               let existing = current.context,
               existing.sessionID == nextContext.sessionID {
                nextContext.title = existing.title
            }
            current.context = nextContext
        } else if report.activity == .exited {
            current.context = nil
        }
        current.blockReason = report.blockReason
        if let result = report.result { current.lastResult = result }
        else if report.activity == .working { current.lastResult = nil }
        current.source = .integration
        current.confidence = .high
        current.reason = .reported
        current.updatedAt = now
        current.expiresAt = report.activity == .exited ? nil : now.addingTimeInterval(Self.reportLifetime)
        current.reportSequence = report.sequence
        snapshot = current
        if report.activity == .exited { capability = nil }
    }

    mutating func observe(kind: TerminalAgentKind, runID: UUID, source: TerminalAgentSource,
                          screen: String?, now: Date,
                          classify: (TerminalAgentKind, String) -> TerminalAgentScreenDetection = TerminalAgentScreenRules.detect) {
        guard !isClosed, !retiredObservedRunIDs.contains(runID) else { return }
        if capability != nil {
            // A shell-confirmed replacement must retire the old reporter. Screen guesses cannot.
            guard source == .shellCommand else { return }
            if boundCommandID == nil, snapshot?.kind == kind {
                boundCommandID = runID
                return
            }
            guard boundCommandID != runID else { return }
            exit(reason: .commandEnded, now: now)
        }
        if snapshot?.runID != runID || snapshot?.kind != kind {
            snapshot = TerminalAgentSnapshot(instanceID: UUID(), runID: runID, kind: kind,
                activity: .unknown, source: source, confidence: .medium, reason: .launched,
                updatedAt: now, expiresAt: now.addingTimeInterval(Self.observedLifetime),
                reportSequence: 0, ruleVersion: TerminalAgentScreenRules.version)
        }
        guard var current = snapshot, current.activity != .exited else { return }
        let detection = screen.map { classify(kind, $0) }
        current.activity = detection?.activity ?? .unknown
        current.blockReason = detection?.blockReason
        current.source = source
        current.confidence = detection == nil ? .medium : .low
        current.reason = detection?.reason ?? .foregroundDetected
        // Unchanged evidence refreshes freshness, but the session suppresses duplicate semantic events.
        current.updatedAt = now
        current.expiresAt = now.addingTimeInterval(Self.observedLifetime)
        snapshot = current
    }

    mutating func foregroundLost(now: Date) {
        guard capability == nil, var current = snapshot, current.activity != .exited else { return }
        // An observed CLI that is no longer in the foreground must not leave a
        // stale badge behind. Bound reporters keep their explicit lifecycle.
        if current.source == .foregroundProcess || current.source == .shellCommand {
            snapshot = nil
            return
        }
        guard current.activity != .unknown || current.reason != .foregroundLost else { return }
        current.activity = .unknown
        current.blockReason = nil
        current.reason = .foregroundLost
        current.updatedAt = now
        current.expiresAt = nil
        snapshot = current
    }

    mutating func expire(now: Date) {
        guard var current = snapshot, let expiry = current.expiresAt, now >= expiry else { return }
        current.activity = .unknown
        current.blockReason = nil
        current.reason = .expired
        current.updatedAt = now
        current.expiresAt = nil
        snapshot = current
    }

    mutating func endObservedRun(_ runID: UUID, now: Date) {
        if boundCommandID == runID {
            boundCommandID = nil
            exit(reason: .commandEnded, now: now)
            return
        }
        guard capability == nil, snapshot?.runID == runID else { return }
        // Bound memory: only the current observed run can be revived by ordinary observations.
        retiredObservedRunIDs = [runID]
        exit(reason: .commandEnded, now: now)
    }

    mutating func exit(reason: TerminalAgentReason = .processExited, now: Date, close: Bool = false) {
        capability = nil
        boundCommandID = nil
        isClosed = close
        guard var current = snapshot, current.activity != .exited else { return }
        current.activity = .exited
        current.blockReason = nil
        current.lastResult = current.lastResult ?? .unknown
        current.reason = reason
        current.updatedAt = now
        current.expiresAt = nil
        snapshot = current
    }
}

nonisolated struct TerminalAgentScreenDetection: Equatable {
    let activity: TerminalAgentActivity
    var blockReason: TerminalAgentBlockReason? = nil
    let reason: TerminalAgentReason
}

nonisolated enum TerminalAgentApprovalKind: String, Equatable, Sendable {
    case command
    case tool
    case file
}

/// A live numbered approval menu captured from the agent screen. The host uses this for
/// auto-respond policy; plugins never receive the raw keystroke to send.
nonisolated struct TerminalAgentApprovalPrompt: Equatable, Sendable {
    let kind: TerminalAgentApprovalKind
    let subject: String
    let selectedNumber: Int
    let selectedLabel: String
    let selectedIsAffirmative: Bool
    // Host-only evidence for re-reading a file approval. Never sent to the plugin or stored.
    var fileEvidence: [String]? = nil
}

nonisolated enum TerminalAgentScreenRules {
    static let version = 3
    static let maximumCharacters = 8_192
    static let maximumLines = 16

    /// Reference menus for testing. Similarity alone must never authorize a response.
    static let agyApprovalReferenceSamples: [String] = [
        """
        Reason: the auto-run safety check did not reach a decision
        Requesting permission for:
          git worktree add -b feat/mcp-add-oauth .worktrees/feat-mcp-add-oauth origin/develop

        Run this command?
        > 1. Yes, run command
          2. Yes, and always allow in this conversation for commands that start with 'git worktree'
          3. Yes, and always allow for commands that start with 'git worktree' (Persist to settings.json)
          4. No, cancel
        """,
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
        """,
        """
        Pending edit
        /tmp/example/references/storyboard_and_qa.md +3 -1

        Accept this file edit?
        > 1. Yes, accept this change
          2. No, reject this change
        """
    ]

    private static let agyReferenceTokenSets: [Set<String>] = agyApprovalReferenceSamples.map {
        boilerplateTokens(from: normalizedLines($0))
    }

    private struct NumberedChoice {
        let lineIndex: Int
        let number: Int
        let isSelected: Bool
        let label: String
    }

    private struct ApprovalMenu {
        let kind: TerminalAgentApprovalKind
        let headerIndex: Int
        let selected: NumberedChoice
    }

    static func kind(executable: String) -> TerminalAgentKind? {
        let name = URL(fileURLWithPath: executable).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !name.isEmpty else { return nil }
        if let exact = TerminalAgentKind(rawValue: name) { return exact }
        switch name {
        case "claude-code": return .claude
        case "codex-cli": return .codex
        case "agy-cli", "antigravity", "antigravity-cli": return .agy
        case "willdeep-cli": return .willdeep
        default:
            if name.hasPrefix("willdeep-") { return .willdeep }
            return nil
        }
    }

    static func launchedKind(command: String) -> TerminalAgentKind? {
        let tokens = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let first = tokens.first, !tokens.contains(where: { ["--help", "--version", "-h"].contains($0) }),
              !command.contains(where: { ";|&`$\n".contains($0) }) else { return nil }
        return kind(executable: first)
    }

    static func detect(kind: TerminalAgentKind, screen: String) -> TerminalAgentScreenDetection {
        guard kind != .willdeep else {
            return TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen)
        }
        let lines = normalizedLines(screen)
        if kind == .agy {
            if approvalMenu(in: lines) != nil {
                return TerminalAgentScreenDetection(activity: .blocked, blockReason: .approval, reason: .screenApproval)
            }
            return TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen)
        }
        // Require a visible, selected choice at the live bottom, not an isolated phrase in a log.
        let selectedApproval = lines.contains {
            ["❯ 1. Yes", "› 1. Yes, proceed (y)", "❯ 1. 是", "› 1. 是，继续 (y)"].contains($0)
        }
        let rejection = lines.contains { $0.hasPrefix("2. No") || $0.hasPrefix("3. No") || $0.hasPrefix("2. 否") || $0.hasPrefix("3. 否") }
        let approval = lines.contains { ["Do you want to proceed?", "Would you like to run the following command?", "是否继续？"].contains($0) }
        if selectedApproval && rejection && approval {
            return TerminalAgentScreenDetection(activity: .blocked, blockReason: .approval, reason: .screenApproval)
        }
        // Question and work state remain unknown until an integration reports them. Broad text
        // matching ("thinking", "?", "done") is intentionally excluded.
        return TerminalAgentScreenDetection(activity: .unknown, reason: .unrecognizedScreen)
    }

    static func agyApprovalSimilarity(screen: String) -> Double {
        agyApprovalSimilarity(lines: normalizedLines(screen))
    }

    static func parseApprovalPrompt(screen: String) -> TerminalAgentApprovalPrompt? {
        let lines = normalizedLines(screen)
        guard let menu = approvalMenu(in: lines) else { return nil }
        let selected = menu.selected
        let subject = approvalSubject(menu, lines: lines)
        guard !subject.isEmpty else { return nil }
        return TerminalAgentApprovalPrompt(
            kind: menu.kind,
            subject: subject,
            selectedNumber: selected.number,
            selectedLabel: selected.label,
            selectedIsAffirmative: isAffirmativeChoice(selected.label),
            fileEvidence: menu.kind == .file ? lines : nil
        )
    }

    /// Only the question immediately above the active menu can determine its policy. A numbered
    /// list in a diff, an earlier approval or a similar-looking question is not part of this menu.
    private static func approvalMenu(in lines: [String]) -> ApprovalMenu? {
        let choices = lines.enumerated().compactMap { parseChoice(line: $0.element, lineIndex: $0.offset) }
        let cursors = choices.filter(\.isSelected)
        guard cursors.count == 1, let selected = cursors.first,
              let start = choices.lastIndex(where: { $0.number == 1 && $0.lineIndex <= selected.lineIndex }),
              choices[start].lineIndex > 0 else { return nil }

        let headerIndex = choices[start].lineIndex - 1
        let header = lines[headerIndex]
        guard let kind = approvalKind(header: header) else { return nil }
        let options = choices[start...]
        guard options.contains(where: { isAffirmativeChoice($0.label) }),
              options.contains(where: { isRejectionChoice($0.label) }),
              isSingleMenu(options, lines: lines, kind: kind) else { return nil }

        if kind == .file, !matchesFileMenu(options, header: header, context: fileContext(lines[..<headerIndex])) {
            return nil
        }
        return ApprovalMenu(kind: kind, headerIndex: headerIndex, selected: selected)
    }

    private static func isSingleMenu(
        _ options: ArraySlice<NumberedChoice>, lines: [String], kind: TerminalAgentApprovalKind
    ) -> Bool {
        for (previous, next) in zip(options, options.dropFirst()) {
            guard previous.number < next.number else { return false }
            let gap = lines[(previous.lineIndex + 1)..<next.lineIndex]
            guard !gap.isEmpty else { continue }
            // Long tool/command choices wrap, e.g. a persistent rule followed by "(Persist to settings.json)".
            guard kind != .file, previous.label.lowercased().contains("always"),
                  !gap.contains(where: { $0.hasSuffix("?") || $0.hasSuffix("？") }) else { return false }
        }
        return true
    }

    private static func approvalKind(header: String) -> TerminalAgentApprovalKind? {
        switch header.lowercased() {
        case "allow calling this tool?", "允许调用此工具？", "允许调用此工具?":
            return .tool
        case "run this command?", "do you want to proceed?", "would you like to run the following command?",
             "是否继续？", "是否继续?", "运行此命令？", "执行此命令？":
            return .command
        default:
            return isFileApprovalHeader(header) ? .file : nil
        }
    }

    private static func approvalSubject(_ menu: ApprovalMenu, lines: [String]) -> String {
        let preceding = lines[..<menu.headerIndex]
        switch menu.kind {
        case .file:
            return fileContext(preceding).reversed().lazy.compactMap(extractFileApprovalPath).first
                ?? lines[menu.headerIndex]
        case .command, .tool:
            if menu.kind == .command, let marker = preceding.lastIndex(where: isCommandRequest) {
                let payload = preceding[(marker + 1)...]
                // A stale request marker cannot supply a different menu's command.
                guard !payload.contains(where: { approvalKind(header: $0) != nil }) else { return "" }
                return payload.joined(separator: " ")
            }
            guard let subject = preceding.last, !isApprovalHeader(subject), !isDecorativeRule(subject),
                  parseChoice(line: subject, lineIndex: 0) == nil else { return "" }
            return subject
        }
    }

    private static func isCommandRequest(_ line: String) -> Bool {
        line.lowercased().hasPrefix("requesting permission for:")
    }

    private static func fileContext(_ preceding: ArraySlice<String>) -> ArraySlice<String> {
        guard let boundary = preceding.lastIndex(where: isApprovalHeader) else { return preceding }
        return preceding[(boundary + 1)...]
    }

    private static func extractFileApprovalPath(from line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !isApprovalHeader(trimmed),
              !isDecorativeRule(trimmed),
              parseChoice(line: trimmed, lineIndex: 0) == nil else {
            return nil
        }
        let lower = trimmed.lowercased()
        if ["pending edit", "pending file", "pending creation", "create file", "new file", "file edit"].contains(lower) {
            return nil
        }
        // Reject numbered diff lines (e.g. "4 - | --- |", "5 + ...", "12  let x = 1") and unified diff markers.
        if let first = trimmed.first, first.isNumber || first == "+" || first == "-" || first == "@" {
            return nil
        }
        var candidate = trimmed
        for prefix in ["create file:", "edit file:", "write file:", "file:", "path:",
                       "创建文件：", "创建文件:", "编辑文件：", "修改文件：", "写入文件：", "文件：", "文件:"] {
            if candidate.lowercased().hasPrefix(prefix) {
                candidate = String(candidate.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        guard !candidate.isEmpty else { return nil }
        // Strip trailing diff stat suffix such as " +3 -1" or " +12" or " (new file)".
        if let range = candidate.range(
            of: #"\s+(?:[+-]\d+(?:\s+[+-]\d+)?|\(new file\))$"#,
            options: [.regularExpression, .caseInsensitive]
        ) {
            candidate = String(candidate[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !candidate.isEmpty else { return nil }
        let looksLikePath = candidate.hasPrefix("/")
            || candidate.hasPrefix("~/")
            || candidate.hasPrefix("./")
            || candidate.hasPrefix("../")
            || (candidate.contains("/") && !candidate.contains("://") && !candidate.contains(where: \.isWhitespace))
            || candidate.range(of: #"^[A-Za-z0-9._-]+\.[A-Za-z0-9]{1,10}$"#, options: .regularExpression) != nil
        return looksLikePath ? candidate : nil
    }

    private static func isDecorativeRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let ruleChars = CharacterSet(charactersIn: "─━═—–-_·• ")
        return trimmed.unicodeScalars.allSatisfy { ruleChars.contains($0) }
    }

    private static func normalizedLines(_ screen: String) -> [String] {
        Array(
            String(screen.suffix(maximumCharacters))
                .split(separator: "\n")
                .map { stripOptionalBoxBorder(String($0)) }
                .filter { !$0.isEmpty }
                .suffix(maximumLines)
        )
    }

    private static func stripOptionalBoxBorder(_ line: String) -> String {
        var trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let boxBorders: Set<Character> = ["│", "┃", "║"]
        if let first = trimmed.first, boxBorders.contains(first) {
            trimmed.removeFirst()
        }
        if let last = trimmed.last, boxBorders.contains(last) {
            trimmed.removeLast()
        }
        // A pair of ASCII pipes is common in tmux/terminal-frame captures; a single pipe is kept
        // so shell pipelines in ordinary output are not mistaken for a frame.
        if trimmed.first == "|", trimmed.last == "|", trimmed.count > 1 {
            trimmed.removeFirst()
            trimmed.removeLast()
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseChoice(line: String, lineIndex: Int) -> NumberedChoice? {
        var remaining = line[...]
        var isSelected = false
        if let first = remaining.first, first == ">" || first == "❯" || first == "›" {
            isSelected = true
            remaining = remaining.dropFirst().drop(while: \.isWhitespace)
        }
        guard let digit = remaining.first, let number = digit.wholeNumberValue, (1...9).contains(number) else {
            return nil
        }
        remaining = remaining.dropFirst()
        guard remaining.first == "." else { return nil }
        let label = remaining.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return nil }
        return NumberedChoice(lineIndex: lineIndex, number: number, isSelected: isSelected, label: label)
    }

    private static func isAffirmativeChoice(_ label: String) -> Bool {
        let lower = label.lowercased()
        if label.hasPrefix("接受"), fileActions.contains(label) { return true }
        let englishPrefixes = ["yes", "allow", "approve", "accept"]
        if englishPrefixes.contains(where: { lower == $0 || lower.hasPrefix("\($0),") || lower.hasPrefix("\($0) ") }) {
            return true
        }
        let chinesePrefixes = ["是", "允许", "同意", "接受"]
        return chinesePrefixes.contains(where: { label == $0 || label.hasPrefix("\($0)，") || label.hasPrefix("\($0),") || label.hasPrefix("\($0) ") })
    }

    private static func isRejectionChoice(_ label: String) -> Bool {
        let lower = label.lowercased()
        if ["拒绝此修改", "拒绝此更改", "拒绝此编辑", "拒绝修改", "拒绝更改", "拒绝此文件"].contains(label) {
            return true
        }
        let englishPrefixes = ["no", "cancel", "deny", "reject"]
        if englishPrefixes.contains(where: { lower == $0 || lower.hasPrefix("\($0),") || lower.hasPrefix("\($0) ") }) {
            return true
        }
        let chinesePrefixes = ["否", "取消", "拒绝"]
        return chinesePrefixes.contains(where: { label == $0 || label.hasPrefix("\($0)，") || label.hasPrefix("\($0),") || label.hasPrefix("\($0) ") })
    }

    // Match the whole question. In particular "new file format" and "file deletion" are not edits.
    private static let fileQuestions: Set<String> = [
        "accept this file edit", "accept this new file", "accept this file creation",
        "create this file", "write this file", "edit this file", "modify this file",
        "allow creating this file", "allow editing this file", "allow writing this file",
        "接受此文件修改", "接受此文件编辑", "接受此文件的修改", "接受此文件的编辑", "接受此新文件",
        "创建此文件", "写入此文件", "编辑此文件", "修改此文件",
        "允许创建此文件", "允许编辑此文件", "允许修改此文件", "允许写入此文件"
    ]
    private static let genericFileQuestions: Set<String> = [
        "accept this change", "accept this file", "接受此更改", "接受此修改", "接受此文件"
    ]

    private static func isFileApprovalHeader(_ line: String) -> Bool {
        guard line.hasSuffix("?") || line.hasSuffix("？") else { return false }
        let question = line.dropLast().lowercased()
        return fileQuestions.contains(question) || genericFileQuestions.contains(question)
    }

    private static let simpleFileChoices: Set<String> = ["yes", "accept", "allow", "approve", "是", "允许", "同意", "接受"]
    private static let fileActions: Set<String> = [
        "accept this change", "accept this edit", "accept this file", "accept this file edit",
        "create file", "create this file", "write file", "write this file", "edit file", "edit this file",
        "接受此修改", "接受此更改", "接受此编辑", "接受修改", "接受更改", "接受此文件",
        "创建", "创建文件", "创建此文件", "编辑", "编辑文件", "修改", "修改文件", "写入", "写入文件"
    ]

    private static func matchesFileMenu(
        _ options: ArraySlice<NumberedChoice>, header: String, context: ArraySlice<String>
    ) -> Bool {
        guard !context.contains(where: isDeletionNotice) else { return false }
        var hasFileAction = false
        for option in options where isAffirmativeChoice(option.label) {
            let label = option.label.lowercased()
            if simpleFileChoices.contains(label) { continue }
            let action = label.replacingOccurrences(of: #"^(?:yes|是)[,，]\s*"#, with: "", options: .regularExpression)
            guard fileActions.contains(action) else { return false }
            hasFileAction = true
        }
        if genericFileQuestions.contains(header.dropLast().lowercased()) && !hasFileAction {
            return context.contains { extractFileApprovalPath(from: $0) != nil || $0.lowercased() == "pending edit" }
        }
        return true
    }

    private static func isDeletionNotice(_ line: String) -> Bool {
        let lower = line.lowercased()
        return ["pending deletion", "pending delete", "pending file deletion", "delete file:", "remove file:",
                "删除文件：", "删除文件:", "待删除文件"].contains { lower.hasPrefix($0) }
    }

    private static func isApprovalHeader(_ line: String) -> Bool {
        approvalKind(header: line) != nil || isCommandRequest(line)
    }

    private static func agyApprovalSimilarity(lines: [String]) -> Double {
        let candidate = boilerplateTokens(from: lines)
        guard !candidate.isEmpty else { return 0 }
        return agyReferenceTokenSets.map { reference in
            guard !reference.isEmpty else { return 0.0 }
            return Double(candidate.intersection(reference).count) / Double(reference.count)
        }.max() ?? 0
    }

    private static func boilerplateTokens(from lines: [String]) -> Set<String> {
        var tokens: Set<String> = []
        var skipNextPayloadLine = false
        for line in lines {
            if skipNextPayloadLine {
                skipNextPayloadLine = false
                if !line.hasSuffix("?") && parseChoice(line: line, lineIndex: 0) == nil {
                    continue
                }
            }
            if line.lowercased().hasPrefix("requesting permission") {
                skipNextPayloadLine = true
            }
            let stripped = stripQuotedSegments(line).lowercased()
            for word in stripped.split(whereSeparator: { !$0.isLetter }) where word.count >= 2 {
                tokens.insert(String(word))
            }
        }
        return tokens
    }

    private static func stripQuotedSegments(_ text: String) -> String {
        var result = ""
        var activeQuote: Character?
        for character in text {
            if let quote = activeQuote {
                if character == quote { activeQuote = nil }
                continue
            }
            if character == "'" || character == "\"" {
                activeQuote = character
                result.append(" ")
                continue
            }
            result.append(character)
        }
        return result
    }
}

extension TerminalAgentSnapshot {
    static func sameEvidence(_ lhs: Self?, _ rhs: Self?) -> Bool {
        guard var lhs, let rhs else { return lhs == nil && rhs == nil }
        // Heartbeats refresh freshness without flooding the semantic event log.
        lhs.updatedAt = rhs.updatedAt
        lhs.expiresAt = rhs.expiresAt
        lhs.reportSequence = rhs.reportSequence
        return lhs == rhs
    }
}
