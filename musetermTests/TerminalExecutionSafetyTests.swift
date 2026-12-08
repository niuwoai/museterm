import XCTest
@testable import museterm

@MainActor
final class TerminalExecutionSafetyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let recordingID = UUID()
    private let recordingVersion = Date(timeIntervalSince1970: 1_799_999_000)

    private func principal(deny: Set<String> = [], allowOnly: Set<String>? = nil) -> MCPPrincipal {
        .token(.init(id: UUID(), name: "Synthetic context identity", digest: String(repeating: "0", count: 64),
            createdAt: now, expiresAt: now.addingTimeInterval(60), transports: [.stdio],
            permissions: [.recordingPlayback, .terminalControl],
            recordings: .init(mode: .allExcept), executionContexts: .init(allowOnly: allowOnly, deny: deny),
            policyVersion: 1))
    }

    private func known(_ labels: Set<String> = []) throws -> TerminalExecutionSafetyState {
        let generation = UUID()
        var state = TerminalExecutionSafetyState(tabID: UUID(), generation: generation)
        try state.classifyLocally(labels: labels, expectedGeneration: generation, expectedRevision: state.revision)
        return state
    }

    func testContextDenyWinsOverRecordingAllowAndContextAllow() throws {
        let restricted = principal(deny: ["production"], allowOnly: ["production", "staging"])
        let production = try known(["production"])
        XCTAssertTrue(restricted.allows(recording: recordingID, access: .play))
        XCTAssertFalse(restricted.allowsExecution(in: production, generation: production.generation, now: now))
        let staging = try known(["staging"])
        XCTAssertTrue(restricted.allowsExecution(in: staging, generation: staging.generation, now: now))
    }

    func testUnknownOrWrongGenerationIsNotAnEmptySafeContext() throws {
        let restricted = principal(deny: ["production"])
        let state = TerminalExecutionSafetyState(tabID: UUID(), generation: UUID())
        XCTAssertFalse(restricted.allowsExecution(in: state, generation: state.generation, now: now))
        let safe = try known()
        XCTAssertFalse(restricted.allowsExecution(in: safe, generation: UUID(), now: now))
        XCTAssertTrue(restricted.allowsExecution(in: safe, generation: safe.generation, now: now))
    }

    func testBothCurrentAndProposedRecordingContextsAreCheckedBeforeAnySideEffect() throws {
        let restricted = principal(deny: ["production"])
        for current in [Set<String>(), ["production"]] {
            for assigned in [Set<String>(), ["production"]] {
                var state = try known(current)
                let original = state
                var persisted = false
                let allowed = current.isEmpty && assigned.isEmpty
                do {
                    let generation = state.generation
                    _ = try restricted.prepareRecordingExecution(state: &state, generation: generation,
                        controlEpoch: UUID(), recordingID: recordingID, recordingVersion: recordingVersion,
                        adding: assigned, now: now, persist: { _ in persisted = true })
                    XCTAssertTrue(allowed)
                } catch {
                    XCTAssertFalse(allowed)
                    XCTAssertEqual(state, original)
                }
                XCTAssertEqual(persisted, allowed)
            }
        }
    }

    func testLabelPersistencePrecedesApprovalAndFirstSimulatedByte() throws {
        let unrestricted = principal()
        var state = try known()
        let generation = state.generation
        var order: [String] = []
        let approval = try unrestricted.prepareRecordingExecution(state: &state, generation: generation,
            controlEpoch: UUID(), recordingID: recordingID, recordingVersion: recordingVersion,
            adding: ["production"], now: now) { proposed in
                XCTAssertEqual(proposed.labels, ["production"])
                order.append("persist")
            }
        XCTAssertEqual(state.labels, ["production"])
        XCTAssertEqual(approval.contextRevision, state.revision)
        order.append("simulated-byte")
        XCTAssertEqual(order, ["persist", "simulated-byte"])
    }

    func testPersistenceFailureDoesNotIssueApprovalOrChangeState() throws {
        enum Failure: Error { case simulatedWrite }
        var state = try known()
        let original = state
        XCTAssertThrowsError(try principal().prepareRecordingExecution(state: &state,
            generation: original.generation, controlEpoch: UUID(), recordingID: recordingID,
            recordingVersion: recordingVersion, adding: ["production"], now: now,
            persist: { _ in throw Failure.simulatedWrite }))
        XCTAssertEqual(state, original)
    }

    func testOrdinaryRecordingAndReconnectCannotClearProduction() throws {
        let unrestricted = principal()
        var state = try known(["production"])
        let generation = state.generation
        _ = try unrestricted.prepareRecordingExecution(state: &state, generation: generation,
            controlEpoch: UUID(), recordingID: recordingID, recordingVersion: recordingVersion,
            adding: [], now: now, persist: { _ in })
        XCTAssertEqual(state.labels, ["production"])
        state.observeGeneration(UUID())
        XCTAssertEqual(state.labels, ["production"])
        XCTAssertEqual(state.knowledge, .unknown)
        XCTAssertFalse(principal(deny: ["production"]).allowsExecution(in: state, generation: state.generation, now: now))
    }

    func testQueuedApprovalRejectsChangedContextEpochPolicyRecordingAndRevocation() throws {
        let identity = principal(deny: ["production"])
        var state = try known()
        let generation = state.generation, epoch = UUID()
        let approval = try identity.prepareRecordingExecution(state: &state, generation: generation,
            controlEpoch: epoch, recordingID: recordingID, recordingVersion: recordingVersion,
            adding: [], now: now, persist: { _ in })
        func validate(_ identity: MCPPrincipal, state: TerminalExecutionSafetyState, epoch: UUID,
                      version: Date? = nil, time: Date? = nil) throws {
            try identity.validateRecordingExecution(approval, state: state, generation: state.generation,
                controlEpoch: epoch, recordingID: recordingID, recordingVersion: version ?? recordingVersion,
                now: time ?? now)
        }
        XCTAssertNoThrow(try validate(identity, state: state, epoch: epoch))
        XCTAssertThrowsError(try validate(identity, state: state, epoch: UUID()))
        XCTAssertThrowsError(try validate(identity, state: state, epoch: epoch, version: recordingVersion.addingTimeInterval(1)))
        XCTAssertThrowsError(try validate(identity, state: state, epoch: epoch, time: now.addingTimeInterval(60)))
        guard case .token(var record) = identity else { return XCTFail("Synthetic token missing") }
        record.policyVersion += 1
        record.executionContexts = .init(deny: ["production"])
        XCTAssertThrowsError(try validate(.token(record), state: state, epoch: epoch))
        record.policyVersion = 1
        record.revokedAt = now
        XCTAssertThrowsError(try validate(.token(record), state: state, epoch: epoch))
        try state.classifyLocally(labels: ["production"], expectedGeneration: generation, expectedRevision: state.revision)
        XCTAssertThrowsError(try validate(identity, state: state, epoch: epoch))
        state.observeGeneration(UUID())
        XCTAssertThrowsError(try validate(identity, state: state, epoch: epoch))
    }

    func testCorruptStateCannotReuseAnOldDialogToClearProduction() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TerminalExecutionSafetyStore(directory: root)
        let tabID = UUID(), generation = UUID()
        let initial = store.state(tabID: tabID, generation: generation)
        var production = initial
        try production.classifyLocally(labels: ["production"], expectedGeneration: generation,
                                       expectedRevision: initial.revision)
        try store.commit(production, replacing: initial)
        var oldDialog = initial
        try oldDialog.classifyLocally(labels: [], expectedGeneration: generation,
                                      expectedRevision: initial.revision)
        let file = root.appendingPathComponent(tabID.uuidString.lowercased()).appendingPathExtension("json")
        try TerminalToolPrivateWriter.write(Data("corrupt synthetic state".utf8), to: file)
        XCTAssertThrowsError(try store.commit(oldDialog, replacing: initial), "Corruption must not match an old CAS snapshot")
        let degraded = store.state(tabID: tabID, generation: generation)
        XCTAssertEqual(degraded.knowledge, .unknown)
        XCTAssertTrue(degraded.labels.isEmpty)
        XCTAssertNotEqual(degraded.authorityID, initial.authorityID)
        XCTAssertThrowsError(try store.commit(oldDialog, replacing: degraded),
                             "A rewritten recovery state must not accept the old dialog either")
    }

    func testRecordingsDecodeSafetyContextsAndRejectInvalidLabels() throws {
        let base = ["id": UUID().uuidString, "title": "Synthetic", "createdAt": "2026-12-08T00:00:00Z",
                    "updatedAt": "2026-12-08T00:00:00Z", "durationMilliseconds": 0, "events": [],
                    "hasProtectedInput": false] as [String: Any]
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        var object = base
        var recording = try decoder.decode(TerminalShortcut.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertTrue(recording.assignedSafetyContexts.isEmpty, "Old recordings stay compatible and unlabelled")
        recording.assignedSafetyContexts = ["production"]
        let data = try encoder.encode(recording)
        XCTAssertEqual(try decoder.decode(TerminalShortcut.self, from: data).assignedSafetyContexts, ["production"])
        object["assignedSafetyContexts"] = ["Production"]
        XCTAssertThrowsError(try decoder.decode(TerminalShortcut.self, from: JSONSerialization.data(withJSONObject: object)))
    }

    func testSeparateAuthorityRestoresLabelsAndRejectsStaleClear() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TerminalExecutionSafetyStore(directory: root)
        let tabID = UUID(), generation = UUID()
        let unknown = store.state(tabID: tabID, generation: generation)
        var production = unknown
        try production.classifyLocally(labels: ["production"], expectedGeneration: generation, expectedRevision: unknown.revision)
        try store.commit(production, replacing: unknown)
        XCTAssertEqual(TerminalExecutionSafetyStore(directory: root).state(tabID: tabID, generation: generation), production)
        let nextGeneration = UUID()
        let reconnected = store.state(tabID: tabID, generation: nextGeneration)
        XCTAssertEqual(reconnected.labels, ["production"])
        XCTAssertEqual(reconnected.knowledge, .unknown)
        try store.commit(reconnected, replacing: production)
        XCTAssertThrowsError(try store.commit(unknown, replacing: production))
        var localClear = reconnected
        try localClear.classifyLocally(labels: [], expectedGeneration: nextGeneration, expectedRevision: reconnected.revision)
        try store.commit(localClear, replacing: reconnected)
        XCTAssertTrue(store.state(tabID: tabID, generation: nextGeneration).labels.isEmpty)
        XCTAssertThrowsError(try store.commit(production, replacing: unknown))
        XCTAssertEqual(store.state(tabID: UUID(), generation: generation).knowledge, .unknown)
    }
}
