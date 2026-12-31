import Foundation

nonisolated enum OpsFailure: String, LocalizedError, Equatable, Codable, Sendable {
    case busy, notReady, disconnected, changed, invalid, rejected, timeout, unverified, cancelled, tracking

    var errorDescription: String? { L10n.string("ops.failure.\(rawValue)") }
}

struct OpsIdentity: Equatable {
    let host: String
    let user: String
    let uid: Int
    let shell: String

    init?(_ report: TerminalShellReportedContext) {
        guard let host = report.host, !host.isEmpty, let user = report.user, !user.isEmpty,
              let uid = report.uid, let path = report.shell else { return nil }
        let shell = URL(fileURLWithPath: path).lastPathComponent
        guard ["bash", "zsh"].contains(shell) else { return nil }
        self.host = host
        self.user = user
        self.uid = uid
        self.shell = shell
    }
}

struct OpsReceipt: Equatable {
    let code: Int32
    let reading: Int?
}

/// One outstanding write per tab. Echoes, a successful PTY write and a generic
/// prompt are all insufficient to complete a step.
final class PlaybookChannel {
    private(set) var identity: OpsIdentity?
    private(set) var ready = false
    private(set) var reserved = false
    private(set) var failure: OpsFailure?
    private(set) var completed: OpsReceipt?
    private var pending: UUID?
    private var receipt: OpsReceipt?
    private var promptCode: Int32?
    private var acknowledged = false

    private(set) var inputRevision = UUID()

    func invalidate() {
        inputRevision = UUID()
        ready = false
        promptCode = nil
        if reserved { failure = .changed }
    }

    func reserve() throws {
        guard !reserved, ready, identity != nil else { throw OpsFailure.notReady }
        failure = nil
        reserved = true
    }

    func begin(_ id: UUID) throws {
        guard reserved, ready, failure == nil else { throw failure ?? .notReady }
        ready = false
        pending = id
        completed = nil
        receipt = nil
        promptCode = nil
        acknowledged = false
    }

    func accepts(_ id: UUID) -> Bool { reserved && pending == id && failure == nil }

    func acknowledge(_ id: UUID, success: Bool) {
        guard accepts(id) else { return }
        if !success { failure = .rejected; return }
        acknowledged = true
        settle()
    }

    func receive(_ event: TerminalShellIntegrationEvent) {
        switch event {
        case .commandStarted:
            ready = false
            promptCode = nil
        case .playbookStep(let id, let code, let value):
            guard accepts(id) else { return }
            guard receipt == nil else { failure = .unverified; return }
            receipt = OpsReceipt(code: code, reading: value)
        case .commandFinished(let code):
            promptCode = code
            if pending != nil && receipt?.code != code { failure = .unverified }
        case .executionContext(let report):
            let observed = OpsIdentity(report)
            if reserved && observed != identity { failure = .changed }
            identity = observed
            ready = observed != nil && promptCode != nil
            promptCode = nil
            settle()
        case .shellDetected: break
        }
    }

    private func settle() {
        guard pending != nil, acknowledged, ready, failure == nil, let receipt else { return }
        completed = receipt
        pending = nil
    }

    func clearPending() {
        if pending != nil { ready = false }
        pending = nil
        receipt = nil
        completed = nil
        reserved = false
        failure = nil
    }
}

struct OpsCommand {
    let id = UUID()
    let text: String
    let metric: OpsMetric?

    // One physical line for readline/ZLE. eval runs in the existing shell so
    // cd and environment changes persist. The status helper runs in a subshell.
    func wire() throws -> [UInt8] {
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({
            !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t"
        }) else { throw OpsFailure.invalid }
        let escaped = text.replacingOccurrences(of: "'", with: "'\\''")
            .replacingOccurrences(of: "\n", with: "'$'\\n''")
            .replacingOccurrences(of: "\t", with: "'$'\\t''")
        let script = "builtin eval '\(escaped)'"
        let format = "'\\033]777;MuseTerm;ops=\(id.uuidString),%d,%s\\a'"
        let run: String
        if let metric {
            guard text == metric.command else { throw OpsFailure.invalid }
            run = "( mt_v=$(\(script)); mt_rc=$?; case \"$mt_v\" in *[^0-9]*) mt_v='' ;; esac; " +
                "builtin printf \(format) \"$mt_rc\" \"$mt_v\"; exit \"$mt_rc\" )"
        } else {
            run = "\(script); ( mt_rc=$?; builtin printf \(format) \"$mt_rc\" ''; exit \"$mt_rc\" )"
        }
        return Array((run + "\r").utf8)
    }
}
