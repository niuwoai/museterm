import AppKit

/// Owns only the transient previews for a single terminal. The OSC gallery owns its own items.
@MainActor
final class TerminalAgentImageUploadController {
    private let gallery: TerminalGalleryState
    private let agent: () -> TerminalAgentSnapshot?
    private let viewport: () -> String
    private var tracker: TerminalAgentImageUploadTracker
    private var runID: UUID?
    private var pendingPaste: UUID?
    var readPreview: () -> (image: NSImage, png: Data?)? = { TerminalGalleryPasteboard.readPreviewImage() }
    private var outputCheck: DispatchWorkItem?
    private var expiration: DispatchWorkItem?
    private static let debounce: DispatchTimeInterval = .milliseconds(120)

    init(gallery: TerminalGalleryState,
         agent: @escaping () -> TerminalAgentSnapshot?,
         viewport: @escaping () -> String,
         timeout: TimeInterval = TerminalAgentImageUploadTracker.defaultTimeout) {
        self.gallery = gallery
        self.agent = agent
        self.viewport = viewport
        tracker = TerminalAgentImageUploadTracker(timeoutInterval: timeout)
    }

    /// The shortcut monitor runs before SwiftTerm forwards the key. A swallowed key or rejected
    /// runtime enqueue must never create an upload or read the clipboard for paste history.
    func prepareClipboardPaste() {
        guard !gallery.joined else { return }
        let token = UUID()
        pendingPaste = token
        DispatchQueue.main.async { [weak self] in
            if self?.pendingPaste == token { self?.pendingPaste = nil }
        }
    }

    func cancelPendingPaste() {
        pendingPaste = nil
    }

    func inputAccepted() {
        guard pendingPaste != nil else { return }
        pendingPaste = nil
        guard !gallery.joined, let preview = readPreview(),
              stage(image: preview.image) else { return }
        if let png = preview.png {
            TerminalPasteHistory.shared.recordImage(png: png, image: preview.image)
        }
    }

    @discardableResult
    func stage(image: NSImage) -> Bool {
        guard !gallery.joined, let current = agent(), current.activity != .exited else {
            clear()
            return false
        }
        if runID != current.runID || tracker.activeKind != current.kind {
            clear()
        }
        let baseline = viewport()
        let id = "upload-\(UUID().uuidString.lowercased())"
        guard gallery.stageUploading(id: id, image: image) else { return false }
        runID = current.runID
        tracker.beginUpload(id: id, kind: current.kind, baselineScreen: baseline)
        scheduleExpiration()
        return true
    }

    /// Schedule only after SwiftTerm has committed the output to the live buffer.
    func outputCommitted() {
        guard tracker.hasPendingUploads else { return }
        outputCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            self?.outputCheck = nil
            self?.evaluate()
        }
        outputCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: check)
    }

    func evaluate(now: Date = Date()) {
        guard tracker.hasPendingUploads else { return }
        guard !gallery.joined, let current = agent(), current.activity != .exited,
              current.kind == tracker.activeKind, current.runID == runID else {
            clear()
            return
        }
        let result = tracker.evaluate(screen: viewport(), now: now)
        for id in result.dismissedIDs {
            gallery.finishUploading(id: id)
        }
        if !tracker.hasPendingUploads {
            clear()
        } else if !result.isEmpty || expiration == nil {
            scheduleExpiration()
        }
    }

    private func scheduleExpiration() {
        expiration?.cancel()
        guard let date = tracker.nextExpirationDate else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.expiration = nil
            self?.evaluate()
        }
        expiration = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, date.timeIntervalSinceNow), execute: work)
    }

    func clear() {
        cancelPendingPaste()
        outputCheck?.cancel()
        outputCheck = nil
        expiration?.cancel()
        expiration = nil
        runID = nil
        for id in tracker.clearAll() {
            gallery.finishUploading(id: id)
        }
    }
}
