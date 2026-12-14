import Foundation

/// App-owned authority, separate from editable workspace layouts or recording
/// JSON. Missing/corrupt records never mean a known empty label set.
nonisolated final class TerminalExecutionSafetyStore {
    private static let lock = NSLock()
    private static let maximumStateBytes = 65_536
    private let directory: URL

    init(directory: URL) { self.directory = directory }

    func state(tabID: UUID, generation: UUID) -> TerminalExecutionSafetyState {
        Self.lock.lock(); defer { Self.lock.unlock() }
        let unknown = TerminalExecutionSafetyState(tabID: tabID, generation: generation)
        do {
            if !FileManager.default.fileExists(atPath: path(tabID).path) {
                // Unknown, not known-safe: a restricted identity still refuses
                // to execute. Persisting a fresh authority identity prevents a
                // stale pre-classification dialog from CAS-clearing later labels.
                var fresh = unknown
                fresh.markDurableUnknown()
                try save(fresh)
            }
            return try read(tabID: tabID, generation: generation)
        } catch {
            NSLog("MuseTerm terminal execution security state is unavailable; using unknown context")
            return unknown
        }
    }

    /// Never use a degraded unknown snapshot for CAS. Corrupt state requires a
    /// separate, fresh local recovery flow; an old dialog cannot clear labels.
    func commit(_ next: TerminalExecutionSafetyState, replacing expected: TerminalExecutionSafetyState) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        guard next.tabID == expected.tabID, next.authorityID == expected.authorityID,
              next.revision >= expected.revision,
              try read(tabID: expected.tabID, generation: expected.generation) == expected else {
            throw TerminalExecutionSafetyError.staleContext
        }
        try save(next)
    }

    private func read(tabID: UUID, generation: UUID) throws -> TerminalExecutionSafetyState {
        let handle = try FileHandle(forReadingFrom: path(tabID))
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: Self.maximumStateBytes + 1),
              data.count <= Self.maximumStateBytes else { throw TerminalExecutionSafetyError.staleContext }
        var state = try JSONDecoder().decode(TerminalExecutionSafetyState.self, from: data)
        guard state.tabID == tabID, state.revision > 0 else { throw TerminalExecutionSafetyError.staleContext }
        try TerminalExecutionSafetyState.validate(state.labels)
        state.observeGeneration(generation)
        return state
    }

    private func save(_ state: TerminalExecutionSafetyState) throws {
        try TerminalExecutionSafetyState.validate(state.labels)
        let data = try JSONEncoder().encode(state)
        guard data.count <= Self.maximumStateBytes else { throw TerminalExecutionSafetyError.staleContext }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try TerminalToolPrivateWriter.write(data, to: path(state.tabID))
    }

    private func path(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString.lowercased()).appendingPathExtension("json")
    }
}
