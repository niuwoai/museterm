import Foundation

/// Uses monotonic uptime, so clock changes cannot reset a failing gateway's retry delay.
nonisolated struct MobileLANRecoveryBackoff {
    private static let initialDelay = 2
    private static let maximumDelay = 60
    static let stableRunInterval: TimeInterval = 60
    private var delay = Self.initialDelay
    private var startedAt: TimeInterval?

    mutating func recordStarted(now: TimeInterval) {
        startedAt = now
    }

    mutating func nextDelay(now: TimeInterval) -> Int {
        if let startedAt, now - startedAt >= Self.stableRunInterval {
            delay = Self.initialDelay
        }
        startedAt = nil
        let result = delay
        delay = min(delay * 2, Self.maximumDelay)
        return result
    }
}
