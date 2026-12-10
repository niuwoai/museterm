import Foundation

extension CodingUserInfoKey {
    static let shortcutEventDraft = CodingUserInfoKey(rawValue: "shortcutEventDraft")!
}

enum TerminalShortcutExternalDraftError: LocalizedError, Equatable {
    case missingRecording
    case changedRecording
    case changedLibrary
    case unchangedDraft
    case emptyRecording
    case invalidEvent(Int)
    case duplicateEventID(Int)
    case protectedEventsChanged

    var errorDescription: String? {
        switch self {
        case .missingRecording: L10n.string("shortcut.edit.missing")
        case .changedRecording: L10n.string("shortcut.edit.conflict")
        case .changedLibrary: L10n.string("shortcut.edit.library_conflict")
        case .unchangedDraft: L10n.string("shortcut.edit.unchanged")
        case .emptyRecording: L10n.string("shortcut.edit.empty")
        case .invalidEvent(let step): L10n.format("shortcut.edit.invalid_step", step, TerminalShortcutDraft.maxDelayMilliseconds)
        case .duplicateEventID(let step): L10n.format("shortcut.edit.duplicate_step", step)
        case .protectedEventsChanged: L10n.string("shortcut.edit.protected_steps")
        }
    }
}

struct TerminalShortcutExternalDraft: Identifiable {
    let id = UUID()
    let shortcutID: UUID?
    let title: String
    let fileURL: URL
    private let originalEvents: [TerminalShortcutEvent]
    private let originalLibrary: [TerminalShortcut]?

    private struct Document: Codable {
        let events: [TerminalShortcutEvent]
    }

    init(shortcut: TerminalShortcut, directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.userInfo[.shortcutEventDraft] = true
        let data = try encoder.encode(Document(events: shortcut.events))
        try self.init(shortcut: shortcut, library: nil, data: data, directory: directory)
    }

    init(library: [TerminalShortcut], directory: URL) throws {
        let text = TerminalShortcutStore.editableText(for: library)
        try self.init(shortcut: nil, library: library, data: Data(text.utf8), directory: directory)
    }

    private init(shortcut: TerminalShortcut?, library: [TerminalShortcut]?, data: Data, directory: URL) throws {
        shortcutID = shortcut?.id
        title = shortcut?.title ?? L10n.string("shortcut.edit_json")
        originalEvents = shortcut?.events ?? []
        originalLibrary = library
        let draftDirectory = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        fileURL = draftDirectory.appendingPathComponent(shortcut == nil ? "recordings.json" : "recording.json")

        try FileManager.default.createDirectory(
            at: draftDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        do {
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            removeFile()
            throw error
        }
    }

    func editedLibrary(replacing current: [TerminalShortcut]) throws -> [TerminalShortcut] {
        guard current == originalLibrary else { throw TerminalShortcutExternalDraftError.changedLibrary }
        let text = try String(contentsOf: fileURL, encoding: .utf8)
        let edited = try TerminalShortcutStore.decodeEditableText(text)
        guard edited != current else { throw TerminalShortcutExternalDraftError.unchangedDraft }
        return edited
    }

    func apply(to shortcut: inout TerminalShortcut) throws {
        guard shortcut.id == shortcutID, shortcut.events == originalEvents else {
            throw TerminalShortcutExternalDraftError.changedRecording
        }
        let decoder = JSONDecoder()
        decoder.userInfo[.shortcutEventDraft] = true
        let data = try Data(contentsOf: fileURL)
        let events = try decoder.decode(Document.self, from: data).events
        guard !events.isEmpty else { throw TerminalShortcutExternalDraftError.emptyRecording }
        guard events != originalEvents else { throw TerminalShortcutExternalDraftError.unchangedDraft }

        let previousDelays = Dictionary(originalEvents.map { ($0.id, $0.delayMilliseconds) }, uniquingKeysWith: { first, _ in first })
        var seen: Set<UUID> = []
        var duration = 0
        for (offset, event) in events.enumerated() {
            guard seen.insert(event.id).inserted else {
                throw TerminalShortcutExternalDraftError.duplicateEventID(offset + 1)
            }
            let delay = event.delayMilliseconds
            let (nextDuration, overflow) = duration.addingReportingOverflow(max(0, delay))
            let validDelay = (0...TerminalShortcutDraft.maxDelayMilliseconds).contains(delay)
                || previousDelays[event.id] == delay
            guard event.isPlayable, !overflow, validDelay else {
                throw TerminalShortcutExternalDraftError.invalidEvent(offset + 1)
            }
            duration = nextDuration
        }
        guard protectedReferences(in: events) == protectedReferences(in: originalEvents) else {
            throw TerminalShortcutExternalDraftError.protectedEventsChanged
        }
        shortcut.events = events
        shortcut.durationMilliseconds = duration
        shortcut.hasProtectedInput = events.contains(where: \.requiresEchoOff)
    }

    private func protectedReferences(in events: [TerminalShortcutEvent]) -> [UUID: String] {
        Dictionary(
            events.filter(\.requiresEchoOff).map { ($0.id, $0.protectedBytesReference ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
    }

    func removeFile() {
        do {
            try FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        } catch {
            NSLog("MuseTerm shortcut draft cleanup failed (%@:%ld)", (error as NSError).domain, (error as NSError).code)
        }
    }
}
