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
        guard text.utf8.count >= 5 else { return text }
        var current = text
        var mask = scanTriggers(current)
        guard mask != 0 else { return current }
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

    nonisolated static func containsSensitiveData(_ text: String) -> Bool {
        !text.isEmpty && redact(text) != text
    }

    nonisolated static func containsSensitiveKeyword(in text: String) -> Bool {
        withUTF8Bytes(text) { bytes in
            containsKeyword(in: bytes)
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

    nonisolated private static func lower(_ byte: UInt8) -> UInt8 {
        (byte >= 0x41 && byte <= 0x5A) ? (byte | 0x20) : byte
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

    nonisolated private static func containsKeyword(in bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        let count = bytes.count
        var i = 0
        while i < count {
            switch lower(bytes[i]) {
            case 0x6B: // 'k'
                if matchesASCII(bytes, at: i, "key", caseInsensitive: true) { return true }
            case 0x74: // 't'
                if matchesASCII(bytes, at: i, "token", caseInsensitive: true) { return true }
            case 0x73: // 's'
                if matchesASCII(bytes, at: i, "secret", caseInsensitive: true) { return true }
            case 0x70: // 'p'
                if matchesASCII(bytes, at: i, "pass", caseInsensitive: true)
                    || matchesASCII(bytes, at: i, "pwd", caseInsensitive: true) {
                    return true
                }
            default:
                break
            }
            i += 1
        }
        return false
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
                    mask |= bitColonOrEquals
                    if i + 2 < count && bytes[i + 1] == 0x2F && bytes[i + 2] == 0x2F {
                        mask |= bitSchemeSep
                    }
                case 0x3D: // '='
                    mask |= bitColonOrEquals
                case 0x40: // '@'
                    mask |= bitAtSign
                case 0x2D: // '-'
                    if i + 1 < count && bytes[i + 1] == 0x2D {
                        mask |= bitDoubleDash
                        if (mask & bitPrivateKey) == 0 && matchesASCII(bytes, at: i, "-----BEGIN ", caseInsensitive: false) {
                            mask |= bitPrivateKey
                        }
                    }
                case 0x41: // 'A'
                    if (mask & bitAKIA) == 0 && matchesASCII(bytes, at: i, "AKIA", caseInsensitive: false) {
                        mask |= bitAKIA
                    } else if (mask & bitASIA) == 0 && matchesASCII(bytes, at: i, "ASIA", caseInsensitive: false) {
                        mask |= bitASIA
                    } else if (mask & bitGoogleKey) == 0 && matchesASCII(bytes, at: i, "AIza", caseInsensitive: false) {
                        mask |= bitGoogleKey
                    } else if (mask & bitAuthorization) == 0 && matchesASCII(bytes, at: i, "authorization:", caseInsensitive: true) {
                        mask |= bitAuthorization
                    }
                case 0x61: // 'a'
                    if (mask & bitAuthorization) == 0 && matchesASCII(bytes, at: i, "authorization:", caseInsensitive: true) {
                        mask |= bitAuthorization
                    }
                case 0x67: // 'g'
                    if i + 3 < count && bytes[i + 1] == 0x68 { // "gh"
                        let third = bytes[i + 2]
                        if (mask & bitGitHubClassic) == 0 && bytes[i + 3] == 0x5F
                            && (third == 0x70 || third == 0x6F || third == 0x75 || third == 0x73 || third == 0x72) {
                            mask |= bitGitHubClassic
                        }
                    } else if (mask & bitGitHubPat) == 0 && matchesASCII(bytes, at: i, "github_pat_", caseInsensitive: false) {
                        mask |= bitGitHubPat
                    }
                case 0x73: // 's'
                    if (mask & bitOpenAIKey) == 0 && i + 2 < count && bytes[i + 1] == 0x6B && bytes[i + 2] == 0x2D {
                        mask |= bitOpenAIKey
                    }
                    if (mask & bitStripeKey) == 0 && (matchesASCII(bytes, at: i, "sk_live_", caseInsensitive: false)
                        || matchesASCII(bytes, at: i, "sk_test_", caseInsensitive: false)) {
                        mask |= bitStripeKey
                    }
                    if (mask & bitKeyword) == 0 && matchesASCII(bytes, at: i, "secret", caseInsensitive: true) {
                        mask |= bitKeyword
                    }
                case 0x53: // 'S'
                    if (mask & bitKeyword) == 0 && matchesASCII(bytes, at: i, "secret", caseInsensitive: true) {
                        mask |= bitKeyword
                    }
                case 0x72: // 'r'
                    if (mask & bitStripeKey) == 0 && (matchesASCII(bytes, at: i, "rk_live_", caseInsensitive: false)
                        || matchesASCII(bytes, at: i, "rk_test_", caseInsensitive: false)) {
                        mask |= bitStripeKey
                    }
                case 0x6E: // 'n'
                    if (mask & bitNpmToken) == 0 && matchesASCII(bytes, at: i, "npm_", caseInsensitive: false) {
                        mask |= bitNpmToken
                    }
                case 0x78, 0x58: // 'x' / 'X'
                    if (mask & bitSlackToken) == 0 && matchesASCII(bytes, at: i, "xox", caseInsensitive: true) {
                        mask |= bitSlackToken
                    }
                case 0x65: // 'e'
                    if (mask & bitJWT) == 0 && i + 2 < count && bytes[i + 1] == 0x79 && bytes[i + 2] == 0x4A {
                        mask |= bitJWT
                    }
                case 0x6B, 0x4B: // 'k' / 'K'
                    if (mask & bitKeyword) == 0 && matchesASCII(bytes, at: i, "key", caseInsensitive: true) {
                        mask |= bitKeyword
                    }
                case 0x74, 0x54: // 't' / 'T'
                    if (mask & bitKeyword) == 0 && matchesASCII(bytes, at: i, "token", caseInsensitive: true) {
                        mask |= bitKeyword
                    }
                case 0x70, 0x50: // 'p' / 'P'
                    if (mask & bitKeyword) == 0 && (matchesASCII(bytes, at: i, "pass", caseInsensitive: true)
                        || matchesASCII(bytes, at: i, "pwd", caseInsensitive: true)) {
                        mask |= bitKeyword
                    }
                default:
                    break
                }
                i += 1
            }
            // Clear composite-only flags when their partner is absent so caller can bail early.
            var actionable = mask & ~(bitColonOrEquals | bitDoubleDash | bitKeyword | bitSchemeSep | bitAtSign)
            if (mask & (bitColonOrEquals | bitKeyword)) == (bitColonOrEquals | bitKeyword) {
                actionable |= bitColonOrEquals | bitKeyword
            }
            if (mask & (bitDoubleDash | bitKeyword)) == (bitDoubleDash | bitKeyword) {
                actionable |= bitDoubleDash | bitKeyword
            }
            if (mask & (bitSchemeSep | bitAtSign)) == (bitSchemeSep | bitAtSign) {
                actionable |= bitSchemeSep | bitAtSign
            }
            return actionable
        }
    }
}
