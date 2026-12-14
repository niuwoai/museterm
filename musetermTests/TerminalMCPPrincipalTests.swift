import Foundation
import XCTest
@testable import museterm

@MainActor
final class TerminalMCPPrincipalTests: XCTestCase {
    private func withStore(_ body: (URL, MCPPrincipalStore) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { if FileManager.default.fileExists(atPath: root.path) { try? FileManager.default.removeItem(at: root) } }
        try body(root, MCPPrincipalStore(directory: root))
    }

    func testTokenExpiryRevocationTransportAndIdentityStayIndependent() throws {
        try withStore { _, store in
            let now = Date(timeIntervalSince1970: 1_800_000_000.25)
            let deadline = now.addingTimeInterval(60)
            let first = try store.create(name: "Fixture A", expiresAt: deadline, transports: [.stdio],
                permissions: [.recordingMetadata], recordings: .init(), now: now)
            let second = try store.create(name: "Fixture B", expiresAt: deadline, transports: [.http],
                permissions: [.tabMetadata], recordings: .init(), now: now)
            XCTAssertNotEqual(first.record.id, second.record.id)
            XCTAssertEqual(store.record(forToken: first.token, transport: .stdio, now: deadline.addingTimeInterval(-0.01))?.id, first.record.id)
            XCTAssertNil(store.record(forToken: first.token, transport: .stdio, now: deadline))
            XCTAssertNil(store.record(forToken: first.token, transport: .http, now: now))
            XCTAssertNil(MCPPrincipal.resolve(clientID: nil, scopedTokenID: second.record.id, token: first.token,
                                             transport: .stdio, store: store, now: now))
            XCTAssertNil(MCPPrincipal.resolve(clientID: nil, scopedTokenID: first.record.id, token: nil,
                                             transport: .stdio, store: store, now: now))
            XCTAssertEqual(MCPPrincipal.resolve(clientID: nil, scopedTokenID: second.record.id, token: nil,
                                                transport: .http, store: store, now: now),
                           .token(second.record),
                           "Only the App-authenticated HTTP pipeline forwards a scoped ID without its bearer")
            // A stdio client may present its bearer directly (environment token),
            // without the legacy Keychain pairing and without knowing its UUID.
            XCTAssertEqual(MCPPrincipal.resolve(clientID: nil, scopedTokenID: nil, token: first.token,
                                                transport: .stdio, store: store, now: now),
                           .token(first.record))
            try store.revoke(id: first.record.id, now: now)
            XCTAssertNil(store.record(forToken: first.token, transport: .stdio, now: now))
            XCTAssertEqual(store.record(forToken: second.token, transport: .http, now: now)?.id, second.record.id)
        }
    }

    func testRecordingPermissionsAreIndependentAndDenyWinsByUUID() throws {
        try withStore { _, store in
            let now = Date()
            let allowed = UUID(), denied = UUID(), unlisted = UUID()
            let policy = MCPRecordingPolicy(mode: .allowOnly, allow: [allowed, denied], deny: [denied])
            let grant = try store.create(name: "Fixture", expiresAt: now.addingTimeInterval(60),
                permissions: [.recordingMetadata, .recordingPlayback], recordings: policy, now: now)
            let principal = MCPPrincipal.token(grant.record)
            XCTAssertTrue(principal.allows(recording: allowed, access: .discover))
            XCTAssertTrue(principal.allows(recording: allowed, access: .play))
            XCTAssertFalse(principal.allows(recording: allowed, access: .readSteps))
            XCTAssertFalse(principal.allows(recording: allowed, access: .edit))
            XCTAssertFalse(principal.allows(recording: denied, access: .play))
            XCTAssertFalse(principal.allows(recording: unlisted, access: .discover))
            XCTAssertTrue(principal.denies(action: "send_text"))
            XCTAssertTrue(principal.denies(action: "unknown_tool"))
            try store.updatePolicy(id: grant.record.id, permissions: [.recordingEdit],
                                   recordings: .init(mode: .allExcept, deny: [denied]))
            let updated = try XCTUnwrap(store.record(forToken: grant.token, transport: .stdio, now: now))
            XCTAssertEqual(updated.policyVersion, grant.record.policyVersion + 1)
            XCTAssertTrue(MCPPrincipal.token(updated).allows(recording: unlisted, access: .edit))
            XCTAssertFalse(MCPPrincipal.token(updated).allows(recording: denied, access: .edit))
        }
    }

    func testStoragePersistsOnlyDigestWithPrivatePermissionsAndRejectsCorruption() throws {
        try withStore { root, store in
            let now = Date()
            let grant = try store.create(name: "Fixture", expiresAt: now.addingTimeInterval(60),
                permissions: [], recordings: .init(), now: now)
            let file = root.appendingPathComponent("mcp-principals.json")
            let data = try Data(contentsOf: file)
            XCTAssertNil(data.range(of: Data(grant.token.utf8)), "A bearer value must not be saved")
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
            XCTAssertEqual(try MCPPrincipalStore(directory: root).list().map(\.id), [grant.record.id])
            try TerminalToolPrivateWriter.write(Data("invalid fixture".utf8), to: file)
            XCTAssertNil(store.record(forToken: grant.token, transport: .stdio, now: now))
            XCTAssertThrowsError(try store.list())
        }
    }

    func testScopedBridgeFailsClosedForMissingCredentialAndUnwiredExecution() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MCPPrincipalStore(directory: root)
        let grant = try store.create(name: "Fixture", expiresAt: Date().addingTimeInterval(60),
            permissions: [.recordingMetadata, .recordingPlayback], recordings: .init())
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil)
        let bridge = TerminalToolBridge(rootDirectory: root)
        bridge.attach(workspace: workspace)
        defer { bridge.stop() }
        func request(_ action: String, includeCredential: Bool = true, scopedID: Bool = true) async throws -> TerminalToolResponse {
            let id = UUID().uuidString
            var object: [String: String] = ["id": id, "action": action]
            if scopedID { object["scopedTokenID"] = grant.record.id.uuidString }
            if includeCredential { object["authToken"] = grant.token }
            let requestFile = root.appendingPathComponent("requests/\(id).json")
            let responseFile = root.appendingPathComponent("responses/\(id).json")
            try TerminalToolPrivateWriter.write(JSONSerialization.data(withJSONObject: object), to: requestFile)
            for _ in 0..<120 {
                if let data = try? Data(contentsOf: responseFile) {
                    let decoder = JSONDecoder()
                    decoder.dateDecodingStrategy = .iso8601
                    return try decoder.decode(TerminalToolResponse.self, from: data)
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw TerminalRuntimeConnectionError.timedOut
        }
        let listed = try await request("list_shortcuts")
        XCTAssertTrue(listed.ok)
        XCTAssertEqual(listed.shortcuts?.count, 0)
        // stdio environment bearer: no client ID, no prior UUID; must resolve to
        // the token principal without the legacy Keychain pairing.
        let environmentBearer = try await request("list_shortcuts", scopedID: false)
        XCTAssertTrue(environmentBearer.ok)
        XCTAssertEqual(environmentBearer.shortcuts?.count, 0)
        let absent = try await request("list_shortcuts", includeCredential: false)
        XCTAssertFalse(absent.ok)
        let playback = try await request("play_shortcut")
        XCTAssertFalse(playback.ok, "Do not open playback before per-step authorization is wired")
        try store.revoke(id: grant.record.id)
        let revoked = try await request("list_shortcuts")
        XCTAssertFalse(revoked.ok)
    }

    func testLegacyPairingDoesNotAuthenticateHTTPOrGrantNewSecretPermissions() throws {
        try withStore { _, store in
            MuseTermKeychain._useTestStorage(true)
            defer { MuseTermKeychain._useTestStorage(false) }
            let client = "mcp-fixture"
            let fixture = "synthetic-legacy-pairing"
            try MuseTermKeychain.save(fixture, account: client, serviceName: TerminalToolAccess.keychainServiceName)
            let principal = try XCTUnwrap(MCPPrincipal.resolve(clientID: client, scopedTokenID: nil, token: fixture,
                                                              transport: .stdio, store: store))
            XCTAssertTrue(principal.allows(tool: .terminalControl))
            XCTAssertFalse(principal.allows(tool: .secretUse))
            XCTAssertFalse(principal.allows(tool: .secretCapture))
            XCTAssertNil(MCPPrincipal.resolve(clientID: client, scopedTokenID: nil, token: fixture, transport: .http, store: store))
        }
    }
}
