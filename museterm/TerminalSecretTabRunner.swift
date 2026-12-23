import AppKit
import Foundation
import SwiftUI

nonisolated enum TerminalSecretSlotEncoding: String, Codable, Equatable, Sendable {
    case raw = "raw"
    case jsonString = "json_string"
    case base64 = "base64"
    case shellSingle = "shell_single"

    func encode(_ secret: String) -> String {
        switch self {
        case .raw:
            return secret
        case .jsonString:
            guard let data = try? JSONEncoder().encode(secret),
                  let quoted = String(data: data, encoding: .utf8),
                  quoted.count >= 2 else {
                return secret
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                    .replacingOccurrences(of: "\n", with: "\\n")
                    .replacingOccurrences(of: "\r", with: "\\r")
                    .replacingOccurrences(of: "\t", with: "\\t")
            }
            return String(quoted.dropFirst().dropLast())
        case .base64:
            return Data(secret.utf8).base64EncodedString()
        case .shellSingle:
            return secret.replacingOccurrences(of: "'", with: "'\\''")
        }
    }
}

nonisolated struct TerminalSecretTabBinding: Equatable, Sendable {
    let slot: String
    let reference: String
    let secretID: UUID
    let encoding: TerminalSecretSlotEncoding
}

nonisolated enum TerminalSecretTabError: String, Error, Equatable, Sendable {
    case invalidCommand = "invalid_secret_command"
    case invalidBindings = "invalid_secret_binding"
    case plaintextRejected = "secret_plaintext_rejected"
    case denied = "secret_run_denied"
    case cancelled = "secret_approval_cancelled"
    case secretNotFound = "secret_not_found"
    case secretProtectedInput = "secret_protected_input_unsupported"
    case expired = "secret_request_expired"
    case busy = "secret_request_busy"
    case tabUnavailable = "tab_unavailable"
}

nonisolated struct TerminalSecretTabExpansion: Equatable, Sendable {
    let expandedBytes: [UInt8]
    let redactedBytes: [UInt8]
    let redactedCommand: String
    let valuesToRedact: [String]
}

nonisolated struct TerminalSecretTabCommandSpec: Equatable, Sendable {
    static let maxCommandBytes = 16_384
    static let maxBindings = 8
    static let maxPurposeLength = 200
    private static let slotNamePattern = #"^[A-Za-z_][A-Za-z0-9_-]{0,63}$"#
    private static let placeholderPattern = #"\{\{([A-Za-z_][A-Za-z0-9_-]{0,63})\}\}"#
    private static let referencePrefix = "muse-secret-ref:"

    let command: String
    let bindings: [TerminalSecretTabBinding]
    let submit: Bool
    let purpose: String?

    init(
        command: String,
        rawBindings: [String: String],
        rawEncodings: [String: String]? = nil,
        submit: Bool = true,
        purpose: String? = nil
    ) throws {
        guard !command.isEmpty,
              command.utf8.count <= Self.maxCommandBytes,
              !command.contains("\0") else {
            throw TerminalSecretTabError.invalidCommand
        }
        guard !rawBindings.isEmpty, rawBindings.count <= Self.maxBindings else {
            throw TerminalSecretTabError.invalidBindings
        }
        let slotRegex = try NSRegularExpression(pattern: Self.slotNamePattern)
        var parsedBindings: [TerminalSecretTabBinding] = []
        for (slot, reference) in rawBindings.sorted(by: { $0.key < $1.key }) {
            let range = NSRange(slot.startIndex..., in: slot)
            guard slotRegex.firstMatch(in: slot, range: range) != nil,
                  reference.hasPrefix(Self.referencePrefix),
                  let secretID = UUID(uuidString: String(reference.dropFirst(Self.referencePrefix.count))) else {
                throw TerminalSecretTabError.invalidBindings
            }
            let rawEncoding = rawEncodings?[slot]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "raw"
            guard let encoding = TerminalSecretSlotEncoding(rawValue: rawEncoding) else {
                throw TerminalSecretTabError.invalidBindings
            }
            parsedBindings.append(TerminalSecretTabBinding(
                slot: slot,
                reference: reference.lowercased(),
                secretID: secretID,
                encoding: encoding
            ))
        }
        let declaredSlots = Set(parsedBindings.map(\.slot))
        let usedSlots = Self.extractPlaceholders(from: command)
        guard !usedSlots.isEmpty, usedSlots == declaredSlots else {
            throw TerminalSecretTabError.invalidBindings
        }
        let safeCommand = TerminalSecretBoundary.placeholderSafeCommandText(command, declaredSlots: declaredSlots)
        guard !TerminalSecretBoundary.containsCredential(safeCommand) else {
            throw TerminalSecretTabError.plaintextRejected
        }
        if let purpose {
            let trimmed = purpose.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.count > Self.maxPurposeLength || trimmed.rangeOfCharacter(from: .controlCharacters) != nil {
                throw TerminalSecretTabError.invalidCommand
            }
            if TerminalSecretBoundary.containsCredential(trimmed) {
                throw TerminalSecretTabError.plaintextRejected
            }
            self.purpose = trimmed.isEmpty ? nil : trimmed
        } else {
            self.purpose = nil
        }
        self.command = command
        self.bindings = parsedBindings
        self.submit = submit
    }

    static func extractPlaceholders(from command: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: placeholderPattern) else { return [] }
        let range = NSRange(command.startIndex..., in: command)
        var slots: Set<String> = []
        for match in regex.matches(in: command, range: range) {
            if let slotRange = Range(match.range(at: 1), in: command) {
                slots.insert(String(command[slotRange]))
            }
        }
        return slots
    }

    var riskWarnings: [String] {
        Self.riskWarnings(for: command)
    }

    static func riskWarnings(for command: String) -> [String] {
        let checks: [(pattern: String, key: String)] = [
            (#"(?i)(?:^|[;&|\s(])(?:echo|printf|base64|xxd|hexdump|od|strings)\b"#,
             "mcp.secret_run.risk.print"),
            (#"(?i)(?:^|[;&|\s(])(?:env|printenv|cat|head|tail|less|more)\b"#,
             "mcp.secret_run.risk.dump"),
            (#"(?i)(?:^|[;&|\s(])(?:curl|wget|nc|ncat|netcat|socat|scp|rsync)\b"#,
             "mcp.secret_run.risk.network"),
            (#"(?i)(?:^|[;&|\s(])(?:python3?|ruby|perl|node|php)\b"#,
             "mcp.secret_run.risk.interpreter"),
            (#"(?:^|[^0-9])>{1,2}|\btee\b"#,
             "mcp.secret_run.risk.redirect"),
        ]
        var warnings: [String] = []
        let range = NSRange(command.startIndex..., in: command)
        for (pattern, key) in checks {
            if let regex = try? NSRegularExpression(pattern: pattern),
               regex.firstMatch(in: command, range: range) != nil {
                warnings.append(L10n.string(key))
            }
        }
        return warnings
    }

    func expand(
        secretsBySlot: [String: String],
        secretNamesBySlot: [String: String]
    ) throws -> TerminalSecretTabExpansion {
        var expanded = command
        var redacted = command
        var valuesToRedact: [String] = []
        for binding in bindings {
            guard let rawSecret = secretsBySlot[binding.slot], !rawSecret.isEmpty else {
                throw TerminalSecretTabError.secretNotFound
            }
            let encoded = binding.encoding.encode(rawSecret)
            let token = "{{\(binding.slot)}}"
            let displayName = secretNamesBySlot[binding.slot] ?? binding.slot
            expanded = expanded.replacingOccurrences(of: token, with: encoded)
            redacted = redacted.replacingOccurrences(of: token, with: "[REDACTED:\(displayName)]")
            valuesToRedact.append(rawSecret)
            if encoded != rawSecret {
                valuesToRedact.append(encoded)
            }
        }
        // Prefix a leading space for shell history hygiene (bash ignorespace / zsh HIST_IGNORE_SPACE),
        // unless this is a bare single-placeholder interactive prompt (e.g. Password: {{PASS}}).
        let isBarePrompt: Bool = {
            let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
            return bindings.count == 1 && trimmed == "{{\(bindings[0].slot)}}"
        }()
        let finalExpanded: String
        let finalRedacted: String
        if submit, !isBarePrompt, !expanded.hasPrefix(" "), !expanded.hasPrefix("\t") {
            finalExpanded = " " + expanded
            finalRedacted = " " + redacted
        } else {
            finalExpanded = expanded
            finalRedacted = redacted
        }
        guard let expandedBytes = TerminalToolInput.bytes(text: finalExpanded, key: nil, rawBytes: nil, submit: submit),
              let redactedBytes = TerminalToolInput.bytes(text: finalRedacted, key: nil, rawBytes: nil, submit: submit) else {
            throw TerminalSecretTabError.invalidCommand
        }
        return TerminalSecretTabExpansion(
            expandedBytes: expandedBytes,
            redactedBytes: redactedBytes,
            redactedCommand: redacted,
            valuesToRedact: valuesToRedact
        )
    }
}

// MARK: - Native Human-in-the-Loop Secret Request & Tab Execution Dialogs

nonisolated enum MuseTermSecretRequestChoice: Equatable, Sendable {
    case existing(MuseTermSecretEntry)
    case enterNew(name: String, value: String)
    case generateNew(name: String)
    case cancelled
}

nonisolated struct MuseTermSecretRunPreviewBinding: Identifiable, Equatable, Sendable {
    let slot: String
    let displayToken: String
    let secretName: String
    let reference: String
    let encoding: TerminalSecretSlotEncoding
    var id: String { "\(slot):\(reference):\(encoding.rawValue)" }

    init(
        slot: String,
        displayToken: String? = nil,
        secretName: String,
        reference: String,
        encoding: TerminalSecretSlotEncoding
    ) {
        self.slot = slot
        self.displayToken = displayToken ?? "{{\(slot)}}"
        self.secretName = secretName
        self.reference = reference
        self.encoding = encoding
    }
}

nonisolated struct MuseTermSecretRunApprovalRequest: Equatable, Sendable {
    let tabTitle: String
    let command: String
    let purpose: String?
    let bindings: [MuseTermSecretRunPreviewBinding]
    let riskWarnings: [String]
    let allowsTrustInTabSession: Bool
    let forcedReapprovalReason: String?

    init(
        tabTitle: String,
        command: String,
        purpose: String?,
        bindings: [MuseTermSecretRunPreviewBinding],
        riskWarnings: [String],
        allowsTrustInTabSession: Bool = false,
        forcedReapprovalReason: String? = nil
    ) {
        self.tabTitle = tabTitle
        self.command = command
        self.purpose = purpose
        self.bindings = bindings
        self.riskWarnings = riskWarnings
        self.allowsTrustInTabSession = allowsTrustInTabSession
        self.forcedReapprovalReason = forcedReapprovalReason
    }
}

nonisolated struct MuseTermSecretRunApprovalDecision: Equatable, Sendable {
    let approved: Bool
    let trustInTabSession: Bool

    static let cancelled = MuseTermSecretRunApprovalDecision(approved: false, trustInTabSession: false)
}

private final class SecretPromptWindowBox<Result: Sendable>: @unchecked Sendable {
    var window: NSWindow?
    var delegate: SecretPromptWindowCloseDelegate?
    var settled = false
    var finish: ((Result) -> Void)?
}

private final class SecretPromptWindowCloseDelegate: NSObject, NSWindowDelegate {
    let onClose: () -> Void
    init(onClose: @escaping () -> Void) { self.onClose = onClose }
    func windowWillClose(_ notification: Notification) { onClose() }
}

@MainActor
enum MuseTermSecretPrompts {
    static func requestSecret(
        suggestedName: String,
        purpose: String?,
        existingEntries: [MuseTermSecretEntry]
    ) async -> MuseTermSecretChoiceResult {
        let textEntries = existingEntries.filter { $0.valueType == .text }
        return await presentWindow(
            title: L10n.string("mcp.secret_request.window_title"),
            size: NSSize(width: 480, height: 390),
            cancelledResult: .cancelled
        ) { complete in
            MuseTermSecretRequestSheetView(
                suggestedName: suggestedName,
                purpose: purpose,
                existingEntries: textEntries,
                onComplete: complete
            )
        }
    }

    static func approveSecretRun(_ request: MuseTermSecretRunApprovalRequest) async -> Bool {
        await approveSecretRunWithDecision(request).approved
    }

    static func approveSecretRunWithDecision(
        _ request: MuseTermSecretRunApprovalRequest
    ) async -> MuseTermSecretRunApprovalDecision {
        let baseHeight: CGFloat = request.riskWarnings.isEmpty ? 380 : 445
        let extraHeight: CGFloat = (request.allowsTrustInTabSession ? 34 : 0)
            + (request.forcedReapprovalReason != nil ? 42 : 0)
        return await presentWindow(
            title: L10n.string("mcp.secret_run.window_title"),
            size: NSSize(width: 540, height: baseHeight + extraHeight),
            cancelledResult: .cancelled
        ) { complete in
            MuseTermSecretRunApprovalSheetView(
                request: request,
                onComplete: complete
            )
        }
    }

    typealias MuseTermSecretChoiceResult = MuseTermSecretRequestChoice

    private static func presentWindow<Content: View, Result: Sendable>(
        title: String,
        size: NSSize,
        cancelledResult: Result,
        @ViewBuilder content: (@escaping (Result) -> Void) -> Content
    ) async -> Result {
        let box = SecretPromptWindowBox<Result>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let settle: (Result) -> Void = { value in
                    guard !box.settled else { return }
                    box.settled = true
                    let window = box.window
                    box.window = nil
                    box.delegate = nil
                    window?.delegate = nil
                    window?.orderOut(nil)
                    window?.close()
                    continuation.resume(returning: value)
                }
                box.finish = settle

                let rootView = content(settle)
                let hosting = NSHostingController(rootView: rootView)
                let panel = NSPanel(
                    contentRect: NSRect(origin: .zero, size: size),
                    styleMask: [.titled, .closable, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                panel.title = title
                panel.level = .floating
                panel.isFloatingPanel = true
                panel.becomesKeyOnlyIfNeeded = false
                panel.isReleasedWhenClosed = false
                panel.contentViewController = hosting
                panel.center()
                let delegate = SecretPromptWindowCloseDelegate {
                    settle(cancelledResult)
                }
                panel.delegate = delegate
                box.window = panel
                box.delegate = delegate

                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
                NSApp.requestUserAttention(.informationalRequest)
            }
        } onCancel: {
            Task { @MainActor in
                box.finish?(cancelledResult)
            }
        }
    }
}

private struct MuseTermSecretRequestSheetView: View {
    private enum Mode: String, CaseIterable {
        case existing, enterNew, generateNew
    }

    let suggestedName: String
    let purpose: String?
    let existingEntries: [MuseTermSecretEntry]
    let onComplete: (MuseTermSecretRequestChoice) -> Void

    @State private var mode: Mode
    @State private var selectedExistingID: UUID?
    @State private var secretName: String
    @State private var enteredValue = ""

    init(
        suggestedName: String,
        purpose: String?,
        existingEntries: [MuseTermSecretEntry],
        onComplete: @escaping (MuseTermSecretRequestChoice) -> Void
    ) {
        self.suggestedName = suggestedName
        self.purpose = purpose
        self.existingEntries = existingEntries
        self.onComplete = onComplete
        let normalizedTarget = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let exactMatch = existingEntries.first { $0.name.lowercased() == normalizedTarget }
        _secretName = State(initialValue: suggestedName)
        if let exactMatch {
            _mode = State(initialValue: .existing)
            _selectedExistingID = State(initialValue: exactMatch.id)
        } else {
            _mode = State(initialValue: .enterNew)
            _selectedExistingID = State(initialValue: existingEntries.first?.id)
        }
    }

    private var canConfirm: Bool {
        switch mode {
        case .existing:
            return existingEntries.contains { $0.id == selectedExistingID }
        case .enterNew:
            return !secretName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !enteredValue.isEmpty
        case .generateNew:
            return !secretName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "key.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("mcp.secret_request.title", suggestedName))
                        .font(.headline)
                    Text(L10n.string("mcp.secret_request.privacy_note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let purpose, !purpose.isEmpty {
                Text(purpose)
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            Picker("", selection: $mode) {
                if !existingEntries.isEmpty {
                    Text(L10n.string("mcp.secret_request.mode.existing")).tag(Mode.existing)
                }
                Text(L10n.string("mcp.secret_request.mode.enter")).tag(Mode.enterNew)
                Text(L10n.string("mcp.secret_request.mode.generate")).tag(Mode.generateNew)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch mode {
            case .existing:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.string("mcp.secret_request.select_label"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    List(existingEntries, selection: $selectedExistingID) { entry in
                        HStack {
                            Image(systemName: "key.fill")
                                .foregroundStyle(.secondary)
                            Text(entry.name)
                                .font(.body.weight(.medium))
                            Spacer()
                            Text(entry.reference)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .tag(entry.id)
                    }
                    .frame(minHeight: 110, maxHeight: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            case .enterNew:
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.string("secrets.name"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(L10n.string("secrets.name"), text: $secretName)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.string("secrets.value"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        SecureField(L10n.string("mcp.secret_request.value_placeholder"), text: $enteredValue)
                            .textFieldStyle(.roundedBorder)
                    }
                    Text(L10n.string("mcp.secret_request.touch_id_hint"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            case .generateNew:
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L10n.string("secrets.name"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(L10n.string("secrets.name"), text: $secretName)
                            .textFieldStyle(.roundedBorder)
                    }
                    Text(L10n.string("mcp.secret_request.generate_hint"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button(L10n.string("action.cancel")) {
                    onComplete(.cancelled)
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.string("mcp.secret_request.confirm")) {
                    switch mode {
                    case .existing:
                        if let entry = existingEntries.first(where: { $0.id == selectedExistingID }) {
                            onComplete(.existing(entry))
                        }
                    case .enterNew:
                        onComplete(.enterNew(
                            name: secretName.trimmingCharacters(in: .whitespacesAndNewlines),
                            value: enteredValue
                        ))
                    case .generateNew:
                        onComplete(.generateNew(
                            name: secretName.trimmingCharacters(in: .whitespacesAndNewlines)
                        ))
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }
        }
        .padding(18)
        .frame(width: 480)
    }
}

private struct MuseTermSecretRunApprovalSheetView: View {
    let request: MuseTermSecretRunApprovalRequest
    let onComplete: (MuseTermSecretRunApprovalDecision) -> Void

    @State private var trustInTabSession = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.format("mcp.secret_run.title", request.tabTitle))
                        .font(.headline)
                    Text(L10n.string("mcp.secret_run.subtitle"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let purpose = request.purpose, !purpose.isEmpty {
                Text(purpose)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("mcp.secret_run.command_label"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(request.command)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(minHeight: 72, maxHeight: 115)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.string("mcp.secret_run.bindings_label"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(request.bindings) { binding in
                    HStack(spacing: 6) {
                        Text(binding.displayToken)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                        Image(systemName: "arrow.right")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Label(binding.secretName, systemImage: "key.fill")
                            .font(.callout.weight(.medium))
                        if binding.encoding != .raw {
                            Text("(\(binding.encoding.rawValue))")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }

            if let forcedReason = request.forcedReapprovalReason, !forcedReason.isEmpty {
                Label(forcedReason, systemImage: "exclamationmark.shield.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if !request.riskWarnings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label(L10n.string("mcp.secret_run.risk_header"), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    ForEach(request.riskWarnings, id: \.self) { warning in
                        Text("• \(warning)")
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if request.allowsTrustInTabSession {
                Toggle(isOn: $trustInTabSession) {
                    Text(L10n.string("mcp.secret_run.trust_in_tab"))
                        .font(.callout)
                }
                .toggleStyle(.checkbox)
            }

            Spacer(minLength: 0)

            HStack {
                Spacer()
                Button(L10n.string("action.cancel")) {
                    onComplete(.cancelled)
                }
                .keyboardShortcut(.cancelAction)
                Button(L10n.string("mcp.secret_run.confirm")) {
                    onComplete(MuseTermSecretRunApprovalDecision(
                        approved: true,
                        trustInTabSession: request.allowsTrustInTabSession && trustInTabSession
                    ))
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 540)
    }
}
