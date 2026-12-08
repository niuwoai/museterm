import Darwin
import Foundation

/// Evidence from the configured SSH process target, not the title, prompt, or
/// terminal output. ProxyJump/nesting cannot assert a completely known chain.
nonisolated struct TerminalSSHConnectionEvidence: Codable, Equatable, Sendable {
    let host: String
    let port: Int
    let user: String?
    var hasUnknownInnerTarget = false

    init(host: String, port: Int, user: String? = nil, hasUnknownInnerTarget: Bool = false) {
        self.host = host; self.port = port; self.user = user
        self.hasUnknownInnerTarget = hasUnknownInnerTarget
    }

    private enum CodingKeys: String, CodingKey { case host, port, user, hasUnknownInnerTarget }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        host = try values.decode(String.self, forKey: .host)
        port = try values.decode(Int.self, forKey: .port)
        user = try values.decodeIfPresent(String.self, forKey: .user)
        hasUnknownInnerTarget = try values.decodeIfPresent(Bool.self, forKey: .hasUnknownInnerTarget) ?? false
    }

    var normalizedHost: String? { Self.normalizeHost(host) }

    static func normalizeHost(_ value: String) -> String? {
        var host = value.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        while host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty, host.utf8.count <= 253,
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || [45, 46, 58].contains($0) }) else { return nil }
        if host.contains(":") {
            var address = in6_addr()
            guard inet_pton(AF_INET6, host, &address) == 1 else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            guard inet_ntop(AF_INET6, &address, &buffer, socklen_t(buffer.count)) != nil else { return nil }
            return String(cString: buffer)
        }
        guard !host.contains(".."), !host.hasPrefix("."),
              host.split(separator: ".").allSatisfy({ !$0.hasPrefix("-") && !$0.hasSuffix("-") }) else { return nil }
        return host
    }
}

nonisolated struct TerminalExecutionHookRule: Codable, Equatable, Sendable {
    let id: UUID
    let host: String
    var port: Int? = nil
    var user: String? = nil
    let contexts: Set<String>

    func isValid() -> Bool {
        guard TerminalSSHConnectionEvidence.normalizeHost(host) != nil,
              port == nil || (1...65_535).contains(port!),
              !contexts.isEmpty, (try? TerminalExecutionSafetyState.validate(contexts)) != nil else { return false }
        return user == nil || (!user!.isEmpty && user!.utf8.count <= 128 && user!.unicodeScalars.allSatisfy { $0.value >= 33 && $0.value < 127 })
    }

    func matches(_ target: TerminalSSHConnectionEvidence) -> Bool {
        guard isValid(), (1...65_535).contains(target.port), let targetHost = target.normalizedHost else { return false }
        return TerminalSSHConnectionEvidence.normalizeHost(host) == targetHost
            && (port == nil || port == target.port) && (user == nil || user == target.user)
    }
}

nonisolated struct TerminalExecutionHookDecision: Equatable, Sendable {
    let matchedRuleIDs: [UUID]
    let contexts: Set<String>
    let isKnownTarget: Bool
}

nonisolated enum TerminalExecutionContextHooks {
    static let maximumRules = 128

    static func evaluate(_ target: TerminalSSHConnectionEvidence?, rules: [TerminalExecutionHookRule]) -> TerminalExecutionHookDecision {
        guard let target, rules.count <= maximumRules, rules.allSatisfy({ $0.isValid() }),
              target.normalizedHost != nil, (1...65_535).contains(target.port) else {
            return .init(matchedRuleIDs: [], contexts: [], isKnownTarget: false)
        }
        let matches = rules.filter { $0.matches(target) }
        return .init(matchedRuleIDs: matches.map(\.id), contexts: matches.reduce(into: Set<String>()) { $0.formUnion($1.contexts) },
                     isKnownTarget: !matches.isEmpty && !target.hasUnknownInnerTarget)
    }
}
