import AppKit

@MainActor
protocol MuseTermSecretPasteboard: AnyObject {
    var changeCount: Int { get }
    @discardableResult func prepareForNewContents(with options: NSPasteboard.ContentsOptions) -> Int
    func writeObjects(_ objects: [any NSPasteboardWriting]) -> Bool
    @discardableResult func clearContents() -> Int
}

extension NSPasteboard: MuseTermSecretPasteboard {}

@MainActor
final class MuseTermSecretClipboardWriter {
    private let pasteboard: any MuseTermSecretPasteboard
    private let wait: @MainActor (Duration) async throws -> Void
    private(set) var generation = UUID()
    private var ownedChangeCount: Int?
    private var clearTask: Task<Void, Never>?

    init(pasteboard: any MuseTermSecretPasteboard,
         wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.pasteboard = pasteboard
        self.wait = wait
    }

    func copy(_ value: String) throws {
        clearTask?.cancel()
        generation = UUID()
        ownedChangeCount = nil
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        let changeCount = pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects([item]) else { throw MuseTermSecretError.denied }
        ownedChangeCount = changeCount
        let generation = generation, wait = wait
        clearTask = Task { [weak self] in
            do { try await wait(MuseTermSecretVault.displayLifetime) }
            catch { return }
            self?.clear(generation: generation)
        }
    }

    func clear(generation expected: UUID? = nil) {
        guard expected == nil || expected == generation else { return }
        clearTask?.cancel()
        if pasteboard.changeCount == ownedChangeCount { pasteboard.clearContents() }
        ownedChangeCount = nil
        clearTask = nil
    }
}

@MainActor
enum MuseTermSecretClipboard {
    private static let writer = MuseTermSecretClipboardWriter(pasteboard: NSPasteboard.general)
    private static let exitObserver = NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in
        MainActor.assumeIsolated { writer.clear() }
    }

    static func copy(_ value: String) throws {
        _ = exitObserver
        try writer.copy(value)
    }
}
