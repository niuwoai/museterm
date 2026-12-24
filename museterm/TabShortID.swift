import Foundation

/// Deterministic, human-friendly 4-character short identifier derived from a tab UUID.
/// Uses 33 unambiguous alphanumeric characters (`0-9`, `a-z` excluding confusable `i`, `l`, `o`),
/// matched case-insensitively (with optional leading `#`).
///
/// Because it is a pure function of `UUID`, closing or reordering sibling tabs shifts `⌘1..⌘9`
/// shortcut numbers without ever changing a tab's `shortID`.
enum TabShortID {
    /// 33 unambiguous alphanumeric characters: 10 digits + 23 letters (excludes `i`, `l`, `o`).
    static let alphabet: [Character] = Array("0123456789abcdefghjkmnpqrstuvwxyz")
    private static let alphabetSet: Set<Character> = Set(alphabet)
    static let length = 4

    /// Deterministic 4-character lowercase short ID derived from a UUID's 16 raw bytes via FNV-1a 64-bit.
    static func encode(_ uuid: UUID) -> String {
        let bytes = withUnsafeBytes(of: uuid.uuid) { Array($0) }
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        let base = UInt64(alphabet.count)
        var chars: [Character] = []
        chars.reserveCapacity(length)
        for _ in 0..<length {
            chars.append(alphabet[Int(hash % base)])
            hash /= base
        }
        return String(chars)
    }

    /// Normalizes a candidate string for case-insensitive lookup (accepts optional `#` prefix).
    /// Returns `nil` if the input is not a valid 4-character short ID from `alphabet`.
    static func normalizedCandidate(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        guard cleaned.count == length else { return nil }
        guard cleaned.allSatisfy({ alphabetSet.contains($0) }) else { return nil }
        return cleaned
    }

    /// Returns `true` when `raw` explicitly identifies `tabID` by full UUID or exact 4-char `shortID`.
    static func matchesExplicitIdentifier(_ raw: String?, tabID: UUID) -> Bool {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return false
        }
        if let parsed = UUID(uuidString: trimmed), parsed == tabID {
            return true
        }
        if let candidate = normalizedCandidate(trimmed), candidate == encode(tabID) {
            return true
        }
        return false
    }
}
