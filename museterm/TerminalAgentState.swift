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
}

/// A live numbered approval menu captured from the agent screen. The host uses this for
/// auto-respond policy; plugins never receive the raw keystroke to send.
nonisolated struct TerminalAgentApprovalPrompt: Equatable, Sendable {
    let kind: TerminalAgentApprovalKind
    let subject: String
    let selectedNumber: Int
    let selectedLabel: String
    let selectedIsAffirmative: Bool
}

nonisolated enum TerminalAgentScreenRules {
    static let version = 3
    static let maximumCharacters = 8_192
    static let maximumLines = 16

    /// Approval prompts captured from real `agy` (Antigravity CLI) sessions. Command approvals and
    /// MCP tool approvals use different wording; normalized boilerplate tokens from both samples let
    /// similarity matching survive small phrasing changes while a live selection menu is still required.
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
        """
    ]

    private static let agyReferenceTokenSets: [Set<String>] = agyApprovalReferenceSamples.map {
        boilerplateTokens(from: normalizedLines($0))
    }

    private static let agyMinimumSimilarity = 0.45

    private struct NumberedChoice {
        let lineIndex: Int
        let number: Int
        let isSelected: Bool
        let label: String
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
            if matchesAgyApproval(lines: lines) {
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

    /// Parses a live approval menu into a subject and the currently selected numbered choice.
    /// Returns nil when the screen is not a recognizable approval prompt with exactly one selection.
    static func parseApprovalPrompt(screen: String) -> TerminalAgentApprovalPrompt? {
        let lines = normalizedLines(screen)
        let choices = lines.enumerated().compactMap { parseChoice(line: $0.element, lineIndex: $0.offset) }
        guard let selected = choices.first(where: \.isSelected),
              choices.filter(\.isSelected).count == 1,
              choices.contains(where: { isAffirmativeChoice($0.label) }),
              choices.contains(where: { isRejectionChoice($0.label) }) else {
            return nil
        }
        let headerLines = Array(lines.prefix(selected.lineIndex))
        guard let kind = approvalKind(in: headerLines) else { return nil }
        let subject = approvalSubject(kind: kind, headerLines: headerLines)
        guard !subject.isEmpty else { return nil }
        return TerminalAgentApprovalPrompt(
            kind: kind,
            subject: subject,
            selectedNumber: selected.number,
            selectedLabel: selected.label,
            selectedIsAffirmative: isAffirmativeChoice(selected.label)
        )
    }

    private static func approvalKind(in headerLines: [String]) -> TerminalAgentApprovalKind? {
        let toolHeaders: Set<String> = ["Allow calling this tool?", "允许调用此工具？"]
        if headerLines.contains(where: { toolHeaders.contains($0) }) { return .tool }
        let commandHeaders: Set<String> = [
            "Run this command?",
            "Requesting permission for:",
            "Do you want to proceed?",
            "Would you like to run the following command?",
            "是否继续？",
        ]
        if headerLines.contains(where: {
            commandHeaders.contains($0) || $0.lowercased().hasPrefix("requesting permission")
        }) {
            return .command
        }
        if headerLines.contains(where: isApprovalHeader) { return .command }
        return nil
    }

    private static func approvalSubject(kind: TerminalAgentApprovalKind, headerLines: [String]) -> String {
        switch kind {
        case .tool:
            return headerLines.last(where: {
                !isApprovalHeader($0) && parseChoice(line: $0, lineIndex: 0) == nil
            }) ?? ""
        case .command:
            if let index = headerLines.lastIndex(where: {
                $0 == "Requesting permission for:" || $0.lowercased().hasPrefix("requesting permission")
            }) {
                let payload = headerLines.suffix(from: headerLines.index(after: index))
                    .prefix { !isApprovalHeader($0) && parseChoice(line: $0, lineIndex: 0) == nil }
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                if !payload.isEmpty { return payload.joined(separator: " ") }
            }
            return headerLines.last(where: {
                !isApprovalHeader($0) && parseChoice(line: $0, lineIndex: 0) == nil
            }) ?? ""
        }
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

    private static func matchesAgyApproval(lines: [String]) -> Bool {
        let choices = lines.enumerated().compactMap { parseChoice(line: $0.element, lineIndex: $0.offset) }
        guard let firstChoiceIndex = choices.first?.lineIndex else { return false }
        // Exactly one numbered choice must carry a live selection cursor. This rejects plain logs,
        // markdown quotes and menus whose selected row scrolled out of the live window.
        guard choices.filter(\.isSelected).count == 1 else { return false }
        guard choices.contains(where: { isAffirmativeChoice($0.label) }) else { return false }
        guard choices.contains(where: { isRejectionChoice($0.label) }) else { return false }
        let headerLines = lines.prefix(firstChoiceIndex)
        if headerLines.contains(where: isApprovalHeader) { return true }
        return agyApprovalSimilarity(lines: lines) >= agyMinimumSimilarity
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
        let englishPrefixes = ["yes", "allow", "approve"]
        if englishPrefixes.contains(where: { lower == $0 || lower.hasPrefix("\($0),") || lower.hasPrefix("\($0) ") }) {
            return true
        }
        let chinesePrefixes = ["是", "允许", "同意"]
        return chinesePrefixes.contains(where: { label == $0 || label.hasPrefix("\($0)，") || label.hasPrefix("\($0),") || label.hasPrefix("\($0) ") })
    }

    private static func isRejectionChoice(_ label: String) -> Bool {
        let lower = label.lowercased()
        let englishPrefixes = ["no", "cancel", "deny", "reject"]
        if englishPrefixes.contains(where: { lower == $0 || lower.hasPrefix("\($0),") || lower.hasPrefix("\($0) ") }) {
            return true
        }
        let chinesePrefixes = ["否", "取消", "拒绝"]
        return chinesePrefixes.contains(where: { label == $0 || label.hasPrefix("\($0)，") || label.hasPrefix("\($0),") || label.hasPrefix("\($0) ") })
    }

    private static func isApprovalHeader(_ line: String) -> Bool {
        let exact: Set<String> = [
            "Run this command?",
            "Requesting permission for:",
            "Do you want to proceed?",
            "Would you like to run the following command?",
            "Allow calling this tool?",
            "是否继续？",
            "允许调用此工具？"
        ]
        if exact.contains(line) { return true }
        let lower = line.lowercased()
        if lower.hasPrefix("requesting permission") { return true }
        guard lower.hasSuffix("?") || line.hasSuffix("？") else { return false }
        let cues = ["run this", "allow", "approve", "permission", "proceed", "confirm", "execute", "call this tool", "继续", "允许", "执行", "调用"]
        return cues.contains { lower.contains($0) || line.contains($0) }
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
