import CryptoKit
import Darwin
import Foundation
import XCTest
@testable import museterm

final class MobileLANGatewayTests: XCTestCase {
    // MARK: - Address selection

    func testPrivateIPv4ValidationAcceptsOnlyRFC1918() {
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("10.0.0.1"))
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("10.255.255.254"))
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("172.16.0.1"))
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("172.31.255.254"))
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("192.168.0.1"))
        XCTAssertTrue(MobileLANPrivateNetwork.isPrivateIPv4("192.168.255.254"))

        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("127.0.0.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("169.254.1.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("172.15.0.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("172.32.0.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("8.8.8.8"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("192.169.0.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("010.0.0.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("192.168.1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("192.168.1.256"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("192.168.1.a"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4("::1"))
        XCTAssertFalse(MobileLANPrivateNetwork.isPrivateIPv4(""))
    }

    func testInterfaceFilteringKeepsOnlyUpNonLoopbackPrivateIPv4() {
        let records = [
            MobileLANNetworkInterfaces.Record(name: "en0", address: "192.168.1.5", isUp: true, isLoopback: false),
            MobileLANNetworkInterfaces.Record(name: "lo0", address: "127.0.0.1", isUp: true, isLoopback: true),
            MobileLANNetworkInterfaces.Record(name: "en1", address: "8.8.8.8", isUp: true, isLoopback: false),
            MobileLANNetworkInterfaces.Record(name: "utun4", address: "10.1.2.3", isUp: false, isLoopback: false),
            MobileLANNetworkInterfaces.Record(name: "en0", address: "10.0.0.9", isUp: true, isLoopback: false),
        ]
        let addresses = MobileLANNetworkInterfaces.privateIPv4Addresses(from: records)
        XCTAssertEqual(
            addresses,
            [
                MobileLANInterfaceAddress(address: "10.0.0.9", interfaceName: "en0"),
                MobileLANInterfaceAddress(address: "192.168.1.5", interfaceName: "en0"),
            ]
        )
    }

    func testLaunchValidationRequiresExplicitPrivateAddressAndValidPort() {
        XCTAssertNil(MobileLANLaunchValidation.bindAddressError("192.168.1.5"))
        XCTAssertEqual(
            MobileLANLaunchValidation.bindAddressError(""),
            .local(.bindAddressRequired)
        )
        XCTAssertEqual(
            MobileLANLaunchValidation.bindAddressError("127.0.0.1"),
            .local(.bindAddressNotPrivate)
        )
        XCTAssertEqual(
            MobileLANLaunchValidation.bindAddressError("8.8.8.8"),
            .local(.bindAddressNotPrivate)
        )
        XCTAssertNil(MobileLANLaunchValidation.portError(0))
        XCTAssertNil(MobileLANLaunchValidation.portError(65_535))
        XCTAssertEqual(MobileLANLaunchValidation.portError(-1), .local(.portOutOfRange))
        XCTAssertEqual(MobileLANLaunchValidation.portError(65_536), .local(.portOutOfRange))
        XCTAssertEqual(
            MobileLANLaunchValidation.bindArgument(address: "10.0.0.2", port: 0),
            "10.0.0.2:0"
        )
    }

    // MARK: - Wire protocol

    func testGrantAndCreateRequestsUseStableSnakeCaseFields() throws {
        let grant = MobileLANGatewayRequest(
            id: "req-grant",
            action: .grant,
            deviceID: "device-1",
            sessionID: "session-1",
            send: true
        )
        let grantLine = try grant.encodedLine()
        let grantObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: grantLine) as? [String: Any]
        )
        XCTAssertEqual(grantObject["id"] as? String, "req-grant")
        XCTAssertEqual(grantObject["action"] as? String, "grant")
        XCTAssertEqual(grantObject["device_id"] as? String, "device-1")
        XCTAssertEqual(grantObject["session_id"] as? String, "session-1")
        XCTAssertEqual(grantObject["send"] as? Bool, true)

        let create = MobileLANGatewayRequest(id: "req-create", action: .create, workspaceID: "w1")
        let createLine = try create.encodedLine()
        let createObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: createLine) as? [String: Any]
        )
        XCTAssertEqual(createObject["action"] as? String, "create")
        XCTAssertEqual(createObject["workspace_id"] as? String, "w1")
        XCTAssertNil(createObject["session_id"])
        XCTAssertNil(createObject["device_id"])

        let grantCreate = MobileLANGatewayRequest(id: "req-gc", action: .grantCreate, deviceID: "device-1", workspaceID: "w1")
        let gcLine = try grantCreate.encodedLine()
        let gcObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: gcLine) as? [String: Any]
        )
        XCTAssertEqual(gcObject["action"] as? String, "grant_create")
        XCTAssertEqual(gcObject["device_id"] as? String, "device-1")
        XCTAssertEqual(gcObject["workspace_id"] as? String, "w1")

        let plain = try MobileLANGatewayRequest(id: "req-2", action: .sessions).encodedLine()
        let plainObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: plain) as? [String: Any]
        )
        XCTAssertNil(plainObject["device_id"])
        XCTAssertNil(plainObject["session_id"])
        XCTAssertNil(plainObject["workspace_id"])
        XCTAssertNil(plainObject["send"])
    }

    func testAllActionRawValuesMatchGatewayContract() {
        XCTAssertEqual(MobileLANProtocol.Action.workspaces.rawValue, "workspaces")
        XCTAssertEqual(MobileLANProtocol.Action.sessions.rawValue, "sessions")
        XCTAssertEqual(MobileLANProtocol.Action.devices.rawValue, "devices")
        XCTAssertEqual(MobileLANProtocol.Action.pair.rawValue, "pair")
        XCTAssertEqual(MobileLANProtocol.Action.create.rawValue, "create")
        XCTAssertEqual(MobileLANProtocol.Action.grant.rawValue, "grant")
        XCTAssertEqual(MobileLANProtocol.Action.grantCreate.rawValue, "grant_create")
        XCTAssertEqual(MobileLANProtocol.Action.revokeCreate.rawValue, "revoke_create")
        XCTAssertEqual(MobileLANProtocol.Action.unshare.rawValue, "unshare")
        XCTAssertEqual(MobileLANProtocol.Action.revoke.rawValue, "revoke")
        XCTAssertEqual(MobileLANProtocol.Action.stop.rawValue, "stop")
        XCTAssertEqual(MobileLANProtocol.version, "mobile-gateway.v1")
        XCTAssertEqual(MobileLANProtocol.desktopName, "MuseTerm")
    }

    func testReadyLineRequiresHTTPSWithoutUserInfo() throws {
        let good = Data(#"{"type":"ready","base_url":"https://192.168.1.5:8443"}"#.utf8)
        let ready = try JSONDecoder().decode(MobileLANGatewayReady.self, from: good)
        XCTAssertEqual(ready.validatedBaseURL?.absoluteString, "https://192.168.1.5:8443")

        let http = Data(#"{"type":"ready","base_url":"http://192.168.1.5:8443"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MobileLANGatewayReady.self, from: http).validatedBaseURL)

        let userInfo = Data(#"{"type":"ready","base_url":"https://user:pw@192.168.1.5:8443"}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(MobileLANGatewayReady.self, from: userInfo).validatedBaseURL)
    }

    func testInternetGatewayURLIsStrictLoopbackHTTPS() {
        XCTAssertEqual(MobileLANAccessMode.internetGatewayURL("https://127.0.0.1:8443")?.port, 8443)
        XCTAssertEqual(MobileLANAccessMode.internetGatewayURL("https://127.0.0.1:8443/")?.port, 8443)
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("http://127.0.0.1:8443"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://192.168.1.5:8443"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://localhost:8443"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://user@127.0.0.1:8443"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://127.0.0.1:8443/path"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://127.0.0.1"))
        XCTAssertNil(MobileLANAccessMode.internetGatewayURL("https://127.0.0.1:0"))
    }

    func testInternetModeUsesIsolatedMobileControlAndRejectsNonLoopbackReady() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let internet = MobileLANGatewayProcess.Configuration(
            executableURL: executable,
            bindAddress: "",
            port: 0,
            mode: .internet,
            controlStateDirectory: executable.deletingLastPathComponent(),
            controlMCPHelper: executable
        )
        XCTAssertEqual(internet.arguments, ["mobile-control", "--state-dir", executable.deletingLastPathComponent().path, "--mcp-helper", executable.path])
        XCTAssertNil(internet.validationError)
        let noControl = MobileLANGatewayProcess.Configuration(executableURL: executable, bindAddress: "", port: 0, mode: .internet)
        XCTAssertEqual(noControl.validationError, .local(.invalidRequest))

        let good = MobileLANGatewayReady(type: "ready", baseURL: "https://127.0.0.1:8443")
        XCTAssertEqual(internet.readyBaseURL(good)?.absoluteString, "https://127.0.0.1:8443")
        let privateHost = MobileLANGatewayReady(type: "ready", baseURL: "https://192.168.1.5:8443")
        XCTAssertNil(internet.readyBaseURL(privateHost))
        let publicHost = MobileLANGatewayReady(type: "ready", baseURL: "https://example.com:8443")
        XCTAssertNil(internet.readyBaseURL(publicHost))

        let lan = MobileLANGatewayProcess.Configuration(
            executableURL: executable,
            bindAddress: "192.168.1.5",
            port: 0,
            mode: .lan
        )
        XCTAssertEqual(lan.arguments, ["mobile-lan", "--bind", "192.168.1.5:0"])
        XCTAssertNil(lan.readyBaseURL(good))
        let lanReady = MobileLANGatewayReady(type: "ready", baseURL: "https://192.168.1.5:8443")
        XCTAssertEqual(lan.readyBaseURL(lanReady)?.absoluteString, "https://192.168.1.5:8443")
    }

    func testRepliesAreMatchedByRequestIDEvenWhenOutOfOrder() throws {
        let queue = DispatchQueue(label: "test.mobile-lan.connection")
        let connection = MobileLANGatewayConnection(
            writeHandle: try nullWriteHandle(),
            queue: queue,
            requestTimeout: 5
        )
        let first = expectation(description: "first reply")
        let second = expectation(description: "second reply")
        var firstResult: Result<Data, MobileLANGatewayError>?
        var secondResult: Result<Data, MobileLANGatewayError>?

        queue.async {
            connection.send(MobileLANGatewayRequest(id: "req-first", action: .sessions)) { result in
                firstResult = result
                first.fulfill()
            }
            connection.send(MobileLANGatewayRequest(id: "req-second", action: .devices)) { result in
                secondResult = result
                second.fulfill()
            }
            connection.ingest(Data(#"{"id":"req-second","ok":true,"data":{"value":2}}"#.utf8) + Data([0x0A]))
            connection.ingest(Data(#"{"id":"req-first","ok":true,"data":{"value":1}}"#.utf8) + Data([0x0A]))
        }

        wait(for: [first, second], timeout: 2)
        XCTAssertEqual(try value(in: firstResult), 1)
        XCTAssertEqual(try value(in: secondResult), 2)
    }

    func testRemoteErrorCodeIsPassedThroughVerbatim() throws {
        let queue = DispatchQueue(label: "test.mobile-lan.error")
        let connection = MobileLANGatewayConnection(
            writeHandle: try nullWriteHandle(),
            queue: queue,
            requestTimeout: 5
        )
        let done = expectation(description: "error reply")
        var result: Result<Data, MobileLANGatewayError>?

        queue.async {
            connection.send(MobileLANGatewayRequest(id: "req-error", action: .pair)) { value in
                result = value
                done.fulfill()
            }
            connection.ingest(Data(#"{"id":"req-error","ok":false,"error":"session_not_found"}"#.utf8) + Data([0x0A]))
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(result, .failure(.remote(code: "session_not_found")))
    }

    func testRequestWithoutReplyTimesOut() throws {
        let queue = DispatchQueue(label: "test.mobile-lan.timeout")
        let connection = MobileLANGatewayConnection(
            writeHandle: try nullWriteHandle(),
            queue: queue,
            requestTimeout: 0.1
        )
        let done = expectation(description: "timeout")
        var result: Result<Data, MobileLANGatewayError>?

        queue.async {
            connection.send(MobileLANGatewayRequest(id: "req-timeout", action: .sessions)) { value in
                result = value
                done.fulfill()
            }
        }

        wait(for: [done], timeout: 2)
        XCTAssertEqual(result, .failure(.timedOut))
    }

    func testSessionsAndDevicesDecodeSnakeCasePayloads() throws {
        let sessions = Data(#"{"sessions":[{"id":"s1","title":"Work"}]}"#.utf8)
        XCTAssertEqual(
            try JSONDecoder().decode(MobileLANSessionsPayload.self, from: sessions).sessions,
            [MobileLANSession(id: "s1", title: "Work")]
        )

        try assertDevicesDecode()
    }

    private func assertDevicesDecode() throws {
        let legacy = Data(#"{"devices":[{"id":"d1","name":"iPhone","session_id":"s1","can_send":false}]}"#.utf8)
        let legacyDevices = try JSONDecoder().decode(MobileLANDevicesPayload.self, from: legacy).devices
        XCTAssertEqual(legacyDevices.count, 1)
        let legacyDevice = legacyDevices[0]
        XCTAssertEqual(legacyDevice.id, "d1")
        XCTAssertEqual(legacyDevice.name, "iPhone")
        XCTAssertEqual(legacyDevice.createWorkspaceID, "")
        XCTAssertEqual(legacyDevice.grants, [MobileLANSessionGrant(sessionID: "s1", canSend: false)])

        let grant = Data(#"{"devices":[{"id":"d2","name":"Pixel","grants":[{"session_id":"a","can_send":true},{"session_id":"b","can_send":false}],"create_workspace_id":"w1"}]}"#.utf8)
        let devices = try JSONDecoder().decode(MobileLANDevicesPayload.self, from: grant).devices
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices[0].id, "d2")
        XCTAssertEqual(devices[0].createWorkspaceID, "w1")
        XCTAssertEqual(devices[0].grants.count, 2)
        XCTAssertEqual(devices[0].grants[0], MobileLANSessionGrant(sessionID: "a", canSend: true))
        XCTAssertEqual(devices[0].grants[1], MobileLANSessionGrant(sessionID: "b", canSend: false))
    }

    // MARK: - Pairing / QR

    func testPairingPayloadValidationQRContentAndRedaction() throws {
        let certificate = Data(repeating: 0x30, count: 96)
        let payload = MobileLANPairingPayload(
            baseURL: "https://192.168.1.5:8443",
            pairingToken: String(repeating: "t", count: 32),
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(3_600)),
            certificateDER: certificate.base64EncodedString()
        )

        XCTAssertTrue(payload.isValid)
        XCTAssertEqual(payload.certificateData, certificate)

        let content = try XCTUnwrap(payload.qrContent())
        let decoded = try JSONDecoder().decode(MobileLANPairingPayload.self, from: content)
        XCTAssertEqual(decoded, payload)
        XCTAssertNotNil(MobileLANQRCode.image(for: payload))

        XCTAssertFalse(payload.redactedDescription.contains(payload.pairingToken))
        XCTAssertFalse(payload.redactedDescription.contains(payload.certificateDER))
        XCTAssertTrue(payload.redactedDescription.contains("mobile-gateway.v1"))
    }

    func testCompactPairingWireVectorAndQRCodeDensity() throws {
        let syntheticToken = Data(repeating: 0, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
        func payload(certificate: Data) -> MobileLANPairingPayload {
            MobileLANPairingPayload(
                baseURL: "https://192.168.1.5:8443",
                pairingToken: syntheticToken,
                protocolVersion: "mobile-gateway.v1",
                desktopName: "MuseTerm",
                expiresAt: "2030-01-01T00:00:00Z",
                certificateDER: certificate.base64EncodedString()
            )
        }
        let vector = try XCTUnwrap(MobileLANQRCode.compactContent(for: payload(certificate: Data([0x30]))))
        XCTAssertEqual(String(decoding: vector, as: UTF8.self),
                       "MTL2:0GO 50S741CETGR000000000000000000000000000000000000000000000000V5C7YT5FWW2EELR3AFJ$D4WDNSO-OO:/R+II*1DI9RK2555B")
        let sample = payload(certificate: Data((0..<360).map { UInt8(truncatingIfNeeded: $0) }))
        let compact = try XCTUnwrap(MobileLANQRCode.image(for: sample, scale: 1))
        let legacy = try XCTUnwrap(MobileLANQRCode.image(for: sample, compatibility: true, scale: 1))
        XCTAssertLessThan(compact.size.width, legacy.size.width)
        XCTAssertLessThanOrEqual(compact.size.width, 45)
    }

    func testInternetPairingVectorMatchesSharedContract() throws {
        let pairing = makeInternetPairing()
        let content = try XCTUnwrap(MobileLANQRCode.content(for: pairing, mode: .internet))
        XCTAssertEqual(
            String(decoding: content, as: UTF8.self),
            "MTR1:000000000000000000000000W50W50W50W50W50W50W50W50W50W50W50W50W50W50W50W50JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0JB0V5C7YT5FWW2EELR3AFJ$D4WDNSO-OO:/R+II*1DI9RK2555B1CETGR"
        )
        let payload = try XCTUnwrap(decodeBase45(Data(content.dropFirst("MTR1:".utf8.count))))
        XCTAssertEqual(payload.count, 116)
        XCTAssertEqual(payload.prefix(16), Data(repeating: 0, count: 16))
        XCTAssertEqual(payload.dropFirst(16).prefix(32), Data(repeating: 1, count: 32))
        XCTAssertEqual(payload.dropFirst(48).prefix(32), Data(repeating: 2, count: 32))
        XCTAssertEqual(payload.dropFirst(80).prefix(32), Data(SHA256.hash(data: Data([0x30]))))
        XCTAssertEqual(payload.suffix(4), Data([0x70, 0xDB, 0xD8, 0x80]))
        XCTAssertNotNil(MobileLANQRCode.image(for: pairing, mode: .internet))
    }

    func testInternetPairingNeverFallsBackToLANQRCode() {
        let lanOnly = MobileLANPairingPayload(
            baseURL: "https://127.0.0.1:8443",
            pairingToken: String(repeating: "t", count: 32),
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: "2030-01-01T00:00:00Z",
            certificateDER: Data([0x30]).base64EncodedString()
        )
        XCTAssertNil(MobileLANQRCode.content(for: lanOnly, mode: .internet))
        XCTAssertNil(MobileLANQRCode.image(for: lanOnly, mode: .internet))

        let internet = makeInternetPairing()
        XCTAssertNil(MobileLANQRCode.content(for: internet, mode: .lan))
        XCTAssertNil(MobileLANQRCode.content(for: internet, mode: .lan, compatibility: true))
        XCTAssertNil(MobileLANQRCode.image(for: internet, mode: .lan))
        XCTAssertNil(internet.qrContent())
    }

    func testInternetPairingFieldsAreStrictlyValidated() {
        func pairing(room: String, relay: String) -> MobileLANPairingPayload {
            MobileLANPairingPayload(
                baseURL: "https://127.0.0.1:8443",
                pairingToken: base64url(Data(repeating: 2, count: 32)),
                protocolVersion: "mobile-gateway.v1",
                desktopName: "MuseTerm",
                expiresAt: "2030-01-01T00:00:00Z",
                certificateDER: Data([0x30]).base64EncodedString(),
                relayRoom: room,
                relayToken: relay
            )
        }
        let room = "mtr-" + String(repeating: "0", count: 32)
        let relay = base64url(Data(repeating: 1, count: 32))

        XCTAssertNotNil(MobileLANQRCode.content(for: pairing(room: room, relay: relay), mode: .internet))
        let standardClaim = MobileLANPairingPayload(
            baseURL: "https://127.0.0.1:8443",
            pairingToken: Data(repeating: 2, count: 32).base64EncodedString(),
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: "2030-01-01T00:00:00Z",
            certificateDER: Data([0x30]).base64EncodedString(),
            relayRoom: room,
            relayToken: relay
        )
        XCTAssertNotNil(MobileLANQRCode.content(for: standardClaim, mode: .internet))
        XCTAssertNil(MobileLANQRCode.content(
            for: pairing(room: "mtr-" + String(repeating: "A", count: 32), relay: relay),
            mode: .internet
        ))
        XCTAssertNil(MobileLANQRCode.content(
            for: pairing(room: "mtr-" + String(repeating: "0", count: 30), relay: relay),
            mode: .internet
        ))
        XCTAssertNil(MobileLANQRCode.content(
            for: pairing(room: room, relay: relay + "="),
            mode: .internet
        ))
        XCTAssertNil(MobileLANQRCode.content(
            for: pairing(room: room, relay: String(repeating: "A", count: 31)),
            mode: .internet
        ))
        XCTAssertFalse(MobileLANGatewayManager.acceptsPairing(
            pairing(room: room, relay: relay), mode: .lan, baseURL: "https://127.0.0.1:8443"
        ))
        XCTAssertFalse(MobileLANGatewayManager.acceptsPairing(
            pairing(room: room, relay: relay), mode: .internet, baseURL: "https://127.0.0.1:9443"
        ))
        XCTAssertTrue(MobileLANGatewayManager.acceptsPairing(
            pairing(room: room, relay: relay), mode: .internet, baseURL: "https://127.0.0.1:8443"
        ))
    }

    func testPairingPayloadRejectsExpiredOrWrongProtocol() {
        let certificate = Data(repeating: 0x30, count: 32).base64EncodedString()
        let expired = MobileLANPairingPayload(
            baseURL: "https://192.168.1.5:8443",
            pairingToken: "token",
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-10)),
            certificateDER: certificate
        )
        XCTAssertFalse(expired.isValid)

        let wrongProtocol = MobileLANPairingPayload(
            baseURL: "https://192.168.1.5:8443",
            pairingToken: "token",
            protocolVersion: "mobile-gateway.v0",
            desktopName: "MuseTerm",
            expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(3_600)),
            certificateDER: certificate
        )
        XCTAssertFalse(wrongProtocol.isValid)

        let missingCertificate = MobileLANPairingPayload(
            baseURL: "https://192.168.1.5:8443",
            pairingToken: "token",
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(3_600)),
            certificateDER: ""
        )
        XCTAssertFalse(missingCertificate.isValid)
    }

    // MARK: - Probe

    func testProbeParsesVersionDaemonCapabilitiesAndGatewaySupport() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true)),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")

        XCTAssertEqual(probe.availability, .ready)
        XCTAssertEqual(probe.version, "0.171.0-rc1")
        XCTAssertTrue(probe.cliSupportsGateway)
        XCTAssertEqual(probe.capabilities?.serverVersion, "0.171.0-rc1")
        if case .running(let pid, let address, _) = probe.daemon {
            XCTAssertEqual(pid, 42)
            XCTAssertEqual(address, "127.0.0.1:9000")
        } else {
            XCTFail("Expected a running Daemon")
        }
    }

    func testAutomaticProbeSkipsAnOlderWillDeepBeforeTheInternetGateway() throws {
        let older = try makeExecutableFile()
        let newer = try makeExecutableFile()
        defer {
            try? FileManager.default.removeItem(at: older.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: newer.deletingLastPathComponent())
        }
        let oldRunner = makeRunner(help: help(withGateway: true))
        let currentRunner = makeRunner(help: help(withGateway: true, publicGateway: true))
        let service = MobileLANProbeService(
            runner: MobileLANCommandClosureRunner { executable, arguments, timeout in
                let runner = executable.path == older.path ? oldRunner : currentRunner
                return runner.run(executable: executable, arguments: arguments, timeout: timeout)
            },
            searchPaths: [older.deletingLastPathComponent().path, newer.deletingLastPathComponent().path]
        )

        XCTAssertEqual(service.probe(userPath: "", mode: .internet).executablePath, newer.path)
        XCTAssertEqual(service.probe(userPath: older.path, mode: .internet).availability, .unsupportedGateway)
    }

    @MainActor
    func testManagerDefaultsToInternetWithoutASelectedAddress() {
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = MobileLANGatewayManager(defaults: defaults, listAddresses: { [] })

        XCTAssertEqual(manager.mode, .internet)
        XCTAssertNil(manager.launchValidationError)
        XCTAssertFalse(manager.isEnabled)
    }

    func testProbeReportsUnsupportedGatewayWhenHelpLacksMobileLAN() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: false)),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")

        XCTAssertEqual(probe.availability, .unsupportedGateway)
        XCTAssertFalse(probe.cliSupportsGateway)
    }

    func testProbeRejectsOldCLIWithNewerDaemon() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let capabilities = """
        {"status":"ok","data":{"protocol_version":"1.0","server_version":"0.171.0-rc1","capabilities":["session_manage","mobile_lan_gateway"],"operations":["session.list","session.create_registered"],"transports":["http_loopback"]}}
        """
        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: false), capabilitiesJSON: capabilities),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")

        XCTAssertEqual(probe.availability, .unsupportedGateway)
        XCTAssertFalse(probe.cliSupportsGateway)
    }

    func testProbeRejectsNewCLIWithOlderDaemon() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let capabilities = #"{"status":"ok","data":{"protocol_version":"1.0","operations":["session.list"]}}"#
        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true), capabilitiesJSON: capabilities),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")
        XCTAssertEqual(probe.availability, .unsupportedGateway)
        XCTAssertTrue(probe.cliSupportsGateway)
    }

    func testProbeReportsStoppedDaemonWithoutStartingIt() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true), daemonStatus: "stopped\n"),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")

        XCTAssertEqual(probe.availability, .daemonStopped)
        XCTAssertEqual(probe.daemon, .stopped)
    }

    func testStoppedDaemonCannotStartWithIncompatibleCLI() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: false), daemonStatus: "stopped\n"),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")
        XCTAssertEqual(probe.daemon, .stopped)
        XCTAssertFalse(probe.canStartDaemon)
        if case .success = service.startDaemon(from: probe, userPath: "") {
            XCTFail("Incompatible CLI must not start the Daemon")
        }
    }

    func testStoppedDaemonCanStartSelectedBinaryInPlace() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        var started = false
        let runner = MobileLANCommandClosureRunner { _, arguments, _ in
            switch arguments {
            case ["--version"]:
                return MobileLANCommandOutput(status: 0, stdout: "willdeep 0.171.0-rc1\n", stderr: "", timedOut: false)
            case ["--help"]:
                return MobileLANCommandOutput(status: 0, stdout: self.help(withGateway: true), stderr: "", timedOut: false)
            case ["daemon", "status"]:
                return MobileLANCommandOutput(status: 0, stdout: started ? "running\tpid=9\taddress=127.0.0.1:9000\tversion=0.171.0-rc1\n" : "WillDeep Runtime Daemon is stopped.\n", stderr: "", timedOut: false)
            case ["daemon", "start"]:
                started = true
                return MobileLANCommandOutput(status: 0, stdout: "WillDeep Runtime Daemon started (pid 9, 127.0.0.1:9000).\n", stderr: "", timedOut: false)
            case ["daemon", "capabilities"]:
                return MobileLANCommandOutput(status: 0, stdout: """
                {"status":"ok","data":{"protocol_version":"1.0","server_version":"0.171.0-rc1","capabilities":["session_manage","mobile_lan_gateway"],"operations":["session.list","session.create_registered"],"transports":["http_loopback"]}}
                """, stderr: "", timedOut: false)
            default:
                return MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false)
            }
        }
        let service = MobileLANProbeService(
            runner: runner,
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let before = service.probe(userPath: "")
        XCTAssertEqual(before.availability, .daemonStopped)
        XCTAssertTrue(before.canStartDaemon)
        XCTAssertFalse(started)

        let result = service.startDaemon(from: before, userPath: "")
        guard case .success = result else {
            return XCTFail("Expected startDaemon to succeed")
        }

        let after = service.probe(userPath: "")
        XCTAssertEqual(after.availability, .ready)
        XCTAssertTrue(started)
    }

    func testStartDaemonRefusesWhenDaemonStateIsUnknown() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        var started = false
        let runner = MobileLANCommandClosureRunner { _, arguments, _ in
            switch arguments {
            case ["--version"]:
                return MobileLANCommandOutput(status: 0, stdout: "willdeep 0.171.0-rc1\n", stderr: "", timedOut: false)
            case ["--help"]:
                return MobileLANCommandOutput(status: 0, stdout: self.help(withGateway: true), stderr: "", timedOut: false)
            case ["daemon", "status"]:
                return MobileLANCommandOutput(status: 0, stdout: "garbled\tpid=9\n", stderr: "", timedOut: false)
            case ["daemon", "start"]:
                started = true
                return MobileLANCommandOutput(status: 0, stdout: "ok", stderr: "", timedOut: false)
            default:
                return MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false)
            }
        }
        let service = MobileLANProbeService(
            runner: runner,
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let probe = service.probe(userPath: "")
        XCTAssertEqual(probe.availability, .probeFailed)
        XCTAssertFalse(probe.canStartDaemon)
        _ = service.startDaemon(from: probe, userPath: "")
        XCTAssertFalse(started)
    }

    func testProbeInInternetModeRequiresMobileControlCommand() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let lanOnly = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true)),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        XCTAssertEqual(lanOnly.probe(userPath: "", mode: .lan).availability, .ready)
        let unsupported = lanOnly.probe(userPath: "", mode: .internet)
        XCTAssertEqual(unsupported.availability, .unsupportedGateway)
        XCTAssertFalse(unsupported.cliSupportsGateway)

        let publicCLI = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true, publicGateway: true)),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let supported = publicCLI.probe(userPath: "", mode: .internet)
        XCTAssertEqual(supported.availability, .ready)
        XCTAssertTrue(supported.cliSupportsGateway)
    }

    func testProbeReportsMissingExecutable() {
        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true)),
            searchPaths: []
        )
        let probe = service.probe(userPath: "")

        XCTAssertEqual(probe.availability, .missingExecutable)
        XCTAssertNil(probe.executablePath)
    }

    func testProbeFailureWhenVersionOutputIsUnreadable() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let runner = MobileLANCommandClosureRunner { _, arguments, _ in
            MobileLANCommandOutput(
                status: arguments == ["--version"] ? 0 : 1,
                stdout: "",
                stderr: "",
                timedOut: false
            )
        }
        let service = MobileLANProbeService(
            runner: runner,
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        XCTAssertEqual(service.probe(userPath: "").availability, .probeFailed)
    }

    func testCommandNameParserReadsOnlyTheCommandsSection() {
        let names = MobileLANProbeService.parseCommandNames(help(withGateway: true))
        XCTAssertTrue(names.contains("mobile-lan"))
        XCTAssertTrue(names.contains("daemon"))
        XCTAssertFalse(names.contains("[PROMPT]..."))
        XCTAssertFalse(names.contains("Arguments:"))

        let unsupported = MobileLANProbeService.parseCommandNames(help(withGateway: false))
        XCTAssertFalse(unsupported.contains("mobile-lan"))
    }

    // MARK: - Process lifecycle

    func testProcessFramesReadyRequestsAndStopsOnEOF() throws {
        let executable = try makeFakeGateway()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }

        let configuration = MobileLANGatewayProcess.Configuration(
            executableURL: executable,
            bindAddress: "192.168.1.5",
            port: 0
        )
        let gateway = MobileLANGatewayProcess(configuration: configuration)
        let ready = expectation(description: "ready line")
        let workspaces = expectation(description: "workspaces reply")
        let stopped = expectation(description: "process stopped")
        var reply: Result<Data, MobileLANGatewayError>?

        gateway.start { result in
            switch result {
            case .success(let baseURL):
                XCTAssertEqual(baseURL, "https://192.168.1.5:8443")
            case .failure(let error):
                XCTFail("Gateway failed to start: \(error.stableCode)")
            }
            ready.fulfill()
        }
        wait(for: [ready], timeout: 5)

        gateway.request(MobileLANGatewayRequest(id: "req-1", action: .workspaces)) { result in
            reply = result
            workspaces.fulfill()
        }
        wait(for: [workspaces], timeout: 5)

        let payload = try JSONDecoder().decode(
            MobileLANWorkspacesPayload.self,
            from: try XCTUnwrap(reply).get()
        )
        XCTAssertEqual(payload.workspaces, [MobileLANWorkspace(id: "w1", name: "Project")])

        gateway.stop {
            stopped.fulfill()
        }
        wait(for: [stopped], timeout: 5)
        XCTAssertFalse(gateway.isRunning)
    }

    func testTimedOutChildIgnoringSIGTERMIsReapedBeforeRetry() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let fixture = #"""
        #!/usr/bin/ruby
        marker = File.join(File.dirname(__FILE__), "first-launch")
        if File.exist?(marker)
          STDOUT.puts '{"type":"ready","base_url":"https://192.168.1.5:8443"}'
          STDOUT.flush
          STDIN.read
        else
          Signal.trap("TERM", "IGNORE")
          File.write(marker, "started")
          sleep 20
        end
        """#
        try fixture.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let gateway = MobileLANGatewayProcess(configuration: .init(
            executableURL: executable, bindAddress: "192.168.1.5", port: 0), readyTimeout: 1)
        defer { gateway.shutdown() }

        let timedOut = expectation(description: "startup times out")
        let stopped = expectation(description: "timed out child is reaped")
        let exited = expectation(description: "ignored SIGTERM and exited after SIGKILL")
        gateway.onExit = { status in
            XCTAssertEqual(status, SIGKILL)
            exited.fulfill()
        }
        gateway.start { result in
            switch result {
            case .failure(.timedOut): break
            default: XCTFail("Expected the silent child to time out")
            }
            timedOut.fulfill()
            gateway.stop { stopped.fulfill() }
        }
        wait(for: [timedOut, stopped, exited], timeout: 8, enforceOrder: true)
        XCTAssertFalse(gateway.isRunning)

        let ready = expectation(description: "retry starts a new gateway child")
        let retryStopped = expectation(description: "retry stops normally")
        gateway.onExit = nil
        gateway.start { result in
            XCTAssertEqual(try? result.get(), "https://192.168.1.5:8443")
            ready.fulfill()
        }
        wait(for: [ready], timeout: 5)
        gateway.stop { retryStopped.fulfill() }
        wait(for: [retryStopped], timeout: 5)
    }

    // MARK: - Manager gating

    @MainActor
    func testManagerStaysDisabledAndDoesNotProbeWithoutSelectedAddress() {
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let probeService = MobileLANProbeService(
            runner: MobileLANCommandClosureRunner { _, _, _ in
                XCTFail("Probe must not run before a private address is selected")
                return MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false)
            },
            searchPaths: []
        )
        let manager = MobileLANGatewayManager(defaults: defaults, probeService: probeService, initialMode: .lan)

        XCTAssertEqual(manager.phase, .disabled)
        XCTAssertFalse(manager.isEnabled)

        manager.setEnabled(true)

        XCTAssertEqual(manager.error, .local(.bindAddressRequired))
        XCTAssertEqual(manager.phase, .failed)
        XCTAssertTrue(manager.accessRequested)
        XCTAssertFalse(manager.isEnabled)
        manager.shutdown()
    }

    @MainActor
    func testManagerRejectsPublicAddressWithoutStartingGateway() {
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let probeService = MobileLANProbeService(
            runner: MobileLANCommandClosureRunner { _, _, _ in
                XCTFail("Probe must not run for a non-private address")
                return MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false)
            },
            searchPaths: []
        )
        let manager = MobileLANGatewayManager(defaults: defaults, probeService: probeService, initialMode: .lan)
        manager.bindAddress = "8.8.8.8"

        manager.setEnabled(true)

        XCTAssertEqual(manager.error, .local(.bindAddressNotPrivate))
        XCTAssertEqual(manager.phase, .failed)
        XCTAssertTrue(manager.accessRequested)
        XCTAssertFalse(manager.isEnabled)
        manager.shutdown()
    }

    @MainActor
    func testManagerInternetModeSkipsLANAddressAndLocksModeWhileProbing() throws {
        let executable = try makeExecutableFile()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let service = MobileLANProbeService(
            runner: makeRunner(help: help(withGateway: true, publicGateway: true)),
            searchPaths: [executable.deletingLastPathComponent().path]
        )
        let manager = MobileLANGatewayManager(defaults: defaults, probeService: service, initialMode: .lan)

        XCTAssertEqual(manager.mode, .lan)
        XCTAssertEqual(manager.launchValidationError, .local(.bindAddressRequired))

        manager.selectMode(.internet)
        XCTAssertEqual(manager.mode, .internet)
        XCTAssertNil(manager.launchValidationError)
        XCTAssertFalse(manager.canChangeMode)

        manager.selectMode(.lan)
        XCTAssertEqual(manager.mode, .internet)

        let deadline = Date().addingTimeInterval(2)
        while manager.phase != .ready, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(manager.phase, .ready)
        XCTAssertNil(manager.error)
        XCTAssertEqual(manager.probe?.availability, .ready)
        XCTAssertTrue(manager.canChangeMode)

        manager.selectMode(.lan)
        XCTAssertEqual(manager.mode, .lan)
    }

    @MainActor
    func testManagerRestoresSavedAccessWithoutOpeningSettingsAndCanStopIt() async throws {
        let executable = try makeFakeGateway()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "mobileLAN.accessRequested")
        defaults.set(MobileLANAccessMode.lan.rawValue, forKey: "mobileLAN.mode")
        defaults.set(executable.path, forKey: "mobileLAN.willdeepPath")
        defaults.set("192.168.1.5", forKey: "mobileLAN.bindAddress")
        let service = MobileLANProbeService(runner: makeRunner(help: help(withGateway: true)), searchPaths: [])
        let manager = MobileLANGatewayManager(defaults: defaults, probeService: service,
            listAddresses: { [.init(address: "192.168.1.5", interfaceName: "fixture")] },
            setIdleSleepAssertion: { _ in true })
        defer { manager.shutdown() }
        XCTAssertEqual(manager.phase, .disabled)
        manager.restoreAccessAfterLaunch()
        let startDeadline = Date().addingTimeInterval(8)
        while manager.phase != .running, Date() < startDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(manager.phase, .running)
        XCTAssertTrue(manager.accessRequested)
        manager.setEnabled(false)
        let stopDeadline = Date().addingTimeInterval(5)
        while !manager.canChangeMode, Date() < stopDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(manager.phase, .disabled)
        XCTAssertTrue(manager.canChangeMode)
        XCTAssertFalse(defaults.bool(forKey: "mobileLAN.accessRequested"))
    }

    @MainActor
    func testFailedEpochProbeDoesNotStartLegacyGateway() async throws {
        let suite = "MobileLANGatewayTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let runner = makeRunner(help: help(withGateway: true, publicGateway: true))
        let service = MobileLANProbeService(runner: runner, searchPaths: [])
        defaults.set("/usr/bin/true", forKey: "mobileLAN.willdeepPath")
        let manager = MobileLANGatewayManager(defaults: defaults, probeService: service,
            setIdleSleepAssertion: { _ in true })
        defer { manager.shutdown() }
        manager.setEnabled(true)
        let deadline = Date().addingTimeInterval(2)
        while manager.phase == .probing, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(manager.probe?.isReady == true)
        XCTAssertEqual(manager.phase, .failed)
        XCTAssertEqual(manager.error, .local(.probeFailed))
        XCTAssertNil(defaults.string(forKey: "mobileLAN.accessEpoch"))
        XCTAssertTrue(manager.accessRequested)
    }

    // MARK: - Helpers

    private func value(in result: Result<Data, MobileLANGatewayError>?) throws -> Int? {
        let data = try XCTUnwrap(result).get()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        return object["value"] as? Int
    }

    /// A fresh `/dev/null` writer per test. `FileHandle.nullDevice` is a shared
    /// singleton and can be left invalid by unrelated tests in the host app.
    private func nullWriteHandle() throws -> FileHandle {
        try FileHandle(forWritingTo: URL(fileURLWithPath: "/dev/null"))
    }

    private func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private func makeInternetPairing() -> MobileLANPairingPayload {
        MobileLANPairingPayload(
            baseURL: "https://127.0.0.1:8443",
            pairingToken: base64url(Data(repeating: 2, count: 32)),
            protocolVersion: "mobile-gateway.v1",
            desktopName: "MuseTerm",
            expiresAt: "2030-01-01T00:00:00Z",
            certificateDER: Data([0x30]).base64EncodedString(),
            relayRoom: "mtr-" + String(repeating: "0", count: 32),
            relayToken: base64url(Data(repeating: 1, count: 32))
        )
    }

    private func decodeBase45(_ encoded: Data) -> Data? {
        let alphabet = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:".utf8)
        let characters = Array(encoded)
        guard characters.count % 3 != 1 else { return nil }
        var bytes = [UInt8]()
        var index = 0
        while index < characters.count {
            let remaining = characters.count - index
            let width = remaining == 1 ? 1 : (remaining == 2 ? 2 : 3)
            var digits = [Int]()
            for offset in 0..<width {
                guard let digit = alphabet.firstIndex(of: characters[index + offset]) else { return nil }
                digits.append(digit)
            }
            index += width
            if width == 3 {
                let value = digits[0] + digits[1] * 45 + digits[2] * 45 * 45
                guard value <= 0xFFFF else { return nil }
                bytes.append(UInt8(value >> 8))
                bytes.append(UInt8(value & 0xFF))
            } else if width == 2 {
                let value = digits[0] + digits[1] * 45
                guard value <= 0xFF else { return nil }
                bytes.append(UInt8(value))
            } else {
                guard digits[0] <= 0xFF else { return nil }
                bytes.append(UInt8(digits[0]))
            }
        }
        return Data(bytes)
    }

    private func makeFakeGateway() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-lan-gateway-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("willdeep")
        let script = #"""
        #!/bin/sh
        printf '%s\n' '{"type":"ready","base_url":"https://192.168.1.5:8443"}'
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')
          case "$line" in
            *'"action":"workspaces"'*)
              printf '{"id":"%s","ok":true,"data":{"workspaces":[{"id":"w1","name":"Project"}]}}\n' "$id"
              ;;
            *'"action":"stop"'*)
              printf '{"id":"%s","ok":true,"data":{}}\n' "$id"
              exit 0
              ;;
          esac
        done
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: executable.path
        )
        return executable
    }

    private func makeExecutableFile() throws -> URL {        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-lan-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("willdeep")
        FileManager.default.createFile(atPath: executable.path, contents: Data("#!/bin/sh\nexit 1\n".utf8))
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: executable.path
        )
        return executable
    }

    private func makeRunner(
        help: String,
        daemonStatus: String = "running\tpid=42\taddress=127.0.0.1:9000\tversion=0.171.0-rc1\n",
        capabilitiesJSON: String? = nil
    ) -> MobileLANCommandClosureRunner {
        let capabilities = capabilitiesJSON ?? """
        {"status":"ok","data":{"protocol_version":"1.0","server_version":"0.171.0-rc1","capabilities":["session_manage"],"operations":["session.list","session.create_registered"],"transports":["http_loopback"],"limits":{"max_event_page":1000}}}
        """
        return MobileLANCommandClosureRunner { _, arguments, _ in
            switch arguments {
            case ["--version"]:
                return MobileLANCommandOutput(status: 0, stdout: "willdeep 0.171.0-rc1\n", stderr: "", timedOut: false)
            case ["--help"]:
                return MobileLANCommandOutput(status: 0, stdout: help, stderr: "", timedOut: false)
            case ["daemon", "status"]:
                return MobileLANCommandOutput(status: 0, stdout: daemonStatus, stderr: "", timedOut: false)
            case ["daemon", "capabilities"]:
                return MobileLANCommandOutput(status: 0, stdout: capabilities, stderr: "", timedOut: false)
            default:
                return MobileLANCommandOutput(status: 1, stdout: "", stderr: "", timedOut: false)
            }
        }
    }

    private func help(withGateway: Bool, publicGateway: Bool = false) -> String {
        var lines = [
            "Cross-platform WillDeep coding agent",
            "",
            "Usage: willdeep [OPTIONS] [PROMPT]... [COMMAND]",
            "",
            "Commands:",
            "  run           Run one non-interactive coding-agent turn",
        ]
        if withGateway {
            lines.append("  mobile-lan    Serve the same-network MuseTerm gateway")
        }
        if publicGateway {
            lines.append("  mobile-control Serve the private MuseTerm control gateway")
        }
        lines.append(contentsOf: [
            "  daemon        Manage the persistent local Runtime Daemon",
            "  help          Print this message or the help of the given subcommand(s)",
            "",
            "Arguments:",
            "  [PROMPT]...  Task for the agent.",
        ])
        return lines.joined(separator: "\n") + "\n"
    }
}
