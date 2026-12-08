import CryptoKit
import Foundation

extension TerminalShortcut {
    /// Bind approvals to the complete current plan, not only editable updatedAt.
    /// This digest is internal authorization metadata, never a tool result.
    func executionFingerprint() throws -> String {
        let encoded = try JSONEncoder().encode(self)
        guard var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            throw TerminalExecutionSafetyError.staleApproval
        }
        object["assignedSafetyContexts"] = assignedSafetyContexts.sorted()
        let canonical = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return SHA256.hash(data: canonical).map { String(format: "%02x", $0) }.joined()
    }
}
