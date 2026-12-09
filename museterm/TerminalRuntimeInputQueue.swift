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
        let inputTimeout: TimeInterval?
        let completion: ((Result<Void, Error>) -> Void)?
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
                          inputTimeout: TimeInterval? = nil,
                          completion: ((Result<Void, Error>) -> Void)? = nil) -> Error? {
        guard !stopped else { return TerminalRuntimeConnectionError.cancelled }
        guard handle.connected else { return TerminalAIControlError.runtimeDisconnected }
        guard let info = handle.info, info.running else { return TerminalToolError.processUnavailable }
        guard source != .protocolReply else { return TerminalAIControlError.inputRejected }
        guard !bytes.isEmpty, bytes.count <= TerminalRuntimeLimits.maximumOutputBytes,
              pendingBytes + bytes.count <= TerminalRuntimeLimits.maximumFrameBytes,
              pending.count < Self.maximumRequests else { return TerminalAIControlError.inputQueueFull }
        let validation = validationBytes ?? bytes
        guard !validation.isEmpty, validation.count <= bytes.count else { return TerminalAIControlError.inputRejected }
        guard validation == bytes || (source == .human && (
            bytes == EscapeSequences.bracketedPasteStart + validation + EscapeSequences.bracketedPasteEnd
                || TerminalGalleryProtocol.matchesRedactedValidation(bytes, validation: validation)
        )) else { return TerminalAIControlError.inputRejected }
        guard !placeAheadOfPending || (source == .human
            && TerminalGalleryProtocol.matchesRedactedValidation(bytes, validation: validation)) else { return TerminalAIControlError.inputRejected }
        // An AI write is checked against the lease at send time, not enqueue
        // time. The assistant takes its lease in the same turn it enqueues, and
        // that acknowledgement has not landed yet, so the epoch pinned here
        // would already be stale by the time the bytes are written.
        let item = Pending(bytes: bytes, validationBytes: validation, source: source, owner: owner, generation: info.generation,
            controlEpoch: info.controlEpoch, deferControlEpoch: source == .ai, isMouseEvent: isMouseEvent,
            isBuiltInSSHTrackingHook: isBuiltInSSHTrackingHook,
            inputTimeout: inputTimeout,
            completion: completion)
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

    private func finish(_ item: Pending, result: Result<Void, Error>) {
        guard pending.first?.id == item.id else { return }
        pending.removeFirst(); pendingBytes -= item.bytes.count; active = false
        if case .failure(let error) = result { failed(error) }
        item.completion?(result)
        DispatchQueue.main.async { [weak self] in self?.drain() }
    }
}
