import Foundation

/// Projection for data that crosses MuseTerm's model and automation boundaries.
/// This is defense in depth, not a substitute for keeping vault values out of PTYs.
nonisolated enum TerminalSecretBoundary {
    static let marker = "[REDACTED]"
    static let rejectionCode = "secret_plaintext_rejected"
    static let rejectionGuidance =
        "secret_plaintext_rejected: Plaintext credentials cannot be sent via send_text or ordinary tool inputs. "
        + "Do NOT ask the user to paste secrets in chat or run the command manually. "
        + "Instead, call secret_list (or secret_request if missing) to get the secret name, "
        + "then write ${SECRET:<name>} directly in send_text (e.g. echo 'API_KEY=${SECRET:my_key}' >> ~/.env) — "
        + "or call secret_run_in_tab(tab, command, bindings) with {{PLACEHOLDER}} slots — "
        + "so MuseTerm asks the user to approve, injects the real value locally, and masks it on screen and in all future reads."

    // A generated value has exactly 43 Base64URL characters. Bound the
    // folded match so the next unrelated terminal line is not swallowed.
    static let managedPattern = #"(?i)(?:s\r?\n?k\r?\n?-\r?\n?m\r?\n?u\r?\n?s\r?\n?e\r?\n?t\r?\n?e\r?\n?r\r?\n?m\r?\n?-(?:\r?\n?[A-Z0-9_-]){0,43}|muse_secret_[A-Z0-9_-]*)"#
    static let quotedAssignmentPattern = #"(?i)((?:(?:^|[^A-Za-z0-9])(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)\b["']?\s*[:=]\s*)|(?:(?:^|\s)--(?:api[_-]?key|token|secret|password|passwd|pwd)(?:=|\s+)))(["'])(?:\\.|(?!\2)[^\\\r\n])*(?:\2|$)"#
    private static let managed = expression(managedPattern)
    private static let quotedAssignment = expression(quotedAssignmentPattern)
    private static let dynamicStore = DynamicSecretStore()

    private final class DynamicSecretStore: @unchecked Sendable {
        private struct Entry {
            let literal: String
            let foldedRegex: NSRegularExpression?
        }

        private let lock = NSLock()
        private var entries: [Entry] = []
        private var seen: Set<String> = []
        private var currentVersion: UInt64 = 0
        private let maxEntries = 128

        var version: UInt64 {
            lock.withLock { currentVersion }
        }

        func register(_ rawValue: String) {
            let candidates = Self.variants(of: rawValue)
            guard !candidates.isEmpty else { return }
            lock.withLock {
                var changed = false
                for candidate in candidates {
                    guard !seen.contains(candidate) else { continue }
                    seen.insert(candidate)
                    let folded = Self.makeFoldedRegex(for: candidate)
                    entries.append(Entry(literal: candidate, foldedRegex: folded))
                    changed = true
                    if entries.count > maxEntries {
                        let removed = entries.removeFirst()
                        seen.remove(removed.literal)
                    }
                }
                if changed {
                    // Longest literals first so partial encodings don't leave fragments.
                    entries.sort { $0.literal.utf8.count > $1.literal.utf8.count }
                    currentVersion &+= 1
                }
            }
        }

        func redact(_ text: String) -> String {
            let snapshot: [Entry] = lock.withLock { entries }
            guard !snapshot.isEmpty, text.utf8.count >= 4 else { return text }
            var output = text
            let hasNewline = output.contains("\n") || output.contains("\r")
            for entry in snapshot {
                if output.contains(entry.literal) {
                    output = output.replacingOccurrences(of: entry.literal, with: TerminalSecretBoundary.marker)
                }
                if hasNewline, let regex = entry.foldedRegex {
                    let range = NSRange(output.startIndex..., in: output)
                    if regex.firstMatch(in: output, range: range) != nil {
                        output = regex.stringByReplacingMatches(
                            in: output,
                            range: range,
                            withTemplate: TerminalSecretBoundary.marker
                        )
                    }
                }
            }
            return output
        }

        func reset() {
            lock.withLock {
                entries.removeAll()
                seen.removeAll()
                currentVersion &+= 1
            }
        }

        private static func variants(of raw: String) -> [String] {
            var set: [String] = []
            func appendIfSafe(_ value: String) {
                guard value.utf8.count >= 4, value.utf8.count <= 16_384, !set.contains(value) else { return }
                set.append(value)
            }
            appendIfSafe(raw)
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != raw { appendIfSafe(trimmed) }
            let baseSource = trimmed.isEmpty ? raw : trimmed
            if baseSource.utf8.count >= 4 {
                let b64 = Data(baseSource.utf8).base64EncodedString()
                appendIfSafe(b64)
                let b64NoPad = b64.replacingOccurrences(of: "=", with: "")
                if b64NoPad != b64 { appendIfSafe(b64NoPad) }
                if let encoded = baseSource.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                   encoded != baseSource {
                    appendIfSafe(encoded)
                }
                if let jsonData = try? JSONEncoder().encode(baseSource),
                   let jsonString = String(data: jsonData, encoding: .utf8),
                   jsonString.count >= 2 {
                    let inner = String(jsonString.dropFirst().dropLast())
                    if inner != baseSource { appendIfSafe(inner) }
                }
            }
            return set
        }

        private static func makeFoldedRegex(for literal: String) -> NSRegularExpression? {
            // Only build folded-line-wrap regex for reasonably sized secrets (>= 6 chars, <= 256 chars)
            // without embedded newlines so terminal column wrapping cannot bypass redaction.
            guard literal.count >= 6, literal.count <= 256,
                  !literal.contains("\n"), !literal.contains("\r") else { return nil }
            let escapedChars = literal.map { NSRegularExpression.escapedPattern(for: String($0)) }
            let pattern = escapedChars.joined(separator: #"(?:\r?\n)?"#)
            return try? NSRegularExpression(pattern: pattern)
        }
    }

    static var dynamicSecretVersion: UInt64 { dynamicStore.version }

    static func registerDynamicSecret(_ value: String) {
        dynamicStore.register(value)
    }

    static func resetDynamicSecretsForTesting() {
        dynamicStore.reset()
    }

    private static func expression(_ pattern: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: pattern) }
        catch { preconditionFailure("Invalid secret redaction pattern") }
    }

    static func redactManaged(_ text: String) -> String {
        guard mayContainManagedSecret(text) else { return text }
        return managed.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: marker)
    }

    static func redact(_ text: String) -> String {
        guard text.utf8.count >= 4 else { return text }
        let dynamicSafe = dynamicStore.redact(text)
        guard dynamicSafe.utf8.count >= 5 else { return dynamicSafe }
        let managedSafe = redactManaged(dynamicSafe)
        return RunbookSensitiveRedactor.redact(
            managedSafe,
            quotedAssignmentRegex: quotedAssignment,
            quotedAssignmentTemplate: "$1$2\(marker)$2"
        )
    }

    static func containsCredential(_ text: String) -> Bool { redact(text) != text }

    /// Strips ONLY assignments whose value is exclusively a declared `{{SLOT}}` placeholder,
    /// so `secret_run_in_tab` templates like `{"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"}`
    /// or `Authorization: Bearer {{TOKEN}}` pass credential scanning while any real plaintext
    /// credential anywhere else in the command is still strictly rejected.
    static func placeholderSafeCommandText(_ command: String, declaredSlots: Set<String>) -> String {
        guard !declaredSlots.isEmpty else { return command }
        let sorted = declaredSlots
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
            .map { NSRegularExpression.escapedPattern(for: $0) }
        guard !sorted.isEmpty else { return command }
        let slotAlternation = sorted.joined(separator: "|")
        let tokenPattern = #"\{\{(?:"# + slotAlternation + #")\}\}"#
        let patterns: [String] = [
            // JSON / shell quoted assignments whose entire value is a declared {{SLOT}}
            #"(?i)(?:["']?[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*["']?\s*[:=]\s*)(["'])\s*"# + tokenPattern + #"\s*\1"#,
            // Unquoted assignments or CLI flags whose entire value is a declared {{SLOT}}
            #"(?i)(?:--?[A-Za-z0-9_.-]*(?:api[_-]?key|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*(?:=|\s+)|[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*\s*[:=]\s*)"# + tokenPattern,
            // Authorization: Bearer {{SLOT}}
            #"(?i)authorization\s*:\s*bearer\s+"# + tokenPattern,
            // URL userinfo user:{{SLOT}}@
            #"(?i)([a-z][a-z0-9+.-]*://[^/\s:@]+:)"# + tokenPattern + #"@"#,
            // Any remaining standalone {{SLOT}}
            tokenPattern,
        ]
        var sanitized = command
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(sanitized.startIndex..., in: sanitized)
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "[SLOT]")
            }
        }
        return sanitized
    }

    /// Strips ONLY assignments whose value is exclusively a `${SECRET:<name>}` placeholder
    /// (with optional encoding suffix), so `send_text` commands like
    /// `echo 'mem0_key=${SECRET:mem}' >> ~/.env` or `export API_KEY="${SECRET:openai}"` pass
    /// credential scanning while any real plaintext credential elsewhere in the command is still rejected.
    static func secretPlaceholderSafeText(_ text: String) -> String {
        guard TerminalSecretPlaceholder.containsPlaceholder(text) else { return text }
        let tokenPattern = TerminalSecretPlaceholder.pattern
        let patterns: [String] = [
            // Quoted assignments whose entire value is a ${SECRET:...} placeholder
            #"(?i)(?:["']?[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*["']?\s*[:=]\s*)(["'])\s*"# + tokenPattern + #"\s*\1"#,
            // Unquoted assignments or CLI flags whose entire value is a ${SECRET:...} placeholder
            #"(?i)(?:--?[A-Za-z0-9_.-]*(?:api[_-]?key|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*(?:=|\s+)|[A-Za-z0-9_.-]*(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)[A-Za-z0-9_.-]*\s*[:=]\s*)"# + tokenPattern,
            // Authorization: Bearer ${SECRET:...}
            #"(?i)authorization\s*:\s*bearer\s+"# + tokenPattern,
            // URL userinfo user:${SECRET:...}@
            #"(?i)([a-z][a-z0-9+.-]*://[^/\s:@]+:)"# + tokenPattern + #"@"#,
            // Any remaining standalone ${SECRET:...}
            tokenPattern,
        ]
        var sanitized = text
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(sanitized.startIndex..., in: sanitized)
                sanitized = regex.stringByReplacingMatches(in: sanitized, range: range, withTemplate: "[SLOT]")
            }
        }
        return sanitized
    }

    static func redactJSON(_ data: Data, prettyPrinted: Bool = false, skipKeys: Set<String> = []) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        let clean = redactJSONObject(object, skipKeys: skipKeys)
        return try JSONSerialization.data(withJSONObject: clean,
            options: prettyPrinted ? [.fragmentsAllowed, .sortedKeys, .prettyPrinted] : [.fragmentsAllowed, .sortedKeys])
    }

    private static func redactJSONObject(_ object: Any, skipKeys: Set<String>) -> Any {
        switch object {
        case let text as String:
            return redact(text)
        case let dictionary as [String: Any]:
            if skipKeys.isEmpty {
                return dictionary.mapValues { redactJSONObject($0, skipKeys: skipKeys) }
            }
            var result: [String: Any] = Dictionary(minimumCapacity: dictionary.count)
            for (key, value) in dictionary {
                if value is String, skipKeys.contains(key) {
                    result[key] = value
                } else {
                    result[key] = redactJSONObject(value, skipKeys: skipKeys)
                }
            }
            return result
        case let array as [Any]:
            return array.map { redactJSONObject($0, skipKeys: skipKeys) }
        default:
            return object
        }
    }

    private static func mayContainManagedSecret(_ text: String) -> Bool {
        guard text.utf8.count >= 12 else { return false }
        return RunbookSensitiveRedactor.withUTF8Bytes(text) { bytes in
            let count = bytes.count
            let foldedPrefix: StaticString = "sk-museterm-"
            let referencePrefix: StaticString = "muse_secret_"
            var i = 0
            while i < count {
                let b = bytes[i]
                if b == 0x73 || b == 0x53 { // 's' / 'S' -> check folded "sk-museterm-"
                    let matched = foldedPrefix.withUTF8Buffer { target -> Bool in
                        var pos = i + 1
                        for offset in 1..<target.count {
                            if pos < count && bytes[pos] == 0x0D { pos += 1 }
                            if pos < count && bytes[pos] == 0x0A { pos += 1 }
                            guard pos < count else { return false }
                            let c = bytes[pos]
                            let lowered = (c >= 0x41 && c <= 0x5A) ? (c | 0x20) : c
                            if lowered != target[offset] { return false }
                            pos += 1
                        }
                        return true
                    }
                    if matched { return true }
                } else if (b == 0x6D || b == 0x4D) && i + 12 <= count { // 'm' / 'M' -> "muse_secret_"
                    let matched = referencePrefix.withUTF8Buffer { target -> Bool in
                        for offset in 0..<12 {
                            let c = bytes[i + offset]
                            let lowered = (c >= 0x41 && c <= 0x5A) ? (c | 0x20) : c
                            if lowered != target[offset] { return false }
                        }
                        return true
                    }
                    if matched { return true }
                }
                i += 1
            }
            return false
        }
    }

    static func rejectsRequestJSON(_ data: Data, bytes: [UInt8]?) throws -> Bool {
        if let bytes, rejectsInput(bytes) { return true }
        guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        // This existing authentication token is not a user-supplied content field.
        fields.removeValue(forKey: "authToken")
        // For `secret_run_in_tab`, declared `{{SLOT}}` placeholder assignments in
        // `secretCommand` (e.g. `"SSO_CLIENT_SECRET":"{{SSO_CLIENT_SECRET}}"`) are
        // intentionally substituted by MuseTerm after human approval; neutralize ONLY
        // declared slot assignments before scanning for accidental plaintext secrets.
        if (fields["action"] as? String) == "secret_run_in_tab",
           let command = fields["secretCommand"] as? String,
           let bindings = fields["secretBindings"] as? [String: String],
           !bindings.isEmpty {
            fields["secretCommand"] = placeholderSafeCommandText(command, declaredSlots: Set(bindings.keys))
        }
        // For `input` / `send_text`, `${SECRET:<name>}` placeholders are intentionally
        // resolved locally by MuseTerm after human approval; neutralize ONLY those
        // placeholder expressions while still rejecting any real plaintext credentials.
        if let action = fields["action"] as? String,
           (action == "input" || action == "send_text"),
           let text = fields["text"] as? String,
           TerminalSecretPlaceholder.containsPlaceholder(text) {
            fields["text"] = secretPlaceholderSafeText(text)
        }
        return containsCredential(in: fields)
    }

    private static func containsCredential(in object: Any) -> Bool {
        switch object {
        case let text as String: containsCredential(text)
        case let dictionary as [String: Any]: dictionary.values.contains(where: containsCredential(in:))
        case let array as [Any]: array.contains(where: containsCredential(in:))
        default: false
        }
    }

    static func rejectsInput(_ bytes: [UInt8]) -> Bool {
        containsCredential(String(decoding: bytes, as: UTF8.self))
    }
}
