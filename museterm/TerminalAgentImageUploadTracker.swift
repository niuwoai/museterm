import Foundation

/// Tracks local clipboard uploads until the agent draws the corresponding attachment in its TUI.
nonisolated struct TerminalAgentImageUploadTracker {
    struct PendingUpload: Equatable, Sendable {
        let id: String
        let startedAt: Date
    }

    struct ScreenSignature: Equatable, Sendable {
        var chipCounts: [String: Int] = [:]
        var maxAggregateCount = 0
        var highestImageIndex = 0
        var hasUploadingCue = false
        var errorCues: Set<String> = []

        private enum ChipForm: Hashable {
            case numbered, generated, filename, unnamed(String)

            init(key: String) {
                if key.hasPrefix("#") { self = .numbered }
                else if key.hasPrefix("uploaded_media_") { self = .generated }
                else if key.contains(".") { self = .filename }
                else { self = .unnamed(key) }
            }
        }

        // A chip, a generated name and a source filename can all describe one image.
        // Count distinct attachments within a representation, never across representations.
        func visibleChipCount(excluding initial: [String: Int] = [:]) -> Int {
            var counts: [ChipForm: Int] = [:]
            for (key, count) in chipCounts {
                counts[ChipForm(key: key), default: 0] += max(0, count - initial[key, default: 0])
            }
            return counts.values.max() ?? 0
        }
    }

    struct Evaluation: Equatable, Sendable {
        let completedIDs: [String]
        let failedIDs: [String]
        let timedOutIDs: [String]

        var dismissedIDs: [String] {
            completedIDs + failedIDs + timedOutIDs
        }

        var isEmpty: Bool {
            completedIDs.isEmpty && failedIDs.isEmpty && timedOutIDs.isEmpty
        }
    }

    static let defaultTimeout: TimeInterval = 20

    private(set) var activeKind: TerminalAgentKind?
    private(set) var pending: [PendingUpload] = []
    private var baseline = ScreenSignature()
    private var previous = ScreenSignature()
    private var firstIndexOffset: Int?
    private var uploadedMediaIDs: Set<String> = []
    private var creditedCount = 0
    private var uploadingID: String?
    let timeoutInterval: TimeInterval

    init(timeoutInterval: TimeInterval = defaultTimeout) {
        self.timeoutInterval = timeoutInterval
    }

    var hasPendingUploads: Bool { !pending.isEmpty }

    var nextExpirationDate: Date? {
        pending.first.map { $0.startedAt.addingTimeInterval(timeoutInterval) }
    }

    mutating func beginUpload(
        id: String,
        kind: TerminalAgentKind,
        baselineScreen: String,
        now: Date = Date()
    ) {
        if pending.isEmpty || activeKind != kind {
            clearAll()
            activeKind = kind
            baseline = Self.signature(for: baselineScreen)
            previous = baseline
            if baseline.highestImageIndex > 0 { firstIndexOffset = baseline.highestImageIndex }
        }
        pending.append(PendingUpload(id: id, startedAt: now))
    }

    mutating func evaluate(screen: String, now: Date = Date()) -> Evaluation {
        guard !pending.isEmpty else {
            return Evaluation(completedIDs: [], failedIDs: [], timedOutIDs: [])
        }
        let timedOut = pending.prefix { now.timeIntervalSince($0.startedAt) >= timeoutInterval }.map(\.id)
        pending.removeFirst(timedOut.count)

        // Missing snapshots and blank redraw frames carry no evidence about an in-flight
        // upload. Keep its last valid status, but still honor each paste's deadline.
        guard !pending.isEmpty, !screen.allSatisfy(\.isWhitespace) else {
            if pending.isEmpty { clearAll() }
            return Evaluation(completedIDs: [], failedIDs: [], timedOutIDs: timedOut)
        }
        let current = Self.signature(for: screen)
        var failed: [String] = []
        if !current.errorCues.isSubset(of: previous.errorCues) {
            failed.append(pending.removeFirst().id)
            uploadingID = nil
        }

        let completed = settleCompletions(current)
        previous = current
        if pending.isEmpty { clearAll() }
        return Evaluation(completedIDs: completed, failedIDs: failed, timedOutIDs: timedOut)
    }

    private mutating func settleCompletions(_ current: ScreenSignature) -> [String] {
        guard let oldest = pending.first else { return [] }
        if current.hasUploadingCue && !previous.hasUploadingCue {
            uploadingID = oldest.id
        }

        // Keep one baseline for the whole batch. A count rendered after its chip is still
        // evidence of the same attachment, even when the chip has since scrolled away.
        var additional = max(0, confirmedCount(current) - creditedCount)
        if !current.hasUploadingCue {
            if uploadingID == oldest.id { additional = max(1, additional) }
            uploadingID = nil
        }
        let completed = pending.prefix(additional).map(\.id)
        pending.removeFirst(completed.count)
        creditedCount += completed.count
        return completed
    }

    private mutating func confirmedCount(_ current: ScreenSignature) -> Int {
        var newChips = current.visibleChipCount(excluding: baseline.chipCounts)
        // Some layouts show only the latest uploaded_media filename. A redraw of an
        // already observed ID cannot consume another paste, even after scrolling.
        for key in current.chipCounts.keys where key.hasPrefix("uploaded_media_") && baseline.chipCounts[key] == nil {
            uploadedMediaIDs.insert(key)
        }
        newChips = max(newChips, uploadedMediaIDs.count)
        if baseline.chipCounts.isEmpty {
            // Some redraws reveal the individual chips after a count-only baseline.
            newChips = max(0, newChips - baseline.maxAggregateCount)
        }
        let initialCount = max(baseline.maxAggregateCount, baseline.visibleChipCount())
        let countDelta = current.maxAggregateCount - initialCount
        // A first visible #7 is evidence of one new attachment. Only a known starting
        // index makes it safe to use gaps between successive rendered indices.
        if firstIndexOffset == nil, current.highestImageIndex > 0 {
            firstIndexOffset = current.highestImageIndex - min(newChips, current.highestImageIndex)
        }
        let indexDelta = current.highestImageIndex - (firstIndexOffset ?? 0)
        return max(newChips, countDelta, indexDelta)
    }

    @discardableResult
    mutating func clearAll() -> [String] {
        let ids = pending.map(\.id)
        pending.removeAll()
        activeKind = nil
        baseline = ScreenSignature()
        previous = ScreenSignature()
        firstIndexOffset = nil
        uploadedMediaIDs.removeAll()
        creditedCount = 0
        uploadingID = nil
        return ids
    }

    static func signature(for screen: String) -> ScreenSignature {
        let lines = screen.split(whereSeparator: \.isNewline).map(normalizedRow)
        var result = ScreenSignature()
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            if read(line, into: &result) { continue }
            // A narrow terminal can split a chip or the media status across two rows.
            guard index < lines.count, line.contains("[") || line.hasPrefix("📎") else { continue }
            let next = lines[index]
            if read(line + next, into: &result) || read(line + " " + next, into: &result) {
                index += 1
            }
        }
        return result
    }

    // AGY prefixes the attachment summary with a disclosure triangle. Strip it before
    // joining wrapped rows, without treating ordinary list bullets as input prompts.
    private static func normalizedRow(_ row: Substring) -> String {
        let line = row.trimmingCharacters(in: rowBorders)
        guard let marker = line.unicodeScalars.first, disclosureMarkers.contains(marker) else { return line }
        let content = line.dropFirst().trimmingCharacters(in: .whitespaces)
        return content.unicodeScalars.first == "📎" ? content : line
    }

    private static func read(_ row: String, into result: inout ScreenSignature) -> Bool {
        guard let first = row.first else { return false }
        let prompt = promptMarkers.contains(first)
        let line = prompt ? row.dropFirst().trimmingCharacters(in: .whitespaces) : row
        let range = NSRange(line.startIndex..., in: line)
        if let error = errorPattern.firstMatch(in: line, range: range) {
            result.errorCues.insert((line as NSString).substring(with: error.range).lowercased())
            return true
        }
        if uploadingPattern.firstMatch(in: line, range: range) != nil {
            result.hasUploadingCue = true
            return true
        }
        if let count = aggregateCount(in: line, prompt: prompt) {
            result.maxAggregateCount = max(result.maxAggregateCount, count)
            return true
        }
        let matches = chipPattern.matches(in: line, range: range)
        guard !matches.isEmpty else { return false }
        let rest = chipPattern.stringByReplacingMatches(in: line, range: range, withTemplate: "")
            .trimmingCharacters(in: separators)
        let count = aggregateCount(in: rest, prompt: prompt)
        guard rest.isEmpty || count != nil || prompt else { return false }
        result.maxAggregateCount = max(result.maxAggregateCount, count ?? 0)
        for match in matches {
            recordChip((line as NSString).substring(with: match.range), in: &result)
        }
        return true
    }

    private static func recordChip(_ token: String, in result: inout ScreenSignature) {
        let range = NSRange(token.startIndex..., in: token)
        if let match = indexPattern.firstMatch(in: token, range: range),
           let number = Int((token as NSString).substring(with: match.range(at: 1))) {
            result.highestImageIndex = max(result.highestImageIndex, number)
            result.chipCounts["#\(number)"] = 1
        } else {
            var key = token.trimmingCharacters(in: chipBorders).lowercased()
            if key.hasPrefix("uploaded_media_") {
                key = String(key.prefix { $0 != "." })
                result.chipCounts[key] = 1
            } else if key.contains(".") {
                result.chipCounts[key] = 1
            } else {
                result.chipCounts[key, default: 0] += 1
            }
        }
    }

    private static func aggregateCount(in line: String, prompt: Bool) -> Int? {
        let status = prompt && line.contains("📎") ? String(line.drop(while: { $0 != "📎" })) : line
        let range = NSRange(status.startIndex..., in: status)
        guard let match = countPattern.firstMatch(in: status, range: range) else { return nil }
        return Int((status as NSString).substring(with: match.range(at: 1)))
    }

    private static let rowBorders = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "│┃║|"))
    private static let separators = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "·,|•"))
    private static let chipBorders = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "[]📎🖼📷\u{FE0F}"))
    private static let promptMarkers = Set(">❯›➜❱")
    private static let disclosureMarkers = CharacterSet(charactersIn: "▸▾▶▼►")
    private static let icon = #"(?:📎|🖼|📷)\x{FE0F}?\s*"#
    private static let media = #"(?:image|attachment|media)(?:s|\(s\))?"#
    private static let label = #"(?:(?:pasted\s+)?(?:image|img|attachment)|图片)"#
    private static let fileExtension = #"(?:png|jpe?g|webp|gif|heic)"#
    private static let countPattern = pattern(
        #"^(?:\#(icon))?(?:已附加\s*)?([1-9]\d?)\s*(?:\#(media)(?:\s+attached)?|张图片)(?:\s*\([^)]*\))*$"#
    )
    private static let chipPattern = pattern(
        #"(?:\#(icon))?\[\#(label)(?:\s*#?\s*\d+)?\]"#
        + #"|(?:\#(icon))?\[[^\[\]]{1,128}\.\#(fileExtension)\]"#
        + #"|(?:\#(icon))?(?<!\w)\#(label)\s*#\s*\d+\b"#
        + #"|(?:\#(icon))?\buploaded_media_[\w-]+(?:\.\w+)?\b"#
        + #"|\#(icon)[^\s\[\]]{1,128}\.\#(fileExtension)\b"#
    )
    private static let indexPattern = pattern(#"\#(label)\s*#?\s*(\d+)\]?$"#)
    private static let uploadingPattern = pattern(
        #"^(?:\#(icon))?(?:uploading(?:\s+(?:\d+\s+)?\#(media))?(?:\.{3}|…|\s*\d+%|$)|正在上传(?:\d+\s*张)?图片|图片上传中|上传图片中)"#
    )
    private static let errorPattern = pattern(
        #"^(?:[⚠❌✗✕!]\x{FE0F}?\s*)?(?:error[:：]\s*)?"#
        + #"(?:(?:failed to upload|error uploading)(?:\s+(?:an?\s+)?(?:\#(media)|file))?"#
        + #"|(?:\#(media)\s+)?upload failed|failed to paste image"#
        + #"|no image (?:found )?in clipboard|clipboard has no image|image too large|unsupported image format|(?:图片)?上传失败)"#
        + #"(?=\s*(?:$|[:：,，。!！…(（]|\.{1,3}(?:\s|$)|-\s))"#
    )

    private static func pattern(_ source: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: source, options: [.caseInsensitive])
        } catch {
            preconditionFailure("Invalid image upload pattern \(source): \(error)")
        }
    }
}
