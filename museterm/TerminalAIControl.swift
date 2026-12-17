import AppKit
import Foundation
import SwiftUI

enum TerminalAIControlError: LocalizedError, Equatable {
    case owned
    case retake
    case retakeWithReason(String)
    case busy
    case inputRejected
    case runtimeDisconnected
    case safetyMultilineRejected(Int)
    case safetyDangerousCommandRejected(String)
    case zmodemActive
    case inputQueueFull
    case epochChanged
    case explicitUUIDRequired
    case invalidIdempotencyKey
    case idempotencyConflict
    case resumeDenied(String)

    static let resumeDeniedPrefix = "resume_denied_"

    static func resumeDeniedReason(from error: Error) -> String? {
        if case let TerminalAIControlError.resumeDenied(reason) = error {
            return reason
        }
        if case let TerminalRuntimeConnectionError.rejected(code) = error,
           code.hasPrefix(resumeDeniedPrefix) {
            return String(code.dropFirst(resumeDeniedPrefix.count))
        }
        return nil
    }

    static func localizedReleaseReason(_ reason: String) -> String {
        switch reason {
        case "lease_expired": return L10n.string("ai_control.release_reason.lease_expired")
        case "human_unlock": return L10n.string("ai_control.release_reason.human_unlock")
        case "human_input": return L10n.string("ai_control.release_reason.human_input")
        case "process_exited": return L10n.string("ai_control.release_reason.process_exited")
        case "agent_attached": return L10n.string("ai_control.release_reason.agent_attached")
        case "ssh_context_changed": return L10n.string("ai_control.release_reason.ssh_context_changed")
        case "context_revoked": return L10n.string("ai_control.release_reason.context_revoked")
        case "tab_closed": return L10n.string("ai_control.release_reason.tab_closed")
        case "released": return L10n.string("ai_control.release_reason.released")
        case "backend_released": return L10n.string("ai_control.release_reason.backend_released")
        case "owner_mismatch": return L10n.string("ai_control.resume_denied.owner_mismatch")
        case "other_owner": return L10n.string("ai_control.resume_denied.other_owner")
        case "already_controlled": return L10n.string("ai_control.resume_denied.already_controlled")
        case "lease_mismatch": return L10n.string("ai_control.resume_denied.lease_mismatch")
        case "already_consumed": return L10n.string("ai_control.resume_denied.already_consumed")
        case "resume_expired": return L10n.string("ai_control.resume_denied.resume_expired")
        case "not_expired": return L10n.string("ai_control.resume_denied.not_expired")
        case "generation_changed": return L10n.string("ai_control.resume_denied.generation_changed")
        case "busy": return L10n.string("ai_control.error.busy")
        default: return reason
        }
    }

    var errorDescription: String? {
        switch self {
        case .owned: return L10n.string("ai_control.error.owned")
        case .retake: return L10n.string("ai_control.error.retake")
        case .retakeWithReason(let reason):
            return L10n.format("ai_control.error.retake_with_reason", Self.localizedReleaseReason(reason))
        case .busy: return L10n.string("ai_control.error.busy")
        case .inputRejected: return L10n.string("ai_control.error.input_rejected")
        case .runtimeDisconnected: return L10n.string("ai_control.error.runtime_disconnected")
        case .safetyMultilineRejected(let lines):
            return L10n.format("ai_control.error.safety_multiline", lines)
        case .safetyDangerousCommandRejected(let ruleName):
            return L10n.format("ai_control.error.safety_dangerous", ruleName)
        case .zmodemActive: return L10n.string("ai_control.error.zmodem_active")
        case .inputQueueFull: return L10n.string("ai_control.error.input_queue_full")
        case .epochChanged: return L10n.string("ai_control.error.epoch_changed")
        case .explicitUUIDRequired: return L10n.string("ai_control.error.explicit_uuid_required")
        case .invalidIdempotencyKey: return L10n.string("ai_control.error.invalid_idempotency_key")
        case .idempotencyConflict: return L10n.string("ai_control.error.idempotency_conflict")
        case .resumeDenied(let reason):
            return L10n.format("ai_control.error.resume_denied", Self.localizedReleaseReason(reason))
        }
    }
}

struct TerminalAILease: Equatable {
    static let duration: TimeInterval = 120
    let id: UUID
    let owner: String
    var expiresAt: Date

    init(id: UUID = UUID(), owner: String, expiresAt: Date) {
        self.id = id
        self.owner = owner
        self.expiresAt = expiresAt
    }
}

struct TerminalAIControlResumeDiagnostics: Equatable {
    let releaseReason: String?
    let previousOwnerMatches: Bool
    let humanIntervened: Bool
    let canAutoReacquire: Bool
    let deniedReason: String?
}

/// One private, local JSONL file per takeover. Never stores password-mode input.
final class TerminalAIArchive {
    static var directory: URL {
        TerminalToolPaths.rootDirectory.deletingLastPathComponent()
            .appendingPathComponent("AI Archives", isDirectory: true)
    }

    private let handle: FileHandle
    private var pending: [UInt8] = []
    private var suppressed = false
    private var omittingPrivateKey = false
    private static let maximumPendingBytes = 65_536

    init(tabID: UUID, directory: URL = TerminalAIArchive.directory) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("\(tabID)-\(UUID()).jsonl")
        guard manager.createFile(atPath: file.path, contents: nil,
                                 attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: file)
        try event("takeover")
    }

    deinit { try? handle.close() }

    func event(_ kind: String, text: String? = nil) throws {
        var record = ["timestamp": ISO8601DateFormatter().string(from: Date()), "event": kind]
        if let text {
            // Omit the whole sensitive line: a token's quoted value can contain
            // spaces that a pattern-based partial replacement cannot safely bound.
            record["input"] = RunbookSensitiveRedactor.containsSensitiveData(text) ? "[REDACTED]" : text
        }
        var data = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        data.append(0x0A)
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    func record(_ bytes: [UInt8], echoEnabled: Bool) throws {
        guard echoEnabled else {
            pending.removeAll()
            suppressed = !bytes.contains { $0 == 0x0A || $0 == 0x0D }
            try event("hidden_input_omitted")
            return
        }
        for byte in bytes {
            if byte == 0x0A || byte == 0x0D || byte == 0x03 {
                try flush()
            } else if pending.count < Self.maximumPendingBytes && !suppressed {
                pending.append(byte)
            } else {
                pending.removeAll()
                suppressed = true
            }
        }
    }

    func flush() throws {
        let text = String(decoding: pending, as: UTF8.self)
        if text.contains("-----BEGIN ") && text.contains("PRIVATE KEY-----") {
            omittingPrivateKey = true
        }
        if omittingPrivateKey {
            try event("private_key_input_omitted")
            if text.contains("-----END ") && text.contains("PRIVATE KEY-----") {
                omittingPrivateKey = false
            }
        } else if !pending.isEmpty {
            try event("input", text: text)
        }
        if suppressed { try event("input_omitted") }
        pending.removeAll()
        suppressed = false
    }
}

struct TerminalAIControlMask: View {
    @ObservedObject var tab: TerminalSession
    let skin: TerminalVisualSkin
    private let backdropOpacity = 0.04
    private let cardOpacity = 0.55

    var body: some View {
        if tab.aiLease != nil {
            ZStack {
                skin.accent.opacity(backdropOpacity)
                    .contentShape(Rectangle())
                    .onTapGesture { }
                VStack(spacing: 12) {
                    Image(systemName: "sparkles").font(.title)
                    Text(L10n.string("ai_control.locked")).font(.headline)
                    Text(L10n.string("ai_control.description"))
                        .font(.caption).multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                    Button {
                        tab.releaseAIControl(reason: "human_unlock")
                    } label: {
                        Label(L10n.string("ai_control.unlock"), systemImage: "lock.open.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(24)
                .background(Color(nsColor: skin.terminalBackground).opacity(cardOpacity),
                            in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(skin.hairline, lineWidth: 1)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}
