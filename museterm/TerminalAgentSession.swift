import Darwin
import Foundation

extension TerminalAgentSnapshot {
    var label: String {
        L10n.format("agent.status.label", L10n.string("agent.kind.\(kind.rawValue)"),
                    L10n.string("agent.activity.\(activity.rawValue)"))
    }

    var detail: String {
        L10n.format("agent.status.detail", label, L10n.string("agent.source.\(source.rawValue)"),
                    L10n.string("agent.confidence.\(confidence.rawValue)"),
                    L10n.string("agent.reason.\(reason.rawValue)"))
    }
}

extension TerminalSession {
    func observedAgentCommandID(kind: TerminalAgentKind) -> UUID? {
        guard let active = activeObservedAgentCommand(), active.kind == kind else { return nil }
        return active.id
    }

    func activeObservedAgentCommand() -> (kind: TerminalAgentKind, id: UUID)? {
        guard let block = commandBlocks.last, block.endedAt == nil,
              block.commandStartSource == .shellIntegration,
              let kind = TerminalAgentScreenRules.launchedKind(command: block.command) else { return nil }
        return (kind, block.id)
    }
    func bindAgent(kind: TerminalAgentKind, onlyIfUnbound: Bool = false, now: Date = Date()) throws -> TerminalAgentGrant {
        guard case .running = state else { throw TerminalAgentReportError.unavailable }
        let commandID = observedAgentCommandID(kind: kind)
        return try updateAgent { try $0.bind(kind: kind, commandID: commandID, onlyIfUnbound: onlyIfUnbound, now: now) }
    }

    func reportAgent(_ report: TerminalAgentReport, now: Date = Date()) throws {
        guard case .running = state else { throw TerminalAgentReportError.unavailable }
        try updateAgent { try $0.report(report, now: now) }
    }

    func expireAgentStatus(now: Date) {
        guard !runtimeHasActiveAgent else { return }
        updateAgent { $0.expire(now: now) }
    }

    func observeAgentLaunch(command: String, runID: UUID) {
        guard !runtimeHasActiveAgent else { return }
        // SSH command text is not proof of the identity of a remote foreground process.
        guard case .localShell = launchConfiguration,
              let kind = TerminalAgentScreenRules.launchedKind(command: command) else { return }
        updateAgent { $0.observe(kind: kind, runID: runID, source: .shellCommand, screen: nil, now: Date()) }
    }

    func observeAgentForeground(kind: TerminalAgentKind?, processRunID: UUID, screen: String,
                                source: TerminalAgentSource = .foregroundProcess,
                                screenTitle: String? = nil,
                                detection: TerminalAgentScreenDetection? = nil,
                                now: Date) {
        guard !runtimeHasActiveAgent else { return }
        guard case .localShell = launchConfiguration else { return }
        // If the previous agent was a runtime-bound integration that has already exited
        // and no new foreground agent is running, preserve the exited runtime snapshot
        // instead of overwriting it with nil from the empty local monitor.
        if kind == nil, agentStatus?.source == .integration, agentStatus?.activity == .exited {
            setObservedAgentScreenTitle(nil)
            return
        }
        setObservedAgentScreenTitle(kind == nil ? nil : screenTitle)
        let classify: (TerminalAgentKind, String) -> TerminalAgentScreenDetection
        if let detection {
            classify = { _, _ in detection }
        } else {
            classify = TerminalAgentScreenRules.detect
        }
        updateAgent {
            guard let kind else { $0.foregroundLost(now: now); return }
            $0.observe(kind: kind, runID: processRunID, source: source,
                       screen: screen, now: now, classify: classify)
        }
    }
}

/// Extracts a concise, user-facing session title for known terminal agents
/// (`agy`, `codex`, `claude`, `willdeep`) without turning ordinary shell window
/// titles or chat body lines into spurious sidebar labels.
nonisolated enum TerminalAgentSessionTitleParser {
    private static let maximumLength = 120

    private static let leadingGlyphScalars: Set<Unicode.Scalar> = [
        "✳", "✦", "✶", "✢", "✽", "✻", "·", "•", "●", "○", "◆", "◇", "▸", "›", "❯", "★", "☆"
    ]

    private static let separators: [String] = [" — ", " – ", " - ", " · ", " | ", ": ", "： ", "：", ":"]

    private static let trailingSeparators: [String] = [" — ", " – ", " - ", " · ", " | "]

    private static let genericBrandTitles: Set<String> = [
        "claude", "claude code", "claude-code",
        "codex", "codex cli", "codex-cli",
        "agy", "agy cli", "agy-cli", "antigravity", "antigravity cli",
        "willdeep", "willdeep cli", "willdeep-cli"
    ]

    private static let genericShellTitles: Set<String> = [
        "zsh", "bash", "sh", "fish", "ksh", "tcsh", "csh", "dash", "nu", "pwsh",
        "ssh", "tmux", "screen", "login", "node", "python", "python3"
    ]

    private static let explicitScreenPrefixes: [String] = [
        "session:", "conversation:", "thread:", "task:", "title:",
        "会话:", "会话：", "标题:", "标题："
    ]

    static func resolve(
        agentStatus: TerminalAgentSnapshot?,
        terminalTitle: String,
        observedScreenTitle: String?,
        externalSessionTitle: String? = nil,
        currentDirectoryLabel: String?
    ) -> String? {
        let activeAgent: TerminalAgentSnapshot? = {
            guard let status = agentStatus, status.activity != .exited else { return nil }
            return status
        }()

        if let reported = normalize(activeAgent?.context?.title),
           !isGenericBrandTitle(reported) {
            return reported
        }

        if activeAgent != nil,
           let external = normalize(externalSessionTitle),
           !isGenericBrandTitle(external),
           !looksLikeShellOrPathTitle(external),
           !matchesDirectory(external, directoryLabel: currentDirectoryLabel) {
            return external
        }

        if let oscTitle = extractFromTerminalTitle(
            terminalTitle,
            activeKind: activeAgent?.kind,
            currentDirectoryLabel: currentDirectoryLabel
        ) {
            return oscTitle
        }

        if activeAgent != nil,
           let screenTitle = normalize(observedScreenTitle),
           !isGenericBrandTitle(screenTitle),
           !matchesDirectory(screenTitle, directoryLabel: currentDirectoryLabel) {
            return screenTitle
        }

        return nil
    }

    static func extractFromTerminalTitle(
        _ rawTitle: String,
        activeKind: TerminalAgentKind?,
        currentDirectoryLabel: String? = nil
    ) -> String? {
        guard var cleaned = normalize(rawTitle) else { return nil }
        guard !looksLikeShellOrPathTitle(cleaned) else { return nil }

        let strippedGlyph = stripLeadingStatusGlyphs(cleaned)
        let hadStatusGlyph = strippedGlyph != cleaned
        cleaned = strippedGlyph
        guard !cleaned.isEmpty else { return nil }

        if let stripped = stripExplicitBrandAffix(from: cleaned) {
            guard !stripped.isEmpty,
                  !isGenericBrandTitle(stripped),
                  !looksLikeShellOrPathTitle(stripped),
                  !matchesDirectory(stripped, directoryLabel: currentDirectoryLabel) else {
                return nil
            }
            return stripped
        }

        // Without an explicit agent brand affix, only trust OSC titles when an
        // agent process/integration is actively running in this tab (or Claude's
        // spinner/sparkle prefix isn't mistaken for a plain shell window title).
        guard activeKind != nil || (hadStatusGlyph && looksLikeClaudeSpinnerPrefix(rawTitle)) else {
            return nil
        }

        guard !isGenericBrandTitle(cleaned),
              !looksLikeShellOrPathTitle(cleaned),
              !matchesDirectory(cleaned, directoryLabel: currentDirectoryLabel) else {
            return nil
        }
        return cleaned
    }

    static func extractFromScreenTop(_ topText: String, kind: TerminalAgentKind) -> String? {
        let boxChars = CharacterSet(charactersIn: "│┃─━╭╮╰╯┌┐└┘├┤┬┴┼═║╔╗╚╝ ")
        let lines = topText.split(whereSeparator: \.isNewline)
            .prefix(4)
            .map { String($0).trimmingCharacters(in: boxChars) }
            .filter { !$0.isEmpty }

        for line in lines {
            let lowered = line.lowercased()
            for prefix in explicitScreenPrefixes {
                if lowered.hasPrefix(prefix) {
                    let remainder = String(line.dropFirst(prefix.count))
                    if let title = normalize(remainder),
                       !isGenericBrandTitle(title),
                       !looksLikeShellOrPathTitle(title) {
                        return title
                    }
                }
            }
            if let stripped = stripExplicitBrandAffix(from: stripLeadingStatusGlyphs(line)),
               let title = normalize(stripped),
               !isGenericBrandTitle(title),
               !looksLikeShellOrPathTitle(title) {
                return title
            }
        }
        return nil
    }

    private static func normalize(_ value: String?) -> String? {
        guard let value else { return nil }
        let singleLine = value
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return nil }
        if singleLine.count <= maximumLength { return singleLine }
        return String(singleLine.prefix(maximumLength))
    }

    private static func stripLeadingStatusGlyphs(_ text: String) -> String {
        var scalars = text.unicodeScalars[...]
        var strippedAny = false
        while let first = scalars.first {
            let isBraille = (0x2800...0x28FF).contains(first.value)
            if isBraille || leadingGlyphScalars.contains(first) {
                scalars = scalars.dropFirst()
                strippedAny = true
            } else if strippedAny && CharacterSet.whitespaces.contains(first) {
                scalars = scalars.dropFirst()
            } else {
                break
            }
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespaces)
    }

    private static func looksLikeClaudeSpinnerPrefix(_ rawTitle: String) -> Bool {
        guard let first = rawTitle.trimmingCharacters(in: .whitespaces).unicodeScalars.first else {
            return false
        }
        return first == "✳" || (0x2800...0x28FF).contains(first.value)
    }

    private static func stripExplicitBrandAffix(from text: String) -> String? {
        let lower = text.lowercased()
        let brands = [
            "claude code", "claude-code", "claude",
            "codex cli", "codex-cli", "codex",
            "antigravity cli", "antigravity", "agy-cli", "agy cli", "agy",
            "willdeep cli", "willdeep-cli", "willdeep"
        ]
        for brand in brands {
            for sep in separators {
                let prefix = brand + sep
                if lower.hasPrefix(prefix) {
                    return normalize(String(text.dropFirst(prefix.count)))
                }
            }
            for sep in trailingSeparators {
                let suffix = sep + brand
                if lower.hasSuffix(suffix) {
                    return normalize(String(text.dropLast(suffix.count)))
                }
            }
        }
        return nil
    }

    private static func isGenericBrandTitle(_ text: String) -> Bool {
        genericBrandTitles.contains(text.lowercased())
    }

    private static let remoteIdentityRegex = try? NSRegularExpression(
        pattern: #"(?:^|\s)[A-Za-z0-9._-]+@[A-Za-z0-9.-]+(?::|$|\s)"#
    )

    private static func looksLikeShellOrPathTitle(_ text: String) -> Bool {
        let lower = text.lowercased()
        if genericShellTitles.contains(lower) { return true }
        if text.hasPrefix("/") || text.hasPrefix("~") || text.hasPrefix("./") || text.hasPrefix("../") {
            return true
        }
        if let regex = remoteIdentityRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            if regex.firstMatch(in: text, range: range) != nil { return true }
        }
        if lower.hasPrefix("terminal ") && Int(lower.dropFirst("terminal ".count)) != nil { return true }
        if lower.hasPrefix("shell ") && Int(lower.dropFirst("shell ".count)) != nil { return true }
        if text.hasPrefix("终端 ") && Int(text.dropFirst("终端 ".count)) != nil { return true }
        if lower == "recovered terminal" || text == "已恢复终端" { return true }
        return false
    }

    private static func matchesDirectory(_ title: String, directoryLabel: String?) -> Bool {
        guard let directoryLabel, !directoryLabel.isEmpty, directoryLabel != "~" else { return false }
        return title == directoryLabel
    }
}

/// Reads the top-level `"title"` field from a local WillDeep session file
/// (`~/.willdeep/sessions/<uuid>.json`) using a bounded prefix read and
/// `(sessionID, mtime)` cache so summarized titles appear in MuseTerm's sidebar
/// even before WillDeep sends its next RPC heartbeat.
nonisolated enum WillDeepSessionTitleLookup {
    private struct CacheEntry {
        let modifiedTime: timespec
        let size: off_t
        let title: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: CacheEntry] = [:]
    private static let maxPrefixBytes = 4_096

    static var defaultSessionsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".willdeep/sessions", isDirectory: true)
    }

    static func title(for sessionID: UUID, sessionsDirectory: URL = defaultSessionsDirectory) -> String? {
        let filename = "\(sessionID.uuidString.lowercased()).json"
        let fileURL = sessionsDirectory.appendingPathComponent(filename)
        var info = Darwin.stat()
        guard lstat(fileURL.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid() else {
            return nil
        }

        let cacheKey = fileURL.path
        let cached: CacheEntry? = lock.withLock { cache[cacheKey] }
        if let cached,
           cached.modifiedTime.tv_sec == info.st_mtimespec.tv_sec,
           cached.modifiedTime.tv_nsec == info.st_mtimespec.tv_nsec,
           cached.size == info.st_size {
            return cached.title
        }

        let fd = Darwin.open(fileURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }

        var fstatInfo = Darwin.stat()
        guard fstat(fd, &fstatInfo) == 0,
              (fstatInfo.st_mode & S_IFMT) == S_IFREG,
              fstatInfo.st_uid == getuid() else {
            return nil
        }

        var buffer = [UInt8](repeating: 0, count: maxPrefixBytes)
        let bytesRead = Darwin.read(fd, &buffer, maxPrefixBytes)
        guard bytesRead > 0 else { return nil }
        let prefix = String(decoding: buffer.prefix(bytesRead), as: UTF8.self)
        let parsed = extractTopLevelTitle(fromJSONPrefix: prefix)

        lock.withLock {
            if cache.count > 128 { cache.removeAll(keepingCapacity: true) }
            cache[cacheKey] = CacheEntry(modifiedTime: fstatInfo.st_mtimespec, size: fstatInfo.st_size, title: parsed)
        }
        return parsed
    }

    /// Extracts the top-level `"title"` string literal from the opening prefix
    /// of a session JSON object without decoding large message arrays.
    static func extractTopLevelTitle(fromJSONPrefix prefix: String) -> String? {
        let bytes = Array(prefix.utf8)
        let count = bytes.count
        var index = 0

        func skipWhitespace() {
            while index < count && (bytes[index] == 0x20 || bytes[index] == 0x09 || bytes[index] == 0x0A || bytes[index] == 0x0D) {
                index += 1
            }
        }

        func readJSONStringRange() -> Range<Int>? {
            guard index < count, bytes[index] == 0x22 else { return nil } // '"'
            let start = index
            index += 1
            var escaped = false
            while index < count {
                let b = bytes[index]
                index += 1
                if escaped {
                    escaped = false
                } else if b == 0x5C { // '\\'
                    escaped = true
                } else if b == 0x22 { // '"'
                    return start..<index
                }
            }
            return nil
        }

        func decodeJSONString(_ range: Range<Int>) -> String? {
            var wrapped = Data([0x5B]) // '['
            wrapped.append(contentsOf: bytes[range])
            wrapped.append(0x5D) // ']'
            guard let array = try? JSONSerialization.jsonObject(with: wrapped) as? [String] else { return nil }
            return array.first
        }

        func skipValue() -> Bool {
            skipWhitespace()
            guard index < count else { return false }
            switch bytes[index] {
            case 0x22: // string
                return readJSONStringRange() != nil
            case 0x7B, 0x5B: // '{' or '['
                var depth = 0
                while index < count {
                    let b = bytes[index]
                    if b == 0x22 {
                        guard readJSONStringRange() != nil else { return false }
                        continue
                    }
                    if b == 0x7B || b == 0x5B { depth += 1 }
                    else if b == 0x7D || b == 0x5D {
                        depth -= 1
                        if depth == 0 {
                            index += 1
                            return true
                        }
                    }
                    index += 1
                }
                return false
            default:
                while index < count && bytes[index] != 0x2C && bytes[index] != 0x7D && bytes[index] != 0x5D {
                    index += 1
                }
                return true
            }
        }

        skipWhitespace()
        guard index < count, bytes[index] == 0x7B else { return nil } // '{'
        index += 1

        while index < count {
            skipWhitespace()
            if index < count && bytes[index] == 0x7D { return nil }
            guard let keyRange = readJSONStringRange(),
                  let key = decodeJSONString(keyRange) else { return nil }
            skipWhitespace()
            guard index < count, bytes[index] == 0x3A else { return nil } // ':'
            index += 1
            skipWhitespace()
            if key == "title" {
                guard let valueRange = readJSONStringRange(),
                      let raw = decodeJSONString(valueRange) else { return nil }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            if key == "messages" { return nil }
            guard skipValue() else { return nil }
            skipWhitespace()
            if index < count, bytes[index] == 0x2C { // ','
                index += 1
            } else {
                return nil
            }
        }
        return nil
    }
}
