import XCTest
@testable import museterm

final class TerminalAIControlTests: XCTestCase {
    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("museterm-ai-\(UUID())")
    }

    func testLeaseExcludesOtherOwnersAndCanBeRenewed() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        defer { tab.releaseAIControl(reason: "test_finished") }
        let start = Date()
        try tab.takeAIControl(owner: "first", now: start, archiveDirectory: directory)
        XCTAssertThrowsError(try tab.takeAIControl(owner: "second", archiveDirectory: directory))
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "second"))
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: nil))
        XCTAssertThrowsError(try tab.renewAIControl(owner: "second"))
        try tab.renewAIControl(owner: "first", now: start.addingTimeInterval(60))
        tab.expireAIControlIfNeeded(now: start.addingTimeInterval(121))
        XCTAssertEqual(tab.aiLease?.owner, "first")
        XCTAssertEqual(tab.aiLease?.expiresAt, start.addingTimeInterval(180))
    }

    func testDelayedRuntimeSnapshotCannotRevokeAcknowledgedTakeover() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        defer { tab.releaseAIControl(reason: "test_finished") }
        let generation = UUID()
        let epoch = UUID()
        let deadline = Date().addingTimeInterval(TerminalAILease.duration)
        let beforeTakeover = runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(), revision: 1)
        let acknowledged = runtimeSnapshot(tab: tab, generation: generation, epoch: epoch,
            revision: 3, owner: "first", deadline: deadline)
        tab.applyRuntimeInfo(acknowledged)
        tab.applyRuntimeInfo(beforeTakeover)

        XCTAssertEqual(tab.runtimeInfo?.revision, 3)
        XCTAssertEqual(tab.runtimeInfo?.controlEpoch, epoch)
        XCTAssertEqual(tab.aiLease?.owner, "first")
        XCTAssertEqual(tab.aiLease?.expiresAt, deadline)
        try tab.authorizeAIInput(owner: "first", archiveDirectory: directory)
        XCTAssertNoThrow(try tab.authorizeAIControlInput(owner: "first"))
        XCTAssertThrowsError(try tab.authorizeAIControlInput(owner: "second"))
    }

    func testDelayedRuntimeSnapshotCannotRestoreReleasedLease() throws {
        let tab = TerminalSession(sequence: 1)
        let generation = UUID()
        let acknowledged = runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(),
            revision: 3, owner: "first", deadline: Date().addingTimeInterval(TerminalAILease.duration))
        tab.applyRuntimeInfo(acknowledged)
        tab.applyRuntimeInfo(runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(), revision: 4))
        tab.applyRuntimeInfo(acknowledged)

        XCTAssertEqual(tab.runtimeInfo?.revision, 4)
        XCTAssertNil(tab.aiLease)
        XCTAssertThrowsError(try tab.authorizeAIControlInput(owner: "first"))
    }

    func testRuntimeRenewalRejectsOlderDeadlineButAcceptsNewGeneration() throws {
        let tab = TerminalSession(sequence: 1)
        let generation = UUID()
        let epoch = UUID()
        let deadline = Date().addingTimeInterval(TerminalAILease.duration)
        tab.applyRuntimeInfo(runtimeSnapshot(tab: tab, generation: generation, epoch: epoch,
            revision: 8, owner: "first", deadline: deadline.addingTimeInterval(60)))
        tab.applyRuntimeInfo(runtimeSnapshot(tab: tab, generation: generation, epoch: epoch,
            revision: 7, owner: "first", deadline: deadline))
        XCTAssertEqual(tab.aiLease?.expiresAt, deadline.addingTimeInterval(60))

        let nextGeneration = UUID()
        tab.applyRuntimeInfo(runtimeSnapshot(tab: tab, generation: nextGeneration, epoch: UUID(), revision: 1))
        XCTAssertEqual(tab.runtimeInfo?.generation, nextGeneration)
        XCTAssertNil(tab.aiLease)
        XCTAssertThrowsError(try tab.authorizeAIControlInput(owner: "first"))
    }

    @MainActor
    func testControlAcknowledgementRejectsAlreadyReleasedOrExpiredLease() throws {
        let tab = TerminalSession(sequence: 1)
        let handle = TerminalRuntimeSessionHandle(id: tab.id, root: temporaryDirectory())
        let generation = UUID()
        let now = Date()
        func response(_ info: TerminalRuntimeSessionInfo) -> TerminalRuntimeResponse {
            var response = TerminalRuntimeResponse(serviceEpoch: UUID(), id: UUID(), action: .acquireControl)
            response.session = info
            return response
        }
        let acknowledged = response(runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(),
            revision: 3, owner: "first", deadline: now.addingTimeInterval(TerminalAILease.duration)))
        XCTAssertNoThrow(try handle.applyControlResponse(.success(acknowledged),
            action: .acquireControl, owner: "first", now: now).get())
        let released = response(runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(), revision: 4))
        XCTAssertNoThrow(try handle.applyControlResponse(.success(released),
            action: .releaseControl, owner: "first", now: now).get())
        XCTAssertThrowsError(try handle.applyControlResponse(.success(acknowledged),
            action: .acquireControl, owner: "first", now: now).get())
        XCTAssertEqual(handle.info?.revision, 4)
        XCTAssertNil(handle.info?.controlOwner)

        let expiredHandle = TerminalRuntimeSessionHandle(id: tab.id, root: temporaryDirectory())
        XCTAssertThrowsError(try expiredHandle.applyControlResponse(.success(acknowledged),
            action: .acquireControl, owner: "first", now: now.addingTimeInterval(TerminalAILease.duration)).get())
    }

    @MainActor
    func testControlAcknowledgementKeepsNewerRenewalAndRejectsForeignOwner() throws {
        let tab = TerminalSession(sequence: 1)
        let handle = TerminalRuntimeSessionHandle(id: tab.id, root: temporaryDirectory())
        let generation = UUID()
        let epoch = UUID()
        let now = Date()
        func response(revision: UInt64, owner: String, epoch: UUID, deadline: Date) -> TerminalRuntimeResponse {
            var response = TerminalRuntimeResponse(serviceEpoch: UUID(), id: UUID(), action: .renewControl)
            response.session = runtimeSnapshot(tab: tab, generation: generation, epoch: epoch,
                revision: revision, owner: owner, deadline: deadline)
            return response
        }
        let original = response(revision: 3, owner: "first", epoch: epoch,
            deadline: now.addingTimeInterval(TerminalAILease.duration))
        let renewed = response(revision: 4, owner: "first", epoch: epoch,
            deadline: now.addingTimeInterval(TerminalAILease.duration + 60))
        XCTAssertNoThrow(try handle.applyControlResponse(.success(renewed),
            action: .renewControl, owner: "first", now: now).get())
        XCTAssertNoThrow(try handle.applyControlResponse(.success(original),
            action: .acquireControl, owner: "first", now: now).get())
        XCTAssertEqual(handle.info?.revision, 4)
        let replaced = response(revision: 5, owner: "second", epoch: UUID(),
            deadline: now.addingTimeInterval(TerminalAILease.duration))
        XCTAssertNoThrow(try handle.applyControlResponse(.success(replaced),
            action: .acquireControl, owner: "second", now: now).get())
        XCTAssertThrowsError(try handle.applyControlResponse(.success(renewed),
            action: .renewControl, owner: "first", now: now).get())
        let retaken = response(revision: 6, owner: "first", epoch: UUID(),
            deadline: now.addingTimeInterval(TerminalAILease.duration))
        XCTAssertNoThrow(try handle.applyControlResponse(.success(retaken),
            action: .acquireControl, owner: "first", now: now).get())
        XCTAssertThrowsError(try handle.applyControlResponse(.success(original),
            action: .acquireControl, owner: "first", now: now).get(), "An owner cannot reuse an earlier control epoch")

        var exited = retaken
        exited.session = runtimeSnapshot(tab: tab, generation: generation, epoch: UUID(), revision: 7, running: false)
        XCTAssertNoThrow(try handle.applyControlResponse(.success(exited),
            action: .releaseControl, owner: "first", now: now).get())
        XCTAssertThrowsError(try handle.applyControlResponse(.success(retaken),
            action: .acquireControl, owner: "first", now: now).get())
    }

    private func runtimeSnapshot(tab: TerminalSession, generation: UUID, epoch: UUID,
                                 revision: UInt64, owner: String? = nil, deadline: Date? = nil,
                                 running: Bool = true) -> TerminalRuntimeSessionInfo {
        .init(id: tab.id, revision: revision, pid: 1, generation: generation, controlEpoch: epoch,
            directory: "/private/tmp", running: running, exitStatus: running ? nil : 0, columns: 80, rows: 24,
            outputOffset: 0, controlOwner: owner, nextInputSequence: 1, agent: nil,
            controlExpiresAt: deadline)
    }

    func testExpiredLeaseUnlocksAndRejectsDelayedWrites() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        let start = Date()
        try tab.takeAIControl(owner: "first", now: start, archiveDirectory: directory)
        tab.expireAIControlIfNeeded(now: start.addingTimeInterval(120))
        XCTAssertNil(tab.aiLease)
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "first"))
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: nil))
        XCTAssertThrowsError(try tab.renewAIControl(owner: "first"))
    }

    func testHumanUnlockRequiresExplicitNewTakeover() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        try tab.takeAIControl(owner: "first", archiveDirectory: directory)
        tab.releaseAIControl(reason: "human_unlock")
        XCTAssertNil(tab.aiLease)
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "first"))
        try tab.takeAIControl(owner: "second", archiveDirectory: directory)
        defer { tab.releaseAIControl(reason: "test_finished") }
        XCTAssertNoThrow(try tab.authorizeAIInput(owner: "second"))
    }

    func testArchiveFailureDoesNotAcquireLock() throws {
        let directory = temporaryDirectory()
        try Data().write(to: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        XCTAssertThrowsError(try tab.takeAIControl(owner: "first", archiveDirectory: directory))
        XCTAssertNil(tab.aiLease)
        XCTAssertFalse(tab.aiRequiresTakeover)
    }

    func testArchiveRedactsSecretsAcrossInputChunksAndOmitsHiddenInput() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try TerminalAIArchive(tabID: UUID(), directory: directory)
        try archive.record(Array("export API_".utf8), echoEnabled: true)
        try archive.record(Array("KEY=example-sensitive-value\r".utf8), echoEnabled: true)
        try archive.record(Array("export PASSWORD='first-value remaining-sensitive-value'\r".utf8), echoEnabled: true)
        try archive.record(Array("hidden-password\r".utf8), echoEnabled: false)
        try archive.record(Array("pwd\r".utf8), echoEnabled: true)
        try archive.flush()
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).first)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("example-sensitive-value"))
        XCTAssertFalse(text.contains("hidden-password"))
        XCTAssertFalse(text.contains("remaining-sensitive-value"))
        XCTAssertTrue(text.contains("[REDACTED]"))
        XCTAssertTrue(text.contains("hidden_input_omitted"))
        XCTAssertTrue(text.contains("pwd"))
        for line in text.split(separator: "\n") {
            XCTAssertNoThrow(try JSONSerialization.jsonObject(with: Data(line.utf8)))
        }
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testArchiveFlushesPartialInputOnRelease() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        try tab.takeAIControl(owner: "first", archiveDirectory: directory)
        try tab.archiveAIInput(Array("partial command".utf8), echoEnabled: true)
        tab.releaseAIControl(reason: "human_unlock")
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).first)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(text.contains("partial command"))
        XCTAssertTrue(text.contains("human_unlock"))
    }

    func testFailedBackgroundInputNeverChangesSelectedTab() throws {
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let target = try XCTUnwrap(workspace.selectedTab)
        let selected = workspace.newTab()
        XCTAssertThrowsError(try workspace.sendToolInput(to: target.id.uuidString, bytes: [0x0D]))
        XCTAssertEqual(workspace.selectedID, selected.id)
    }

    @MainActor
    func testBackgroundPTYInputKeepsSelectionAndRejectsHumanInputWhileLocked() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        let target = workspace.newTab(profile: TerminalProfile(shell: .custom, customShellPath: "/bin/sh"))
        defer { target.terminate() }
        target.prewarm(preferences: nil)
        let deadline = Date().addingTimeInterval(10)
        while !target.hasRunningProcess && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(target.hasRunningProcess)
        let selected = workspace.newTab()
        try target.takeAIControl(owner: "first", archiveDirectory: directory)
        XCTAssertThrowsError(try target.controller.sendToolInput(bytes: Array("human\r".utf8)))
        _ = try workspace.sendToolInput(to: target.id.uuidString,
            bytes: Array("printf 'museterm_background_ok\\n'\r".utf8), owner: "first")
        XCTAssertEqual(workspace.selectedID, selected.id)
        target.releaseAIControl(reason: "human_unlock")
        XCTAssertThrowsError(try workspace.sendToolInput(to: target.id.uuidString, bytes: [0x0D], owner: "first"))
    }

    func testMultilinePrivateKeyIsOmitted() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = try TerminalAIArchive(tabID: UUID(), directory: directory)
        try archive.record(Array("-----BEGIN PRIVATE KEY-----\nprivate-body-value\n-----END PRIVATE KEY-----\n".utf8), echoEnabled: true)
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: nil).first)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("private-body-value"))
        XCTAssertTrue(text.contains("private_key_input_omitted"))
    }

    func testLeaseReleaseReasonIsPreservedInRetakeError() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        let start = Date()
        try tab.takeAIControl(owner: "first", now: start, archiveDirectory: directory)
        tab.expireAIControlIfNeeded(now: start.addingTimeInterval(120))
        XCTAssertEqual(tab.lastAILeaseReleaseReason, "lease_expired")
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "first")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .retakeWithReason("lease_expired"))
            XCTAssertTrue(error.localizedDescription.contains(
                TerminalAIControlError.localizedReleaseReason("lease_expired")
            ))
        }

        try tab.takeAIControl(owner: "second", now: start.addingTimeInterval(130), archiveDirectory: directory)
        XCTAssertNil(tab.lastAILeaseReleaseReason)
        tab.releaseAIControl(reason: "human_unlock")
        XCTAssertEqual(tab.lastAILeaseReleaseReason, "human_unlock")
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "second")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .retakeWithReason("human_unlock"))
        }
    }

    func testSSHRemoteIdentityDropInvalidatesActiveLease() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        tab.title = "root@k8s-c-master-01: ~"
        try tab.takeAIControl(owner: "first", archiveDirectory: directory)
        XCTAssertNotNil(tab.aiLease)

        tab.title = "muchtoken"
        XCTAssertNil(tab.aiLease)
        XCTAssertEqual(tab.lastAILeaseReleaseReason, "ssh_context_changed")
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "first")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .retakeWithReason("ssh_context_changed"))
        }
    }

    func testAgentAttachmentInvalidatesActiveLease() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let tab = TerminalSession(sequence: 1)
        try tab.takeAIControl(owner: "first", archiveDirectory: directory)
        XCTAssertNotNil(tab.aiLease)

        _ = try tab.updateAgent { try $0.bind(kind: .willdeep, now: Date()) }
        XCTAssertNil(tab.aiLease)
        XCTAssertEqual(tab.lastAILeaseReleaseReason, "agent_attached")
        XCTAssertThrowsError(try tab.authorizeAIInput(owner: "first")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .retakeWithReason("agent_attached"))
        }
    }

    @MainActor
    func testNonModalToolSafetyRejectsMultilineAndDangerousCommandWithoutBlocking() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaultsName = "TerminalAIControlTests.safety.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.confirmMultilinePaste = true
        preferences.confirmDangerousCommands = true

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.preferences = preferences
        let tab = workspace.newTab(profile: TerminalProfile(shell: .custom, customShellPath: "/bin/sh"))
        defer { tab.terminate() }
        tab.prewarm(preferences: preferences)
        let deadline = Date().addingTimeInterval(10)
        while !tab.hasRunningProcess && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(tab.hasRunningProcess)
        try tab.takeAIControl(owner: "first", archiveDirectory: directory)

        XCTAssertThrowsError(try tab.controller.sendToolInput(bytes: Array("echo one\necho two\n".utf8), owner: "first")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .safetyMultilineRejected(2))
        }
        XCTAssertThrowsError(try tab.controller.sendToolInput(bytes: Array("kubectl delete pod api\r".utf8), owner: "first")) { error in
            guard case .safetyDangerousCommandRejected = error as? TerminalAIControlError else {
                return XCTFail("Expected safetyDangerousCommandRejected, got \(error)")
            }
        }
    }

    @MainActor
    func testToolBridgeDiscardsExpiredRequestsAndPublishesLeaseMetadata() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultsName = "TerminalAIControlTests.bridge.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.toolBridgeWritesEnabled = true

        let workspace = TerminalWorkspace(automaticallyStartProcesses: false)
        workspace.preferences = preferences
        let tab = workspace.newTab(profile: TerminalProfile(shell: .custom, customShellPath: "/bin/sh"))
        defer { tab.terminate() }
        tab.prewarm(preferences: preferences)
        let startDeadline = Date().addingTimeInterval(10)
        while !tab.hasRunningProcess && Date() < startDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(tab.hasRunningProcess)

        MuseTermKeychain._useTestStorage(true)
        defer { MuseTermKeychain._useTestStorage(false) }
        try MuseTermKeychain.save("bridge-fixture-token", account: "bridge-fixture", serviceName: TerminalToolAccess.keychainServiceName)

        let bridge = TerminalToolBridge(rootDirectory: root)
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }

        func sendBridgeRequest(_ body: [String: Any]) throws -> [String: Any] {
            let id = try XCTUnwrap(body["id"] as? String)
            try TerminalToolPrivateWriter.write(
                JSONSerialization.data(withJSONObject: body),
                to: root.appendingPathComponent("requests/\(id).json")
            )
            let responseURL = root.appendingPathComponent("responses/\(id).json")
            let deadline = Date().addingTimeInterval(5)
            while !FileManager.default.fileExists(atPath: responseURL.path) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: responseURL.path))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: responseURL)) as? [String: Any])
        }

        let takeover = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "takeover_tab",
            "tab": tab.id.uuidString,
            "controlID": "owner-1",
            "clientID": "bridge-fixture",
            "authToken": "bridge-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(takeover["ok"] as? Bool, true)
        XCTAssertEqual(takeover["aiControlled"] as? Bool, true)
        XCTAssertNotNil(takeover["aiLeaseExpiresAt"] as? String)

        let expired = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": "printf '__MUST_NOT_REPLAY__'\r",
            "controlID": "owner-1",
            "clientID": "bridge-fixture",
            "authToken": "bridge-fixture-token",
            "expiresAt": Date().addingTimeInterval(-5).timeIntervalSince1970
        ])
        XCTAssertEqual(expired["ok"] as? Bool, false)
        XCTAssertEqual(expired["error"] as? String, L10n.string("tools.error.request_expired"))
        XCTAssertFalse(tab.controller.toolVisibleScreenText().contains("__MUST_NOT_REPLAY__"))
    }
}
