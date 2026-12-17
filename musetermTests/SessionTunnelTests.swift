import Darwin
import Foundation
import Network
import XCTest
@testable import museterm

private final class SessionTunnelTestOutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private var matchedMarkers: Set<String> = []

    func append(_ bytes: Data, detecting marker: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        data.append(bytes)
        guard !matchedMarkers.contains(marker),
              String(decoding: data, as: UTF8.self).contains(marker) else {
            return false
        }
        matchedMarkers.insert(marker)
        return true
    }

    func append(_ bytes: Data, detecting markers: [String]) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        data.append(bytes)
        let text = String(decoding: data, as: UTF8.self)
        var matches = Set<String>()
        for marker in markers where !matchedMarkers.contains(marker) && text.contains(marker) {
            matchedMarkers.insert(marker)
            matches.insert(marker)
        }
        return matches
    }

    func append(_ bytes: Data) {
        lock.lock()
        data.append(bytes)
        lock.unlock()
    }

    var snapshot: Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

final class SessionTunnelTests: XCTestCase {
    private static let canonicalPTYInputByteLimit = 1_024
    /// 等待 PTY / python3 子进程就绪或退出的上限。python3 冷启动叠加高负载会超过 5 秒；
    /// 期望一满足就返回，放宽上限不会拖慢正常用例。
    private static let subprocessTimeout: TimeInterval = 30

    func testHelperPlatformDetectionAndResourceNames() {
        let cases: [(String, String, SessionTunnelHelperPlatform)] = [
            ("Linux", "x86_64", .linuxAMD64),
            ("linux", "aarch64", .linuxARM64),
            ("Darwin", "x86_64", .darwinAMD64),
            ("darwin", "arm64", .darwinARM64)
        ]

        for (operatingSystem, architecture, expected) in cases {
            XCTAssertEqual(
                SessionTunnelHelperPlatform.detect(
                    operatingSystem: operatingSystem,
                    architecture: architecture
                ),
                expected
            )
            XCTAssertEqual(expected.resourceName, "museterm-tunnel-\(expected.rawValue)")
        }
        XCTAssertNil(
            SessionTunnelHelperPlatform.detect(
                operatingSystem: "FreeBSD",
                architecture: "amd64"
            )
        )
    }

    func testAllStaticHelpersAreBundled() {
        for platform in SessionTunnelHelperPlatform.allCases {
            let payload = SessionTunnelBundledHelper.data(for: platform)
            XCTAssertNotNil(payload, platform.rawValue)
            XCTAssertGreaterThan(payload?.count ?? 0, 1_000_000, platform.rawValue)
        }
    }

    func testPlatformProbeProducesProtocolFrame() throws {
        let token = "platformprobe"
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = [
            "-f",
            "-c",
            SessionTunnelBundledHelper.platformProbeCommand(token: token)
        ]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        process.waitUntilExit()

        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(output.fileHandleForReading.readDataToEndOfFile()))
        let platform = try XCTUnwrap(messages.first { $0.type == "platform" })
        XCTAssertEqual(platform.token, token)
#if arch(arm64)
        let expectedPlatform = SessionTunnelHelperPlatform.darwinARM64
#else
        let expectedPlatform = SessionTunnelHelperPlatform.darwinAMD64
#endif
        XCTAssertEqual(
            SessionTunnelHelperPlatform.detect(probeData: try XCTUnwrap(platform.data)),
            expectedPlatform
        )
    }

    func testConfigurationValidationNormalizesValuesAndRendersIPv6() throws {
        let configuration = try SessionTunnelConfiguration(
            name: "  database  ",
            targetHost: "  fd00::12  ",
            targetPort: 3306,
            localPort: 13306
        ).validated()

        XCTAssertEqual(configuration.name, "database")
        XCTAssertEqual(configuration.targetHost, "fd00::12")
        XCTAssertEqual(configuration.localEndpoint, "127.0.0.1:13306")
        XCTAssertEqual(configuration.remoteEndpoint, "[fd00::12]:3306")
    }

    func testConfigurationRejectsMissingHostAndInvalidPorts() {
        XCTAssertThrowsError(
            try SessionTunnelConfiguration(
                name: "",
                targetHost: " ",
                targetPort: 3306,
                localPort: 13306
            ).validated()
        ) { error in
            XCTAssertEqual(error as? SessionTunnelConfigurationError, .missingTargetHost)
        }

        XCTAssertThrowsError(
            try SessionTunnelConfiguration(
                name: "",
                targetHost: "db.internal",
                targetPort: 0,
                localPort: 70_000
            ).validated()
        ) { error in
            XCTAssertEqual(error as? SessionTunnelConfigurationError, .invalidTargetPort)
        }
    }

    func testFrameDecoderHandlesFragmentedFramesAndIgnoresTerminalNoise() throws {
        let first = SessionTunnelProtocolMessage(
            token: "token",
            type: "ready"
        )
        let second = SessionTunnelProtocolMessage(
            token: "token",
            type: "data",
            channel: 7,
            data: Data("hello".utf8).base64EncodedString()
        )
        let firstBytes = try XCTUnwrap(SessionTunnelFrameCodec.encode(first))
        let secondBytes = try XCTUnwrap(SessionTunnelFrameCodec.encode(second))
        let splitIndex = firstBytes.count / 2
        var decoder = SessionTunnelFrameCodec.Decoder()

        XCTAssertTrue(decoder.append(Array("shell prompt\n".utf8)).isEmpty)
        XCTAssertTrue(decoder.append(Array(firstBytes[..<splitIndex])).isEmpty)
        let decoded = decoder.append(
            Array(firstBytes[splitIndex...]) + secondBytes
        )

        XCTAssertEqual(decoded, [first, second])
    }

    func testRemoteHelperStartsAndStopsOverPipes() throws {
        let token = "integrationtoken"
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "python3",
            "-c",
            SessionTunnelRemoteHelper.pythonSource,
            "127.0.0.1",
            "9",
            token
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let shutdown = SessionTunnelProtocolMessage(token: token, type: "shutdown")
        input.fileHandleForWriting.write(
            Data(try XCTUnwrap(SessionTunnelFrameCodec.encode(shutdown)))
        )
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()

        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(outputData))

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(messages.map(\.type), ["ready", "stopped"])
        XCTAssertTrue(messages.allSatisfy { $0.token == token })
    }

    private static let configuration = SessionTunnelConfiguration(
        name: "test", targetHost: "127.0.0.1", targetPort: 9, localPort: 13306
    )

    func testPythonBootstrapCommandFitsCanonicalPTYInputLimit() {
        let token = String(repeating: "f", count: 32)
        let command = SessionTunnelRemoteHelper.bootstrapCommand(token: token, payloadByteCount: 9_999_999)

        XCTAssertTrue(command.contains("command -v python3"))
        XCTAssertTrue(command.hasPrefix("/bin/sh -c "))
        XCTAssertTrue(command.contains("python3 -c"))
        XCTAssertTrue(command.contains(token))
        XCTAssertLessThan(command.utf8.count, Self.canonicalPTYInputByteLimit, "bytes=\(command.utf8.count)")
        XCTAssertTrue(command.hasSuffix("\n"))
    }

    func testBootstrapCommandRunsFromFish() throws {
        let fishURL = URL(fileURLWithPath: "/opt/homebrew/bin/fish")
        guard FileManager.default.isExecutableFile(atPath: fishURL.path) else {
            throw XCTSkip("fish is not installed")
        }

        let token = "fishbootstrap"
        let payload = SessionTunnelRemoteHelper.helperPayload(configuration: Self.configuration)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = fishURL
        process.arguments = [
            "-c",
            SessionTunnelRemoteHelper.bootstrapCommand(token: token, payloadByteCount: payload.count)
        ]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        try process.run()
        input.fileHandleForWriting.write(Data(payload))
        let shutdown = SessionTunnelProtocolMessage(token: token, type: "shutdown")
        input.fileHandleForWriting.write(
            Data(try XCTUnwrap(SessionTunnelFrameCodec.encode(shutdown)))
        )
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()

        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(outputData))
        XCTAssertEqual(
            messages.map(\.type),
            ["loader_ready", "loader_ack", "ready", "stopped", "shell_ready"],
            String(decoding: outputData, as: UTF8.self)
        )
    }

    func testBootstrapCommandRunsThroughInteractivePTY() throws {
        let token = "ptybootstrap"
        let payload = SessionTunnelRemoteHelper.helperPayload(configuration: Self.configuration)
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-f"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        let loaderReady = expectation(description: "PTY loader is ready")
        let shellReady = expectation(description: "Python loader restored the shell")
        let outputBuffer = SessionTunnelTestOutputBuffer()
        let loaderReadyMarker = "{\"v\":1,\"token\":\"\(token)\",\"type\":\"loader_ready\",\"data\":\"\"}"
        let shellReadyMarker = "{\"v\":1,\"token\":\"\(token)\",\"type\":\"shell_ready\",\"data\":\"0\"}"
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let matches = outputBuffer.append(data, detecting: [loaderReadyMarker, shellReadyMarker])
            if matches.contains(loaderReadyMarker) { loaderReady.fulfill() }
            if matches.contains(shellReadyMarker) { shellReady.fulfill() }
        }
        let terminated = expectation(description: "interactive PTY exited")
        process.terminationHandler = { _ in
            terminated.fulfill()
        }

        try process.run()
        input.fileHandleForWriting.write(
            Data(
                SessionTunnelRemoteHelper.bootstrapInputBytes(token: token, payloadByteCount: payload.count)
            )
        )
        let loaderResult = XCTWaiter.wait(for: [loaderReady], timeout: Self.subprocessTimeout)
        guard loaderResult == .completed else {
            process.terminate()
            process.waitUntilExit()
            output.fileHandleForReading.readabilityHandler = nil
            XCTFail("PTY loader did not become ready: \(String(decoding: outputBuffer.snapshot, as: UTF8.self))")
            return
        }
        input.fileHandleForWriting.write(Data(payload))
        let shutdown = SessionTunnelProtocolMessage(token: token, type: "shutdown")
        input.fileHandleForWriting.write(
            Data(try XCTUnwrap(SessionTunnelFrameCodec.encode(shutdown)))
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shellReady], timeout: Self.subprocessTimeout), .completed)
        input.fileHandleForWriting.write(Data("exit\r".utf8))
        input.fileHandleForWriting.closeFile()
        let waitResult = XCTWaiter.wait(for: [terminated], timeout: Self.subprocessTimeout)
        XCTAssertEqual(waitResult, .completed)
        if waitResult == .timedOut {
            process.terminate()
            process.waitUntilExit()
        }

        output.fileHandleForReading.readabilityHandler = nil
        outputBuffer.append(output.fileHandleForReading.readDataToEndOfFile())
        let outputData = outputBuffer.snapshot
        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(outputData))
        XCTAssertEqual(
            messages.map(\.type),
            ["loader_ready", "loader_ack", "ready", "stopped", "shell_ready"],
            String(decoding: outputData, as: UTF8.self)
        )
    }

    func testStaticLoaderUploadsRunsAndCleansUpThroughInteractivePTY() throws {
        let token = "staticptybootstrap"
        let payload = Data(
            """
            #!/bin/sh
            _mst_token="$3"
            printf '\\n{"v":1,"token":"%s","type":"ready"}\\n' "$_mst_token"
            while IFS= read -r _mst_line; do
              case "$_mst_line" in
                *'"type":"shutdown"'*) break ;;
              esac
            done
            printf '{"v":1,"token":"%s","type":"stopped"}\\n' "$_mst_token"
            exit 0
            """.utf8
        )
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
        process.arguments = ["-q", "/dev/null", "/bin/zsh", "-f"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        let loaderReady = expectation(description: "static loader is ready")
        let helperReady = expectation(description: "static helper is ready")
        let shellReady = expectation(description: "shell was restored")
        let terminated = expectation(description: "interactive PTY exited")
        let outputBuffer = SessionTunnelTestOutputBuffer()
        let loaderMarker = "{\"v\":1,\"token\":\"\(token)\",\"type\":\"loader_ready\",\"data\":\"\"}"
        let helperMarker = "{\"v\":1,\"token\":\"\(token)\",\"type\":\"ready\"}"
        let shellMarker = "{\"v\":1,\"token\":\"\(token)\",\"type\":\"shell_ready\",\"data\":\"0\"}"
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            let matches = outputBuffer.append(
                data,
                detecting: [loaderMarker, helperMarker, shellMarker]
            )
            if matches.contains(loaderMarker) {
                loaderReady.fulfill()
            }
            if matches.contains(helperMarker) {
                helperReady.fulfill()
            }
            if matches.contains(shellMarker) {
                shellReady.fulfill()
            }
        }
        process.terminationHandler = { _ in terminated.fulfill() }

        let compressor = Process()
        let compressorInput = Pipe(), compressorOutput = Pipe()
        compressor.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        compressor.arguments = ["-c"]
        compressor.standardInput = compressorInput; compressor.standardOutput = compressorOutput
        try compressor.run()
        try compressorInput.fileHandleForWriting.write(contentsOf: payload)
        try compressorInput.fileHandleForWriting.close()
        let gzipPayload = compressorOutput.fileHandleForReading.readDataToEndOfFile()
        compressor.waitUntilExit()
        XCTAssertEqual(compressor.terminationStatus, 0)

        try process.run()
        let encodedPayload = SessionTunnelBundledHelper.helperPayload(gzipPayload)
        let loaderInput = SessionTunnelBundledHelper.loaderInputBytes(
            configuration: SessionTunnelConfiguration(
                name: "db",
                targetHost: "127.0.0.1",
                targetPort: 9,
                localPort: 13306
            ),
            token: token,
            payloadByteCount: encodedPayload.count,
            isGzipCompressed: true
        )
        XCTAssertLessThan(loaderInput.count, Self.canonicalPTYInputByteLimit)
        input.fileHandleForWriting.write(Data(loaderInput))
        guard XCTWaiter.wait(for: [loaderReady], timeout: Self.subprocessTimeout) == .completed else {
            process.terminate()
            process.waitUntilExit()
            output.fileHandleForReading.readabilityHandler = nil
            XCTFail(
                "static loader did not become ready: "
                    + String(decoding: outputBuffer.snapshot, as: UTF8.self)
            )
            return
        }
        input.fileHandleForWriting.write(
            Data(encodedPayload)
        )
        XCTAssertEqual(XCTWaiter.wait(for: [helperReady], timeout: 45), .completed)
        input.fileHandleForWriting.write(
            Data(
                try XCTUnwrap(
                    SessionTunnelFrameCodec.encode(
                        SessionTunnelProtocolMessage(token: token, type: "shutdown")
                    )
                )
            )
        )
        XCTAssertEqual(XCTWaiter.wait(for: [shellReady], timeout: 45), .completed)
        input.fileHandleForWriting.write(Data("exit\r".utf8))
        input.fileHandleForWriting.closeFile()
        let waitResult = XCTWaiter.wait(for: [terminated], timeout: Self.subprocessTimeout)
        if waitResult == .timedOut {
            process.terminate()
            process.waitUntilExit()
        }

        output.fileHandleForReading.readabilityHandler = nil
        outputBuffer.append(output.fileHandleForReading.readDataToEndOfFile())
        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(outputBuffer.snapshot))
        XCTAssertEqual(
            messages.map(\.type),
            ["loader_ready", "loader_ack", "ready", "stopped", "shell_ready"]
        )
    }

    func testStaticLoaderRestoresPTYWhenUploadIsInterruptedOrShort() throws {
        for (interrupt, exitCode) in [(true, 1), (false, 74)] {
            let token = "short-static-upload"
            let process = Process()
            let input = Pipe(), output = Pipe()
            let ready = expectation(description: "loader entered upload mode")
            let restored = expectation(description: "loader restored the shell")
            let verified = expectation(description: "shell has its original TTY settings")
            let terminated = expectation(description: "shell exited")
            let buffer = SessionTunnelTestOutputBuffer()
            let readyMarker = "\"token\":\"\(token)\",\"type\":\"loader_ready\""
            let restoreMarker = "\"token\":\"\(token)\",\"type\":\"shell_ready\",\"data\":\"\(exitCode)\""
            let ttyMarker = "__TTY_RESTORED__"
            output.fileHandleForReading.readabilityHandler = { handle in
                let bytes = handle.availableData
                guard !bytes.isEmpty else { return }
                let matches = buffer.append(bytes, detecting: [readyMarker, restoreMarker, ttyMarker])
                if matches.contains(readyMarker) { ready.fulfill() }
                if matches.contains(restoreMarker) { restored.fulfill() }
                if matches.contains(ttyMarker) { verified.fulfill() }
            }
            process.executableURL = URL(fileURLWithPath: "/usr/bin/script")
            process.arguments = ["-q", "/dev/null", "/bin/zsh", "-f"]
            process.standardInput = input; process.standardOutput = output; process.standardError = output
            process.terminationHandler = { _ in terminated.fulfill() }
            try process.run()
            defer {
                output.fileHandleForReading.readabilityHandler = nil
                if process.isRunning { process.terminate() }
            }

            let writer = input.fileHandleForWriting
            try writer.write(contentsOf: Data("mst_tty=$(stty -g)\r".utf8))
            try writer.write(contentsOf: Data(SessionTunnelBundledHelper.loaderInputBytes(
                configuration: Self.configuration, token: token, payloadByteCount: SessionTunnelUpload.chunkBytes
            )))
            guard XCTWaiter.wait(for: [ready], timeout: Self.subprocessTimeout) == .completed else {
                return XCTFail("Loader never entered upload mode")
            }
            try writer.write(contentsOf: Data("QUJD".utf8))
            if interrupt { try writer.write(contentsOf: Data([0x03])) }
            guard XCTWaiter.wait(for: [restored], timeout: Self.subprocessTimeout) == .completed else {
                return XCTFail("Loader did not report shell restoration after incomplete upload")
            }
            try writer.write(contentsOf: Data("[ \"$(stty -g)\" = \"$mst_tty\" ] && printf '__%s__\\n' TTY_RESTORED\r".utf8))
            XCTAssertEqual(XCTWaiter.wait(for: [verified], timeout: Self.subprocessTimeout), .completed)
            try writer.write(contentsOf: Data("exit\r".utf8))
            try writer.close()
            XCTAssertEqual(XCTWaiter.wait(for: [terminated], timeout: Self.subprocessTimeout), .completed)
        }
    }

    func testStaticLoaderCommandsFitCanonicalPTYInputLimit() {
        let configuration = SessionTunnelConfiguration(
            name: "db",
            targetHost: String(repeating: "a", count: 253),
            targetPort: 65_535,
            localPort: 65_535
        )
        let token = String(repeating: "f", count: 32)

        for isGzipCompressed in [false, true] {
            let loaderInput = SessionTunnelBundledHelper.loaderInputBytes(
                configuration: configuration,
                token: token,
                payloadByteCount: 9_999_999,
                isGzipCompressed: isGzipCompressed
            )
            XCTAssertLessThan(
                loaderInput.count,
                Self.canonicalPTYInputByteLimit,
                "gzip=\(isGzipCompressed), bytes=\(loaderInput.count)"
            )
        }
    }

    func testNativeStaticHelperStartsAndStopsOverPipes() throws {
        let token = "nativestatictoken"
#if arch(arm64)
        let platform = SessionTunnelHelperPlatform.darwinARM64
#else
        let platform = SessionTunnelHelperPlatform.darwinAMD64
#endif
        let payload = try XCTUnwrap(SessionTunnelBundledHelper.data(for: platform))
        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("museterm-static-helper-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectory,
            withIntermediateDirectories: true
        )
        defer {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        let helperURL = temporaryDirectory.appendingPathComponent("museterm-tunnel")
        try payload.write(to: helperURL, options: .atomic)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: helperURL.path
        )

        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = helperURL
        process.arguments = ["127.0.0.1", "9", token]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output

        try process.run()
        let shutdown = SessionTunnelProtocolMessage(token: token, type: "shutdown")
        input.fileHandleForWriting.write(
            Data(try XCTUnwrap(SessionTunnelFrameCodec.encode(shutdown)))
        )
        input.fileHandleForWriting.closeFile()
        process.waitUntilExit()

        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        var decoder = SessionTunnelFrameCodec.Decoder()
        let messages = decoder.append(Array(outputData))
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(messages.map(\.type), ["ready", "stopped"])
        XCTAssertTrue(messages.allSatisfy { $0.token == token })
    }

    func testBridgeUploadsLinuxAMD64ArtifactWithinRuntimeFrameLimits() throws {
        let token = "bridgeplatform"
        let artifact = try XCTUnwrap(SessionTunnelBundledHelper.artifact(for: .linuxAMD64))
        XCTAssertTrue(artifact.isGzipCompressed)
        let payload = SessionTunnelBundledHelper.helperPayload(artifact.data)
        XCTAssertGreaterThan(payload.count, 1_500_000)
        let running = expectation(description: "listener started after both final acknowledgments")
        let finished = expectation(description: "bridge finished")
        var configuration = Self.configuration
        configuration.localPort = Int(try Self.unusedLoopbackPort())
        var offset = 0
        var bridge: SessionTunnelBridge!
        bridge = SessionTunnelBridge(
            configuration: configuration, token: token, shouldSendBootstrapCommand: false,
            bundledHelperArtifact: { platform in
                XCTAssertEqual(platform, .linuxAMD64)
                return artifact
            },
            sendToRemote: { bytes, completion in
                if bytes.last == 0x0D {
                    bridge.acceptRemoteData(Self.frame(token, "loader_ready"))
                    completion?(.accepted)
                    return
                }
                let end = offset + bytes.count
                guard end <= payload.count else { return XCTFail("Upload exceeded the declared length") }
                XCTAssertLessThanOrEqual(bytes.count, TerminalRuntimeLimits.maximumOutputBytes)
                var request = TerminalRuntimeRequest(action: .input)
                request.data = Data(bytes)
                request.sessionID = UUID()
                request.generation = UUID()
                request.controlEpoch = UUID()
                request.inputSequence = 1
                request.source = .human
                if let encoded = try? JSONEncoder().encode(request) {
                    XCTAssertLessThan(encoded.count, TerminalRuntimeLimits.maximumFrameBytes)
                } else {
                    XCTFail("Could not encode runtime input")
                }
                XCTAssertEqual(bytes, Array(payload[offset..<end]))
                bridge.acceptRemoteData(Self.frame(token, "loader_ack", String(offset)))
                offset = end
                bridge.acceptRemoteData(Self.frame(token, "loader_ack", String(end)))
                if end == payload.count { bridge.acceptRemoteData(Self.frame(token, "ready")) }
                completion?(.accepted)
            },
            onStatus: { if $0.phase == .running { running.fulfill() } }, onFinished: { error in
                XCTAssertNil(error)
                finished.fulfill()
            }
        )
        bridge.start()
        bridge.acceptRemoteData(Self.frame(token, "platform", "Linux|x86_64"))
        wait(for: [running], timeout: Self.subprocessTimeout)
        bridge.forceCancel(error: nil)
        wait(for: [finished], timeout: 2)
    }

    func testStartupRejectionShortWriteAndCancellationInterruptLoaderWithoutSendingMorePayload() {
        for (failure, errorKey) in [
            (SessionTunnelInputResult.rejected, "session_tunnel.error.input_rejected"),
            (.shortWrite, "session_tunnel.error.upload_incomplete"),
            (nil, nil)
        ] {
            let token = "failed-upload"
            let finished = expectation(description: "failure or cancellation finished")
            let artifact = SessionTunnelBundledHelper.Artifact(
                data: Data(repeating: 0x51, count: SessionTunnelUpload.chunkBytes), isGzipCompressed: false
            )
            var bridge: SessionTunnelBridge!
            var sawBlock = false
            bridge = SessionTunnelBridge(
                configuration: Self.configuration, token: token, shouldSendBootstrapCommand: false,
                bundledHelperArtifact: { _ in artifact },
                sendToRemote: { bytes, completion in
                    if bytes.last == 0x0D {
                        completion?(.accepted)
                        bridge.acceptRemoteData(Self.frame(token, "loader_ready"))
                    } else if bytes == [0x03] {
                        XCTAssertTrue(sawBlock)
                        // A delayed ACK from an in-flight upload must not trigger another block.
                        bridge.acceptRemoteData(Self.frame(token, "loader_ack", String(SessionTunnelUpload.chunkBytes)))
                        bridge.acceptRemoteData(Self.frame(token, "shell_ready", "1"))
                    } else {
                        XCTAssertFalse(sawBlock)
                        sawBlock = true
                        if let failure {
                            completion?(failure)
                        } else {
                            bridge.stop()
                            completion?(.accepted)
                        }
                    }
                },
                onStatus: { XCTAssertNotEqual($0.phase, .running) },
                onFinished: { error in
                    XCTAssertEqual(error, errorKey.map(L10n.string))
                    finished.fulfill()
                }
            )
            bridge.start()
            bridge.acceptRemoteData(Self.frame(token, "platform", "Linux|x86_64"))
            wait(for: [finished], timeout: 2)
        }
    }

    private static func frame(_ token: String, _ type: String, _ data: String? = nil) -> [UInt8] {
        SessionTunnelFrameCodec.encode(.init(token: token, type: type, data: data)) ?? []
    }

    func testBridgeForwardsTCPThroughRemoteHelper() throws {
        let networkQueue = DispatchQueue(label: "im.some.museterm.session-tunnel-tests")
        let targetReady = expectation(description: "Echo target is ready")
        let targetListener = try NWListener(using: .tcp, on: .any)
        targetListener.stateUpdateHandler = { state in
            if case .ready = state { targetReady.fulfill() }
        }
        targetListener.newConnectionHandler = { connection in
            connection.start(queue: networkQueue)
            Self.echo(on: connection)
        }
        targetListener.start(queue: networkQueue)
        wait(for: [targetReady], timeout: 3)
        let targetPort = try XCTUnwrap(targetListener.port?.rawValue)

        let localPort = try Self.unusedLoopbackPort()

        let token = "forwardingtoken"
        let helper = Process()
        let helperInput = Pipe()
        let helperOutput = Pipe()
        helper.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        helper.arguments = [
            "python3",
            "-c",
            SessionTunnelRemoteHelper.pythonSource,
            "127.0.0.1",
            String(targetPort),
            token
        ]
        helper.standardInput = helperInput
        helper.standardOutput = helperOutput
        helper.standardError = helperOutput

        let running = expectation(description: "Tunnel is running")
        let finished = expectation(description: "Tunnel is stopped")
        var didFulfillRunning = false
        var bridge: SessionTunnelBridge!
        bridge = SessionTunnelBridge(
            configuration: SessionTunnelConfiguration(
                name: "Echo",
                targetHost: "127.0.0.1",
                targetPort: Int(targetPort),
                localPort: Int(localPort)
            ),
            token: token,
            shouldSendBootstrapCommand: false,
            sendToRemote: { bytes, completion in
                helperInput.fileHandleForWriting.write(Data(bytes))
                completion?(.accepted)
            },
            onStatus: { status in
                if status.phase == .running, !didFulfillRunning {
                    didFulfillRunning = true
                    running.fulfill()
                }
            },
            onFinished: { error in
                XCTAssertNil(error)
                finished.fulfill()
            }
        )
        helperOutput.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            bridge.acceptRemoteData(Array(data))
        }

        try helper.run()
        bridge.start()
        wait(for: [running], timeout: Self.subprocessTimeout)

        let responseReceived = expectation(description: "Echo response crosses the tunnel")
        let client = NWConnection(
            host: "127.0.0.1",
            port: try XCTUnwrap(NWEndpoint.Port(rawValue: localPort)),
            using: .tcp
        )
        let payload = Data("museterm-session-tunnel".utf8)
        client.stateUpdateHandler = { state in
            guard case .ready = state else { return }
            client.send(content: payload, completion: .contentProcessed { error in
                XCTAssertNil(error)
                client.receive(minimumIncompleteLength: payload.count, maximumLength: payload.count) {
                    data, _, _, error in
                    XCTAssertNil(error)
                    XCTAssertEqual(data, payload)
                    responseReceived.fulfill()
                }
            })
        }
        client.start(queue: networkQueue)
        wait(for: [responseReceived], timeout: Self.subprocessTimeout)

        client.cancel()
        bridge.stop()
        wait(for: [finished], timeout: Self.subprocessTimeout)
        helperOutput.fileHandleForReading.readabilityHandler = nil
        if helper.isRunning { helper.terminate() }
        helper.waitUntilExit()
        targetListener.cancel()
    }

    func testBridgeHeartbeatSendsPingAndFailsWithConnectionLostWhenRemoteStopsResponding() throws {
        let localPort = try Self.unusedLoopbackPort()
        let configuration = SessionTunnelConfiguration(
            name: "heartbeat-test",
            targetHost: "127.0.0.1",
            targetPort: 9999,
            localPort: Int(localPort)
        )
        let token = "hbtesttoken1234"
        let sentMessagesLock = NSLock()
        var sentTypes: [String] = []
        var answerPings = true
        let pingReceived = expectation(description: "bridge sent heartbeat ping")
        var fulfilledPing = false
        let failedOnTimeout = expectation(description: "bridge failed with connection lost")
        var terminalError: String?

        var bridgeRef: SessionTunnelBridge?
        let bridge = SessionTunnelBridge(
            configuration: configuration,
            token: token,
            shouldSendBootstrapCommand: false,
            heartbeatInterval: 0.05,
            heartbeatTimeout: 0.18,
            monitorNetworkPath: false,
            sendToRemote: { bytes, completion in
                var decoder = SessionTunnelFrameCodec.Decoder()
                for message in decoder.append(bytes) {
                    sentMessagesLock.lock()
                    sentTypes.append(message.type)
                    let shouldAnswer = answerPings
                    let firstPing = message.type == "ping" && !fulfilledPing
                    if firstPing { fulfilledPing = true }
                    sentMessagesLock.unlock()

                    if firstPing { pingReceived.fulfill() }
                    if message.type == "ping", shouldAnswer,
                       let pong = SessionTunnelFrameCodec.encode(SessionTunnelProtocolMessage(token: token, type: "pong")) {
                        bridgeRef?.acceptRemoteData(pong)
                    }
                }
                completion?(.accepted)
            },
            onStatus: { status in
                if case .failed = status.phase {
                    terminalError = status.errorMessage
                }
            },
            onFinished: { error in
                if let error { terminalError = error }
                failedOnTimeout.fulfill()
            }
        )
        bridgeRef = bridge

        bridge.start()
        if let ready = SessionTunnelFrameCodec.encode(SessionTunnelProtocolMessage(token: token, type: "ready")) {
            bridge.acceptRemoteData(ready)
        }

        // First ping gets a pong -> bridge stays healthy.
        wait(for: [pingReceived], timeout: 2.0)

        // Simulate silent network drop: stop replying to pings.
        sentMessagesLock.lock()
        answerPings = false
        sentMessagesLock.unlock()

        wait(for: [failedOnTimeout], timeout: 3.0)
        XCTAssertEqual(terminalError, L10n.string("session_tunnel.error.connection_lost"))
        sentMessagesLock.lock()
        XCTAssertTrue(sentTypes.contains("ping"))
        sentMessagesLock.unlock()
    }

    @MainActor
    func testStoppingSessionTunnelPreservesLastConfigurationForRestart() {
        let session = TerminalSession(sequence: 1)
        let config = SessionTunnelConfiguration(
            name: "db",
            targetHost: "127.0.0.1",
            targetPort: 5432,
            localPort: 15432
        )
        session.updateSessionTunnelStatus(
            SessionTunnelStatus(
                phase: .running,
                configuration: config,
                startedAt: Date(),
                uploadedBytes: 0,
                downloadedBytes: 0,
                clients: [],
                errorMessage: nil
            )
        )
        XCTAssertEqual(session.lastSessionTunnelConfiguration, config)

        // Stopping clears sessionTunnelStatus (for runtime/tool compatibility) but keeps lastSessionTunnelConfiguration for quick reconnect.
        session.updateSessionTunnelStatus(nil)
        XCTAssertNil(session.sessionTunnelStatus)
        XCTAssertEqual(session.lastSessionTunnelConfiguration, config)

        session.dismissSessionTunnelInspector()
        XCTAssertNil(session.lastSessionTunnelConfiguration)
    }

    private static func echo(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) {
            data, _, isComplete, error in
            guard let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            connection.send(content: data, completion: .contentProcessed { sendError in
                if isComplete || sendError != nil {
                    connection.cancel()
                } else {
                    echo(on: connection)
                }
            })
        }
    }

    private static func write(_ data: Data, to handle: FileHandle) throws {
        let chunkSize = 65_536
        var offset = 0
        while offset < data.count {
            let end = min(offset + chunkSize, data.count)
            handle.write(data[offset..<end])
            offset = end
        }
    }

    static func unusedLoopbackPort() throws -> UInt16 {
        let socketDescriptor = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard socketDescriptor >= 0 else {
            throw POSIXError(.EIO)
        }
        defer { Darwin.close(socketDescriptor) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(socketDescriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(socketDescriptor, $0, &addressLength)
            }
        }
        guard nameResult == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return UInt16(bigEndian: address.sin_port)
    }
}
