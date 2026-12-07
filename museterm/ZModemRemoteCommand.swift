import Foundation

/// Unique control lines never appear verbatim in the command's terminal echo.
struct ZModemRemoteCommand {
    let readyMarker: String
    let missingMarker: String
    let unsupportedMarker: String
    let doneMarker: String
    let command: String

    static let transmitWindowBytes = 32_768
    static let uploadArguments = ["-b", "-e", "-vv", "-w", String(transmitWindowBytes), "--"]

    init(kind: TerminalFileTransferKind, remotePath: String? = nil) {
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let prefix = "__MUSETERM_ZMODEM_\(kind == .upload ? "UPLOAD" : "DOWNLOAD")"
        readyMarker = "\(prefix)_READY_\(nonce)__"
        missingMarker = "\(prefix)_MISSING_\(nonce)__"
        unsupportedMarker = "\(prefix)_MOSH_\(nonce)__"
        doneMarker = "\(prefix)_DONE_\(nonce)__"
        func emit(_ suffix: String) -> String {
            "printf '\\n%s_%s__\\n' '\(prefix)_\(suffix)' '\(nonce)'"
        }
        let tool = kind == .upload ? "rz" : "sz"
        let transfer = kind == .upload ? "rz -E" : "sz -e -- \(Self.quote(remotePath ?? ""))"
        // A dedicated POSIX shell also works when the current prompt is fish.
        // Its EXIT trap owns DONE; cancellation cannot skip a parent-shell tail.
        let body = "trap \(Self.quote(emit("DONE"))) EXIT; trap 'exit 130' INT TERM; "
            + "if [ -n \"$MOSH_CONNECTION\" ] || [ -n \"$MOSH_SERVER_NETWORKID\" ]; then \(emit("MOSH")); "
            + "elif command -v \(tool) >/dev/null 2>&1; then \(emit("READY")); \(transfer); "
            + "else \(emit("MISSING")); fi"
        command = "sh -c \(Self.interactiveArgument(body))\n"
    }

    // POSIX single-quote splicing preserves backslashes in bash/zsh but fish
    // interprets some of those sequences. Escape metacharacters as an unquoted
    // word instead, so all three shells pass the identical program to sh.
    private static func interactiveArgument(_ value: String) -> String {
        value.unicodeScalars.map { scalar in
            let character = String(scalar)
            if CharacterSet.alphanumerics.contains(scalar) || "_./-".unicodeScalars.contains(scalar) {
                return character
            }
            if scalar.value == 10 || scalar.value == 13 || scalar.value == 9 { return "'" + character + "'" }
            return "\\" + character
        }.joined()
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Finds a marker only when it is a complete output line, never in command echo.
enum ZModemControlLine {
    static func range(of marker: [UInt8], in bytes: [UInt8]) -> Range<Int>? {
        guard !marker.isEmpty else { return nil }
        for ending: [UInt8] in [[13, 10], [10]] {
            let line = marker + ending
            if bytes.starts(with: line) { return 0..<line.count }
            let surrounded = [UInt8(10)] + line
            if let range = bytes.firstRange(of: surrounded) { return range }
        }
        return nil
    }
}

/// Retain only a possible split control line. Once DONE arrives, callers can
/// immediately release the shell output following it, including in the same read.
final class ZModemRemoteBoundary {
    struct Output {
        let protocolBytes: [UInt8]
        let shellBytes: [UInt8]
    }

    let id = UUID()
    private let marker: [UInt8]
    private var pending: [UInt8] = []
    private(set) var finished = false

    init(marker: String) { self.marker = Array(marker.utf8) }

    func accept(_ bytes: [UInt8]) -> Output {
        guard !finished else { return Output(protocolBytes: [], shellBytes: bytes) }
        pending.append(contentsOf: bytes)
        if let range = ZModemControlLine.range(of: marker, in: pending) {
            finished = true
            let result = Output(protocolBytes: Array(pending[..<range.lowerBound]),
                                shellBytes: Array(pending[range.upperBound...]))
            pending.removeAll()
            return result
        }
        guard !pending.isEmpty else { return Output(protocolBytes: [], shellBytes: []) }
        // Hold only a suffix which could become an incomplete DONE line. Plain
        // protocol bytes are released immediately; no timer hides shell output.
        let candidates = [marker, [UInt8(10)] + marker]
        let retained = (1...min(pending.count, marker.count + 2)).reversed().first { count in
            candidates.contains { ($0 + [13, 10]).starts(with: pending.suffix(count)) }
        } ?? 0
        let output = Array(pending.dropLast(retained))
        pending = Array(pending.suffix(retained))
        return Output(protocolBytes: output, shellBytes: [])
    }
}
