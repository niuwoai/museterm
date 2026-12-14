import Foundation

/// Projection for data that crosses MuseTerm's model and automation boundaries.
/// This is defense in depth, not a substitute for keeping vault values out of PTYs.
nonisolated enum TerminalSecretBoundary {
    static let marker = "[REDACTED]"
    static let rejectionCode = "secret_plaintext_rejected"
    // A generated value has exactly 43 Base64URL characters. Bound the
    // folded match so the next unrelated terminal line is not swallowed.
    static let managedPattern = #"(?i)(?:s\r?\n?k\r?\n?-\r?\n?m\r?\n?u\r?\n?s\r?\n?e\r?\n?t\r?\n?e\r?\n?r\r?\n?m\r?\n?-(?:\r?\n?[A-Z0-9_-]){0,43}|muse_secret_[A-Z0-9_-]*)"#
    static let quotedAssignmentPattern = #"(?i)((?:\b(?:api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|passwd|pwd)\b["']?\s*[:=]\s*)|(?:(?:^|\s)--(?:api[_-]?key|token|secret|password|passwd|pwd)(?:=|\s+)))(["'])(?:\\.|(?!\2)[^\\\r\n])*(?:\2|$)"#
    private static let managed = expression(managedPattern)
    private static let quotedAssignment = expression(quotedAssignmentPattern)

    private static func expression(_ pattern: String) -> NSRegularExpression {
        do { return try NSRegularExpression(pattern: pattern) }
        catch { preconditionFailure("Invalid secret redaction pattern") }
    }

    static func redactManaged(_ text: String) -> String {
        guard mayContainManagedSecret(text) else { return text }
        return managed.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: marker)
    }

    static func redact(_ text: String) -> String {
        guard text.utf8.count >= 5 else { return text }
        let managedSafe = redactManaged(text)
        let assignmentSafe: String
        if mayContainQuotedAssignment(managedSafe) {
            assignmentSafe = quotedAssignment.stringByReplacingMatches(
                in: managedSafe,
                range: NSRange(managedSafe.startIndex..., in: managedSafe),
                withTemplate: "$1$2\(marker)$2"
            )
        } else {
            assignmentSafe = managedSafe
        }
        return RunbookSensitiveRedactor.redact(assignmentSafe)
    }

    static func containsCredential(_ text: String) -> Bool { redact(text) != text }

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
            var i = 0
            while i < count {
                let b = bytes[i]
                if b == 0x73 || b == 0x53 { // 's' / 'S' -> check folded "sk-"
                    var next = i + 1
                    if next < count && bytes[next] == 0x0D { next += 1 }
                    if next < count && bytes[next] == 0x0A { next += 1 }
                    if next < count && (bytes[next] == 0x6B || bytes[next] == 0x4B) { // 'k' / 'K'
                        next += 1
                        if next < count && bytes[next] == 0x0D { next += 1 }
                        if next < count && bytes[next] == 0x0A { next += 1 }
                        if next < count && bytes[next] == 0x2D { return true } // '-'
                    }
                } else if (b == 0x6D || b == 0x4D) && i + 12 <= count { // 'm' / 'M' -> "muse_secret_"
                    let needle: StaticString = "muse_secret_"
                    let matched = needle.withUTF8Buffer { target -> Bool in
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

    private static func mayContainQuotedAssignment(_ text: String) -> Bool {
        guard text.utf8.count >= 5 else { return false }
        let hasQuote = RunbookSensitiveRedactor.withUTF8Bytes(text) { bytes in
            for b in bytes {
                if b == 0x22 || b == 0x27 { return true }
            }
            return false
        }
        return hasQuote && RunbookSensitiveRedactor.containsSensitiveKeyword(in: text)
    }

    static func rejectsRequestJSON(_ data: Data, bytes: [UInt8]?) throws -> Bool {
        if let bytes, rejectsInput(bytes) { return true }
        guard var fields = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return true }
        // This existing authentication token is not a user-supplied content field.
        fields.removeValue(forKey: "authToken")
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
