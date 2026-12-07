import Darwin
import Foundation

// ZMODEM (rz/sz) bridge support types, extracted from TerminalHostView so
// the pure logic is unit-testable. The app never implements the ZMODEM
// protocol itself: the remote lrzsz talks to a local lrzsz process, and
// these types shuttle bytes between the PTY and that process.

enum TerminalFileTransferKind: Equatable {
    case upload
    case download
}

enum TerminalFileTransferPhase: Equatable {
    case checkingRemote
    case transferring
    case completed
    case failed
}

struct TerminalFileTransferStatus: Equatable {
    let kind: TerminalFileTransferKind
    let phase: TerminalFileTransferPhase
    let reason: String?
    let progress: TerminalFileTransferProgress?

    var isActive: Bool {
        phase == .checkingRemote || phase == .transferring
    }

    var localizedSummary: String {
        if let reason, phase == .failed {
            return reason
        }

        switch (kind, phase) {
        case (.upload, .checkingRemote):
            return L10n.string("file_transfer.upload.checking")
        case (.upload, .transferring):
            return L10n.string("file_transfer.upload.running")
        case (.upload, .completed):
            return L10n.string("file_transfer.upload.completed")
        case (.upload, .failed):
            return L10n.string("file_transfer.upload.failed")
        case (.download, .checkingRemote):
            return L10n.string("file_transfer.download.checking")
        case (.download, .transferring):
            return L10n.string("file_transfer.download.running")
        case (.download, .completed):
            return L10n.string("file_transfer.download.completed")
        case (.download, .failed):
            return L10n.string("file_transfer.download.failed")
        }
    }

    static func checkingRemote(kind: TerminalFileTransferKind) -> Self {
        Self(kind: kind, phase: .checkingRemote, reason: nil, progress: nil)
    }

    static func transferring(kind: TerminalFileTransferKind, progress: TerminalFileTransferProgress?) -> Self {
        Self(kind: kind, phase: .transferring, reason: nil, progress: progress)
    }

    static func completed(kind: TerminalFileTransferKind, progress: TerminalFileTransferProgress? = nil, fileName: String? = nil) -> Self {
        Self(kind: kind, phase: .completed, reason: nil, progress: TerminalFileTransferProgress(
            percent: 1, fileName: fileName ?? progress?.fileName, detail: nil,
            bytesTransferred: progress?.totalBytes ?? progress?.bytesTransferred,
            totalBytes: progress?.totalBytes, bytesPerSecond: progress?.bytesPerSecond))
    }

    static func failed(kind: TerminalFileTransferKind, reason: String) -> Self {
        Self(kind: kind, phase: .failed, reason: reason, progress: nil)
    }
}

nonisolated struct TerminalFileTransferProgress: Equatable, Sendable {
    let percent: Double?
    let fileName: String?
    let detail: String?
    let bytesTransferred: Int64?
    let totalBytes: Int64?
    let bytesPerSecond: Double?

    init(percent: Double?, fileName: String?, detail: String?, bytesTransferred: Int64? = nil,
         totalBytes: Int64? = nil, bytesPerSecond: Double? = nil) {
        self.percent = percent.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.fileName = fileName
        self.detail = detail
        self.bytesTransferred = bytesTransferred.flatMap { $0 >= 0 ? $0 : nil }
        self.totalBytes = totalBytes.flatMap { $0 >= 0 ? $0 : nil }
        self.bytesPerSecond = bytesPerSecond.flatMap { $0.isFinite && $0 >= 0 && $0 < Double(Int64.max) ? $0 : nil }
    }
}

final class PendingZModemProbe {
    enum Result {
        case ready(initialRemoteBytes: [UInt8])
        case missing
        case unsupported
    }

    let id = UUID()
    let kind: TerminalFileTransferKind
    let startLocalTransfer: ([UInt8]) -> Void
    private let readyMarker: [UInt8]
    private let missingMarker: [UInt8]
    private let unsupportedMarker: [UInt8]
    private var buffer: [UInt8] = []
    private let maxProbeBufferSize = 16_384

    init(
        kind: TerminalFileTransferKind,
        readyMarker: String,
        missingMarker: String,
        unsupportedMarker: String? = nil,
        startLocalTransfer: @escaping ([UInt8]) -> Void
    ) {
        self.kind = kind
        self.readyMarker = Array(readyMarker.utf8)
        self.missingMarker = Array(missingMarker.utf8)
        self.unsupportedMarker = Array((unsupportedMarker ?? "").utf8)
        self.startLocalTransfer = startLocalTransfer
    }

    func acceptRemoteProbeData(_ bytes: [UInt8]) -> Result? {
        buffer.append(contentsOf: bytes)
        if buffer.count > maxProbeBufferSize {
            buffer.removeFirst(buffer.count - maxProbeBufferSize)
        }

        if ZModemControlLine.range(of: unsupportedMarker, in: buffer) != nil {
            return .unsupported
        }

        if ZModemControlLine.range(of: missingMarker, in: buffer) != nil {
            return .missing
        }

        guard let readyRange = ZModemControlLine.range(of: readyMarker, in: buffer) else {
            return nil
        }

        let trailingBytes = Array(buffer[readyRange.upperBound...])
        return .ready(initialRemoteBytes: trailingBytes)
    }
}

final class AutomaticZModemUploadDetector {
    private static let binaryReceiveMarker: [UInt8] = [0x2A, 0x2A, 0x18, 0x42, 0x30, 0x31]
    private static let escapedReceiveMarker = Array("**B01000000".utf8)
    private let maxBufferSize = 256
    private var buffer: [UInt8] = []

    func accept(_ bytes: [UInt8]) -> [UInt8]? {
        buffer.append(contentsOf: bytes)
        if buffer.count > maxBufferSize {
            buffer.removeFirst(buffer.count - maxBufferSize)
        }

        for marker in [Self.binaryReceiveMarker, Self.escapedReceiveMarker] {
            if let range = buffer.firstRange(of: marker) {
                let markerStart = range.lowerBound
                return Array(buffer[markerStart...])
            }
        }
        return nil
    }

    func reset() {
        buffer.removeAll(keepingCapacity: true)
    }
}

extension Array where Element == UInt8 {
    func firstRange(of marker: [UInt8]) -> Range<Int>? {
        guard !marker.isEmpty, marker.count <= count else { return nil }
        for index in 0...(count - marker.count) {
            if self[index..<(index + marker.count)].elementsEqual(marker) {
                return index..<(index + marker.count)
            }
        }
        return nil
    }
}

struct ZModemDownloadPlan {
    let remoteBasename: String
    let destinationFile: URL
    let temporaryDirectory: URL

    init(remotePath: String, destinationFile: URL) throws {
        let remoteBasename = try Self.filename(from: remotePath)

        let temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MuseTermZModem", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        self.remoteBasename = remoteBasename
        self.destinationFile = destinationFile
        self.temporaryDirectory = temporaryDirectory
    }

    @discardableResult
    func moveDownloadedFileToDestination() throws -> URL {
        let expected = temporaryDirectory.appendingPathComponent(remoteBasename)
        let source: URL
        if FileManager.default.fileExists(atPath: expected.path) {
            source = expected
        } else {
            let receivedFiles = try FileManager.default.contentsOfDirectory(
                at: temporaryDirectory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ).filter { url in
                (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            guard let first = receivedFiles.first else {
                throw NSError(
                    domain: "MuseTermZModem",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: L10n.string("file_transfer.error.download_missing")]
                )
            }
            source = first
        }

        let destinationDirectory = destinationFile.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        for index in 1...Self.maximumFilenameAttempts {
            let candidate = index == 1 ? destinationFile : numberedDestination(index)
            do {
                try FileManager.default.moveItem(at: source, to: candidate)
                return candidate
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                // A same-name file appeared before or during the transfer.
                // Keep it intact and retry a non-overwriting move under the next name.
                continue
            }
        }
        throw NSError(domain: "MuseTermZModem", code: 3,
                      userInfo: [NSLocalizedDescriptionKey: L10n.string("file_transfer.error.filename_conflict")])
    }

    private static let maximumFilenameAttempts = 1_000

    private func numberedDestination(_ index: Int) -> URL {
        let ext = destinationFile.pathExtension
        let stem = ext.isEmpty ? destinationFile.lastPathComponent : destinationFile.deletingPathExtension().lastPathComponent
        let suffix = ext.isEmpty ? "" : "." + ext
        return destinationFile.deletingLastPathComponent().appendingPathComponent("\(stem) (\(index))\(suffix)")
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: temporaryDirectory)
    }

    static func filename(from remotePath: String) throws -> String {
        let trimmed = remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.split(separator: "/", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        guard !name.isEmpty, name != ".", name != "..", !name.contains("\0") else {
            throw NSError(domain: "MuseTermZModem", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: L10n.string("file_transfer.error.remote_basename")])
        }
        return name
    }
}

nonisolated final class ZModemProgressParser {
    private var pending = Data()
    private var expectedFileSizes: [String: [Int64]]
    private var fileName: String?
    private var current: Int64?
    private var total: Int64?
    private var speed: Double?
    private var percent: Double?
    private var latest: TerminalFileTransferProgress?
    private static let maximumBufferedBytes = 8_192
    private static let bytesPattern = try? NSRegularExpression(pattern: #"(?i)Bytes\s+(?:sent|received):\s*(\d+)(?:\s*/\s*(\d+))?"#)
    private static let speedPattern = try? NSRegularExpression(pattern: #"(?i)\bBPS:\s*(\d+(?:\.\d+)?)"#)
    private static let percentPattern = try? NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d+)?)\s*%"#)

    init(expectedFileSizes: [String: [Int64]] = [:]) {
        self.expectedFileSizes = expectedFileSizes
        if expectedFileSizes.values.reduce(0, { $0 + $1.count }) == 1 {
            total = expectedFileSizes.values.first?.first
        }
    }

    func accept(stderrData: Data) -> TerminalFileTransferProgress? {
        pending.append(stderrData)
        var changed: TerminalFileTransferProgress?
        while let end = pending.firstIndex(where: { $0 == 13 || $0 == 10 }) {
            let line = pending[..<end]
            pending.removeSubrange(...end)
            if let progress = process(Data(line)) { changed = progress }
        }
        if pending.count > Self.maximumBufferedBytes { pending = pending.suffix(Self.maximumBufferedBytes) }
        return changed
    }

    func finish() -> TerminalFileTransferProgress? {
        if !pending.isEmpty {
            let tail = pending
            pending.removeAll()
            _ = process(tail)
        }
        return latest
    }

    private func process(_ data: Data) -> TerminalFileTransferProgress? {
        let decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let line = decoded.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        for prefix in ["Sending:", "Receiving:"] where line.lowercased().hasPrefix(prefix.lowercased()) {
            let name = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            fileName = URL(fileURLWithPath: name).lastPathComponent
            current = 0
            speed = nil
            percent = nil
            total = nil
            if let fileName, var sizes = expectedFileSizes[fileName], !sizes.isEmpty {
                total = sizes.removeFirst()
                expectedFileSizes[fileName] = sizes
            }
            return snapshot(detail: line)
        }
        var recognized = false
        if let match = Self.match(Self.bytesPattern, line), let value = Self.group(match, 1, line).flatMap(Int64.init) {
            current = value
            if let denominator = Self.group(match, 2, line).flatMap(Int64.init) { total = denominator }
            if let total, total > 0 { percent = Double(value) / Double(total) }
            recognized = true
        }
        if let match = Self.match(Self.percentPattern, line),
           let value = Self.group(match, 1, line).flatMap(Double.init) {
            percent = value / 100
            recognized = true
        }
        if let match = Self.match(Self.speedPattern, line),
           let value = Self.group(match, 1, line).flatMap(Double.init) {
            speed = value
            recognized = true
        }
        return recognized ? snapshot(detail: line) : nil
    }

    private func snapshot(detail: String) -> TerminalFileTransferProgress {
        let progress = TerminalFileTransferProgress(percent: percent, fileName: fileName, detail: detail,
            bytesTransferred: current, totalBytes: total, bytesPerSecond: speed)
        latest = progress
        return progress
    }

    private static func match(_ regex: NSRegularExpression?, _ line: String) -> NSTextCheckingResult? {
        regex?.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line))
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, _ line: String) -> String? {
        guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: line) else { return nil }
        return String(line[range])
    }
}

enum ZModemBridgeEndReason: Equatable {
    case none
    case userCancelled
    case timedOut
    case inputRejected
}

final class ZModemBridgeProcess {
    /// ZMODEM cancel burst (8×CAN) followed by backspaces, the same abort
    /// sequence lrzsz itself sends. Sent to the remote so its rz/sz stops
    /// instead of leaving the remote shell hung.
    static let remoteCancelSequence: [UInt8] =
        Array(repeating: 0x18, count: 8) + Array(repeating: 0x08, count: 8)

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private let writeQueue = DispatchQueue(label: "app.museterm.zmodem.stdin")
    private let outputQueue = DispatchQueue(label: "app.museterm.zmodem.stdout")
    private let progressQueue = DispatchQueue(label: "app.museterm.zmodem.progress")
    private let progressParser: ZModemProgressParser
    private var lastProgressDelivery: TimeInterval = 0
    private static let progressReadByteCount = 4_096
    private static let progressPublishInterval: TimeInterval = 0.1
    private let stateLock = NSLock()
    private var endReasonValue: ZModemBridgeEndReason = .none
    private var lastActivity = Date()
    private var didFinish = false
    private var acceptingRemoteBytes = true
    private var watchdog: DispatchSourceTimer?
    private var stdoutEnded = false
    private var stderrEnded = false
    private var processExitCode: Int32?
    static let outputChunkByteCount = 16_384

    let idleTimeout: TimeInterval
    private let acknowledgementTimeout: TimeInterval
    private let onAcknowledgedOutput: (([UInt8], @escaping (SessionTunnelInputResult) -> Void) -> Void)?
    private let onOutput: ([UInt8]) -> Void
    private let onProgress: (TerminalFileTransferProgress) -> Void
    private let onExit: (Int32, ZModemBridgeEndReason) -> Void

    init(
        executableURL: URL,
        arguments: [String],
        currentDirectory: URL?,
        idleTimeout: TimeInterval = 30,
        acknowledgementTimeout: TimeInterval = 10,
        onOutput: @escaping ([UInt8]) -> Void,
        onAcknowledgedOutput: (([UInt8], @escaping (SessionTunnelInputResult) -> Void) -> Void)? = nil,
        onProgress: @escaping (TerminalFileTransferProgress) -> Void,
        onExit: @escaping (Int32, ZModemBridgeEndReason) -> Void
    ) throws {
        self.idleTimeout = idleTimeout
        self.acknowledgementTimeout = acknowledgementTimeout
        self.onAcknowledgedOutput = onAcknowledgedOutput
        self.onOutput = onOutput
        self.onProgress = onProgress
        self.onExit = onExit
        self.progressParser = ZModemProgressParser(expectedFileSizes: Self.uploadFileSizes(arguments))

        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        if let currentDirectory {
            process.currentDirectoryURL = currentDirectory
        }

        process.terminationHandler = { [weak self] process in
            self?.handleTermination(exitCode: process.terminationStatus)
        }

        try process.run()
        startOutputPump()
        startProgressPump()
        startWatchdog()
    }

    private static func uploadFileSizes(_ arguments: [String]) -> [String: [Int64]] {
        guard let separator = arguments.firstIndex(of: "--") else { return [:] }
        var sizes: [String: [Int64]] = [:]
        for path in arguments.dropFirst(separator + 1) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular,
                  let size = attributes[.size] as? NSNumber else { continue }
            sizes[URL(fileURLWithPath: path).lastPathComponent, default: []].append(size.int64Value)
        }
        return sizes
    }

    private func startProgressPump() {
        progressQueue.async { [self] in
            let handle = stderrPipe.fileHandleForReading
            var buffer = [UInt8](repeating: 0, count: Self.progressReadByteCount)
            while true {
                let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { break }
                if let progress = progressParser.accept(stderrData: Data(buffer.prefix(count))) {
                    publishProgress(progress)
                }
            }
            if let final = progressParser.finish() { publishProgress(final, force: true) }
            handle.closeFile()
            stateLock.lock()
            stderrEnded = true
            let exitCode = stdoutEnded ? processExitCode : nil
            stateLock.unlock()
            if let exitCode { finishOnce(exitCode: exitCode) }
        }
    }

    private func publishProgress(_ progress: TerminalFileTransferProgress, force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastProgressDelivery >= Self.progressPublishInterval else { return }
        lastProgressDelivery = now
        onProgress(progress)
    }

    private func startOutputPump() {
        outputQueue.async { [self] in
            let handle = stdoutPipe.fileHandleForReading
            var buffer = [UInt8](repeating: 0, count: Self.outputChunkByteCount)
            while true {
                let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                if count < 0 && errno == EINTR { continue }
                if count <= 0 { break }
                let bytes = Array(buffer.prefix(count))
                if !sendAcknowledged(bytes) {
                    stateLock.lock()
                    if endReasonValue == .none { endReasonValue = .inputRejected }
                    acceptingRemoteBytes = false
                    stateLock.unlock()
                    if process.isRunning { process.terminate() }
                    break
                }
                touchActivity()
            }
            handle.closeFile()
            stateLock.lock()
            stdoutEnded = true
            let exitCode = stderrEnded ? processExitCode : nil
            stateLock.unlock()
            if let exitCode { finishOnce(exitCode: exitCode) }
        }
    }

    private func sendAcknowledged(_ bytes: [UInt8]) -> Bool {
        guard let onAcknowledgedOutput else { onOutput(bytes); return true }
        let signal = DispatchSemaphore(value: 0)
        let resultLock = NSLock()
        var acknowledged = false
        var accepted = false
        onAcknowledgedOutput(bytes) { result in
            resultLock.lock()
            guard !acknowledged else { resultLock.unlock(); return }
            acknowledged = true
            if case .accepted = result { accepted = true }
            resultLock.unlock()
            signal.signal()
        }
        guard signal.wait(timeout: .now() + acknowledgementTimeout) == .success else { return false }
        resultLock.lock()
        defer { resultLock.unlock() }
        return accepted
    }

    var endReason: ZModemBridgeEndReason {
        stateLock.lock()
        defer { stateLock.unlock() }
        return endReasonValue
    }

    func acceptRemoteData(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        stateLock.lock()
        let accepting = acceptingRemoteBytes
        stateLock.unlock()
        guard accepting else { return }
        let data = Data(bytes)
        writeQueue.async { [weak self] in
            guard let self else { return }
            do {
                try self.stdinPipe.fileHandleForWriting.write(contentsOf: data)
                self.touchActivity()
            } catch {
                self.stateLock.lock()
                self.acceptingRemoteBytes = false
                self.stateLock.unlock()
                self.stdinPipe.fileHandleForWriting.closeFile()
                if self.process.isRunning {
                    self.process.terminate()
                }
            }
        }
    }

    /// Abort the transfer: remember why, ask the remote rz/sz to stop
    /// (cancel burst) and terminate the local process. Completion is
    /// reported through the normal `onExit` path.
    func cancel(reason: ZModemBridgeEndReason) {
        stateLock.lock()
        if endReasonValue == .none {
            endReasonValue = reason
        }
        acceptingRemoteBytes = false
        stateLock.unlock()
        onOutput(Self.remoteCancelSequence)
        if process.isRunning {
            process.terminate()
        }
    }

    private func touchActivity() {
        stateLock.lock()
        lastActivity = Date()
        stateLock.unlock()
    }

    private func startWatchdog() {
        guard idleTimeout > 0 else { return }
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        let interval = max(idleTimeout / 4, 0.25)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.checkIdle()
        }
        watchdog = timer
        timer.resume()
    }

    /// A transfer with no bytes moving in either direction is dead (remote
    /// killed mid-frame, wedged handshake, …). Without this the terminal
    /// swallows every byte forever and the sidebar spins indefinitely.
    private func checkIdle() {
        stateLock.lock()
        guard !didFinish, endReasonValue == .none,
              Date().timeIntervalSince(lastActivity) >= idleTimeout else {
            stateLock.unlock()
            return
        }
        endReasonValue = .timedOut
        acceptingRemoteBytes = false
        stateLock.unlock()
        onOutput(Self.remoteCancelSequence)
        if process.isRunning {
            process.terminate()
        }
    }

    private func handleTermination(exitCode: Int32) {
        stateLock.lock()
        acceptingRemoteBytes = false
        processExitCode = exitCode
        let drained = stdoutEnded && stderrEnded
        stateLock.unlock()
        watchdog?.cancel()
        watchdog = nil
        stdinPipe.fileHandleForWriting.closeFile()
        // stdout EOF and the last transport ACK must both precede onExit.
        // A single bounded reader owns stdout; termination never races a second
        // readDataToEndOfFile against a readability handler.
        if drained { finishOnce(exitCode: exitCode) }
    }

    private func finishOnce(exitCode: Int32) {
        stateLock.lock()
        guard !didFinish else {
            stateLock.unlock()
            return
        }
        didFinish = true
        let reason = endReasonValue
        stateLock.unlock()
        onExit(exitCode, reason)
    }
}

enum ZModemLocalTool {
    static func executable(named name: String) -> URL? {
        searchDirectories
            .lazy
            .map { $0.appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static var searchDirectories: [URL] {
        let pathDirectories = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0), isDirectory: true) }

        let commonDirectories = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ].map { URL(fileURLWithPath: $0, isDirectory: true) }

        var seen = Set<String>()
        return (pathDirectories + commonDirectories).filter { url in
            let key = url.standardizedFileURL.path
            guard !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }
}
