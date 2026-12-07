import Foundation
import XCTest
@testable import museterm

final class ZModemTransferTests: XCTestCase {

    // MARK: - PendingZModemProbe

    func testProbeDetectsReadyMarkerSplitAcrossChunks() {
        let probe = PendingZModemProbe(
            kind: .upload,
            readyMarker: "__MARKER_READY__",
            missingMarker: "__MARKER_MISSING__",
            startLocalTransfer: { _ in }
        )

        XCTAssertNil(probe.acceptRemoteProbeData(Array("noise\r\n__MARKER_RE".utf8)))
        let result = probe.acceptRemoteProbeData(Array("ADY__\r\n**tail".utf8))

        guard case .ready(let initialRemoteBytes) = result else {
            XCTFail("expected .ready, got \(String(describing: result))")
            return
        }
        XCTAssertEqual(initialRemoteBytes, Array("**tail".utf8))
    }

    func testProbeDetectsMissingMarker() {
        let probe = PendingZModemProbe(
            kind: .download,
            readyMarker: "__MARKER_READY__",
            missingMarker: "__MARKER_MISSING__",
            startLocalTransfer: { _ in }
        )

        let result = probe.acceptRemoteProbeData(Array("sh: sz: not found\n__MARKER_MISSING__\n".utf8))
        guard case .missing = result else {
            XCTFail("expected .missing, got \(String(describing: result))")
            return
        }
    }

    func testProbeDetectsUnsupportedTransportBeforeStartingTransfer() {
        var didStartTransfer = false
        let probe = PendingZModemProbe(
            kind: .upload,
            readyMarker: "__MARKER_READY__",
            missingMarker: "__MARKER_MISSING__",
            unsupportedMarker: "__MARKER_MOSH__",
            startLocalTransfer: { _ in didStartTransfer = true }
        )

        let result = probe.acceptRemoteProbeData(Array("\n__MARKER_MOSH__\n".utf8))
        guard case .unsupported = result else {
            XCTFail("expected .unsupported, got \(String(describing: result))")
            return
        }
        XCTAssertFalse(didStartTransfer)
    }

    func testAutomaticUploadDetectorRecognizesBinaryRzHandshakeAcrossChunks() {
        let detector = AutomaticZModemUploadDetector()

        XCTAssertNil(detector.accept(Array("rz waiting to receive.**".utf8)))
        let result = detector.accept([0x18] + Array("B0100000023be50\r".utf8))

        XCTAssertEqual(result, [0x2A, 0x2A, 0x18] + Array("B0100000023be50\r".utf8))
    }

    func testAutomaticUploadDetectorIgnoresOrdinaryTerminalOutput() {
        let detector = AutomaticZModemUploadDetector()

        XCTAssertNil(detector.accept(Array("build **B02000000 completed\n".utf8)))
    }

    func testCommandEchoNeverCompletesProbeEvenWhenDeliveredOneByteAtATime() {
        for kind: TerminalFileTransferKind in [.upload, .download] {
            let command = ZModemRemoteCommand(kind: kind, remotePath: "a'b.bin")
            XCTAssertFalse(command.command.contains(command.readyMarker))
            XCTAssertFalse(command.command.contains(command.missingMarker))
            XCTAssertFalse(command.command.contains(command.doneMarker))
            let probe = PendingZModemProbe(kind: kind, readyMarker: command.readyMarker,
                                          missingMarker: command.missingMarker,
                                          unsupportedMarker: command.unsupportedMarker, startLocalTransfer: { _ in })
            for byte in command.command.utf8 { XCTAssertNil(probe.acceptRemoteProbeData([byte])) }
            let handshake: [UInt8] = [0x2A, 0x2A, 0x18, 0x42, 0x30, 0x31]
            let result = probe.acceptRemoteProbeData(Array("\r\n\(command.readyMarker)\r\n".utf8) + handshake)
            guard case .ready(let bytes) = result else { return XCTFail("Real result line was not recognized") }
            XCTAssertEqual(bytes, handshake)
        }
    }

    func testProbeRequiresCompleteResultLineAndIgnoresEchoedMissingMarker() {
        let probe = PendingZModemProbe(kind: .upload, readyMarker: "READY", missingMarker: "MISSING", startLocalTransfer: { _ in })
        XCTAssertNil(probe.acceptRemoteProbeData(Array("if command; then printf 'READY'; else printf 'MISSING'; fi\r\n".utf8)))
        XCTAssertNil(probe.acceptRemoteProbeData(Array("READY\r".utf8)))
        guard case .ready(let bytes) = probe.acceptRemoteProbeData([10, 24, 42]) else {
            return XCTFail("Missing CRLF completion")
        }
        XCTAssertEqual(bytes, [24, 42])
    }

    func testCompletionBoundaryPreservesPromptInSameChunkAndSplitAtEveryByte() {
        let marker = "__TEST_DONE_123__"
        let protocolBytes: [UInt8] = [42, 24, 66, 13]
        let prompt = Array("user@host$ printf ok\r\nok\r\n".utf8)
        let transcript = protocolBytes + Array("\n\(marker)\r\n".utf8) + prompt
        for split in 0...transcript.count {
            let boundary = ZModemRemoteBoundary(marker: marker)
            let first = boundary.accept(Array(transcript.prefix(split)))
            let last = boundary.accept(Array(transcript.dropFirst(split)))
            XCTAssertEqual(first.protocolBytes + last.protocolBytes, protocolBytes)
            XCTAssertEqual(first.shellBytes + last.shellBytes, prompt)
            XCTAssertTrue(boundary.finished)
        }
    }

    func testBoundaryDoesNotHideOrdinaryTextOrTreatEchoAsCompletion() {
        let boundary = ZModemRemoteBoundary(marker: "__DONE__")
        let echo = Array("printf '__DONE__'; echo next\r".utf8)
        XCTAssertEqual(boundary.accept(echo).protocolBytes, echo)
        XCTAssertFalse(boundary.finished)
        XCTAssertEqual(boundary.accept([]).protocolBytes, [])
        XCTAssertEqual(boundary.accept(Array("\n__DONE__\nready$ ".utf8)).shellBytes, Array("ready$ ".utf8))
    }

    func testProbeCommandRunsUnderBashZshAndFishWithoutStartupFiles() throws {
        let command = ZModemRemoteCommand(kind: .upload)
        let shells: [(String, [String])] = [
            ("/bin/bash", ["--noprofile", "--norc", "-c"]),
            ("/bin/zsh", ["-f", "-c"]),
            ("/opt/homebrew/bin/fish", ["--no-config", "-c"])
        ]
        for (executable, arguments) in shells where FileManager.default.isExecutableFile(atPath: executable) {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments + [command.command]
            process.environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.temporaryDirectory.path]
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let bytes = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: bytes, as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, 0, text)
            XCTAssertTrue(text.components(separatedBy: "\n").contains(command.missingMarker), executable)
            XCTAssertTrue(text.components(separatedBy: "\n").contains(command.doneMarker), executable)
        }
    }

    func testUploadEscapesControlsAndSeparatesFileArguments() {
        XCTAssertEqual(ZModemRemoteCommand.uploadArguments, ["-b", "-e", "-w", "32768", "--"])
    }

    func testProductionUploadCommandOverOwnedOneAndTwoHopSSHPTYs() throws {
        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/sz"),
              FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/rz") else {
            throw XCTSkip("Local lrzsz is required for the owned SSH transfer integration test")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("zmodem-ssh-test-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let command = ZModemRemoteCommand(kind: .upload)
        let spec = directory.appendingPathComponent("command.json")
        try JSONSerialization.data(withJSONObject: ["command": command.command, "doneMarker": command.doneMarker,
                                                    "uploadArguments": ZModemRemoteCommand.uploadArguments]).write(to: spec)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ruby")
        process.arguments = [repo.appendingPathComponent("scripts/test/zmodem_ssh_regression.rb").path, directory.path, spec.path]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let diagnostics = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(decoding: diagnostics, as: UTF8.self))
        let reportData = try Data(contentsOf: directory.appendingPathComponent("report.json"))
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: reportData) as? [String: Any])
        XCTAssertEqual(report["passed"] as? Bool, true)
    }

    // MARK: - ZModemProgressParser

    func testProgressParserParsesPercentAndFileName() {
        let parser = ZModemProgressParser()
        // lrzsz 分次写 stderr：先文件名行，再滚动进度行。文件名在后续
        // 进度更新中要保持记忆。
        let nameProgress = parser.accept(stderrData: Data("Sending: build.tar.gz\n".utf8))
        XCTAssertEqual(nameProgress?.fileName, "build.tar.gz")

        let percentProgress = parser.accept(stderrData: Data(" 42% 1024 KB".utf8))
        XCTAssertEqual(percentProgress?.fileName, "build.tar.gz")
        XCTAssertEqual(percentProgress?.percent ?? 0, 0.42, accuracy: 0.001)
    }

    func testProgressParserParsesByteFraction() {
        let parser = ZModemProgressParser()
        let progress = parser.accept(stderrData: Data("Bytes received: 500/2000 BPS:9600".utf8))

        XCTAssertEqual(progress?.percent ?? 0, 0.25, accuracy: 0.001)
    }

    // MARK: - ZModemDownloadPlan

    func testDownloadPlanInfersBasenameAndMovesFile() throws {
        let destinationDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ZModemPlanTests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: destinationDir) }
        let destination = destinationDir.appendingPathComponent("saved.bin")

        let plan = try ZModemDownloadPlan(remotePath: "/var/log/output.bin", destinationFile: destination)
        defer { plan.cleanup() }
        XCTAssertEqual(plan.remoteBasename, "output.bin")

        let payload = Data("zmodem payload".utf8)
        try payload.write(to: plan.temporaryDirectory.appendingPathComponent("output.bin"))
        try plan.moveDownloadedFileToDestination()

        XCTAssertEqual(try Data(contentsOf: destination), payload)
    }

    func testDownloadPlanRejectsPathWithoutBasename() {
        XCTAssertThrowsError(
            try ZModemDownloadPlan(
                remotePath: "///",
                destinationFile: FileManager.default.temporaryDirectory.appendingPathComponent("x.bin")
            )
        )
    }

    // MARK: - ZModemBridgeProcess

    func testBridgeWaitsForBackendACKAndBoundsEachChunk() throws {
        let payload = Data(repeating: 0xFF, count: 512 * 1024)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("zmodem-backpressure-\(UUID()).bin")
        try payload.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let first = expectation(description: "first output waits for ACK")
        let premature = expectation(description: "no second chunk before ACK")
        premature.isInverted = true
        let exited = expectation(description: "sender and stdout finished")
        let lock = NSLock()
        var received = Data()
        var chunks = 0
        var heldACK: ((SessionTunnelInputResult) -> Void)?
        var released = false
        let bridge = try ZModemBridgeProcess(executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [file.path], currentDirectory: nil,
            onOutput: { _ in XCTFail("The acknowledged transport was bypassed") },
            onAcknowledgedOutput: { bytes, acknowledge in
                XCTAssertLessThanOrEqual(bytes.count, ZModemBridgeProcess.outputChunkByteCount)
                lock.lock()
                chunks += 1
                received.append(contentsOf: bytes)
                let isFirst = chunks == 1
                let tooEarly = !isFirst && !released
                if isFirst { heldACK = acknowledge }
                lock.unlock()
                if isFirst { first.fulfill() }
                else { if tooEarly { premature.fulfill() }; acknowledge(.accepted) }
            }, onProgress: { _ in }, onExit: { code, reason in
                XCTAssertEqual(code, 0)
                XCTAssertEqual(reason, .none)
                exited.fulfill()
            })
        wait(for: [first], timeout: 5)
        wait(for: [premature], timeout: 0.1)
        lock.lock()
        released = true
        let acknowledge = heldACK
        lock.unlock()
        acknowledge?(.accepted)
        wait(for: [exited], timeout: 10)
        withExtendedLifetime(bridge) {}
        lock.lock()
        let actual = received
        lock.unlock()
        XCTAssertEqual(actual, payload)
    }

    func testBridgeStopsOnRejectedBackendChunkRatherThanDroppingIt() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("zmodem-rejected-\(UUID()).bin")
        try Data(repeating: 0xFF, count: 256 * 1024).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let exited = expectation(description: "rejected sender stopped")
        let bridge = try ZModemBridgeProcess(executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [file.path], currentDirectory: nil, onOutput: { _ in },
            onAcknowledgedOutput: { _, acknowledge in acknowledge(.rejected) },
            onProgress: { _ in }, onExit: { _, reason in
                XCTAssertEqual(reason, .inputRejected)
                exited.fulfill()
            })
        wait(for: [exited], timeout: 5)
        XCTAssertEqual(bridge.endReason, .inputRejected)
    }

    func testBridgeForwardsAllOutputIncludingTrailingBytesBeforeExit() throws {
        let payload = Data((0..<(256 * 1024)).map { UInt8($0 % 251) })
        let payloadURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zmodem-bridge-\(UUID().uuidString).bin")
        try payload.write(to: payloadURL)
        defer { try? FileManager.default.removeItem(at: payloadURL) }

        let exitExpectation = expectation(description: "onExit")
        let lock = NSLock()
        var received = Data()
        var receivedCountAtExit = -1

        // `cat <file>` 模拟本地 lrzsz：进程退出前写出的最后一段 stdout
        // （对应真实场景的 ZFIN/OO 收尾帧）必须在 onExit 前全部经 onOutput
        // 送达，否则远端 shell 不会恢复。
        let bridge = try ZModemBridgeProcess(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [payloadURL.path],
            currentDirectory: nil,
            onOutput: { bytes in
                lock.lock()
                received.append(contentsOf: bytes)
                lock.unlock()
            },
            onProgress: { _ in },
            onExit: { _, _ in
                lock.lock()
                receivedCountAtExit = received.count
                lock.unlock()
                exitExpectation.fulfill()
            }
        )
        _ = bridge

        wait(for: [exitExpectation], timeout: 10)
        lock.lock()
        let finalReceived = received
        let finalCountAtExit = receivedCountAtExit
        lock.unlock()
        XCTAssertEqual(finalReceived, payload)
        XCTAssertEqual(finalCountAtExit, payload.count)
    }

    func testBridgeDrainsLargeBurstWithoutStalling() throws {
        let payloadSize = 8 * 1_024 * 1_024
        let payload = Data(repeating: 0xA5, count: payloadSize)
        let payloadURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("zmodem-large-burst-\(UUID().uuidString).bin")
        try payload.write(to: payloadURL)
        defer { try? FileManager.default.removeItem(at: payloadURL) }

        let exitExpectation = expectation(description: "large burst exit")
        let lock = NSLock()
        var receivedByteCount = 0
        let bridge = try ZModemBridgeProcess(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [payloadURL.path],
            currentDirectory: nil,
            idleTimeout: 5,
            onOutput: { bytes in
                lock.lock()
                receivedByteCount += bytes.count
                lock.unlock()
            },
            onProgress: { _ in },
            onExit: { exitCode, reason in
                XCTAssertEqual(exitCode, 0)
                XCTAssertEqual(reason, .none)
                exitExpectation.fulfill()
            }
        )
        _ = bridge

        wait(for: [exitExpectation], timeout: 10)
        lock.lock()
        let finalByteCount = receivedByteCount
        lock.unlock()
        XCTAssertEqual(finalByteCount, payloadSize)
    }

    func testBridgeIdleWatchdogCancelsStalledTransferAndNotifiesRemote() throws {
        let exitExpectation = expectation(description: "onExit")
        let lock = NSLock()
        var output = Data()
        var reportedReason: ZModemBridgeEndReason?

        // stdin 挂着不写、`cat` 无输出 → 空转，看门狗必须触发。
        let bridge = try ZModemBridgeProcess(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [],
            currentDirectory: nil,
            idleTimeout: 0.5,
            onOutput: { bytes in
                lock.lock()
                output.append(contentsOf: bytes)
                lock.unlock()
            },
            onProgress: { _ in },
            onExit: { _, reason in
                lock.lock()
                reportedReason = reason
                lock.unlock()
                exitExpectation.fulfill()
            }
        )

        wait(for: [exitExpectation], timeout: 10)
        XCTAssertEqual(bridge.endReason, .timedOut)
        lock.lock()
        let finalOutput = output
        let finalReason = reportedReason
        lock.unlock()
        XCTAssertEqual(finalReason, .timedOut)
        // 远端要收到 ZMODEM cancel 连发（CAN×8），否则远端 rz/sz 挂死。
        XCTAssertTrue(finalOutput.contains(0x18))
    }

    func testBridgeUserCancelTerminatesProcessAndReportsReason() throws {
        let exitExpectation = expectation(description: "onExit")
        let echoExpectation = expectation(description: "echo")
        let payload = Array("hello zmodem".utf8)
        let lock = NSLock()
        var output = Data()
        var reportedReason: ZModemBridgeEndReason?
        var didSignalEcho = false

        let bridge = try ZModemBridgeProcess(
            executableURL: URL(fileURLWithPath: "/bin/cat"),
            arguments: [],
            currentDirectory: nil,
            idleTimeout: 30,
            onOutput: { bytes in
                lock.lock()
                output.append(contentsOf: bytes)
                let shouldSignal = output.count >= payload.count && !didSignalEcho
                if shouldSignal { didSignalEcho = true }
                lock.unlock()
                if shouldSignal { echoExpectation.fulfill() }
            },
            onProgress: { _ in },
            onExit: { _, reason in
                lock.lock()
                reportedReason = reason
                lock.unlock()
                exitExpectation.fulfill()
            }
        )

        bridge.acceptRemoteData(payload)
        wait(for: [echoExpectation], timeout: 10)

        bridge.cancel(reason: .userCancelled)
        wait(for: [exitExpectation], timeout: 10)
        lock.lock()
        let finalOutput = output
        let finalReason = reportedReason
        lock.unlock()
        XCTAssertEqual(finalReason, .userCancelled)
        XCTAssertEqual(Array(finalOutput.prefix(payload.count)), payload)
    }
}
