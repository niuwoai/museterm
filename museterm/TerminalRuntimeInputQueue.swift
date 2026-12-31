import Foundation
import SwiftTerm

/// Serializes preflight, user confirmation, actual write ACK and local recording.
/// Device replies bypass this queue so a modal confirmation cannot deadlock a TUI.
@MainActor
final class TerminalRuntimeInputQueue {
    private struct Pending {
        let id = UUID()
        let bytes: [UInt8]
        let validationBytes: [UInt8]
        let source: TerminalRuntimeInputSource
        let owner: String?
        let generation: UUID
        let controlEpoch: UUID
        /// AI input checks its lease at preflight time. The epoch pinned at
        /// enqueue is the one from before the lease acknowledgement landed.
        let deferControlEpoch: Bool
        let isMouseEvent: Bool
        let isBuiltInSSHTrackingHook: Bool
        let isApprovedSecretInjection: Bool
        let inputTimeout: TimeInterval?
        let completion: ((Result<Void, Error>) -> Void)?
        var bracketedPaste = false
        var validateWrite: (() -> Bool)?

        // A single large clipboard item has its own budget. It must not
        // exhaust the ordinary queue and cause the next Return to be lost.
        var isLargePaste: Bool { bytes.count > TerminalRuntimeLimits.maximumOutputBytes }
        var ordinaryByteCount: Int { isLargePaste ? 0 : bytes.count }
    }
    private let handle: TerminalRuntimeSessionHandle
    private let approve: ([UInt8], Bool, TerminalRuntimeInputSource, String?, Bool) -> Result<Void, Error>
    private let committed: ([UInt8], TerminalRuntimeInputSource, TerminalRuntimeResponse) -> Void
    private let approveMouseEvent: ((String?) -> Result<Void, Error>)?
    private let committedMouseEvent: ((TerminalRuntimeResponse) -> Void)?
    private let failed: (Error) -> Void
    private var pending: [Pending] = []
    private var pendingBytes = 0
    private var active = false
    private var stopped = false
    private static let maximumRequests = 256
    static let maximumPasteBytes = 8 * 1_024 * 1_024

    static func rejectedEnqueueIssue(connected: Bool, byteCount: Int) -> TerminalRuntimePresentationIssue {
        guard connected else { return .disconnected }
        return byteCount > TerminalRuntimeLimits.maximumOutputBytes ? .inputTooLarge : .inputRejected
    }

    init(handle: TerminalRuntimeSessionHandle,
         approve: @escaping ([UInt8], Bool, TerminalRuntimeInputSource, String?, Bool) -> Bool,
         committed: @escaping ([UInt8], TerminalRuntimeInputSource, TerminalRuntimeResponse) -> Void,
         failed: @escaping (Error) -> Void,
         approveMouseEvent: ((String?) -> Bool)? = nil,
         committedMouseEvent: ((TerminalRuntimeResponse) -> Void)? = nil) {
        self.handle = handle
        self.approve = { bytes, echo, source, owner, builtIn in
            approve(bytes, echo, source, owner, builtIn) ? .success(()) : .failure(TerminalAIControlError.inputRejected)
        }
        self.committed = committed
        self.failed = failed
        self.approveMouseEvent = approveMouseEvent.map { check in
            { owner in check(owner) ? .success(()) : .failure(TerminalAIControlError.inputRejected) }
        }
        self.committedMouseEvent = committedMouseEvent
    }

    init(handle: TerminalRuntimeSessionHandle,
         approveWithError: @escaping ([UInt8], Bool, TerminalRuntimeInputSource, String?, Bool) -> Result<Void, Error>,
         committed: @escaping ([UInt8], TerminalRuntimeInputSource, TerminalRuntimeResponse) -> Void,
         failed: @escaping (Error) -> Void,
         approveMouseEventWithError: ((String?) -> Result<Void, Error>)? = nil,
         committedMouseEvent: ((TerminalRuntimeResponse) -> Void)? = nil) {
        self.handle = handle
        self.approve = approveWithError
        self.committed = committed
        self.failed = failed
        self.approveMouseEvent = approveMouseEventWithError
        self.committedMouseEvent = committedMouseEvent
    }

    /// Only the local clipboard gets a larger budget. Keep one copy of the UTF-8
    /// text for approval and recording, and frame it lazily after approval.
    @discardableResult
    func enqueuePaste(_ text: String, bracketed: Bool,
                      completion: ((Result<Void, Error>) -> Void)? = nil) -> Bool {
        guard !stopped, handle.connected, let info = handle.info, info.running,
              !text.isEmpty, text.utf8.count <= Self.maximumPasteBytes,
              pending.count < Self.maximumRequests else { return false }
        if text.utf8.count > TerminalRuntimeLimits.maximumOutputBytes {
            guard !pending.contains(where: \.isLargePaste) else { return false }
        } else {
            guard pendingBytes + text.utf8.count <= TerminalRuntimeLimits.maximumFrameBytes else { return false }
        }
        let bytes = Array(text.utf8)
        var item = Pending(bytes: bytes, validationBytes: bytes, source: .human, owner: nil,
                           generation: info.generation, controlEpoch: info.controlEpoch, deferControlEpoch: false,
                           isMouseEvent: false, isBuiltInSSHTrackingHook: false, isApprovedSecretInjection: false,
                           inputTimeout: nil, completion: completion)
        item.bracketedPaste = bracketed
        pendingBytes += item.ordinaryByteCount
        pending.append(item)
        drain()
        return true
    }

    /// Sends a human paste whose `${SECRET:<name>}` placeholders have been resolved locally:
    /// `expandedBytes` are framed and sent to the PTY, while `redactedBytes` (preserving
    /// `${SECRET:<name>}`) are used for approval, archive, and command-block recording.
    @discardableResult
    func enqueueSecretPaste(expandedBytes: [UInt8], redactedBytes: [UInt8], bracketed: Bool,
                            completion: ((Result<Void, Error>) -> Void)? = nil) -> Bool {
        guard !stopped, handle.connected, let info = handle.info, info.running,
              !expandedBytes.isEmpty, !redactedBytes.isEmpty,
              expandedBytes.count <= Self.maximumPasteBytes,
              pending.count < Self.maximumRequests else { return false }
        if expandedBytes.count > TerminalRuntimeLimits.maximumOutputBytes {
            guard !pending.contains(where: \.isLargePaste) else { return false }
        } else {
            guard pendingBytes + expandedBytes.count <= TerminalRuntimeLimits.maximumFrameBytes else { return false }
        }
        var item = Pending(bytes: expandedBytes, validationBytes: redactedBytes, source: .human, owner: nil,
                           generation: info.generation, controlEpoch: info.controlEpoch, deferControlEpoch: false,
                           isMouseEvent: false, isBuiltInSSHTrackingHook: false, isApprovedSecretInjection: true,
                           inputTimeout: nil, completion: completion)
        item.bracketedPaste = bracketed
        pendingBytes += item.ordinaryByteCount
        pending.append(item)
        drain()
        return true
    }

    @discardableResult
    func enqueue(_ bytes: [UInt8], source: TerminalRuntimeInputSource, owner: String?, validationBytes: [UInt8]? = nil,
                 isMouseEvent: Bool = false, placeAheadOfPending: Bool = false, isBuiltInSSHTrackingHook: Bool = false,
                 completion: ((Result<Void, Error>) -> Void)? = nil) -> Bool {
        enqueueWithError(bytes, source: source, owner: owner, validationBytes: validationBytes,
                         isMouseEvent: isMouseEvent, placeAheadOfPending: placeAheadOfPending,
                         isBuiltInSSHTrackingHook: isBuiltInSSHTrackingHook, completion: completion) == nil
    }

    func enqueueWithError(_ bytes: [UInt8], source: TerminalRuntimeInputSource, owner: String?, validationBytes: [UInt8]? = nil,
                          isMouseEvent: Bool = false, placeAheadOfPending: Bool = false, isBuiltInSSHTrackingHook: Bool = false,
                          isApprovedSecretInjection: Bool = false,
                          inputTimeout: TimeInterval? = nil,
                          validateWrite: (() -> Bool)? = nil,
                          completion: ((Result<Void, Error>) -> Void)? = nil) -> Error? {
        guard !stopped else { return TerminalRuntimeConnectionError.cancelled }
        guard handle.connected else { return TerminalAIControlError.runtimeDisconnected }
        guard let info = handle.info, info.running else { return TerminalToolError.processUnavailable }
        guard source != .protocolReply else { return TerminalAIControlError.inputRejected }
        guard !bytes.isEmpty, bytes.count <= TerminalRuntimeLimits.maximumOutputBytes,
              pendingBytes + bytes.count <= TerminalRuntimeLimits.maximumFrameBytes,
              pending.count < Self.maximumRequests else { return TerminalAIControlError.inputQueueFull }
        let validation = validationBytes ?? bytes
        guard !validation.isEmpty else { return TerminalAIControlError.inputRejected }
        if !isApprovedSecretInjection {
            guard validation.count <= bytes.count else { return TerminalAIControlError.inputRejected }
            guard validation == bytes || (source == .human && (
                bytes == EscapeSequences.bracketedPasteStart + validation + EscapeSequences.bracketedPasteEnd
                    || TerminalGalleryProtocol.matchesRedactedValidation(bytes, validation: validation)
            )) else { return TerminalAIControlError.inputRejected }
        } else {
            guard (source == .ai || source == .human), validationBytes != nil else { return TerminalAIControlError.inputRejected }
        }
        guard !placeAheadOfPending || (source == .human
            && TerminalGalleryProtocol.matchesRedactedValidation(bytes, validation: validation)) else { return TerminalAIControlError.inputRejected }
        // An AI write is checked against the lease at send time, not enqueue
        // time. The assistant takes its lease in the same turn it enqueues, and
        // that acknowledgement has not landed yet, so the epoch pinned here
        // would already be stale by the time the bytes are written.
        if validateWrite != nil && !pending.isEmpty { return TerminalAIControlError.busy }
        var item = Pending(bytes: bytes, validationBytes: validation, source: source, owner: owner, generation: info.generation,
            controlEpoch: info.controlEpoch, deferControlEpoch: source == .ai, isMouseEvent: isMouseEvent,
            isBuiltInSSHTrackingHook: isBuiltInSSHTrackingHook,
            isApprovedSecretInjection: isApprovedSecretInjection,
            inputTimeout: inputTimeout,
            completion: completion)
        item.validateWrite = validateWrite
        if placeAheadOfPending { pending.insert(item, at: active ? 1 : 0) }
        else { pending.append(item) }
        pendingBytes += bytes.count
        drain()
        return nil
    }

    func cancel() {
        stopped = true
        let abandoned = pending
        pending.removeAll(); pendingBytes = 0; active = false
        for item in abandoned { item.completion?(.failure(TerminalRuntimeConnectionError.cancelled)) }
    }

    private func drain() {
        guard !stopped, !active, let item = pending.first else { return }
        active = true
        handle.prepareInput { [weak self] result in
            guard let self, !self.stopped, self.pending.first?.id == item.id else { return }
            switch result {
            case .failure(let error): self.finish(item, result: .failure(error))
            case .success(let preparation): self.send(item, preparation: preparation)
            }
        }
    }

    private func send(_ item: Pending, preparation: TerminalRuntimeInputPreparation) {
        let controlEpoch = item.deferControlEpoch ? preparation.session.controlEpoch : item.controlEpoch
        guard preparation.session.generation == item.generation,
              preparation.session.controlEpoch == controlEpoch else {
            finish(item, result: .failure(TerminalAIControlError.epochChanged)); return
        }
        let approval: Result<Void, Error> = item.isMouseEvent
            ? (approveMouseEvent?(item.owner) ?? .failure(TerminalAIControlError.inputRejected))
            : approve(item.validationBytes, preparation.echoEnabled, item.source, item.owner, item.isBuiltInSSHTrackingHook)
        if case .failure(let error) = approval {
            finish(item, result: .failure(error)); return
        }
        // A modal approval can run a nested event loop and cancel/replace us.
        guard !stopped, pending.first?.id == item.id else { return }
        guard item.validateWrite?() != false else {
            finish(item, result: .failure(TerminalAIControlError.inputRejected)); return
        }
        if item.bracketedPaste || item.isLargePaste {
            sendPasteChunk(item, preparation: preparation, offset: 0, echoEnabled: preparation.echoEnabled)
            return
        }
        let pinned: TerminalRuntimeSessionInfo? = item.deferControlEpoch ? preparation.session : nil
        let sendError = handle.sendPreparedWithError(Data(item.bytes), preparation: preparation, source: item.source, owner: item.owner, expected: pinned, inputTimeout: item.inputTimeout) { [weak self] result in
            guard let self, !self.stopped, self.pending.first?.id == item.id else { return }
            if case .success(let response) = result {
                if item.isMouseEvent { self.committedMouseEvent?(response) }
                else { self.committed(item.validationBytes, item.source, response) }
            }
            self.finish(item, result: result.map { _ in () })
        }
        if let sendError { finish(item, result: .failure(sendError)) }
    }

    /// All writes use the same foreground process, echo mode, generation and
    /// control epoch. The next queued key cannot run between paste fragments.
    private func sendPasteChunk(_ item: Pending, preparation: TerminalRuntimeInputPreparation,
                                offset: Int, echoEnabled: Bool, stalledSince: TimeInterval? = nil) {
        guard !stopped, pending.first?.id == item.id else { return }
        let (data, end) = Self.pasteChunk(item.bytes, bracketed: item.bracketedPaste, offset: offset)
        let accepted = handle.sendPrepared(data, preparation: preparation, source: .human, owner: nil) { [weak self] result in
            guard let self, !self.stopped, self.pending.first?.id == item.id else { return }
            switch result {
            case .success(var response):
                let echo = echoEnabled && response.echoEnabled == true
                if end < item.bytes.count {
                    self.sendPasteChunk(item, preparation: preparation, offset: end, echoEnabled: echo)
                } else {
                    response.echoEnabled = echo
                    self.committed(item.validationBytes, .human, response)
                    self.finish(item, result: .success(()))
                }
            case .failure(let error):
                // RuntimeSession rejects a full input buffer before reserving a
                // sequence or writing bytes. Never retry ambiguous transport failures.
                let now = ProcessInfo.processInfo.systemUptime
                if case TerminalRuntimeConnectionError.rejected("resource_limit") = error,
                   now - (stalledSince ?? now) < TerminalRuntimeLimits.requestDeadline {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                        self?.sendPasteChunk(item, preparation: preparation, offset: offset,
                                             echoEnabled: echoEnabled, stalledSince: stalledSince ?? now)
                    }
                } else {
                    self.failPaste(item, offset: offset, error: error)
                }
            }
        }
        if !accepted { failPaste(item, offset: offset, error: TerminalAIControlError.inputRejected) }
    }

    static func pasteChunk(_ bytes: [UInt8], bracketed: Bool, offset: Int) -> (Data, Int) {
        let start = bracketed && offset == 0 ? EscapeSequences.bracketedPasteStart : []
        let terminator = bracketed ? EscapeSequences.bracketedPasteEnd : []
        let capacity = TerminalRuntimeLimits.maximumOutputBytes - start.count - terminator.count
        var end = min(bytes.count, offset + capacity)
        // Never cut a UTF-8 scalar, even if the next request fails.
        while end < bytes.count && bytes[end] & 0xc0 == 0x80 { end -= 1 }
        var data = Data(capacity: start.count + end - offset + terminator.count)
        data.append(contentsOf: start)
        data.append(contentsOf: bytes[offset..<end])
        if end == bytes.count { data.append(contentsOf: terminator) }
        return (data, end)
    }

    private func failPaste(_ item: Pending, offset: Int, error: Error) {
        guard offset > 0 else { finish(item, result: .failure(error)); return }
        // A queued Return must never submit a truncated command.
        let discarded = pending.dropFirst()
        pending.removeSubrange(1...)
        pendingBytes = item.ordinaryByteCount
        for other in discarded { other.completion?(.failure(TerminalRuntimeConnectionError.cancelled)) }
        finish(item, result: .failure(TerminalRuntimeConnectionError.rejected("paste_interrupted")))
    }

    private func finish(_ item: Pending, result: Result<Void, Error>) {
        guard pending.first?.id == item.id else { return }
        pending.removeFirst()
        pendingBytes -= item.ordinaryByteCount
        active = false
        if case .failure(let error) = result { failed(error) }
        item.completion?(result)
        DispatchQueue.main.async { [weak self] in self?.drain() }
    }
}
