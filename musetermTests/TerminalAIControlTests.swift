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

    func testShortRuntimeLeaseDoesNotArmTakeoverGate() throws {
        let tab = TerminalSession(sequence: 1, launchConfiguration: .localShell())
        let generation = UUID()
        let epoch = UUID()
        let deadline = Date().addingTimeInterval(TerminalAILease.duration)
        // Seed a runtime-backed tab without an existing control owner.
        tab.applyRuntimeInfo(runtimeSnapshot(tab: tab, generation: generation, epoch: epoch, revision: 1))

        let shortLease = try tab.runtimeToolInputOwner(requested: nil)
        XCTAssertTrue(shortLease.releaseAfterWrite)
        XCTAssertTrue(shortLease.owner.hasPrefix("assistant-"))
        XCTAssertFalse(tab.aiRequiresTakeover)

        // Subscription frames the short lease before release is confirmed.
        tab.applyRuntimeInfo(runtimeSnapshot(
            tab: tab,
            generation: generation,
            epoch: epoch,
            revision: 2,
            owner: shortLease.owner,
            deadline: deadline
        ))
        XCTAssertEqual(tab.aiLease?.owner, shortLease.owner)
        XCTAssertFalse(
            tab.aiRequiresTakeover,
            "assistant short leases must not arm retake, or the next fill/auto-respond fails"
        )
        XCTAssertNoThrow(try tab.authorizeAIInput(owner: shortLease.owner))

        let named = try tab.runtimeToolInputOwner(requested: "plugin-auto-respond:agy")
        XCTAssertFalse(named.releaseAfterWrite)
        tab.applyRuntimeInfo(runtimeSnapshot(
            tab: tab,
            generation: generation,
            epoch: UUID(),
            revision: 3,
            owner: named.owner,
            deadline: deadline
        ))
        XCTAssertTrue(
            tab.aiRequiresTakeover,
            "named leases are takeover-style and must arm the retake gate"
        )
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

    func testTerminalToolInputSubmitNormalizesTrailingNewlineAndPreservesHeredoc() {
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "kubectl get pods", key: nil, rawBytes: nil, submit: true),
            Array("kubectl get pods\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "kubectl get pods\n", key: nil, rawBytes: nil, submit: true),
            Array("kubectl get pods\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "kubectl get pods\r\n", key: nil, rawBytes: nil, submit: true),
            Array("kubectl get pods\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "kubectl get pods\r", key: nil, rawBytes: nil, submit: true),
            Array("kubectl get pods\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "cat <<'EOF'\nline1\nline2\nEOF", key: nil, rawBytes: nil, submit: true),
            Array("cat <<'EOF'\nline1\nline2\nEOF\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "cat <<'EOF'\nline1\nEOF\n", key: nil, rawBytes: nil, submit: true),
            Array("cat <<'EOF'\nline1\nEOF\r".utf8)
        )
        XCTAssertEqual(
            TerminalToolInput.bytes(text: "echo hi", key: nil, rawBytes: nil, submit: false),
            Array("echo hi".utf8)
        )
        XCTAssertNil(TerminalToolInput.bytes(text: "", key: nil, rawBytes: nil, submit: false))
        XCTAssertEqual(TerminalToolInput.bytes(text: "", key: nil, rawBytes: nil, submit: true), [0x0D])
    }

    func testInputIdempotencyStoreCoalescesInFlightReplaysCompletedAndRejectsConflict() throws {
        let store = TerminalToolInputIdempotencyStore(ttl: 60, maximumCompletedEntries: 4)
        let key = TerminalToolInputIdempotencyStore.Key(owner: "mcp-1", tabID: "tab-1", key: "step-1")
        let fp = TerminalToolInputIdempotencyStore.Fingerprint(actionGroup: "input", bytes: Array("echo hi\r".utf8))
        let otherFp = TerminalToolInputIdempotencyStore.Fingerprint(actionGroup: "input", bytes: Array("echo bye\r".utf8))
        let t0 = Date(timeIntervalSince1970: 1_000)

        var firstSettled: (Bool, Bool)?
        var secondSettled: (Bool, Bool)?

        let first = store.begin(key: key, fingerprint: fp, now: t0) { result, deduplicated in
            firstSettled = ((try? result.get()) != nil, deduplicated)
        }
        guard case .execute = first else { return XCTFail("Expected .execute") }

        let concurrent = store.begin(key: key, fingerprint: fp, now: t0) { result, deduplicated in
            secondSettled = ((try? result.get()) != nil, deduplicated)
        }
        guard case .duplicateInFlight = concurrent else { return XCTFail("Expected .duplicateInFlight") }

        let conflictInFlight = store.begin(key: key, fingerprint: otherFp, now: t0) { _, _ in }
        guard case .conflict = conflictInFlight else { return XCTFail("Expected .conflict while in-flight") }

        store.finish(key: key, result: .success(()), now: t0)
        XCTAssertEqual(firstSettled?.0, true)
        XCTAssertEqual(firstSettled?.1, false)
        XCTAssertEqual(secondSettled?.0, true)
        XCTAssertEqual(secondSettled?.1, true)

        let replay = store.begin(key: key, fingerprint: fp, now: t0.addingTimeInterval(10)) { _, _ in }
        guard case .duplicateCompleted = replay else { return XCTFail("Expected .duplicateCompleted") }

        let conflictCompleted = store.begin(key: key, fingerprint: otherFp, now: t0.addingTimeInterval(10)) { _, _ in }
        guard case .conflict = conflictCompleted else { return XCTFail("Expected .conflict after completion") }

        let expired = store.begin(key: key, fingerprint: fp, now: t0.addingTimeInterval(61)) { _, _ in }
        guard case .execute = expired else { return XCTFail("Expected .execute after TTL expiry") }
        store.finish(key: key, result: .failure(TerminalAIControlError.runtimeDisconnected), now: t0.addingTimeInterval(61))

        let retryAfterFailure = store.begin(key: key, fingerprint: fp, now: t0.addingTimeInterval(62)) { _, _ in }
        guard case .execute = retryAfterFailure else { return XCTFail("Expected .execute after failed attempt") }

        XCTAssertNil(try TerminalToolInputIdempotencyStore.normalizedKey(nil))
        XCTAssertEqual(try TerminalToolInputIdempotencyStore.normalizedKey(" deploy-1 "), "deploy-1")
        XCTAssertThrowsError(try TerminalToolInputIdempotencyStore.normalizedKey("   ")) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .invalidIdempotencyKey)
        }
        XCTAssertThrowsError(try TerminalToolInputIdempotencyStore.normalizedKey(String(repeating: "a", count: 129))) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .invalidIdempotencyKey)
        }
    }

    @MainActor
    func testToolBridgeSendTextSubmitExecutesOnceIsIdempotentOnRetryAndSupportsHeredoc() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultsName = "TerminalAIControlTests.submit.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let preferences = TerminalPreferences(defaults: defaults)
        preferences.toolBridgeWritesEnabled = true
        preferences.confirmMultilinePaste = false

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
        try MuseTermKeychain.save("submit-fixture-token", account: "submit-fixture", serviceName: TerminalToolAccess.keychainServiceName)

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
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(takeover["ok"] as? Bool, true)

        let counterFile = root.appendingPathComponent("counter.txt")
        let command = "printf 'X' >> '\(counterFile.path)'"

        let first = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": command,
            "submit": true,
            "idempotencyKey": "deploy-step-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(first["ok"] as? Bool, true)
        XCTAssertEqual(first["submitted"] as? Bool, true)
        XCTAssertNil(first["deduplicated"])

        let retry = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": command,
            "submit": true,
            "idempotencyKey": "deploy-step-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(retry["ok"] as? Bool, true)
        XCTAssertEqual(retry["submitted"] as? Bool, true)
        XCTAssertEqual(retry["deduplicated"] as? Bool, true)

        let conflict = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": "printf 'Y' >> '\(counterFile.path)'",
            "submit": true,
            "idempotencyKey": "deploy-step-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(conflict["ok"] as? Bool, false)
        XCTAssertEqual(conflict["error"] as? String, TerminalAIControlError.idempotencyConflict.localizedDescription)

        let firstEnter = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "send_key",
            "tab": tab.id.uuidString,
            "key": "enter",
            "idempotencyKey": "enter-retry-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(firstEnter["ok"] as? Bool, true)
        XCTAssertNil(firstEnter["deduplicated"])

        let retryEnter = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "send_key",
            "tab": tab.id.uuidString,
            "key": "enter",
            "idempotencyKey": "enter-retry-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(retryEnter["ok"] as? Bool, true)
        XCTAssertEqual(retryEnter["deduplicated"] as? Bool, true)

        let heredocFile = root.appendingPathComponent("heredoc.txt")
        let heredoc = "cat <<'EOF' > '\(heredocFile.path)'\nalpha\nbeta\nEOF"
        let heredocReply = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": heredoc,
            "submit": true,
            "idempotencyKey": "heredoc-step-1",
            "controlID": "owner-submit",
            "clientID": "submit-fixture",
            "authToken": "submit-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(heredocReply["ok"] as? Bool, true)
        XCTAssertEqual(heredocReply["submitted"] as? Bool, true)

        let fileDeadline = Date().addingTimeInterval(5)
        while (!FileManager.default.fileExists(atPath: counterFile.path)
               || !FileManager.default.fileExists(atPath: heredocFile.path))
                && Date() < fileDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertEqual(try String(contentsOf: counterFile, encoding: .utf8), "X")
        XCTAssertEqual(try String(contentsOf: heredocFile, encoding: .utf8), "alpha\nbeta\n")
    }

    func testResumeAIControlSucceedsOnceAfterNaturalExpiryAndRejectsUnsafeTransitions() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let tab = TerminalSession(sequence: 1)
        let t0 = Date()
        try tab.takeAIControl(owner: "owner-a", now: t0, archiveDirectory: directory)
        let originalLeaseID = try XCTUnwrap(tab.aiLease?.id)

        // Natural expiry at t0 + 120s -> owner-a is eligible to resume, owner-b is not.
        let tExpired = t0.addingTimeInterval(TerminalAILease.duration)
        tab.expireAIControlIfNeeded(now: tExpired)
        XCTAssertNil(tab.aiLease)
        XCTAssertEqual(tab.lastAILeaseReleaseReason, "lease_expired")
        XCTAssertFalse(tab.lastAILeaseHumanIntervened)

        let diagA = tab.aiControlResumeDiagnostics(forOwner: "owner-a", leaseID: originalLeaseID, now: tExpired.addingTimeInterval(1))
        XCTAssertEqual(diagA.releaseReason, "lease_expired")
        XCTAssertTrue(diagA.previousOwnerMatches)
        XCTAssertFalse(diagA.humanIntervened)
        XCTAssertTrue(diagA.canAutoReacquire)

        let diagB = tab.aiControlResumeDiagnostics(forOwner: "owner-b", now: tExpired.addingTimeInterval(1))
        XCTAssertFalse(diagB.previousOwnerMatches)
        XCTAssertFalse(diagB.canAutoReacquire)
        XCTAssertEqual(diagB.deniedReason, "owner_mismatch")

        // Wrong owner rejected without consuming eligibility.
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-b", now: tExpired.addingTimeInterval(1), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("owner_mismatch"))
        }
        // Wrong lease_id rejected without consuming eligibility.
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", leaseID: UUID(), now: tExpired.addingTimeInterval(2), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("lease_mismatch"))
        }

        // Same owner + matching lease_id succeeds atomically and mints a fresh lease ID.
        try tab.resumeAIControl(owner: "owner-a", leaseID: originalLeaseID, now: tExpired.addingTimeInterval(3), archiveDirectory: directory)
        let resumedLease = try XCTUnwrap(tab.aiLease)
        XCTAssertEqual(resumedLease.owner, "owner-a")
        XCTAssertNotEqual(resumedLease.id, originalLeaseID)
        XCTAssertNil(tab.lastAILeaseReleaseReason)

        // Calling resume again while already controlled is rejected.
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: tExpired.addingTimeInterval(4), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("already_controlled"))
        }

        // Explicit release_tab is NOT auto-resumable.
        tab.releaseAIControl(reason: "released")
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: tExpired.addingTimeInterval(5), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("released"))
        }

        // Human unlock sets humanIntervened = true and denies resume.
        let t1 = tExpired.addingTimeInterval(10)
        try tab.takeAIControl(owner: "owner-a", now: t1, archiveDirectory: directory)
        tab.releaseAIControl(reason: "human_unlock")
        XCTAssertTrue(tab.lastAILeaseHumanIntervened)
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: t1.addingTimeInterval(1), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("human_unlock"))
        }

        // Human input after natural expiry invalidates eligibility and denies resume with human_input.
        let t2 = t1.addingTimeInterval(10)
        try tab.takeAIControl(owner: "owner-a", now: t2, archiveDirectory: directory)
        tab.expireAIControlIfNeeded(now: t2.addingTimeInterval(TerminalAILease.duration))
        tab.noteHumanInputAfterLeaseExpiry()
        XCTAssertTrue(tab.lastAILeaseHumanIntervened)
        let diagAfterHumanInput = tab.aiControlResumeDiagnostics(forOwner: "owner-a", now: t2.addingTimeInterval(TerminalAILease.duration + 1))
        XCTAssertTrue(diagAfterHumanInput.humanIntervened)
        XCTAssertFalse(diagAfterHumanInput.canAutoReacquire)
        XCTAssertEqual(diagAfterHumanInput.deniedReason, "human_input")
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: t2.addingTimeInterval(TerminalAILease.duration + 1), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("human_input"))
        }

        // Auto-resume eligibility expires after resumeEligibilitySeconds.
        let t3 = t2.addingTimeInterval(TerminalAILease.duration + 10)
        try tab.takeAIControl(owner: "owner-a", now: t3, archiveDirectory: directory)
        let t3Expired = t3.addingTimeInterval(TerminalAILease.duration)
        tab.expireAIControlIfNeeded(now: t3Expired)
        let afterWindow = t3Expired.addingTimeInterval(TerminalRuntimeLimits.resumeEligibilitySeconds + 1)
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: afterWindow, archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("resume_expired"))
        }

        // Process exit invalidates eligibility.
        let t4 = afterWindow.addingTimeInterval(10)
        try tab.takeAIControl(owner: "owner-a", now: t4, archiveDirectory: directory)
        tab.expireAIControlIfNeeded(now: t4.addingTimeInterval(TerminalAILease.duration))
        tab.state = .exited(0)
        XCTAssertThrowsError(try tab.resumeAIControl(owner: "owner-a", now: t4.addingTimeInterval(TerminalAILease.duration + 1), archiveDirectory: directory)) { error in
            XCTAssertEqual(error as? TerminalAIControlError, .resumeDenied("process_exited"))
        }
    }

    @MainActor
    func testToolBridgeResumeTabControlPublishesStructuredDiagnosticsAndCapability() throws {
        let root = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultsName = "TerminalAIControlTests.resume.\(UUID())"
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
        try MuseTermKeychain.save("resume-fixture-token", account: "resume-fixture", serviceName: TerminalToolAccess.keychainServiceName)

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
            let data = try Data(contentsOf: responseURL)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }

        // Verify capability advertisement in state.json (published asynchronously by stateWriteQueue).
        let stateURL = root.appendingPathComponent("state.json")
        let stateDeadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: stateURL.path) && Date() < stateDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let stateData = try Data(contentsOf: stateURL)
        let stateJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: stateData) as? [String: Any])
        let capabilities = try XCTUnwrap(stateJSON["capabilities"] as? [String])
        XCTAssertTrue(capabilities.contains("lease-resume-v1"))

        let takeover = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "takeover_tab",
            "tab": tab.id.uuidString,
            "controlID": "owner-resume",
            "clientID": "resume-fixture",
            "authToken": "resume-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(takeover["ok"] as? Bool, true)
        let initialLeaseID = try XCTUnwrap(takeover["aiLeaseID"] as? String)

        // Simulate natural 120s expiry.
        tab.expireAIControlIfNeeded(now: Date().addingTimeInterval(TerminalAILease.duration + 5))

        // Failed send_text returns structured lease diagnostics with canAutoReacquire == true.
        let failedWrite = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "input",
            "tab": tab.id.uuidString,
            "text": "echo should-not-run",
            "submit": true,
            "controlID": "owner-resume",
            "clientID": "resume-fixture",
            "authToken": "resume-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(failedWrite["ok"] as? Bool, false)
        XCTAssertEqual(failedWrite["releaseReason"] as? String, "lease_expired")
        XCTAssertEqual(failedWrite["previousOwnerMatches"] as? Bool, true)
        XCTAssertEqual(failedWrite["humanIntervened"] as? Bool, false)
        XCTAssertEqual(failedWrite["canAutoReacquire"] as? Bool, true)

        // resume_tab_control with wrong owner fails with resumeDeniedReason == owner_mismatch.
        let wrongOwnerResume = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "resume_tab_control",
            "tab": tab.id.uuidString,
            "controlID": "other-owner",
            "clientID": "resume-fixture",
            "authToken": "resume-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(wrongOwnerResume["ok"] as? Bool, false)
        XCTAssertEqual(wrongOwnerResume["resumeDeniedReason"] as? String, "owner_mismatch")
        XCTAssertEqual(wrongOwnerResume["canAutoReacquire"] as? Bool, false)

        // resume_tab_control with original owner and matching leaseID succeeds atomically.
        let resumed = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "resume_tab_control",
            "tab": tab.id.uuidString,
            "leaseID": initialLeaseID,
            "controlID": "owner-resume",
            "clientID": "resume-fixture",
            "authToken": "resume-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(resumed["ok"] as? Bool, true)
        XCTAssertEqual(resumed["aiControlled"] as? Bool, true)
        XCTAssertNotEqual(resumed["aiLeaseID"] as? String, initialLeaseID)

        // Human unlock blocks subsequent resume_tab_control with human_unlock + humanIntervened == true.
        tab.releaseAIControl(reason: "human_unlock")
        let afterUnlock = try sendBridgeRequest([
            "id": UUID().uuidString,
            "action": "resume_tab_control",
            "tab": tab.id.uuidString,
            "controlID": "owner-resume",
            "clientID": "resume-fixture",
            "authToken": "resume-fixture-token",
            "expiresAt": Date().addingTimeInterval(10).timeIntervalSince1970
        ])
        XCTAssertEqual(afterUnlock["ok"] as? Bool, false)
        XCTAssertEqual(afterUnlock["resumeDeniedReason"] as? String, "human_unlock")
        XCTAssertEqual(afterUnlock["humanIntervened"] as? Bool, true)
        XCTAssertEqual(afterUnlock["canAutoReacquire"] as? Bool, false)
    }

    func testGeneratedCLIScriptPassesRubySyntaxCheckAndAdvertisesResumeTool() throws {
        let dir = temporaryDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, content) in [("museterm", MuseTermCLIInstaller.script), ("museterm-mobile", MuseTermCLIInstaller.mobileControlScript)] {
            let scriptURL = dir.appendingPathComponent(name)
            try content.write(to: scriptURL, atomically: true, encoding: .utf8)
            XCTAssertTrue(content.contains("resume_tab_control"))
            XCTAssertTrue(content.contains("raise_control_response_error!"))

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
            process.arguments = ["-c", scriptURL.path]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            try process.run()
            process.waitUntilExit()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, 0, "Generated \(name) Ruby script has syntax error: \(text)")
        }
    }
}
