import Foundation

nonisolated struct TerminalSecretPlaceholderToken: Equatable, Sendable {
    let range: Range<String.Index>
    let rawToken: String
    let secretName: String
    let encoding: TerminalSecretSlotEncoding
}

nonisolated struct TerminalSecretDisplayRule: Equatable, Sendable {
    let secret: String
    let placeholderLabel: String
}

nonisolated struct TerminalSecretPlaceholderExpansion: Equatable, Sendable {
    let expandedText: String
    let redactedText: String
    let expandedBytes: [UInt8]
    let redactedBytes: [UInt8]
    let displayRules: [TerminalSecretDisplayRule]
    let valuesToRedact: [String]
}

nonisolated enum TerminalSecretNameResolution: Equatable, Sendable {
    case found(MuseTermSecretEntry)
    case protectedInputUnsupported(MuseTermSecretEntry)
    case ambiguous([MuseTermSecretEntry])
    case notFound
}

nonisolated enum TerminalSecretPlaceholder {
    /// Matches `${SECRET:<name>}` or `${SECRET:<name>:<encoding>}` where `<encoding>` is one of
    /// `raw`, `json`, `json_string`, `base64`, `shell`, `shell_single`.
    static let pattern = #"\$\{SECRET:([^}{}:\r\n\x00]{1,128})(?::(raw|json|json_string|base64|shell|shell_single))?\}"#
    private static let regex: NSRegularExpression = {
        do { return try NSRegularExpression(pattern: pattern) }
        catch { preconditionFailure("Invalid secret placeholder pattern") }
    }()

    /// Outbound / network exfiltration commands that MUST always require explicit user
    /// confirmation even when a secret has been trusted for the current tab session.
    private static let forcedReapprovalPattern =
        #"(?i)(?:^|[;&|\s(`])(?:curl|wget|nc|ncat|netcat|socat|scp|rsync|ssh|sftp|ftp|telnet|dig|nslookup|rclone|sendmail|mailx?)\b"#
    private static let forcedReapprovalRegex: NSRegularExpression = {
        do { return try NSRegularExpression(pattern: forcedReapprovalPattern) }
        catch { preconditionFailure("Invalid forced reapproval pattern") }
    }()

    static func containsPlaceholder(_ text: String) -> Bool {
        guard text.contains("${SECRET:") else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    static func parse(_ text: String) -> [TerminalSecretPlaceholderToken] {
        guard text.contains("${SECRET:") else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var tokens: [TerminalSecretPlaceholderToken] = []
        for match in regex.matches(in: text, range: range) {
            guard let fullRange = Range(match.range, in: text),
                  let nameRange = Range(match.range(at: 1), in: text) else { continue }
            let secretName = String(text[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !secretName.isEmpty else { continue }
            let encoding: TerminalSecretSlotEncoding
            if match.range(at: 2).location != NSNotFound,
               let encRange = Range(match.range(at: 2), in: text) {
                switch String(text[encRange]) {
                case "json", "json_string":
                    encoding = .jsonString
                case "base64":
                    encoding = .base64
                case "shell", "shell_single":
                    encoding = .shellSingle
                default:
                    encoding = .raw
                }
            } else {
                encoding = .raw
            }
            tokens.append(TerminalSecretPlaceholderToken(
                range: fullRange,
                rawToken: String(text[fullRange]),
                secretName: secretName,
                encoding: encoding
            ))
        }
        return tokens
    }

    static func displayLabel(forSecretName name: String) -> String {
        "${SECRET:\(name)}"
    }

    static func resolve(name: String, in entries: [MuseTermSecretEntry]) -> TerminalSecretNameResolution {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .notFound }

        // 1. Exact reference match (e.g. ${SECRET:muse-secret-ref:<uuid>})
        if let byRef = entries.first(where: { $0.reference.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return byRef.valueType == .text ? .found(byRef) : .protectedInputUnsupported(byRef)
        }

        // 2. Exact case-sensitive name match
        let exact = entries.filter { $0.name == trimmed }
        if exact.count == 1, let only = exact.first {
            return only.valueType == .text ? .found(only) : .protectedInputUnsupported(only)
        }
        if exact.count > 1 {
            let textMatches = exact.filter { $0.valueType == .text }
            if textMatches.count == 1, let only = textMatches.first { return .found(only) }
            return .ambiguous(textMatches.isEmpty ? exact : textMatches)
        }

        // 3. Unique case-insensitive name match
        let caseInsensitive = entries.filter { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        if caseInsensitive.count == 1, let only = caseInsensitive.first {
            return only.valueType == .text ? .found(only) : .protectedInputUnsupported(only)
        }
        if caseInsensitive.count > 1 {
            let textMatches = caseInsensitive.filter { $0.valueType == .text }
            if textMatches.count == 1, let only = textMatches.first { return .found(only) }
            return .ambiguous(textMatches.isEmpty ? caseInsensitive : textMatches)
        }

        return .notFound
    }

    static func missingSecretErrorMessage(
        requestedName: String,
        entries: [MuseTermSecretEntry]
    ) -> String {
        let names = entries
            .filter { $0.valueType == .text }
            .map(\.name)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if names.isEmpty {
            return "secret_not_found: No secret named \"\(requestedName)\" in MuseTerm vault (vault currently has no text secrets). Call secret_request(name: \"\(requestedName)\", purpose: ...) so the user can add or generate it natively."
        }
        let preview = names.prefix(20).joined(separator: ", ")
        let suffix = names.count > 20 ? " (+\(names.count - 20) more)" : ""
        return "secret_not_found: No secret named \"\(requestedName)\" in MuseTerm vault. Available secret names: \(preview)\(suffix). Retry with ${SECRET:<exact_name>} or call secret_request(name, purpose)."
    }

    static func ambiguousSecretErrorMessage(
        requestedName: String,
        matches: [MuseTermSecretEntry]
    ) -> String {
        let refs = matches.map { "\($0.name) (\($0.reference))" }.joined(separator: ", ")
        return "secret_name_ambiguous: Multiple secrets match \"\(requestedName)\": \(refs). Use the exact name or ${SECRET:<muse-secret-ref:uuid>}."
    }

    static func requiresForcedReapproval(for command: String) -> Bool {
        let range = NSRange(command.startIndex..., in: command)
        return forcedReapprovalRegex.firstMatch(in: command, range: range) != nil
    }

    /// Replaces resolved `${SECRET:...}` tokens in `text`. Unresolved token indices (if any,
    /// e.g. during best-effort manual paste) are left untouched.
    static func expand(
        text: String,
        tokens: [TerminalSecretPlaceholderToken],
        resolvedByTokenIndex: [Int: (entry: MuseTermSecretEntry, value: String)],
        addHistorySpaceIfSubmitting: Bool,
        submit: Bool
    ) throws -> TerminalSecretPlaceholderExpansion {
        var expanded = text
        var redacted = text
        var displayRules: [TerminalSecretDisplayRule] = []
        var valuesToRedact: [String] = []

        // Replace from back to front so String.Index ranges remain valid.
        for index in tokens.indices.reversed() {
            guard let resolved = resolvedByTokenIndex[index] else { continue }
            let token = tokens[index]
            guard !resolved.value.isEmpty else {
                throw TerminalSecretTabError.secretNotFound
            }
            let encoded = token.encoding.encode(resolved.value)
            let label = displayLabel(forSecretName: resolved.entry.name)
            expanded.replaceSubrange(token.range, with: encoded)
            redacted.replaceSubrange(token.range, with: label)
            displayRules.append(TerminalSecretDisplayRule(secret: resolved.value, placeholderLabel: label))
            valuesToRedact.append(resolved.value)
            if encoded != resolved.value {
                displayRules.append(TerminalSecretDisplayRule(secret: encoded, placeholderLabel: label))
                valuesToRedact.append(encoded)
            }
        }

        let isBarePrompt: Bool = {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return tokens.count == 1 && trimmed == tokens[0].rawToken
        }()
        let finalExpanded: String
        let finalRedacted: String
        if addHistorySpaceIfSubmitting, submit, !isBarePrompt,
           !expanded.hasPrefix(" "), !expanded.hasPrefix("\t") {
            finalExpanded = " " + expanded
            finalRedacted = " " + redacted
        } else {
            finalExpanded = expanded
            finalRedacted = redacted
        }

        guard let expandedBytes = TerminalToolInput.bytes(
            text: finalExpanded,
            key: nil,
            rawBytes: nil,
            submit: submit
        ), let redactedBytes = TerminalToolInput.bytes(
            text: finalRedacted,
            key: nil,
            rawBytes: nil,
            submit: submit
        ) else {
            throw TerminalSecretTabError.invalidCommand
        }

        return TerminalSecretPlaceholderExpansion(
            expandedText: finalExpanded,
            redactedText: finalRedacted,
            expandedBytes: expandedBytes,
            redactedBytes: redactedBytes,
            displayRules: displayRules.reversed(),
            valuesToRedact: valuesToRedact.reversed()
        )
    }
}

/// Real-time streaming PTY output masker that replaces plaintext secrets injected into a tab
/// with their `${SECRET:<name>}` placeholder BEFORE bytes are fed into the terminal emulator.
///
/// - Zero-cost fast path when no secrets have been registered in the tab (`isEmpty == true`).
/// - Handles arbitrary chunk splits across PTY reads and SSH packets via a bounded prefix buffer.
/// - Matches optional terminal column-wrap `\r`/`\n` breaks inside secrets of length >= 6.
nonisolated final class TerminalSecretDisplayMasker: @unchecked Sendable {
    private struct CompiledRule {
        let needle: [UInt8]
        let replacement: [UInt8]
        let allowLineWrap: Bool
    }

    private enum MatchOutcome {
        case matched(endIndex: Int)
        case partial
        case none
    }

    private let lock = NSLock()
    private var rules: [CompiledRule] = []
    private var seenNeedles: Set<[UInt8]> = []
    private var pending: [UInt8] = []
    private var maxNeedleLength = 0
    private let maxRules = 128

    var isEmpty: Bool {
        lock.withLock { rules.isEmpty }
    }

    var hasPendingBytes: Bool {
        lock.withLock { !pending.isEmpty }
    }

    func register(secret: String, placeholderLabel: String) {
        let replacement = Array(placeholderLabel.utf8)
        guard !replacement.isEmpty else { return }
        let candidates = Self.variants(of: secret)
        guard !candidates.isEmpty else { return }
        lock.withLock {
            var changed = false
            for candidate in candidates {
                let needle = Array(candidate.utf8)
                guard !seenNeedles.contains(needle) else { continue }
                seenNeedles.insert(needle)
                let allowWrap = needle.count >= 6
                    && needle.count <= 256
                    && !needle.contains(0x0A)
                    && !needle.contains(0x0D)
                rules.append(CompiledRule(
                    needle: needle,
                    replacement: replacement,
                    allowLineWrap: allowWrap
                ))
                changed = true
                if rules.count > maxRules {
                    let removed = rules.removeFirst()
                    seenNeedles.remove(removed.needle)
                }
            }
            if changed {
                rules.sort { $0.needle.count > $1.needle.count }
                maxNeedleLength = rules.first?.needle.count ?? 0
            }
        }
    }

    func register(rules newRules: [TerminalSecretDisplayRule]) {
        for rule in newRules {
            register(secret: rule.secret, placeholderLabel: rule.placeholderLabel)
        }
    }

    func reset() {
        lock.withLock {
            rules.removeAll()
            seenNeedles.removeAll()
            pending.removeAll()
            maxNeedleLength = 0
        }
    }

    /// Streams incoming PTY output bytes through the masker. Complete matches are replaced
    /// immediately with `${SECRET:<name>}`; if the tail of `slice` is a partial prefix of a
    /// registered secret, that tail is held in `pending` until either the next chunk arrives
    /// or `flushPending()` is called on a short timer.
    func process(_ slice: ArraySlice<UInt8>) -> [UInt8] {
        guard !slice.isEmpty else { return [] }
        return lock.withLock {
            guard !rules.isEmpty else { return Array(slice) }
            pending.append(contentsOf: slice)
            let (emitted, remainderStart) = scanBuffer(pending, allowPartialTail: true)
            if remainderStart >= pending.count {
                pending.removeAll(keepingCapacity: true)
            } else if remainderStart > 0 {
                pending.removeFirst(remainderStart)
            }
            // Safety cap: never hold more than 2x the longest secret + wrap slack.
            let maxPending = max(64, maxNeedleLength * 2)
            if pending.count > maxPending {
                let overflow = pending.count - maxPending
                var combined = emitted
                combined.append(contentsOf: pending[..<overflow])
                pending.removeFirst(overflow)
                return combined
            }
            return emitted
        }
    }

    /// Flushes any held partial-prefix bytes (guaranteed not to be a full secret match).
    func flushPending() -> [UInt8] {
        lock.withLock {
            guard !pending.isEmpty else { return [] }
            let (emitted, _) = scanBuffer(pending, allowPartialTail: false)
            pending.removeAll(keepingCapacity: true)
            return emitted
        }
    }

    /// Stateless one-shot masking (e.g. for historical replay chunks).
    func maskComplete(_ slice: ArraySlice<UInt8>) -> [UInt8] {
        guard !slice.isEmpty else { return [] }
        return lock.withLock {
            guard !rules.isEmpty else { return Array(slice) }
            let buffer = Array(slice)
            let (emitted, _) = scanBuffer(buffer, allowPartialTail: false)
            return emitted
        }
    }

    private func scanBuffer(_ buffer: [UInt8], allowPartialTail: Bool) -> (emitted: [UInt8], remainderStart: Int) {
        let count = buffer.count
        var output: [UInt8] = []
        output.reserveCapacity(count)
        var i = 0
        while i < count {
            var matchedReplacement: [UInt8]?
            var matchedEnd = i
            var hasPartial = false

            for rule in rules {
                if buffer[i] != rule.needle[0] { continue }
                switch Self.match(rule: rule, in: buffer, at: i) {
                case .matched(let endIndex):
                    matchedReplacement = rule.replacement
                    matchedEnd = endIndex
                    break
                case .partial:
                    if allowPartialTail {
                        hasPartial = true
                    }
                case .none:
                    break
                }
                if matchedReplacement != nil { break }
            }

            if let replacement = matchedReplacement {
                output.append(contentsOf: replacement)
                i = matchedEnd
            } else if hasPartial {
                return (output, i)
            } else {
                output.append(buffer[i])
                i += 1
            }
        }
        return (output, count)
    }

    private static func match(rule: CompiledRule, in buffer: [UInt8], at start: Int) -> MatchOutcome {
        let needle = rule.needle
        let nCount = needle.count
        let bCount = buffer.count
        guard start < bCount, buffer[start] == needle[0] else { return .none }
        if !rule.allowLineWrap {
            var j = 1
            var b = start + 1
            while j < nCount {
                guard b < bCount else { return .partial }
                if buffer[b] != needle[j] { return .none }
                j += 1
                b += 1
            }
            return .matched(endIndex: b)
        }

        // Allow optional terminal column-wrap breaks (\r, \n, \r\n) between secret bytes.
        var j = 1
        var b = start + 1
        while j < nCount {
            var skippedWrap = 0
            while b < bCount && skippedWrap < 2 && (buffer[b] == 0x0D || buffer[b] == 0x0A) {
                b += 1
                skippedWrap += 1
            }
            guard b < bCount else { return .partial }
            if buffer[b] != needle[j] { return .none }
            j += 1
            b += 1
        }
        return .matched(endIndex: b)
    }

    private static func variants(of raw: String) -> [String] {
        var result: [String] = []
        func appendIfSafe(_ value: String) {
            guard value.utf8.count >= 4, value.utf8.count <= 16_384, !result.contains(value) else { return }
            result.append(value)
        }
        appendIfSafe(raw)
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed != raw { appendIfSafe(trimmed) }
        let base = trimmed.isEmpty ? raw : trimmed
        if base.utf8.count >= 4 {
            let b64 = Data(base.utf8).base64EncodedString()
            appendIfSafe(b64)
            let b64NoPad = b64.replacingOccurrences(of: "=", with: "")
            if b64NoPad != b64 { appendIfSafe(b64NoPad) }
            if let urlEncoded = base.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               urlEncoded != base {
                appendIfSafe(urlEncoded)
            }
            if let jsonData = try? JSONEncoder().encode(base),
               let jsonString = String(data: jsonData, encoding: .utf8),
               jsonString.count >= 2 {
                let inner = String(jsonString.dropFirst().dropLast())
                if inner != base { appendIfSafe(inner) }
            }
        }
        return result
    }
}
