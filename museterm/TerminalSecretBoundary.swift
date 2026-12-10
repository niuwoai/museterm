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
        managed.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: marker)
    }

    static func redact(_ text: String) -> String {
        let managedSafe = redactManaged(text)
        let assignmentSafe = quotedAssignment.stringByReplacingMatches(in: managedSafe,
            range: NSRange(managedSafe.startIndex..., in: managedSafe), withTemplate: "$1$2\(marker)$2")
        return RunbookSensitiveRedactor.redact(assignmentSafe)
    }

    static func containsCredential(_ text: String) -> Bool { redact(text) != text }

    static func redactJSON(_ data: Data, prettyPrinted: Bool = false) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        let clean = redactJSONObject(object)
        return try JSONSerialization.data(withJSONObject: clean,
            options: prettyPrinted ? [.fragmentsAllowed, .sortedKeys, .prettyPrinted] : [.fragmentsAllowed, .sortedKeys])
    }

    private static func redactJSONObject(_ object: Any) -> Any {
        switch object {
        case let text as String: redact(text)
        case let dictionary as [String: Any]: dictionary.mapValues(redactJSONObject)
        case let array as [Any]: array.map(redactJSONObject)
        default: object
        }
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
