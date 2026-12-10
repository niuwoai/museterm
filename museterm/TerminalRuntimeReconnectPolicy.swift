import Foundation

/// Retries transient Runtime connection failures. Never retries terminal input.
nonisolated struct TerminalRuntimeReconnectPolicy {
    static let delays: [TimeInterval] = [0.25, 1, 3]
    static let sustainedDelay: TimeInterval = 5
    static let stableInterval: TimeInterval = 30
    private(set) var attempts = 0
    var initialRetriesExhausted: Bool { attempts >= Self.delays.count }

    mutating func nextDelay(for error: Error, healthyFor: TimeInterval, sustained: Bool = false) -> TimeInterval? {
        guard let error = error as? TerminalRuntimeConnectionError else { return nil }
        switch error {
        case .unavailable, .timedOut: break
        default: return nil
        }
        if healthyFor >= Self.stableInterval { attempts = 0 }
        guard attempts < Self.delays.count else { return sustained ? Self.sustainedDelay : nil }
        defer { attempts += 1 }
        return Self.delays[attempts]
    }
}
