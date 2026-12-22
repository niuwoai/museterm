import Foundation

enum RunbookSensitiveRedactor {
    nonisolated private static let replacement = "[REDACTED]"

    private struct CompiledRule {
        let regex: NSRegularExpression
        let replacement: String
        let trigger: Trigger

        enum Trigger {
            case privateKey
            case authorizationBearer
            case keywordAssignment
            case keywordFlag
            case urlUserInfo
            case akia
            case asia
            case githubClassic
            case githubPat
            case openAIKey
            case stripeKey
            case googleAPIKey
            case npmToken
            case slackToken
            case jwt

            nonisolated func matches(mask: UInt32) -> Bool {
                switch self {
                case .privateKey:          return (mask & (1 << 0)) != 0
                case .authorizationBearer: return (mask & (1 << 1)) != 0
                case .keywordAssignment:   return (mask & ((1 << 2) | (1 << 4))) == ((1 << 2) | (1 << 4))
                case .keywordFlag:         return (mask & ((1 << 3) | (1 << 4))) == ((1 << 3) | (1 << 4))
                case .urlUserInfo:         return (mask & ((1 << 5) | (1 << 6))) == ((1 << 5) | (1 << 6))
                case .akia:                return (mask & (1 << 7)) != 0
                case .asia:                return (mask & (1 << 8)) != 0
                case .githubClassic:       return (mask & (1 << 9)) != 0
                case .githubPat:           return (mask & (1 << 10)) != 0
                case .openAIKey:           return (mask & (1 << 11)) != 0
                case .stripeKey:           return (mask & (1 << 12)) != 0
                case .googleAPIKey:        return (mask & (1 << 13)) != 0
                case .npmToken:            return (mask & (1 << 14)) != 0
                case .slackToken:          return (mask & (1 << 15)) != 0
                case .jwt:                 return (mask & (1 << 16)) != 0
                }
            }
        }
    }

    nonisolated private static let patterns: [(String, String, CompiledRule.Trigger)] = [
        (#"(?s)-----BEGIN [A-Z ]*PRIVATE KEY-----.*?-----END [A-Z ]*PRIVATE KEY-----"#, replacement, .privateKey),
        (#"(?i)(authorization:\s*bearer\s+)[A-Za-z0-9._~+/=-]+"#, "$1\(replacement)", .authorizationBearer),
        (#"(?i)\b((?:api[_-]?key|token|secret|password|passwd|pwd)\s*[:=]\s*)['"]?[^'"\s]+['"]?"#, "$1\(replacement)", .keywordAssignment),
        (#"(?i)(^|\s)(--(?:api[_-]?key|token|secret|password|passwd|pwd)(?:=|\s+))['"]?[^'"\s]+['"]?"#, "$1$2\(replacement)", .keywordFlag),
        (#"(?i)\b([a-z][a-z0-9+.-]*://[^/\s:@]+:)[^@\s/]+(@)"#, "$1\(replacement)$2", .urlUserInfo),
        (#"\bAKIA[0-9A-Z]{16}\b"#, replacement, .akia),
        (#"\bASIA[0-9A-Z]{16}\b"#, replacement, .asia),
        (#"\bgh[pousr]_[A-Za-z0-9_]{20,}\b"#, replacement, .githubClassic),
        (#"\bgithub_pat_[A-Za-z0-9_]{20,}\b"#, replacement, .githubPat),
        (#"\bsk-[A-Za-z0-9_-]{20,}\b"#, replacement, .openAIKey),
        (#"\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b"#, replacement, .stripeKey),
        (#"\bAIza[0-9A-Za-z_-]{35}\b"#, replacement, .googleAPIKey),
        (#"\bnpm_[A-Za-z0-9]{36}\b"#, replacement, .npmToken),
        (#"(?i)\b(xox[baprs]-[A-Za-z0-9-]{20,})\b"#, replacement, .slackToken),
        (#"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"#, replacement, .jwt)
    ]
    nonisolated private static let compiledPatterns: [CompiledRule] =
        patterns.map { pattern, replacement, trigger in
            guard let expression = try? NSRegularExpression(pattern: pattern) else {
                preconditionFailure("Invalid built-in redaction pattern")
            }
            return CompiledRule(regex: expression, replacement: replacement, trigger: trigger)
        }

    nonisolated static func redact(_ text: String) -> String {
        redact(text, quotedAssignmentRegex: nil, quotedAssignmentTemplate: nil)
    }

    /// Unified redaction path shared with `TerminalSecretBoundary`.
    /// When `quotedAssignmentRegex` is provided, it runs before the runbook rules
    /// (matching `TerminalSecretBoundary.redact`'s exact precedence), and for large
    /// inputs (> 4 KiB) regexes only run on the localized line spans where a real
    /// trigger candidate was detected in a single O(n) UTF-8 pass.
    nonisolated static func redact(
        _ text: String,
        quotedAssignmentRegex: NSRegularExpression?,
        quotedAssignmentTemplate: String?
    ) -> String {
        guard text.utf8.count >= 5 else { return text }

        if text.utf8.count <= largeTextSpanThreshold {
            var current = text
            if let quotedRegex = quotedAssignmentRegex,
               let quotedTemplate = quotedAssignmentTemplate,
               hasQuotedAssignmentCandidate(in: current) {
                current = quotedRegex.stringByReplacingMatches(
                    in: current,
                    range: NSRange(current.startIndex..., in: current),
                    withTemplate: quotedTemplate
                )
            }
            let mask = scanTriggers(current)
            guard mask != 0 else { return current }
            return applyRunbookRules(to: current, initialMask: mask)
        }

        // Large-text path: handle the single multi-line body rule (PEM private key)
        // only when its literal header is present, then localize all remaining rules
        // to the exact line spans that contain candidate triggers.
        var current = text
        let initialScan = scanCandidateSpans(
            in: current,
            includeQuotedAssignment: quotedAssignmentRegex != nil
        )
        if initialScan.hasPrivateKey {
            let privateKeyRule = compiledPatterns[0]
            let updated = privateKeyRule.regex.stringByReplacingMatches(
                in: current,
                range: NSRange(current.startIndex..., in: current),
                withTemplate: privateKeyRule.replacement
            )
            if updated != current {
                current = updated
                let rescan = scanCandidateSpans(
                    in: current,
                    includeQuotedAssignment: quotedAssignmentRegex != nil
                )
                return redactCandidateSpans(
                    in: current,
                    spans: rescan.spans,
                    quotedAssignmentRegex: quotedAssignmentRegex,
                    quotedAssignmentTemplate: quotedAssignmentTemplate
                )
            }
        }
        return redactCandidateSpans(
            in: current,
            spans: initialScan.spans,
            quotedAssignmentRegex: quotedAssignmentRegex,
            quotedAssignmentTemplate: quotedAssignmentTemplate
        )
    }

    nonisolated private static let largeTextSpanThreshold = 4_096

    private struct CandidateSpan {
        var startByte: Int
        var endByte: Int
        var mask: UInt32
        var needsQuotedAssignment: Bool
    }

    nonisolated private static func applyRunbookRules(to text: String, initialMask: UInt32) -> String {
        var current = text
        var mask = initialMask
        for rule in compiledPatterns {
            guard rule.trigger.matches(mask: mask) else { continue }
            let updated = rule.regex.stringByReplacingMatches(
                in: current,
                range: NSRange(current.startIndex..., in: current),
                withTemplate: rule.replacement
            )
            if updated != current {
                current = updated
                mask = scanTriggers(current)
                if mask == 0 { break }
            }
        }
        return current
    }

    nonisolated private static func redactCandidateSpans(
        in text: String,
        spans: [CandidateSpan],
        quotedAssignmentRegex: NSRegularExpression?,
        quotedAssignmentTemplate: String?
    ) -> String {
        guard !spans.isEmpty else { return text }

        let totalBytes = text.utf8.count
        var result: String?
        var cursorByte = 0
        var cursorIndex = text.startIndex

        for span in spans {
            let startIndex = text.utf8.index(cursorIndex, offsetBy: span.startByte - cursorByte)
            let endIndex = text.utf8.index(startIndex, offsetBy: span.endByte - span.startByte)
            let rawSlice = String(text[startIndex..<endIndex])
            var updatedSlice = rawSlice
            var runbookMask = span.mask

            if span.needsQuotedAssignment,
               let quotedRegex = quotedAssignmentRegex,
               let quotedTemplate = quotedAssignmentTemplate {
                // `quotedAssignmentPattern` ends with `(?:\2|$)` where `$` matches end of
                // string or right before a trailing `\n`. When this span is not at the true
                // end of `text`, append a single trailing space sentinel so an unclosed quote
                // mid-string cannot falsely match `$`.
                let needsEndSentinel = span.endByte < totalBytes
                let subject = needsEndSentinel ? (updatedSlice + " ") : updatedSlice
                let replaced = quotedRegex.stringByReplacingMatches(
                    in: subject,
                    range: NSRange(subject.startIndex..., in: subject),
                    withTemplate: quotedTemplate
                )
                let cleaned = needsEndSentinel ? String(replaced.dropLast()) : replaced
                if cleaned != updatedSlice {
                    updatedSlice = cleaned
                    runbookMask = scanTriggers(updatedSlice)
                }
            }

            if runbookMask != 0 {
                updatedSlice = applyRunbookRules(to: updatedSlice, initialMask: runbookMask)
            }

            if updatedSlice != rawSlice {
                if result == nil {
                    var buffer = String()
                    buffer.reserveCapacity(totalBytes)
                    buffer.append(contentsOf: text[text.startIndex..<startIndex])
                    result = buffer
                } else {
                    result?.append(contentsOf: text[cursorIndex..<startIndex])
                }
                result?.append(updatedSlice)
                cursorIndex = endIndex
                cursorByte = span.endByte
            } else if result != nil {
                result?.append(contentsOf: text[cursorIndex..<endIndex])
                cursorIndex = endIndex
                cursorByte = span.endByte
            } else {
                cursorIndex = endIndex
                cursorByte = span.endByte
            }
        }

        if var built = result {
            if cursorIndex < text.endIndex {
                built.append(contentsOf: text[cursorIndex..<text.endIndex])
            }
            return built
        }
        return text
    }

    nonisolated static func containsSensitiveData(_ text: String) -> Bool {
        !text.isEmpty && redact(text) != text
    }

    nonisolated static func containsSensitiveKeyword(in text: String) -> Bool {
        withUTF8Bytes(text) { bytes in
            containsKeyword(in: bytes)
        }
    }

    nonisolated static func hasQuotedAssignmentCandidate(in text: String) -> Bool {
        guard text.utf8.count >= 5 else { return false }
        return withUTF8Bytes(text) { bytes in
            let count = bytes.count
            var i = 0
            while i < count {
                let b = bytes[i]
                if b == 0x2D && i + 1 < count && bytes[i + 1] == 0x2D {
                    if quotedFlagValueStart(in: bytes, at: i) != nil {
                        return true
                    }
                } else if quotedAssignmentValueStart(in: bytes, at: i) != nil {
                    return true
                }
                i += 1
            }
            return false
        }
    }

    nonisolated static func withUTF8Bytes<R>(_ text: String, _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        if let result = text.utf8.withContiguousStorageIfAvailable(body) {
            return result
        }
        let array = Array(text.utf8)
        return array.withUnsafeBufferPointer(body)
    }

    nonisolated private static let bitPrivateKey: UInt32          = 1 << 0
    nonisolated private static let bitAuthorization: UInt32       = 1 << 1
    nonisolated private static let bitColonOrEquals: UInt32       = 1 << 2
    nonisolated private static let bitDoubleDash: UInt32          = 1 << 3
    nonisolated private static let bitKeyword: UInt32             = 1 << 4
    nonisolated private static let bitSchemeSep: UInt32           = 1 << 5
    nonisolated private static let bitAtSign: UInt32              = 1 << 6
    nonisolated private static let bitAKIA: UInt32                = 1 << 7
    nonisolated private static let bitASIA: UInt32                = 1 << 8
    nonisolated private static let bitGitHubClassic: UInt32       = 1 << 9
    nonisolated private static let bitGitHubPat: UInt32           = 1 << 10
    nonisolated private static let bitOpenAIKey: UInt32           = 1 << 11
    nonisolated private static let bitStripeKey: UInt32           = 1 << 12
    nonisolated private static let bitGoogleKey: UInt32           = 1 << 13
    nonisolated private static let bitNpmToken: UInt32            = 1 << 14
    nonisolated private static let bitSlackToken: UInt32          = 1 << 15
    nonisolated private static let bitJWT: UInt32                 = 1 << 16

    nonisolated private static let maskKeywordAssignment = bitColonOrEquals | bitKeyword
    nonisolated private static let maskKeywordFlag       = bitDoubleDash | bitKeyword
    nonisolated private static let maskURLUserInfo       = bitSchemeSep | bitAtSign

    nonisolated private static func lower(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
    }

    nonisolated private static func isASCIIWord(_ byte: UInt8) -> Bool {
        (byte >= 0x30 && byte <= 0x39)
            || (byte >= 0x41 && byte <= 0x5A)
            || (byte >= 0x61 && byte <= 0x7A)
            || byte == 0x5F
    }

    nonisolated private static func isOpenAIKeyBodyByte(_ byte: UInt8) -> Bool {
        isASCIIWord(byte) || byte == 0x2D
    }

    /// Conservatively treats any non-ASCII byte (>= 0x80) as potential whitespace
    /// so ICU `\s` matches (e.g. NBSP) are never skipped.
    nonisolated private static func isPotentialWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0B || byte == 0x0C || byte >= 0x80
    }

    nonisolated private static func matchesASCII(
        _ bytes: UnsafeBufferPointer<UInt8>,
        at index: Int,
        _ literal: StaticString,
        caseInsensitive: Bool
    ) -> Bool {
        let count = literal.utf8CodeUnitCount
        guard index + count <= bytes.count else { return false }
        return literal.withUTF8Buffer { needle in
            if caseInsensitive {
                for offset in 0..<count {
                    if lower(bytes[index + offset]) != needle[offset] { return false }
                }
            } else {
                for offset in 0..<count {
                    if bytes[index + offset] != needle[offset] { return false }
                }
            }
            return true
        }
    }

    /// Matches an exact sensitive keyword at an ASCII word boundary.
    /// Returns the byte offset immediately after the keyword if matched.
    nonisolated private static func matchKeywordEnd(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int,
        includeAccessRefresh: Bool
    ) -> Int? {
        guard index == 0 || !isASCIIWord(bytes[index - 1]) || (includeAccessRefresh && bytes[index - 1] == 0x5F) else { return nil }
        let count = bytes.count
        let end: Int
        switch lower(bytes[index]) {
        case 0x61: // 'a' -> api[_-]?key | access[_-]?token
            if matchesASCII(bytes, at: index, "api", caseInsensitive: true) {
                var pos = index + 3
                if pos < count && (bytes[pos] == 0x5F || bytes[pos] == 0x2D) { pos += 1 }
                guard matchesASCII(bytes, at: pos, "key", caseInsensitive: true) else { return nil }
                end = pos + 3
            } else if includeAccessRefresh && matchesASCII(bytes, at: index, "access", caseInsensitive: true) {
                var pos = index + 6
                if pos < count && (bytes[pos] == 0x5F || bytes[pos] == 0x2D) { pos += 1 }
                guard matchesASCII(bytes, at: pos, "token", caseInsensitive: true) else { return nil }
                end = pos + 5
            } else {
                return nil
            }
        case 0x72: // 'r' -> refresh[_-]?token
            guard includeAccessRefresh && matchesASCII(bytes, at: index, "refresh", caseInsensitive: true) else {
                return nil
            }
            var pos = index + 7
            if pos < count && (bytes[pos] == 0x5F || bytes[pos] == 0x2D) { pos += 1 }
            guard matchesASCII(bytes, at: pos, "token", caseInsensitive: true) else { return nil }
            end = pos + 5
        case 0x74: // 't' -> token
            guard matchesASCII(bytes, at: index, "token", caseInsensitive: true) else { return nil }
            end = index + 5
        case 0x73: // 's' -> secret
            guard matchesASCII(bytes, at: index, "secret", caseInsensitive: true) else { return nil }
            end = index + 6
        case 0x70: // 'p' -> password | passwd | pwd
            if matchesASCII(bytes, at: index, "password", caseInsensitive: true) {
                end = index + 8
            } else if matchesASCII(bytes, at: index, "passwd", caseInsensitive: true) {
                end = index + 6
            } else if matchesASCII(bytes, at: index, "pwd", caseInsensitive: true) {
                end = index + 3
            } else {
                return nil
            }
        default:
            return nil
        }
        guard end == count || !isASCIIWord(bytes[end]) else { return nil }
        return end
    }

    /// Checks `keyword["']?\s*[:=]\s*["']` and returns the byte index of the opening quote.
    nonisolated private static func quotedAssignmentValueStart(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Int? {
        guard let end = matchKeywordEnd(in: bytes, at: index, includeAccessRefresh: true) else { return nil }
        let count = bytes.count
        var pos = end
        if pos < count && (bytes[pos] == 0x22 || bytes[pos] == 0x27) { pos += 1 }
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard pos < count && (bytes[pos] == 0x3A || bytes[pos] == 0x3D) else { return nil }
        pos += 1
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard pos < count && (bytes[pos] == 0x22 || bytes[pos] == 0x27) else { return nil }
        return pos
    }

    /// Checks `(^|\s)--keyword(=|\s+)["']` and returns the byte index of the opening quote.
    nonisolated private static func quotedFlagValueStart(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Int? {
        guard index == 0 || isPotentialWhitespace(bytes[index - 1]) else { return nil }
        guard let end = matchKeywordEnd(in: bytes, at: index + 2, includeAccessRefresh: false) else { return nil }
        let count = bytes.count
        var pos = end
        guard pos < count else { return nil }
        if bytes[pos] == 0x3D {
            pos += 1
        } else if isPotentialWhitespace(bytes[pos]) {
            while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        } else {
            return nil
        }
        guard pos < count && (bytes[pos] == 0x22 || bytes[pos] == 0x27) else { return nil }
        return pos
    }

    /// Checks `\bkeyword\s*[:=]\s*\S` and returns the byte index of the value start.
    nonisolated private static func keywordAssignmentValueStart(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Int? {
        guard let end = matchKeywordEnd(in: bytes, at: index, includeAccessRefresh: false) else { return nil }
        let count = bytes.count
        var pos = end
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard pos < count && (bytes[pos] == 0x3A || bytes[pos] == 0x3D) else { return nil }
        pos += 1
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard pos < count else { return nil }
        return pos
    }

    /// Checks `(^|\s)--keyword(=|\s+)\S` and returns the byte index of the value start.
    nonisolated private static func keywordFlagValueStart(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Int? {
        guard index == 0 || isPotentialWhitespace(bytes[index - 1]) else { return nil }
        guard let end = matchKeywordEnd(in: bytes, at: index + 2, includeAccessRefresh: false) else { return nil }
        let count = bytes.count
        var pos = end
        guard pos < count else { return nil }
        if bytes[pos] == 0x3D {
            pos += 1
        } else if isPotentialWhitespace(bytes[pos]) {
            while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        } else {
            return nil
        }
        guard pos < count else { return nil }
        return pos
    }

    /// Checks `authorization:\s*bearer\s+` and returns the byte index of the token start.
    nonisolated private static func authorizationBearerValueStart(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Int? {
        guard matchesASCII(bytes, at: index, "authorization:", caseInsensitive: true) else { return nil }
        let count = bytes.count
        var pos = index + 14
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard matchesASCII(bytes, at: pos, "bearer", caseInsensitive: true) else { return nil }
        pos += 6
        guard pos < count && isPotentialWhitespace(bytes[pos]) else { return nil }
        while pos < count && isPotentialWhitespace(bytes[pos]) { pos += 1 }
        guard pos < count else { return nil }
        return pos
    }

    /// Checks whether `://` at `index` is followed by `user:pass@` before any `/` or whitespace.
    nonisolated private static func hasURLUserInfo(
        in bytes: UnsafeBufferPointer<UInt8>,
        atSchemeSep index: Int
    ) -> Bool {
        let count = bytes.count
        var pos = index + 3
        var sawColon = false
        var sawUser = false
        var sawPass = false
        while pos < count {
            let b = bytes[pos]
            if b == 0x2F || b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                return false
            }
            if b == 0x40 { // '@'
                return sawColon && sawPass
            }
            if b == 0x3A { // ':'
                if sawColon { return false }
                guard sawUser else { return false }
                sawColon = true
            } else if sawColon {
                sawPass = true
            } else {
                sawUser = true
            }
            pos += 1
        }
        return false
    }

    nonisolated private static func hasOpenAIKeyCandidate(
        in bytes: UnsafeBufferPointer<UInt8>,
        at index: Int
    ) -> Bool {
        guard index == 0 || !isASCIIWord(bytes[index - 1]) else { return false }
        let count = bytes.count
        guard index + 23 <= count, bytes[index + 1] == 0x6B, bytes[index + 2] == 0x2D else { return false }
        for offset in 3..<23 {
            if !isOpenAIKeyBodyByte(bytes[index + offset]) { return false }
        }
        return true
    }

    nonisolated private static func containsKeyword(in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        var i = 0
        while i < count {
            if matchKeywordEnd(in: bytes, at: i, includeAccessRefresh: true) != nil {
                return true
            }
            i += 1
        }
        return false
    }

    nonisolated private static func lineEnd(in bytes: UnsafeBufferPointer<UInt8>, from index: Int) -> Int {
        let count = bytes.count
        var pos = index
        while pos < count {
            if bytes[pos] == 0x0A { return pos + 1 }
            pos += 1
        }
        return count
    }

    nonisolated private static func scanCandidateSpans(
        in text: String,
        includeQuotedAssignment: Bool
    ) -> (hasPrivateKey: Bool, spans: [CandidateSpan]) {
        withUTF8Bytes(text) { bytes in
            let count = bytes.count
            var hasPrivateKey = false
            var spans: [CandidateSpan] = []
            var lineStart = 0
            var i = 0

            func record(mask: UInt32, needsQuoted: Bool, reachByte: Int) {
                let endByte = lineEnd(in: bytes, from: reachByte)
                if let last = spans.last, lineStart <= last.endByte {
                    let idx = spans.count - 1
                    if endByte > spans[idx].endByte { spans[idx].endByte = endByte }
                    spans[idx].mask |= mask
                    if needsQuoted { spans[idx].needsQuotedAssignment = true }
                } else {
                    spans.append(CandidateSpan(
                        startByte: lineStart,
                        endByte: endByte,
                        mask: mask,
                        needsQuotedAssignment: needsQuoted
                    ))
                }
            }

            while i < count {
                let b = bytes[i]
                if b == 0x0A {
                    lineStart = i + 1
                    i += 1
                    continue
                }
                switch b {
                case 0x3A: // ':' -> check "://" for URL userinfo
                    if i + 2 < count && bytes[i + 1] == 0x2F && bytes[i + 2] == 0x2F,
                       hasURLUserInfo(in: bytes, atSchemeSep: i) {
                        record(mask: maskURLUserInfo, needsQuoted: false, reachByte: i + 3)
                    }
                case 0x2D: // '-' -> "--" flag or "-----BEGIN "
                    if i + 1 < count && bytes[i + 1] == 0x2D {
                        if !hasPrivateKey && matchesASCII(bytes, at: i, "-----BEGIN ", caseInsensitive: false) {
                            hasPrivateKey = true
                        }
                        if includeQuotedAssignment, let valueStart = quotedFlagValueStart(in: bytes, at: i) {
                            record(mask: maskKeywordFlag, needsQuoted: true, reachByte: valueStart)
                        } else if let valueStart = keywordFlagValueStart(in: bytes, at: i) {
                            record(mask: maskKeywordFlag, needsQuoted: false, reachByte: valueStart)
                        }
                    }
                case 0x41: // 'A'
                    if (i == 0 || !isASCIIWord(bytes[i - 1])) && matchesASCII(bytes, at: i, "AKIA", caseInsensitive: false) {
                        record(mask: bitAKIA, needsQuoted: false, reachByte: i)
                    } else if (i == 0 || !isASCIIWord(bytes[i - 1])) && matchesASCII(bytes, at: i, "ASIA", caseInsensitive: false) {
                        record(mask: bitASIA, needsQuoted: false, reachByte: i)
                    } else if (i == 0 || !isASCIIWord(bytes[i - 1])) && matchesASCII(bytes, at: i, "AIza", caseInsensitive: false) {
                        record(mask: bitGoogleKey, needsQuoted: false, reachByte: i)
                    } else if let valueStart = authorizationBearerValueStart(in: bytes, at: i) {
                        record(mask: bitAuthorization, needsQuoted: false, reachByte: valueStart)
                    } else {
                        if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                            record(mask: maskKeywordAssignment, needsQuoted: true, reachByte: valueStart)
                        } else if let valueStart = keywordAssignmentValueStart(in: bytes, at: i) {
                            record(mask: maskKeywordAssignment, needsQuoted: false, reachByte: valueStart)
                        }
                    }
                case 0x61: // 'a'
                    if let valueStart = authorizationBearerValueStart(in: bytes, at: i) {
                        record(mask: bitAuthorization, needsQuoted: false, reachByte: valueStart)
                    } else if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: true, reachByte: valueStart)
                    } else if let valueStart = keywordAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: false, reachByte: valueStart)
                    }
                case 0x67: // 'g'
                    if (i == 0 || !isASCIIWord(bytes[i - 1])) {
                        if i + 3 < count && bytes[i + 1] == 0x68 {
                            let third = bytes[i + 2]
                            if bytes[i + 3] == 0x5F
                                && (third == 0x70 || third == 0x6F || third == 0x75 || third == 0x73 || third == 0x72) {
                                record(mask: bitGitHubClassic, needsQuoted: false, reachByte: i)
                            }
                        } else if matchesASCII(bytes, at: i, "github_pat_", caseInsensitive: false) {
                            record(mask: bitGitHubPat, needsQuoted: false, reachByte: i)
                        }
                    }
                case 0x73: // 's'
                    if hasOpenAIKeyCandidate(in: bytes, at: i) {
                        record(mask: bitOpenAIKey, needsQuoted: false, reachByte: i)
                    }
                    if (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && (matchesASCII(bytes, at: i, "sk_live_", caseInsensitive: false)
                            || matchesASCII(bytes, at: i, "sk_test_", caseInsensitive: false)) {
                        record(mask: bitStripeKey, needsQuoted: false, reachByte: i)
                    }
                    if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: true, reachByte: valueStart)
                    } else if let valueStart = keywordAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: false, reachByte: valueStart)
                    }
                case 0x53: // 'S'
                    if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: true, reachByte: valueStart)
                    } else if let valueStart = keywordAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: false, reachByte: valueStart)
                    }
                case 0x72: // 'r'
                    if (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && (matchesASCII(bytes, at: i, "rk_live_", caseInsensitive: false)
                            || matchesASCII(bytes, at: i, "rk_test_", caseInsensitive: false)) {
                        record(mask: bitStripeKey, needsQuoted: false, reachByte: i)
                    }
                    if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: 0, needsQuoted: true, reachByte: valueStart)
                    }
                case 0x52: // 'R'
                    if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: 0, needsQuoted: true, reachByte: valueStart)
                    }
                case 0x6E: // 'n'
                    if (i == 0 || !isASCIIWord(bytes[i - 1])) && matchesASCII(bytes, at: i, "npm_", caseInsensitive: false) {
                        record(mask: bitNpmToken, needsQuoted: false, reachByte: i)
                    }
                case 0x78, 0x58: // 'x' / 'X'
                    if (i == 0 || !isASCIIWord(bytes[i - 1])) && matchesASCII(bytes, at: i, "xox", caseInsensitive: true) {
                        record(mask: bitSlackToken, needsQuoted: false, reachByte: i)
                    }
                case 0x65: // 'e'
                    if (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && i + 2 < count && bytes[i + 1] == 0x79 && bytes[i + 2] == 0x4A {
                        record(mask: bitJWT, needsQuoted: false, reachByte: i)
                    }
                case 0x74, 0x54, 0x70, 0x50: // 't'/'T', 'p'/'P'
                    if includeQuotedAssignment, let valueStart = quotedAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: true, reachByte: valueStart)
                    } else if let valueStart = keywordAssignmentValueStart(in: bytes, at: i) {
                        record(mask: maskKeywordAssignment, needsQuoted: false, reachByte: valueStart)
                    }
                default:
                    break
                }
                i += 1
            }
            return (hasPrivateKey, spans)
        }
    }

    nonisolated private static func scanTriggers(_ text: String) -> UInt32 {
        withUTF8Bytes(text) { bytes in
            var mask: UInt32 = 0
            let count = bytes.count
            var i = 0
            while i < count {
                let b = bytes[i]
                switch b {
                case 0x3A: // ':'
                    if (mask & maskURLUserInfo) != maskURLUserInfo
                        && i + 2 < count && bytes[i + 1] == 0x2F && bytes[i + 2] == 0x2F
                        && hasURLUserInfo(in: bytes, atSchemeSep: i) {
                        mask |= maskURLUserInfo
                    }
                case 0x2D: // '-'
                    if i + 1 < count && bytes[i + 1] == 0x2D {
                        if (mask & bitPrivateKey) == 0 && matchesASCII(bytes, at: i, "-----BEGIN ", caseInsensitive: false) {
                            mask |= bitPrivateKey
                        }
                        if (mask & maskKeywordFlag) != maskKeywordFlag
                            && keywordFlagValueStart(in: bytes, at: i) != nil {
                            mask |= maskKeywordFlag
                        }
                    }
                case 0x41: // 'A'
                    if (mask & bitAKIA) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && matchesASCII(bytes, at: i, "AKIA", caseInsensitive: false) {
                        mask |= bitAKIA
                    } else if (mask & bitASIA) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && matchesASCII(bytes, at: i, "ASIA", caseInsensitive: false) {
                        mask |= bitASIA
                    } else if (mask & bitGoogleKey) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && matchesASCII(bytes, at: i, "AIza", caseInsensitive: false) {
                        mask |= bitGoogleKey
                    } else if (mask & bitAuthorization) == 0
                        && authorizationBearerValueStart(in: bytes, at: i) != nil {
                        mask |= bitAuthorization
                    } else if (mask & maskKeywordAssignment) != maskKeywordAssignment
                        && keywordAssignmentValueStart(in: bytes, at: i) != nil {
                        mask |= maskKeywordAssignment
                    }
                case 0x61: // 'a'
                    if (mask & bitAuthorization) == 0
                        && authorizationBearerValueStart(in: bytes, at: i) != nil {
                        mask |= bitAuthorization
                    } else if (mask & maskKeywordAssignment) != maskKeywordAssignment
                        && keywordAssignmentValueStart(in: bytes, at: i) != nil {
                        mask |= maskKeywordAssignment
                    }
                case 0x67: // 'g'
                    if i == 0 || !isASCIIWord(bytes[i - 1]) {
                        if i + 3 < count && bytes[i + 1] == 0x68 { // "gh"
                            let third = bytes[i + 2]
                            if (mask & bitGitHubClassic) == 0 && bytes[i + 3] == 0x5F
                                && (third == 0x70 || third == 0x6F || third == 0x75 || third == 0x73 || third == 0x72) {
                                mask |= bitGitHubClassic
                            }
                        } else if (mask & bitGitHubPat) == 0 && matchesASCII(bytes, at: i, "github_pat_", caseInsensitive: false) {
                            mask |= bitGitHubPat
                        }
                    }
                case 0x73: // 's'
                    if (mask & bitOpenAIKey) == 0 && hasOpenAIKeyCandidate(in: bytes, at: i) {
                        mask |= bitOpenAIKey
                    }
                    if (mask & bitStripeKey) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && (matchesASCII(bytes, at: i, "sk_live_", caseInsensitive: false)
                            || matchesASCII(bytes, at: i, "sk_test_", caseInsensitive: false)) {
                        mask |= bitStripeKey
                    }
                    if (mask & maskKeywordAssignment) != maskKeywordAssignment
                        && keywordAssignmentValueStart(in: bytes, at: i) != nil {
                        mask |= maskKeywordAssignment
                    }
                case 0x53: // 'S'
                    if (mask & maskKeywordAssignment) != maskKeywordAssignment
                        && keywordAssignmentValueStart(in: bytes, at: i) != nil {
                        mask |= maskKeywordAssignment
                    }
                case 0x72: // 'r'
                    if (mask & bitStripeKey) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && (matchesASCII(bytes, at: i, "rk_live_", caseInsensitive: false)
                            || matchesASCII(bytes, at: i, "rk_test_", caseInsensitive: false)) {
                        mask |= bitStripeKey
                    }
                case 0x6E: // 'n'
                    if (mask & bitNpmToken) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && matchesASCII(bytes, at: i, "npm_", caseInsensitive: false) {
                        mask |= bitNpmToken
                    }
                case 0x78, 0x58: // 'x' / 'X'
                    if (mask & bitSlackToken) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && matchesASCII(bytes, at: i, "xox", caseInsensitive: true) {
                        mask |= bitSlackToken
                    }
                case 0x65: // 'e'
                    if (mask & bitJWT) == 0 && (i == 0 || !isASCIIWord(bytes[i - 1]))
                        && i + 2 < count && bytes[i + 1] == 0x79 && bytes[i + 2] == 0x4A {
                        mask |= bitJWT
                    }
                case 0x74, 0x54, 0x70, 0x50: // 't' / 'T', 'p' / 'P'
                    if (mask & maskKeywordAssignment) != maskKeywordAssignment
                        && keywordAssignmentValueStart(in: bytes, at: i) != nil {
                        mask |= maskKeywordAssignment
                    }
                default:
                    break
                }
                i += 1
            }
            return mask
        }
    }
}
