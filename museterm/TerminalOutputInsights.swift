import Foundation

enum TerminalOutputInsightKind: String, CaseIterable, Codable {
    case error
    case warning
    case url
    case filePath
    case json
    case yaml
    case stackTrace
    case commitHash

    var labelKey: String {
        "output_insight.\(rawValue)"
    }
}

struct TerminalOutputInsight: Identifiable, Equatable, Codable {
    let kind: TerminalOutputInsightKind
    let value: String
    let line: String

    var id: String {
        "\(kind.rawValue):\(value):\(line)"
    }
}

struct TerminalOutputSummary: Codable, Equatable {
    var insightKinds: [TerminalOutputInsightKind]
    var errorLine: String?
    var warningLine: String?
    var url: String?
    var filePath: String?
    var commitHash: String?
    var stackTraceLine: String?

    nonisolated var isEmpty: Bool {
        insightKinds.isEmpty
            && errorLine == nil
            && warningLine == nil
            && url == nil
            && filePath == nil
            && commitHash == nil
            && stackTraceLine == nil
    }

    nonisolated var searchableText: String {
        [
            insightKinds.map(\.rawValue).joined(separator: " "),
            errorLine ?? "",
            warningLine ?? "",
            url ?? "",
            filePath ?? "",
            commitHash ?? "",
            stackTraceLine ?? ""
        ].joined(separator: "\n")
    }

    nonisolated var aiContextText: String {
        var lines: [String] = []
        if !insightKinds.isEmpty {
            lines.append("Output insight kinds: \(insightKinds.map(\.rawValue).joined(separator: ", "))")
        }
        if let errorLine {
            lines.append("Output error: \(errorLine)")
        }
        if let warningLine {
            lines.append("Output warning: \(warningLine)")
        }
        if let url {
            lines.append("Output URL: \(url)")
        }
        if let filePath {
            lines.append("Output path: \(filePath)")
        }
        if let commitHash {
            lines.append("Output commit: \(commitHash)")
        }
        if let stackTraceLine {
            lines.append("Output stack: \(stackTraceLine)")
        }
        return lines.joined(separator: "\n")
    }

    nonisolated var primaryDiagnosticLine: String? {
        [
            errorLine,
            warningLine,
            stackTraceLine,
            filePath,
            url,
            commitHash
        ]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

enum TerminalOutputInsightAnalyzer {
    nonisolated private static let maxInsightsPerKind = 3

    // 这些正则在每个输出块、每一行上反复使用，必须只编译一次。
    nonisolated private static let urlRegex = compiledRegex(#"https?://[^\s<>"']+"#)
    nonisolated private static let absolutePathRegex = compiledRegex(#"(?<![\w.-])(?:/[\w .@%+=:,~_-]+)+(?::\d+(?::\d+)?)?"#)
    nonisolated private static let relativePathRegex = compiledRegex(#"\b[\w.-]+(?:/[\w .@%+=:,~_-]+)+\.(?:swift|go|js|jsx|ts|tsx|rb|py|rs|java|kt|m|mm|c|cc|cpp|h|hpp|json|yaml|yml|toml|md)(?::\d+(?::\d+)?)?"#)
    nonisolated private static let commitHashRegex = compiledRegex(#"\b[0-9a-f]{7,40}\b"#)
    nonisolated private static let commitContextRegex = compiledRegex(#"(?i)\b(commit|hash|sha|revision|rev)\b"#)
    nonisolated private static let stackFrameRegex = compiledRegex(#"^\s*at\s+\S+"#)
    nonisolated private static let yamlKeyValueRegex = compiledRegex(#"^[A-Za-z0-9_.-]+\s*:\s*.+"#)
    nonisolated private static let yamlListItemRegex = compiledRegex(#"^-\s+[A-Za-z0-9_.-]+\s*:\s*.+"#)

    nonisolated private struct KeywordCandidates: OptionSet {
        let rawValue: UInt8

        static let error = Self(rawValue: 1 << 0)
        static let warning = Self(rawValue: 1 << 1)
        static let stackKeyword = Self(rawValue: 1 << 2)
        static let stackFrame = Self(rawValue: 1 << 3)
        static let all: Self = [.error, .warning, .stackKeyword, .stackFrame]

        init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        init(in lowercasedLine: String) {
            // These ASCII prefixes have no non-ASCII canonical equivalents. Only
            // reject impossible matches here; Foundation still checks the full text.
            var candidates: Self = []
            var previous: UInt8 = 0
            for byte in lowercasedLine.utf8 {
                switch (previous, byte) {
                case (UInt8(ascii: "e"), UInt8(ascii: "r")),
                     (UInt8(ascii: "e"), UInt8(ascii: "x")),
                     (UInt8(ascii: "f"), UInt8(ascii: "a")):
                    candidates.insert(.error)
                case (UInt8(ascii: "w"), UInt8(ascii: "a")):
                    candidates.insert(.warning)
                case (UInt8(ascii: "t"), UInt8(ascii: "r")),
                     (UInt8(ascii: "s"), UInt8(ascii: "t")):
                    candidates.insert(.stackKeyword)
                case (UInt8(ascii: "a"), UInt8(ascii: "t")):
                    candidates.insert(.stackFrame)
                default:
                    break
                }
                if candidates == .all { break }
                previous = byte
            }
            self = candidates
        }
    }

    nonisolated private static func compiledRegex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern)
    }

    nonisolated private static func hasMatch(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    nonisolated static func insights(in text: String) -> [TerminalOutputInsight] {
        collectInsights(in: text, maxPerKind: maxInsightsPerKind)
    }

    nonisolated private static func collectInsights(
        in text: String,
        maxPerKind: Int
    ) -> [TerminalOutputInsight] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var result: [TerminalOutputInsight] = []
        var errorCount = 0
        var warningCount = 0
        var stackCount = 0
        var urlCount = 0
        var filePathCount = 0
        var commitCount = 0
        var jsonCount = 0
        var yamlCount = 0

        func count(for kind: TerminalOutputInsightKind) -> Int {
            switch kind {
            case .error: return errorCount
            case .warning: return warningCount
            case .stackTrace: return stackCount
            case .url: return urlCount
            case .filePath: return filePathCount
            case .commitHash: return commitCount
            case .json: return jsonCount
            case .yaml: return yamlCount
            }
        }

        func incrementCount(for kind: TerminalOutputInsightKind) {
            switch kind {
            case .error: errorCount += 1
            case .warning: warningCount += 1
            case .stackTrace: stackCount += 1
            case .url: urlCount += 1
            case .filePath: filePathCount += 1
            case .commitHash: commitCount += 1
            case .json: jsonCount += 1
            case .yaml: yamlCount += 1
            }
        }

        func append(_ kind: TerminalOutputInsightKind, value: String, line: String) {
            guard count(for: kind) < maxPerKind else { return }
            let cleanValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanLine = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanValue.isEmpty || !cleanLine.isEmpty else { return }
            let insight = TerminalOutputInsight(kind: kind, value: cleanValue, line: cleanLine)
            guard !result.contains(insight) else { return }
            result.append(insight)
            incrementCount(for: kind)
        }

        if looksLikeJSON(trimmed) {
            append(.json, value: "JSON", line: firstNonEmptyLine(in: trimmed))
        }
        if looksLikeYAML(trimmed) {
            append(.yaml, value: "YAML", line: firstNonEmptyLine(in: trimmed))
        }

        let singleMatchOnly = maxPerKind == 1

        forEachLine(in: trimmed) { rawLine in
            let line = trimmedLine(rawLine)
            guard !line.isEmpty else { return true }

            let needError = errorCount < maxPerKind
            let needWarning = warningCount < maxPerKind
            let needStack = stackCount < maxPerKind
            let needURL = urlCount < maxPerKind
            let needFilePath = filePathCount < maxPerKind
            let needCommit = commitCount < maxPerKind

            guard needError || needWarning || needStack || needURL || needFilePath || needCommit else {
                return false
            }

            let scan = scanLineFeatures(line)

            if needError || needWarning || needStack {
                if scan.isAllASCII {
                    if needError && scan.candidates.contains(.error),
                       containsASCIICaseInsensitive(line, "error")
                        || containsASCIICaseInsensitive(line, "exception")
                        || containsASCIICaseInsensitive(line, "failed")
                        || containsASCIICaseInsensitive(line, "fatal") {
                        append(.error, value: keyPhrase(from: line), line: line)
                    }
                    if needWarning && scan.candidates.contains(.warning),
                       containsASCIICaseInsensitive(line, "warning")
                        || containsASCIICaseInsensitive(line, "warn:") {
                        append(.warning, value: keyPhrase(from: line), line: line)
                    }
                    if needStack && (
                        (scan.candidates.contains(.stackKeyword)
                            && (containsASCIICaseInsensitive(line, "traceback")
                                || containsASCIICaseInsensitive(line, "stack trace")))
                        || (scan.candidates.contains(.stackFrame) && matchesASCIIStackFrame(line))
                    ) {
                        append(.stackTrace, value: keyPhrase(from: line), line: line)
                    }
                } else {
                    let lowercased = line.lowercased()
                    let candidates = KeywordCandidates(in: lowercased)

                    if needError && candidates.contains(.error),
                       lowercased.contains("error") || lowercased.contains("exception")
                        || lowercased.contains("failed") || lowercased.contains("fatal") {
                        append(.error, value: keyPhrase(from: line), line: line)
                    }
                    if needWarning && candidates.contains(.warning),
                       lowercased.contains("warning") || lowercased.contains("warn:") {
                        append(.warning, value: keyPhrase(from: line), line: line)
                    }
                    if needStack && (
                        (candidates.contains(.stackKeyword)
                            && (lowercased.contains("traceback") || lowercased.contains("stack trace")))
                        || (candidates.contains(.stackFrame) && hasMatch(stackFrameRegex, in: lowercased))
                    ) {
                        append(.stackTrace, value: keyPhrase(from: line), line: line)
                    }
                }
            }

            // A URL or path match always contains a literal slash. Avoid running
            // their regexes over ordinary log lines that cannot produce a match.
            if scan.hasSlash {
                if needURL && scan.hasSchemeSep {
                    if singleMatchOnly {
                        if let url = firstMatch(in: line, regex: urlRegex) {
                            append(.url, value: url, line: line)
                        }
                    } else {
                        for url in matches(in: line, regex: urlRegex) {
                            append(.url, value: url, line: line)
                            if urlCount >= maxPerKind { break }
                        }
                    }
                }
                if needFilePath {
                    if singleMatchOnly {
                        if let path = firstMatch(in: line, regex: absolutePathRegex) {
                            append(.filePath, value: path, line: line)
                        }
                    } else {
                        for path in matches(in: line, regex: absolutePathRegex) {
                            append(.filePath, value: path, line: line)
                            if filePathCount >= maxPerKind { break }
                        }
                    }
                    if filePathCount < maxPerKind && scan.hasDot {
                        if singleMatchOnly {
                            if let relativePath = firstMatch(in: line, regex: relativePathRegex) {
                                append(.filePath, value: relativePath, line: line)
                            }
                        } else {
                            for relativePath in matches(in: line, regex: relativePathRegex) {
                                append(.filePath, value: relativePath, line: line)
                                if filePathCount >= maxPerKind { break }
                            }
                        }
                    }
                }
            }

            if needCommit && scan.hasCommitHexRun && hasMatch(commitContextRegex, in: line) {
                if singleMatchOnly {
                    if let hash = firstMatch(in: line, regex: commitHashRegex) {
                        append(.commitHash, value: hash, line: line)
                    }
                } else {
                    for hash in matches(in: line, regex: commitHashRegex) {
                        append(.commitHash, value: hash, line: line)
                        if commitCount >= maxPerKind { break }
                    }
                }
            }

            return errorCount < maxPerKind
                || warningCount < maxPerKind
                || stackCount < maxPerKind
                || urlCount < maxPerKind
                || filePathCount < maxPerKind
                || commitCount < maxPerKind
        }

        return result
    }

    nonisolated static func summary(in text: String) -> String {
        let insights = insights(in: text)
        guard !insights.isEmpty else { return "" }

        var lines: [String] = []
        if let formattedJSON = formattedJSON(in: text) {
            lines.append("formattedJSON:")
            lines.append(limit(formattedJSON, to: 6_000))
            lines.append("")
        }
        for kind in TerminalOutputInsightKind.allCases {
            let items = insights.filter { $0.kind == kind }
            guard !items.isEmpty else { continue }
            lines.append("\(kind.rawValue):")
            for item in items {
                let value = item.value.isEmpty ? item.line : item.value
                lines.append("- \(value)")
            }
        }
        return lines.joined(separator: "\n")
    }

    nonisolated static func outputSummary(in text: String) -> TerminalOutputSummary? {
        let insights = collectInsights(in: text, maxPerKind: 1)
        guard !insights.isEmpty else { return nil }

        let kinds = TerminalOutputInsightKind.allCases.filter { kind in
            insights.contains { $0.kind == kind }
        }
        let result = TerminalOutputSummary(
            insightKinds: kinds,
            errorLine: firstLine(for: .error, in: insights),
            warningLine: firstLine(for: .warning, in: insights),
            url: firstValue(for: .url, in: insights),
            filePath: firstValue(for: .filePath, in: insights),
            commitHash: firstValue(for: .commitHash, in: insights),
            stackTraceLine: firstLine(for: .stackTrace, in: insights)
        )
        return result.isEmpty ? nil : result
    }

    nonisolated static func formattedJSON(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard looksLikeJSON(trimmed), let data = trimmed.data(using: .utf8) else {
            return nil
        }
        guard let object = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(object),
              let formattedData = try? JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys]
              ),
              let formatted = String(data: formattedData, encoding: .utf8) else {
            return nil
        }
        return formatted
    }

    nonisolated private static func looksLikeJSON(_ text: String) -> Bool {
        guard let first = text.first, first == "{" || first == "[" else { return false }
        guard let data = text.data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) != nil
    }

    nonisolated private static func looksLikeYAML(_ text: String) -> Bool {
        // Both YAML patterns require a literal colon.
        guard text.utf8.contains(UInt8(ascii: ":")) else { return false }
        var inspected = 0
        var yamlLikeCount = 0
        forEachLine(in: text) { rawLine in
            let line = trimmedLine(rawLine)
            guard !line.isEmpty, !line.hasPrefix("#") else { return true }
            inspected += 1
            if line.utf8.contains(UInt8(ascii: ":")),
               hasMatch(yamlKeyValueRegex, in: line) || hasMatch(yamlListItemRegex, in: line) {
                yamlLikeCount += 1
                if yamlLikeCount >= 2 { return false }
            }
            return inspected < 12
        }
        return yamlLikeCount >= 2
    }

    nonisolated private static func firstNonEmptyLine(in text: String) -> String {
        var found = ""
        forEachLine(in: text) { rawLine in
            let line = trimmedLine(rawLine)
            guard !line.isEmpty else { return true }
            found = line
            return false
        }
        return found
    }

    private struct LineFeatures {
        var isAllASCII: Bool
        var candidates: KeywordCandidates
        var hasSlash: Bool
        var hasSchemeSep: Bool
        var hasDot: Bool
        var hasCommitHexRun: Bool
    }

    nonisolated private static func scanLineFeatures(_ line: String) -> LineFeatures {
        var isAllASCII = true
        var candidates: KeywordCandidates = []
        var hasSlash = false
        var hasSchemeSep = false
        var hasDot = false
        var hasCommitHexRun = false
        var prevLower: UInt8 = 0
        var prev2: UInt8 = 0
        var prev1: UInt8 = 0
        var hexRun = 0

        for byte in line.utf8 {
            if byte >= 0x80 {
                isAllASCII = false
            }
            if byte == 0x2F { // '/'
                hasSlash = true
                if !hasSchemeSep && prev2 == 0x3A && prev1 == 0x2F {
                    hasSchemeSep = true
                }
            } else if byte == 0x2E { // '.'
                hasDot = true
            }
            if !hasCommitHexRun {
                if (byte >= 0x30 && byte <= 0x39) || (byte >= 0x61 && byte <= 0x66) {
                    hexRun += 1
                    if hexRun == 7 { hasCommitHexRun = true }
                } else {
                    hexRun = 0
                }
            }
            if isAllASCII && candidates != .all {
                let lowered = (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
                switch (prevLower, lowered) {
                case (UInt8(ascii: "e"), UInt8(ascii: "r")),
                     (UInt8(ascii: "e"), UInt8(ascii: "x")),
                     (UInt8(ascii: "f"), UInt8(ascii: "a")):
                    candidates.insert(.error)
                case (UInt8(ascii: "w"), UInt8(ascii: "a")):
                    candidates.insert(.warning)
                case (UInt8(ascii: "t"), UInt8(ascii: "r")),
                     (UInt8(ascii: "s"), UInt8(ascii: "t")):
                    candidates.insert(.stackKeyword)
                case (UInt8(ascii: "a"), UInt8(ascii: "t")):
                    candidates.insert(.stackFrame)
                default:
                    break
                }
                prevLower = lowered
            }
            prev2 = prev1
            prev1 = byte
        }

        return LineFeatures(
            isAllASCII: isAllASCII,
            candidates: candidates,
            hasSlash: hasSlash,
            hasSchemeSep: hasSchemeSep,
            hasDot: hasDot,
            hasCommitHexRun: hasCommitHexRun
        )
    }

    nonisolated private static func withUTF8Bytes<R>(_ text: String, _ body: (UnsafeBufferPointer<UInt8>) -> R) -> R {
        if let result = text.utf8.withContiguousStorageIfAvailable(body) {
            return result
        }
        let array = Array(text.utf8)
        return array.withUnsafeBufferPointer(body)
    }

    nonisolated private static func containsASCIICaseInsensitive(_ haystack: String, _ needle: StaticString) -> Bool {
        let needleCount = needle.utf8CodeUnitCount
        guard needleCount > 0, haystack.utf8.count >= needleCount else { return false }
        return withUTF8Bytes(haystack) { bytes in
            needle.withUTF8Buffer { target in
                let first = target[0]
                let lastStart = bytes.count - needleCount
                var i = 0
                while i <= lastStart {
                    let b = bytes[i]
                    let lowered = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
                    if lowered == first {
                        var matched = true
                        for offset in 1..<needleCount {
                            let c = bytes[i + offset]
                            let lc = (c >= 0x41 && c <= 0x5A) ? (c | 0x20) : c
                            if lc != target[offset] {
                                matched = false
                                break
                            }
                        }
                        if matched { return true }
                    }
                    i += 1
                }
                return false
            }
        }
    }

    /// Matches `^\s*at\s+\S+` on an already-trimmed pure-ASCII line without regex overhead.
    nonisolated private static func matchesASCIIStackFrame(_ trimmedASCIILine: String) -> Bool {
        withUTF8Bytes(trimmedASCIILine) { bytes in
            let count = bytes.count
            guard count >= 4 else { return false }
            let b0 = (bytes[0] >= 0x41 && bytes[0] <= 0x5A) ? (bytes[0] | 0x20) : bytes[0]
            let b1 = (bytes[1] >= 0x41 && bytes[1] <= 0x5A) ? (bytes[1] | 0x20) : bytes[1]
            guard b0 == 0x61 && b1 == 0x74 else { return false }
            var pos = 2
            guard bytes[pos] == 0x20 || bytes[pos] == 0x09 || bytes[pos] == 0x0B || bytes[pos] == 0x0C else {
                return false
            }
            while pos < count && (bytes[pos] == 0x20 || bytes[pos] == 0x09 || bytes[pos] == 0x0B || bytes[pos] == 0x0C) {
                pos += 1
            }
            return pos < count
        }
    }

    nonisolated private static func isNewlineScalar(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        return v == 0x0A || v == 0x0B || v == 0x0C || v == 0x0D
            || v == 0x85 || v == 0x2028 || v == 0x2029
    }

    nonisolated private static func forEachLine(in text: String, _ body: (Substring) -> Bool) {
        let scalars = text.unicodeScalars
        var lineStart = scalars.startIndex
        var cursor = lineStart
        while cursor < scalars.endIndex {
            if isNewlineScalar(scalars[cursor]) {
                if !body(text[lineStart..<cursor]) { return }
                cursor = scalars.index(after: cursor)
                lineStart = cursor
            } else {
                cursor = scalars.index(after: cursor)
            }
        }
        if lineStart <= scalars.endIndex {
            _ = body(text[lineStart..<scalars.endIndex])
        }
    }

    nonisolated private static func trimmedLine(_ slice: Substring) -> String {
        guard !slice.isEmpty else { return "" }
        let utf8 = slice.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        var needsUnicodeTrim = false
        while start < end {
            let b = utf8[start]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                start = utf8.index(after: start)
            } else if b >= 0x80 {
                needsUnicodeTrim = true
                break
            } else {
                break
            }
        }
        if !needsUnicodeTrim {
            while end > start {
                let prev = utf8.index(before: end)
                let b = utf8[prev]
                if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                    end = prev
                } else if b >= 0x80 {
                    needsUnicodeTrim = true
                    break
                } else {
                    break
                }
            }
        }
        if needsUnicodeTrim {
            return slice.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return start < end ? String(slice[start..<end]) : ""
    }

    nonisolated private static func keyPhrase(from line: String) -> String {
        String(line.prefix(180))
    }

    nonisolated private static func limit(_ text: String, to maxCharacters: Int) -> String {
        guard text.count > maxCharacters else { return text }
        return String(text.prefix(maxCharacters)) + "\n..."
    }

    nonisolated private static func firstValue(for kind: TerminalOutputInsightKind, in insights: [TerminalOutputInsight]) -> String? {
        insights.first { $0.kind == kind }?.value
    }

    nonisolated private static func firstLine(for kind: TerminalOutputInsightKind, in insights: [TerminalOutputInsight]) -> String? {
        insights.first { $0.kind == kind }?.line
    }

    nonisolated private static func firstMatch(in text: String, regex: NSRegularExpression?) -> String? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let matchRange = Range(match.range, in: text) else {
            return nil
        }
        return String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);]"))
    }

    nonisolated private static func matches(in text: String, regex: NSRegularExpression?) -> [String] {
        guard let regex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard let matchRange = Range(match.range, in: text) else { return nil }
            return String(text[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);]"))
        }
    }
}
