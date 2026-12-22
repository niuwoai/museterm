import Foundation
import CryptoKit
import Security

enum TerminalShortcutTextCodec {
    static func escapedText(from bytes: [UInt8]) -> String {
        var result = ""
        var plainBytes: [UInt8] = []

        func flushPlainBytes() {
            guard !plainBytes.isEmpty else { return }
            result += String(decoding: plainBytes, as: UTF8.self)
            plainBytes.removeAll(keepingCapacity: true)
        }

        for byte in bytes {
            switch byte {
            case 0x5C:
                flushPlainBytes()
                result += "\\\\"
            case 0x0A:
                flushPlainBytes()
                result += "\\n"
            case 0x0D:
                flushPlainBytes()
                result += "\\r"
            case 0x09:
                flushPlainBytes()
                result += "\\t"
            case 0x1B:
                flushPlainBytes()
                result += "\\e"
            case 0x7F:
                flushPlainBytes()
                result += "\\b"
            case 0x00...0x1F:
                flushPlainBytes()
                result += String(format: "\\x%02X", byte)
            default:
                plainBytes.append(byte)
            }
        }
        flushPlainBytes()
        return result
    }

    static func bytes(fromEscapedText text: String) -> [UInt8] {
        var result: [UInt8] = []
        var index = text.startIndex

        while index < text.endIndex {
            let character = text[index]
            if character == "\u{0008}" {
                result.append(0x7F)
                index = text.index(after: index)
                continue
            }
            guard character == "\\" else {
                result.append(contentsOf: String(character).utf8)
                index = text.index(after: index)
                continue
            }

            let escapeStart = index
            index = text.index(after: index)
            guard index < text.endIndex else {
                result.append(0x5C)
                break
            }

            let escaped = text[index]
            switch escaped {
            case "\\":
                result.append(0x5C)
                index = text.index(after: index)
            case "n":
                result.append(0x0A)
                index = text.index(after: index)
            case "r":
                result.append(0x0D)
                index = text.index(after: index)
            case "t":
                result.append(0x09)
                index = text.index(after: index)
            case "e", "E":
                result.append(0x1B)
                index = text.index(after: index)
            case "b":
                result.append(0x7F)
                index = text.index(after: index)
            case "x":
                if let byte = hexByte(in: text, after: index) {
                    result.append(byte.value)
                    index = byte.nextIndex
                } else {
                    result.append(contentsOf: String(text[escapeStart...index]).utf8)
                    index = text.index(after: index)
                }
            default:
                result.append(0x5C)
                result.append(contentsOf: String(escaped).utf8)
                index = text.index(after: index)
            }
        }

        return result
    }

    private static func hexByte(in text: String, after escapeIndex: String.Index) -> (value: UInt8, nextIndex: String.Index)? {
        let firstIndex = text.index(after: escapeIndex)
        guard firstIndex < text.endIndex else { return nil }
        let secondIndex = text.index(after: firstIndex)
        guard secondIndex < text.endIndex else { return nil }
        let hex = String(text[firstIndex...secondIndex])
        guard let value = UInt8(hex, radix: 16) else { return nil }
        return (value, text.index(after: secondIndex))
    }
}

struct TerminalShortcutEvent: Codable, Equatable, Identifiable {
    var id: UUID
    var delayMilliseconds: Int
    var bytes: [UInt8]
    var requiresEchoOff: Bool
    var protectedBytesReference: String?
    var transientProtectedBytes: [UInt8]
    /// A step action, separate from the shared secret value.
    var appendedReturn: Bool

    init(
        id: UUID = UUID(),
        delayMilliseconds: Int,
        bytes: [UInt8],
        requiresEchoOff: Bool = false,
        protectedBytesReference: String? = nil,
        transientProtectedBytes: [UInt8] = [],
        appendedReturn: Bool = false
    ) {
        self.id = id
        self.delayMilliseconds = max(0, delayMilliseconds)
        self.requiresEchoOff = requiresEchoOff
        self.bytes = requiresEchoOff ? [] : bytes
        self.protectedBytesReference = protectedBytesReference
        self.transientProtectedBytes = requiresEchoOff ? transientProtectedBytes : []
        self.appendedReturn = appendedReturn
    }

    enum CodingKeys: String, CodingKey {
        case id
        case delayMilliseconds
        case text
        case bytes
        case requiresEchoOff
        case protectedBytesReference
        case appendedReturn
    }

    private enum FlexibleBytes: Decodable {
        case string(String)
        case array([UInt8])

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let text = try? container.decode(String.self) {
                self = .string(text)
                return
            }
            self = .array(try container.decode([UInt8].self))
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if decoder.userInfo[.shortcutEventDraft] != nil {
            id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
            delayMilliseconds = max(0, try container.decodeIfPresent(Int.self, forKey: .delayMilliseconds) ?? 0)
        } else {
            id = try container.decode(UUID.self, forKey: .id)
            delayMilliseconds = max(0, try container.decode(Int.self, forKey: .delayMilliseconds))
        }
        requiresEchoOff = try container.decodeIfPresent(Bool.self, forKey: .requiresEchoOff) ?? false
        if requiresEchoOff {
            // Reject plaintext hidden in a protected event instead of silently
            // dropping malformed payload data during strict reload/import.
            if let text = try container.decodeIfPresent(String.self, forKey: .text), !text.isEmpty {
                throw DecodingError.dataCorruptedError(forKey: .text, in: container, debugDescription: "Protected event contains plaintext")
            }
            if let raw = try container.decodeIfPresent(FlexibleBytes.self, forKey: .bytes) {
                let empty: Bool
                switch raw {
                case .string(let text): empty = text.isEmpty
                case .array(let bytes): empty = bytes.isEmpty
                }
                guard empty else {
                    throw DecodingError.dataCorruptedError(forKey: .bytes, in: container, debugDescription: "Protected event contains plaintext")
                }
            }
            bytes = []
        } else if let text = try container.decodeIfPresent(String.self, forKey: .text) {
            bytes = TerminalShortcutTextCodec.bytes(fromEscapedText: text)
        } else if let flexibleBytes = try container.decodeIfPresent(FlexibleBytes.self, forKey: .bytes) {
            switch flexibleBytes {
            case .string(let text):
                bytes = TerminalShortcutTextCodec.bytes(fromEscapedText: text)
            case .array(let rawBytes):
                bytes = rawBytes
            }
        } else {
            bytes = []
        }
        protectedBytesReference = try container.decodeIfPresent(String.self, forKey: .protectedBytesReference)
        transientProtectedBytes = []
        appendedReturn = try container.decodeIfPresent(Bool.self, forKey: .appendedReturn) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(delayMilliseconds, forKey: .delayMilliseconds)
        try container.encode(requiresEchoOff, forKey: .requiresEchoOff)
        if requiresEchoOff {
            if encoder.userInfo[.shortcutEventDraft] == nil {
                try container.encode([UInt8](), forKey: .bytes)
            }
        } else {
            let text = TerminalShortcutTextCodec.escapedText(from: bytes)
            if TerminalShortcutTextCodec.bytes(fromEscapedText: text) == bytes {
                try container.encode(text, forKey: .text)
                if encoder.userInfo[.shortcutEventDraft] == nil {
                    try container.encode(text, forKey: .bytes)
                }
            } else {
                try container.encode(bytes, forKey: .bytes)
            }
        }
        try container.encodeIfPresent(protectedBytesReference, forKey: .protectedBytesReference)
        if appendedReturn { try container.encode(true, forKey: .appendedReturn) }
    }

    var isPlayable: Bool {
        if requiresEchoOff {
            return !transientProtectedBytes.isEmpty || protectedBytesReference?.isEmpty == false
        }
        return !bytes.isEmpty
    }

    /// Compatibility for existing callers. Native playback must use the throwing
    /// variant and stop on failure rather than skipping the protected step.
    func resolvedBytes(cache: inout [String: [UInt8]]) -> [UInt8] {
        (try? resolvedBytesOrThrow(cache: &cache)) ?? []
    }

    func resolvedBytesOrThrow(cache: inout [String: [UInt8]]) throws -> [UInt8] {
        guard requiresEchoOff else { return bytes }
        if !transientProtectedBytes.isEmpty { return transientProtectedBytes }
        guard let reference = protectedBytesReference, !reference.isEmpty else {
            throw MuseTermSecretError.storage(.notFound)
        }
        let value: [UInt8]
        if let cached = cache[reference] { value = cached }
        else {
            value = try TerminalShortcutStore.recordingBytes(reference: reference)
            cache[reference] = value
        }
        guard !value.isEmpty else { throw MuseTermSecretError.storage(.notFound) }
        return appendedReturn ? value + [0x0D] : value
    }

    static func terminalPlaybackBytes(from bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0D {
                result.append(0x0D)
                if index + 1 < bytes.count, bytes[index + 1] == 0x0A {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }
            if byte == 0x0A {
                result.append(0x0D)
            } else {
                result.append(byte)
            }
            index += 1
        }
        return result
    }
}

struct TerminalShortcut: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var durationMilliseconds: Int
    var events: [TerminalShortcutEvent]
    var hasProtectedInput: Bool
    var executionContext: TerminalExecutionContext? = nil
    /// 为 true 时，本人点击和自动化回放都要先通过 Touch ID（或登录密码）。
    /// 旧录制没有这个字段，解码后保持可直接回放。
    var requiresUserAuthentication: Bool = false
    /// 为 false 时，MCP、CLI 与 AppleScript 不能回放这条录制。
    /// 本人在界面里点击不受影响。旧录制默认仍允许自动化，与既有行为一致。
    var allowsAutomationPlayback: Bool = true
    /// 侧栏里跟在名称下方的标签。旧录制没有这个字段，解码后为空。
    var tags: [String] = []
    /// 回放前追加到目标终端的保守安全标记（如 production）。与 tags 不同，
    /// 这些标记不会被普通编辑、改名或重连清除；空集合不代表“已知安全”。
    var assignedSafetyContexts: Set<String> = []

    var eventCount: Int { events.count }
    var isPlayable: Bool { !events.isEmpty }

    var normalized: TerminalShortcut {
        var copy = self
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.title = trimmed.isEmpty ? L10n.string("shortcut.default_title") : String(trimmed.prefix(80))
        copy.durationMilliseconds = max(0, durationMilliseconds)
        copy.events = events.filter(\.isPlayable)
        copy.hasProtectedInput = copy.events.contains(where: \.requiresEchoOff)
        copy.tags = TerminalShortcutTag.normalized(tags)
        return copy
    }

    init(
        id: UUID,
        title: String,
        createdAt: Date,
        updatedAt: Date,
        durationMilliseconds: Int,
        events: [TerminalShortcutEvent],
        hasProtectedInput: Bool,
        executionContext: TerminalExecutionContext? = nil,
        requiresUserAuthentication: Bool = false,
        allowsAutomationPlayback: Bool = true,
        tags: [String] = [],
        assignedSafetyContexts: Set<String> = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.durationMilliseconds = durationMilliseconds
        self.events = events
        self.hasProtectedInput = hasProtectedInput
        self.executionContext = executionContext
        self.requiresUserAuthentication = requiresUserAuthentication
        self.allowsAutomationPlayback = allowsAutomationPlayback
        self.tags = tags
        self.assignedSafetyContexts = assignedSafetyContexts
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case createdAt
        case updatedAt
        case durationMilliseconds
        case events
        case hasProtectedInput
        case executionContext
        case requiresUserAuthentication
        case allowsAutomationPlayback
        case tags
        case assignedSafetyContexts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        durationMilliseconds = try container.decode(Int.self, forKey: .durationMilliseconds)
        events = try container.decode([TerminalShortcutEvent].self, forKey: .events)
        hasProtectedInput = try container.decode(Bool.self, forKey: .hasProtectedInput)
        executionContext = try container.decodeIfPresent(TerminalExecutionContext.self, forKey: .executionContext)
        requiresUserAuthentication = MuseTermScriptingPolicy.decodePlaybackFlag(
            try container.decodeIfPresent(Bool.self, forKey: .requiresUserAuthentication),
            default: false
        )
        allowsAutomationPlayback = MuseTermScriptingPolicy.decodePlaybackFlag(
            try container.decodeIfPresent(Bool.self, forKey: .allowsAutomationPlayback),
            default: true
        )
        tags = TerminalShortcutTag.normalized(try container.decodeIfPresent([String].self, forKey: .tags) ?? [])
        let safety = Set(try container.decodeIfPresent([String].self, forKey: .assignedSafetyContexts) ?? [])
        guard (try? TerminalExecutionSafetyState.validate(safety)) != nil else {
            throw DecodingError.dataCorruptedError(forKey: .assignedSafetyContexts, in: container,
                debugDescription: "Invalid safety context label")
        }
        assignedSafetyContexts = safety
    }
}

enum TerminalShortcutTag {
    static let maxCount = 8
    static let maxLength = 24

    static func cleaned(_ label: String) -> String {
        label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func key(for label: String) -> String {
        cleaned(label).lowercased()
    }

    static func normalized(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for tag in tags {
            let cleaned = cleaned(tag)
            guard !cleaned.isEmpty else { continue }
            let clipped = String(cleaned.prefix(maxLength))
            guard seen.insert(key(for: clipped)).inserted else { continue }
            result.append(clipped)
            if result.count == maxCount { break }
        }
        return result
    }
}

struct TerminalShortcutStep: Codable, Equatable {
    var text: String
    var delayMilliseconds: Int?
    var sendReturn: Bool?
}

enum TerminalShortcutDraftError: LocalizedError, Equatable {
    case emptyTitle
    case titleTooLong
    case duplicateTitle(String)
    case targetNotFound(String)
    case ambiguousTarget(String)
    case protectedTarget(String)
    case noSteps
    case tooManySteps(Int)
    case stepTooLarge(Int)
    case tooManyBytes
    case delayOutOfRange(Int)

    private var key: String {
        switch self {
        case .emptyTitle: return "tools.error.shortcut_empty_title"
        case .titleTooLong: return "tools.error.shortcut_title_too_long"
        case .duplicateTitle: return "tools.error.shortcut_duplicate_title"
        case .targetNotFound: return "tools.error.shortcut_target_not_found"
        case .ambiguousTarget: return "tools.error.shortcut_ambiguous_target"
        case .protectedTarget: return "tools.error.shortcut_protected_target"
        case .noSteps: return "tools.error.shortcut_no_steps"
        case .tooManySteps: return "tools.error.shortcut_too_many_steps"
        case .stepTooLarge: return "tools.error.shortcut_step_too_large"
        case .tooManyBytes: return "tools.error.shortcut_too_many_bytes"
        case .delayOutOfRange: return "tools.error.shortcut_delay_out_of_range"
        }
    }

    var errorDescription: String? {
        switch self {
        case .emptyTitle, .titleTooLong, .noSteps, .tooManyBytes:
            return L10n.string(key)
        case .duplicateTitle(let title), .targetNotFound(let title), .ambiguousTarget(let title), .protectedTarget(let title):
            return L10n.format(key, title)
        case .tooManySteps(let limit), .stepTooLarge(let limit), .delayOutOfRange(let limit):
            return L10n.format(key, limit)
        }
    }
}

enum TerminalShortcutDraft {
    static let maxSteps = 24
    static let maxStepBytes = 4_096
    static let maxTotalBytes = 64 * 1_024
    static let maxDelayMilliseconds = 300_000

    static func make(
        title rawTitle: String,
        steps: [TerminalShortcutStep],
        replacing target: TerminalShortcut?,
        existingTitles: [String],
        requiresUserAuthentication: Bool?,
        allowsAutomationPlayback: Bool?,
        now: Date = Date(),
        id: UUID = UUID()
    ) throws -> TerminalShortcut {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw TerminalShortcutDraftError.emptyTitle }
        guard title.count <= 80 else { throw TerminalShortcutDraftError.titleTooLong }
        if let target, target.hasProtectedInput {
            throw TerminalShortcutDraftError.protectedTarget(target.title)
        }
        let taken = existingTitles.contains { candidate in
            candidate.localizedCaseInsensitiveCompare(title) == .orderedSame
        }
        if taken { throw TerminalShortcutDraftError.duplicateTitle(title) }

        guard !steps.isEmpty else { throw TerminalShortcutDraftError.noSteps }
        guard steps.count <= maxSteps else { throw TerminalShortcutDraftError.tooManySteps(maxSteps) }

        var events: [TerminalShortcutEvent] = []
        var totalBytes = 0
        for (offset, step) in steps.enumerated() {
            let delay = step.delayMilliseconds ?? 0
            guard (0...maxDelayMilliseconds).contains(delay) else {
                throw TerminalShortcutDraftError.delayOutOfRange(maxDelayMilliseconds)
            }
            var bytes = Array(step.text.utf8)
            if step.sendReturn ?? true {
                bytes.append(0x0D)
            }
            guard !bytes.isEmpty else { throw TerminalShortcutDraftError.noSteps }
            guard bytes.count <= maxStepBytes else { throw TerminalShortcutDraftError.stepTooLarge(maxStepBytes) }
            totalBytes += bytes.count
            guard totalBytes <= maxTotalBytes else { throw TerminalShortcutDraftError.tooManyBytes }
            events.append(
                TerminalShortcutEvent(
                    delayMilliseconds: offset == 0 ? 0 : delay,
                    bytes: bytes
                )
            )
        }

        let startedAt = now.addingTimeInterval(-Double(events.dropFirst().reduce(0) { $0 + $1.delayMilliseconds }) / 1000)
        return TerminalShortcut(
            id: target?.id ?? id,
            title: title,
            createdAt: target?.createdAt ?? startedAt,
            updatedAt: now,
            durationMilliseconds: max(0, Int(now.timeIntervalSince(startedAt) * 1000)),
            events: events,
            hasProtectedInput: false,
            requiresUserAuthentication: requiresUserAuthentication ?? target?.requiresUserAuthentication ?? false,
            allowsAutomationPlayback: allowsAutomationPlayback ?? target?.allowsAutomationPlayback ?? true,
            tags: target?.tags ?? []
        ).normalized
    }
}

struct TerminalShortcutProtectedInput: Equatable, Identifiable {
    let shortcutID: UUID
    let shortcutTitle: String
    let eventID: UUID
    let eventIndex: Int
    let account: String

    var id: String {
        "\(shortcutID.uuidString):\(eventID.uuidString):\(account)"
    }

    var usesDefaultAccount: Bool {
        account.hasPrefix("terminal-shortcut/\(shortcutID.uuidString)/")
    }
}

final class TerminalShortcutRecorder {
    private let startedAt: Date
    private var lastRecordedInputAt: Date
    private(set) var events: [TerminalShortcutEvent] = []
    private(set) var hasProtectedInput = false
    private var totalRecordedBytes = 0
    private var pendingBytes: [UInt8] = []
    private var pendingEchoEnabled: Bool?
    private var pendingStartedAt: Date?

    private let maxEvents = 4_000
    private let maxRecordedBytes = 64 * 1024

    init(startedAt: Date = Date()) {
        self.startedAt = startedAt
        lastRecordedInputAt = startedAt
    }

    func record(data: [UInt8], echoEnabled: Bool, now: Date = Date()) {
        guard !data.isEmpty else { return }
        if let pendingEchoEnabled, pendingEchoEnabled != echoEnabled {
            flushPendingInput(now: now)
        }

        for byte in data {
            guard totalRecordedBytes + pendingBytes.count < maxRecordedBytes else { break }
            if pendingBytes.isEmpty {
                pendingStartedAt = now
                pendingEchoEnabled = echoEnabled
            }
            pendingBytes.append(byte)
            if byte == 0x0D || byte == 0x0A {
                flushPendingInput(now: now)
            }
        }
    }

    private func flushPendingInput(now: Date) {
        defer {
            pendingBytes.removeAll(keepingCapacity: true)
            pendingEchoEnabled = nil
            pendingStartedAt = nil
        }
        guard !pendingBytes.isEmpty else { return }
        appendEvent(
            bytes: pendingBytes,
            echoEnabled: pendingEchoEnabled ?? true,
            now: pendingStartedAt ?? now,
            anchor: now
        )
    }

    private func appendEvent(bytes rawBytes: [UInt8], echoEnabled: Bool, now: Date, anchor: Date? = nil) {
        guard !rawBytes.isEmpty else { return }
        guard events.count < maxEvents, totalRecordedBytes < maxRecordedBytes else { return }

        let remainingBytes = maxRecordedBytes - totalRecordedBytes
        let safeBytes = Array(rawBytes.prefix(remainingBytes))
        guard !safeBytes.isEmpty else { return }

        let delay = max(0, Int(now.timeIntervalSince(lastRecordedInputAt) * 1000))
        hasProtectedInput = hasProtectedInput || !echoEnabled
        events.append(
            TerminalShortcutEvent(
                delayMilliseconds: min(delay, 300_000),
                bytes: echoEnabled ? safeBytes : [],
                requiresEchoOff: !echoEnabled,
                transientProtectedBytes: echoEnabled ? [] : safeBytes
            )
        )
        totalRecordedBytes += safeBytes.count
        lastRecordedInputAt = anchor ?? now
    }

    func finish(
        title: String,
        id: UUID = UUID(),
        executionContext: TerminalExecutionContext? = nil,
        finishedAt: Date = Date()
    ) -> TerminalShortcut? {
        flushPendingInput(now: finishedAt)
        guard !events.isEmpty else { return nil }
        return TerminalShortcut(
            id: id,
            title: title,
            createdAt: startedAt,
            updatedAt: finishedAt,
            durationMilliseconds: max(0, Int(finishedAt.timeIntervalSince(startedAt) * 1000)),
            events: events,
            hasProtectedInput: hasProtectedInput,
            executionContext: executionContext
        ).normalized
    }
}

@MainActor
enum TerminalShortcutStore {
    private static var directoryOverride: URL?
    private static var legacyDirectoriesOverride: [URL]?

    static var directory: URL { directoryOverride ?? MuseTermLocalSecretStore.defaultDirectory }
    /// This is now the unified snapshot, not the old array-only shortcuts file.
    static var fileURL: URL { directory.appendingPathComponent("vault.json") }
    private static var library: MuseTermUnifiedSecretLibrary {
        MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacyDirectoriesOverride ?? (directoryOverride == nil ? nil : []))
    }
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func load() -> [TerminalShortcut] {
        do { return try storedShortcutsForEditing() }
        catch { NSLog("MuseTerm shortcut load failed: \(error.localizedDescription)"); return [] }
    }

    static func save(_ shortcuts: [TerminalShortcut]) {
        do { try saveOrThrow(shortcuts) }
        catch { NSLog("MuseTerm shortcut save failed: \(error.localizedDescription)") }
    }

    /// Adds new rows and accepts unchanged rows; edited existing rows without a
    /// baseline are refused. Updates/removals use mutation or compare-and-swap.
    static func saveOrThrow(_ shortcuts: [TerminalShortcut]) throws {
        _ = try library.upsertRecordings(shortcuts)
    }

    static func storedShortcutsForEditing() throws -> [TerminalShortcut] {
        try library.recordings().sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    static func replaceStoredShortcuts(_ shortcuts: [TerminalShortcut], expected: [TerminalShortcut]) throws -> [TerminalShortcut] {
        try library.replaceRecordings(shortcuts, expected: expected).sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    static func mutateStoredShortcuts(_ mutation: (inout [TerminalShortcut]) throws -> Void) throws -> [TerminalShortcut] {
        try library.mutateRecordings(mutation).sorted { $0.updatedAt > $1.updatedAt }
    }

    static func updateStoredShortcut(id: UUID, touchUpdatedAt: Bool = true,
                                     update: (inout TerminalShortcut) throws -> Void) throws -> [TerminalShortcut] {
        try mutateStoredShortcuts { shortcuts in
            guard let index = shortcuts.firstIndex(where: { $0.id == id }) else {
                throw TerminalShortcutExternalDraftError.missingRecording
            }
            let original = shortcuts[index]
            try update(&shortcuts[index])
            if touchUpdatedAt, shortcuts[index] != original { shortcuts[index].updatedAt = Date() }
        }
    }

    static func recordingBytes(reference: String) throws -> [UInt8] { try library.recordingBytes(reference: reference) }
    static func secretMetadata(reference: String) throws -> MuseTermSecretEntry { try library.metadata(reference: reference) }

    /// Pure serialization: transient values are omitted by Event.encode, with
    /// no vault entry creation, migration, overwrite, or cleanup as a side effect.
    static func editableText(for shortcuts: [TerminalShortcut]) -> String {
        guard let data = try? encoder.encode(shortcuts) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    static func decodeEditableText(_ text: String) throws -> [TerminalShortcut] {
        try decoder.decode([TerminalShortcut].self, from: Data(text.utf8))
    }

    static func protectedInputs(fromEditableText text: String) throws -> [TerminalShortcutProtectedInput] {
        protectedInputs(in: try decodeEditableText(text))
    }

    static func protectedInputs(in shortcuts: [TerminalShortcut]) -> [TerminalShortcutProtectedInput] {
        shortcuts.flatMap { shortcut in
            shortcut.events.enumerated().compactMap { offset, event in
                guard event.requiresEchoOff else { return nil }
                let account = event.protectedBytesReference ?? "terminal-shortcut/\(shortcut.id.uuidString)/\(event.id.uuidString)"
                guard !account.isEmpty else { return nil }
                return TerminalShortcutProtectedInput(shortcutID: shortcut.id, shortcutTitle: shortcut.title,
                                                      eventID: event.id, eventIndex: offset, account: account)
            }
        }
    }

    @discardableResult
    static func saveProtectedInput(_ secret: String, account: String, appendingReturn: Bool) -> Bool {
        do {
            try library.saveProtectedInput(Data(secret.utf8), account: account, appendingReturn: appendingReturn)
            return true
        } catch { NSLog("MuseTerm protected input save failed: \(error.localizedDescription)"); return false }
    }

    static func protectedInputHasValue(account: String) -> Bool {
        // This is a metadata question and must not decrypt a value for UI use.
        do { _ = try library.metadata(reference: account); return true }
        catch { return false }
    }

    @discardableResult
    static func deleteProtectedInput(account: String) -> Bool {
        do { try library.delete(reference: account); return true }
        catch { NSLog("MuseTerm protected input deletion refused: \(error.localizedDescription)"); return false }
    }

    static func deleteProtectedInputs(removedFrom oldShortcuts: [TerminalShortcut], keeping newShortcuts: [TerminalShortcut]) {
        // Compatibility no-op: removing recordings only unbinds references.
        // Entries survive the last unbind and require a separate explicit delete.
    }

    static func deleteProtectedInputs(for shortcut: TerminalShortcut) {
        // Compatibility no-op; never delete shared values when deleting a recording.
    }

    static func libraryNormalized(_ shortcuts: [TerminalShortcut]) -> [TerminalShortcut] {
        // Presentation normalization does not truncate the persisted library.
        shortcuts.map(\.normalized).filter(\.isPlayable).sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    static func _setTestDirectoryOverride(_ directory: URL?) -> URL? {
        let previous = directoryOverride
        directoryOverride = directory
        legacyDirectoriesOverride = nil
        return previous
    }

    @discardableResult
    static func _setTestLegacyDirectoriesOverride(_ directories: [URL]?) -> [URL]? {
        let previous = legacyDirectoriesOverride
        legacyDirectoriesOverride = directories
        return previous
    }
}

// MARK: - Automation playbooks

enum TerminalAutomationPlaybookTarget: Codable, Equatable, Hashable, Identifiable {
    case selectedTab
    case sshProfile(UUID)
    /// Used when importing an Ansible inventory alias that has not yet been
    /// matched to a saved MuseTerm SSH profile.
    case sshProfileName(String)

    var id: String {
        switch self {
        case .selectedTab: return "selected-tab"
        case .sshProfile(let id): return "ssh-profile-\(id.uuidString)"
        case .sshProfileName(let name): return "ssh-profile-name-\(name.lowercased())"
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, value }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.decode(String.self, forKey: .kind)
        switch kind {
        case "selected_tab": self = .selectedTab
        case "ssh_profile": self = .sshProfile(try container.decode(UUID.self, forKey: .value))
        case "ssh_profile_name": self = .sshProfileName(try container.decode(String.self, forKey: .value))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container,
                debugDescription: "Unknown automation playbook target")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .selectedTab:
            try container.encode("selected_tab", forKey: .kind)
        case .sshProfile(let id):
            try container.encode("ssh_profile", forKey: .kind)
            try container.encode(id, forKey: .value)
        case .sshProfileName(let name):
            try container.encode("ssh_profile_name", forKey: .kind)
            try container.encode(name, forKey: .value)
        }
    }
}

struct TerminalAutomationPlaybookStep: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var command: String
    var delayMilliseconds: Int
    var continueOnError: Bool

    init(
        id: UUID = UUID(),
        name: String = "",
        command: String = "",
        delayMilliseconds: Int = 0,
        continueOnError: Bool = false
    ) {
        self.id = id
        self.name = name
        self.command = command
        self.delayMilliseconds = delayMilliseconds
        self.continueOnError = continueOnError
    }

    var normalized: TerminalAutomationPlaybookStep {
        TerminalAutomationPlaybookStep(
            id: id,
            name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)),
            command: command.trimmingCharacters(in: .whitespacesAndNewlines),
            delayMilliseconds: min(max(delayMilliseconds, 0), 300_000),
            continueOnError: continueOnError
        )
    }
}

enum TerminalAutomationPlaybookError: LocalizedError, Equatable {
    case emptyTitle
    case titleTooLong
    case noTargets
    case missingTarget(String)
    case noSteps
    case tooManySteps(Int)
    case emptyCommand(Int)
    case commandTooLarge(Int)
    case invalidVariable(String)
    case invalidAIResponse
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .emptyTitle: return L10n.string("automation.playbook.error.empty_title")
        case .titleTooLong: return L10n.string("automation.playbook.error.title_too_long")
        case .noTargets: return L10n.string("automation.playbook.error.no_targets")
        case .missingTarget(let target): return L10n.format("automation.playbook.error.missing_target", target)
        case .noSteps: return L10n.string("automation.playbook.error.no_steps")
        case .tooManySteps(let limit): return L10n.format("automation.playbook.error.too_many_steps", limit)
        case .emptyCommand(let index): return L10n.format("automation.playbook.error.empty_command", index)
        case .commandTooLarge(let index): return L10n.format("automation.playbook.error.command_too_large", index)
        case .invalidVariable(let name): return L10n.format("automation.playbook.error.invalid_variable", name)
        case .invalidAIResponse: return L10n.string("automation.playbook.error.invalid_ai_response")
        case .storage(let message): return L10n.format("automation.playbook.error.storage", message)
        }
    }
}

struct TerminalAutomationPlaybook: Codable, Equatable, Identifiable {
    static let maxSteps = 64
    static let maxCommandBytes = 16 * 1024
    static let maxVariableCount = 32

    var id: UUID
    var title: String
    var summary: String
    var createdAt: Date
    var updatedAt: Date
    var targets: [TerminalAutomationPlaybookTarget]
    var variables: [String: String]
    var steps: [TerminalAutomationPlaybookStep]
    var tags: [String]

    init(
        id: UUID = UUID(),
        title: String,
        summary: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        targets: [TerminalAutomationPlaybookTarget] = [.selectedTab],
        variables: [String: String] = [:],
        steps: [TerminalAutomationPlaybookStep] = [],
        tags: [String] = []
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.targets = targets
        self.variables = variables
        self.steps = steps
        self.tags = tags
    }

    static func blank(now: Date = Date(), existingTitles: Set<String> = []) -> TerminalAutomationPlaybook {
        var number = 1
        while existingTitles.contains(L10n.format("automation.playbook.default_title", number)) { number += 1 }
        return TerminalAutomationPlaybook(
            title: L10n.format("automation.playbook.default_title", number),
            createdAt: now,
            updatedAt: now,
            steps: [TerminalAutomationPlaybookStep()]
        )
    }

    func withDefaultStepNames() -> Self {
        var copy = self
        for index in steps.indices where steps[index].name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            copy.steps[index].name = L10n.format("automation.playbook.test.step", index + 1)
        }
        return copy
    }

    func resolvingTargets(in profiles: [SSHConnectionProfile]) -> Self {
        var copy = self
        copy.targets = targets.map { target in
            guard case .sshProfileName(let name) = target,
                  let profile = TerminalAutomationPlaybookRunner.uniquelyMatchingProfile(for: name, in: profiles) else { return target }
            return .sshProfile(profile.id)
        }
        return copy.normalized
    }

    var normalized: TerminalAutomationPlaybook {
        var copy = self
        copy.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        copy.summary = String(summary.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        var seenTargets: Set<TerminalAutomationPlaybookTarget> = []
        copy.targets = targets.filter { seenTargets.insert($0).inserted }
        copy.variables = variables.reduce(into: [:]) { result, entry in
            let key = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty { result[key] = entry.value }
        }
        copy.steps = steps.map(\.normalized)
        copy.tags = TerminalShortcutTag.normalized(tags)
        return copy
    }

    func validate(availableProfileIDs: Set<UUID>? = nil) throws {
        let candidate = normalized
        guard !candidate.title.isEmpty else { throw TerminalAutomationPlaybookError.emptyTitle }
        guard title.trimmingCharacters(in: .whitespacesAndNewlines).count <= 80 else {
            throw TerminalAutomationPlaybookError.titleTooLong
        }
        guard !candidate.targets.isEmpty else { throw TerminalAutomationPlaybookError.noTargets }
        for target in candidate.targets {
            if case .sshProfile(let id) = target, let availableProfileIDs, !availableProfileIDs.contains(id) {
                throw TerminalAutomationPlaybookError.missingTarget(id.uuidString)
            }
            if case .sshProfileName(let name) = target, name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                throw TerminalAutomationPlaybookError.missingTarget(name)
            }
        }
        guard !candidate.steps.isEmpty else { throw TerminalAutomationPlaybookError.noSteps }
        guard candidate.steps.count <= Self.maxSteps else {
            throw TerminalAutomationPlaybookError.tooManySteps(Self.maxSteps)
        }
        for (offset, step) in candidate.steps.enumerated() {
            guard !step.command.isEmpty else { throw TerminalAutomationPlaybookError.emptyCommand(offset + 1) }
            guard step.command.utf8.count <= Self.maxCommandBytes,
                  candidate.renderedByteCount(step.command) <= Self.maxCommandBytes else {
                throw TerminalAutomationPlaybookError.commandTooLarge(offset + 1)
            }
        }
        guard candidate.variables.count <= Self.maxVariableCount else {
            throw TerminalAutomationPlaybookError.invalidVariable("too_many")
        }
        for key in candidate.variables.keys {
            guard key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else {
                throw TerminalAutomationPlaybookError.invalidVariable(key)
            }
        }
    }

    // Replace only placeholders in the template. Values must never become a second template
    // whose expansion would depend on dictionary iteration order.
    private static let variablePattern = #/\{\{( ?)([A-Za-z_][A-Za-z0-9_]*)\1\}\}/#

    func renderedCommand(_ command: String) -> String {
        guard !variables.isEmpty else { return command }
        return command.replacing(Self.variablePattern) { match in
            variables[String(match.2)] ?? String(match.0)
        }
    }

    func renderedByteCount(_ command: String) -> Int {
        guard !variables.isEmpty else { return command.utf8.count }
        return command.matches(of: Self.variablePattern).reduce(command.utf8.count) { count, match in
            guard let value = variables[String(match.2)] else { return count }
            return count + value.utf8.count - match.0.utf8.count
        }
    }

    func terminalShortcut(now: Date = Date()) throws -> TerminalShortcut {
        try validate()
        let candidate = normalized
        let events = candidate.steps.enumerated().map { offset, step in
            var bytes = Array(candidate.renderedCommand(step.command).utf8)
            bytes.append(0x0D)
            return TerminalShortcutEvent(
                delayMilliseconds: offset == 0 ? 0 : step.delayMilliseconds,
                bytes: bytes
            )
        }
        return TerminalShortcut(
            id: candidate.id,
            title: candidate.title,
            createdAt: candidate.createdAt,
            updatedAt: now,
            durationMilliseconds: events.dropFirst().reduce(0) { $0 + $1.delayMilliseconds },
            events: events,
            hasProtectedInput: false,
            requiresUserAuthentication: false,
            allowsAutomationPlayback: true,
            tags: candidate.tags
        ).normalized
    }
}

@MainActor
enum TerminalAutomationPlaybookStore {
    private static var directoryOverride: URL?

    static var directory: URL {
        directoryOverride ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MuseTerm/Automation", isDirectory: true)
    }

    static var fileURL: URL { directory.appendingPathComponent("playbooks.json") }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static func load() -> [TerminalAutomationPlaybook] {
        (try? loadOrThrow()) ?? []
    }

    static func loadOrThrow() throws -> [TerminalAutomationPlaybook] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode([TerminalAutomationPlaybook].self, from: data)
                .map(\.normalized)
                .sorted { $0.updatedAt > $1.updatedAt }
        } catch {
            throw TerminalAutomationPlaybookError.storage(error.localizedDescription)
        }
    }

    static func save(_ playbooks: [TerminalAutomationPlaybook]) {
        do { try saveOrThrow(playbooks) }
        catch { NSLog("MuseTerm automation playbook save failed: \(error.localizedDescription)") }
    }

    static func saveOrThrow(_ playbooks: [TerminalAutomationPlaybook]) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(playbooks.map(\.normalized).sorted { $0.updatedAt > $1.updatedAt })
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            throw TerminalAutomationPlaybookError.storage(error.localizedDescription)
        }
    }

    @discardableResult
    static func upsert(_ playbook: TerminalAutomationPlaybook) throws -> [TerminalAutomationPlaybook] {
        let candidate = playbook.normalized
        var playbooks = try loadOrThrow()
        if let index = playbooks.firstIndex(where: { $0.id == candidate.id }) {
            playbooks[index] = candidate
        } else {
            playbooks.append(candidate)
        }
        try saveOrThrow(playbooks)
        return playbooks.sorted { $0.updatedAt > $1.updatedAt }
    }

    @discardableResult
    static func remove(id: UUID) throws -> [TerminalAutomationPlaybook] {
        var playbooks = try loadOrThrow()
        playbooks.removeAll { $0.id == id }
        try saveOrThrow(playbooks)
        return playbooks.sorted { $0.updatedAt > $1.updatedAt }
    }

    static func editableText(_ playbooks: [TerminalAutomationPlaybook]) -> String {
        guard let data = try? encoder.encode(playbooks) else { return "[]" }
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    static func decodeEditableText(_ text: String) throws -> [TerminalAutomationPlaybook] {
        do { return try decoder.decode([TerminalAutomationPlaybook].self, from: Data(text.utf8)) }
        catch { throw TerminalAutomationPlaybookError.storage(error.localizedDescription) }
    }

    @discardableResult
    static func _setTestDirectoryOverride(_ directory: URL?) -> URL? {
        let previous = directoryOverride
        directoryOverride = directory
        return previous
    }
}

enum TerminalAutomationPlaybookAnsibleCodec {
    static func suggestedFilename(for playbook: TerminalAutomationPlaybook) -> String {
        let rawTitle = playbook.normalized.title
        let sanitizedScalars = rawTitle.unicodeScalars.map { scalar -> Character in
            if scalar == "/" || scalar == ":" || scalar == "\\" {
                return "-"
            }
            if scalar.value < 32 || scalar.value == 127 {
                return " "
            }
            return Character(scalar)
        }
        var name = String(sanitizedScalars)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
        while name.contains("--") {
            name = name.replacingOccurrences(of: "--", with: "-")
        }
        if name.isEmpty {
            name = "playbook"
        }
        let lower = name.lowercased()
        if lower.hasSuffix(".yml") || lower.hasSuffix(".yaml") {
            return name
        }
        return "\(name).yml"
    }

    static func exportYAMLFile(_ playbook: TerminalAutomationPlaybook, to url: URL) throws {
        let yaml = try exportYAML(playbook)
        try yaml.write(to: url, atomically: true, encoding: .utf8)
    }

    static func exportYAML(_ playbook: TerminalAutomationPlaybook) throws -> String {
        try playbook.validate()
        let candidate = playbook.normalized
        var lines = [
            "- name: \(quote(candidate.title))",
            "  hosts:"
        ]
        for target in candidate.targets {
            let value: String
            switch target {
            case .selectedTab: value = "selected"
            case .sshProfile(let id): value = "profile:\(id.uuidString)"
            case .sshProfileName(let name): value = name
            }
            lines.append("    - \(quote(value))")
        }
        if !candidate.variables.isEmpty {
            lines.append("  vars:")
            for key in candidate.variables.keys.sorted() {
                let value = candidate.variables[key] ?? ""
                lines.append("    \(key): \(quote(value))")
            }
        }
        lines.append("  tasks:")
        for step in candidate.steps {
            lines.append("    - name: \(quote(step.name.isEmpty ? step.command : step.name))")
            lines.append("      ansible.builtin.shell: \(quote(step.command))")
            if step.delayMilliseconds > 0 {
                lines.append("      # MuseTerm delayMilliseconds: \(step.delayMilliseconds)")
            }
            if step.continueOnError { lines.append("      ignore_errors: true") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func importYAML(_ text: String, now: Date = Date()) throws -> TerminalAutomationPlaybook {
        enum Section { case root, hosts, vars, tasks }
        var section: Section = .root
        var title = ""
        var hosts: [String] = []
        var variables: [String: String] = [:]
        var steps: [TerminalAutomationPlaybookStep] = []
        var currentName = ""
        var currentCommand = ""
        var currentDelay = 0
        var currentContinueOnError = false

        func flushStep() {
            guard !currentCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            steps.append(TerminalAutomationPlaybookStep(
                name: currentName,
                command: currentCommand,
                delayMilliseconds: currentDelay,
                continueOnError: currentContinueOnError
            ))
            currentName = ""
            currentCommand = ""
            currentDelay = 0
            currentContinueOnError = false
        }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let content = line.trimmingCharacters(in: .whitespaces)
            guard !content.isEmpty else { continue }
            let indentation = line.prefix { $0 == " " }.count
            if section == .tasks, indentation >= 6, content.hasPrefix("# MuseTerm delayMilliseconds:") {
                currentDelay = Int(scalar(String(content.dropFirst("# MuseTerm delayMilliseconds:".count)))) ?? 0
                continue
            }
            guard !content.hasPrefix("#") else { continue }
            if indentation == 0, content.hasPrefix("- name:") {
                title = scalar(String(content.dropFirst("- name:".count)))
                continue
            }
            if indentation == 2, content == "hosts:" { section = .hosts; continue }
            if indentation == 2, content == "vars:" { section = .vars; continue }
            if indentation == 2, content == "tasks:" { section = .tasks; flushStep(); continue }
            if section == .hosts, indentation >= 4, content.hasPrefix("-") {
                hosts.append(scalar(String(content.dropFirst(1))))
                continue
            }
            if section == .vars, indentation >= 4, let separator = content.firstIndex(of: ":") {
                let key = String(content[..<separator]).trimmingCharacters(in: .whitespaces)
                variables[key] = scalar(String(content[content.index(after: separator)...]))
                continue
            }
            if section == .tasks, indentation == 4, content.hasPrefix("- name:") {
                flushStep()
                currentName = scalar(String(content.dropFirst("- name:".count)))
                continue
            }
            if section == .tasks, indentation >= 6 {
                if content.hasPrefix("ansible.builtin.shell:") || content.hasPrefix("shell:") || content.hasPrefix("command:") {
                    if let separator = content.firstIndex(of: ":") {
                        currentCommand = scalar(String(content[content.index(after: separator)...]))
                    }
                } else if content.hasPrefix("ignore_errors:") {
                    currentContinueOnError = scalar(String(content.dropFirst("ignore_errors:".count))) == "true"
                } else if content.hasPrefix("# MuseTerm delayMilliseconds:") {
                    currentDelay = Int(scalar(String(content.dropFirst("# MuseTerm delayMilliseconds:".count)))) ?? 0
                }
            }
        }
        flushStep()

        let targets = hosts.map { host -> TerminalAutomationPlaybookTarget in
            if host == "selected" { return .selectedTab }
            if host.hasPrefix("profile:"), let id = UUID(uuidString: String(host.dropFirst("profile:".count))) {
                return .sshProfile(id)
            }
            return .sshProfileName(host)
        }
        let playbook = TerminalAutomationPlaybook(
            title: title,
            createdAt: now,
            updatedAt: now,
            targets: targets,
            variables: variables,
            steps: steps
        ).normalized
        try playbook.validate()
        return playbook
    }

    private static func quote(_ value: String) -> String {
        let data = try? JSONEncoder().encode(value)
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
    }

    private static func scalar(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.first == "\"", trimmed.last == "\"",
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(String.self, from: data) {
            return decoded
        }
        return trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
    }
}

struct TerminalAutomationPlaybookTestReport: Equatable {
    let commands: [String]
    let risks: [TerminalCommandRiskProfile]
    let errors: [String]

    var isValid: Bool { errors.isEmpty }
}

enum TerminalAutomationPlaybookRunner {
    @MainActor
    static func test(
        _ playbook: TerminalAutomationPlaybook,
        sshProfiles: [SSHConnectionProfile]
    ) -> TerminalAutomationPlaybookTestReport {
        var errors: [String] = []
        do {
            try playbook.validate(availableProfileIDs: Set(sshProfiles.map(\.id)))
        } catch {
            return TerminalAutomationPlaybookTestReport(commands: [], risks: [], errors: [error.localizedDescription])
        }
        let candidate = playbook.normalized
        let commands = candidate.steps.map { candidate.renderedCommand($0.command) }
        let risks = commands.map(TerminalCommandRiskAnalyzer.profile(for:))
        if candidate.targets.contains(where: { target in
            if case .sshProfileName(let name) = target {
                return matchingProfiles(for: name, in: sshProfiles).count != 1
            }
            return false
        }) {
            errors.append(L10n.string("automation.playbook.test.missing_profile"))
        }
        return TerminalAutomationPlaybookTestReport(commands: commands, risks: risks, errors: errors)
    }

    private static func matchingProfiles(
        for name: String,
        in sshProfiles: [SSHConnectionProfile]
    ) -> [SSHConnectionProfile] {
        sshProfiles.filter {
            $0.name.caseInsensitiveCompare(name) == .orderedSame
                || $0.host.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    fileprivate static func uniquelyMatchingProfile(
        for name: String,
        in sshProfiles: [SSHConnectionProfile]
    ) -> SSHConnectionProfile? {
        let matches = matchingProfiles(for: name, in: sshProfiles)
        return matches.count == 1 ? matches[0] : nil
    }

    private static func safetyRuleSignatures(
        for commands: [String],
        customRulesText: String
    ) -> [String?] {
        commands.map { SafetyInputAnalyzer.dangerousRule(for: $0, customRulesText: customRulesText)?.localizedName }
    }

    static func requiresConfirmation(
        _ playbook: TerminalAutomationPlaybook,
        report: TerminalAutomationPlaybookTestReport,
        sshProfiles: [SSHConnectionProfile],
        selectedTabEnvironment: TerminalEnvironmentKind?
    ) -> Bool {
        if report.risks.contains(where: { $0.level != .readOnly }) {
            return true
        }

        return playbook.normalized.targets.contains { target in
            switch target {
            case .selectedTab:
                return selectedTabEnvironment == .production
            case .sshProfile(let id):
                return sshProfiles.first(where: { $0.id == id })?.environment == .production
            case .sshProfileName(let name):
                return uniquelyMatchingProfile(for: name, in: sshProfiles)?.environment == .production
            }
        }
    }

    static func productionTargetCount(
        _ playbook: TerminalAutomationPlaybook,
        sshProfiles: [SSHConnectionProfile],
        selectedTabEnvironment: TerminalEnvironmentKind?
    ) -> Int {
        playbook.normalized.targets.reduce(into: 0) { count, target in
            let isProduction: Bool
            switch target {
            case .selectedTab:
                isProduction = selectedTabEnvironment == .production
            case .sshProfile(let id):
                isProduction = sshProfiles.first(where: { $0.id == id })?.environment == .production
            case .sshProfileName(let name):
                isProduction = uniquelyMatchingProfile(for: name, in: sshProfiles)?.environment == .production
            }
            if isProduction { count += 1 }
        }
    }

    @MainActor
    static func openTargets(
        for playbook: TerminalAutomationPlaybook,
        in workspace: TerminalWorkspace,
        sshProfiles: [SSHConnectionProfile]
    ) -> (sessions: [TerminalSession], failures: [String]) {
        // Opening an SSH profile selects its tab. Capture the original selection before any opens.
        let selectedTab = workspace.selectedTab
        var sessions: [TerminalSession] = []
        var failures: [String] = []
        for target in playbook.resolvingTargets(in: sshProfiles).targets {
            switch target {
            case .selectedTab:
                if let selectedTab { sessions.append(selectedTab) }
                else { failures.append(L10n.string("automation.playbook.test.no_selected_tab")) }
            case .sshProfile(let id):
                if let profile = sshProfiles.first(where: { $0.id == id }) {
                    sessions.append(workspace.openSSH(profile: profile))
                } else {
                    failures.append(L10n.format("automation.playbook.error.missing_target", id.uuidString))
                }
            case .sshProfileName(let name):
                failures.append(L10n.format("automation.playbook.error.missing_target", name))
            }
        }
        return (sessions, failures)
    }

    @MainActor
    static func run(
        _ playbook: TerminalAutomationPlaybook,
        in workspace: TerminalWorkspace,
        sshProfiles: [SSHConnectionProfile],
        completion: @escaping (TerminalAutomationPlaybookRunReport) -> Void
    ) {
        let candidate = playbook.normalized
        let report = test(candidate, sshProfiles: sshProfiles)
        guard report.isValid else {
            completion(TerminalAutomationPlaybookRunReport(targetCount: 0, succeeded: 0, failures: report.errors))
            return
        }
        guard let shortcut = try? playbook.terminalShortcut() else {
            completion(TerminalAutomationPlaybookRunReport(targetCount: 0, succeeded: 0,
                failures: [L10n.string("automation.playbook.error.invalid_ai_response")]))
            return
        }

        let commands = candidate.steps.map { candidate.renderedCommand($0.command) }
        let approvedSafetyRuleSignatures = safetyRuleSignatures(
            for: commands,
            customRulesText: workspace.preferences?.customDangerousCommandRules ?? ""
        )

        let (targets, resolutionFailures) = openTargets(for: candidate, in: workspace, sshProfiles: sshProfiles)
        guard !targets.isEmpty else {
            completion(TerminalAutomationPlaybookRunReport(targetCount: 0, succeeded: 0, failures: resolutionFailures))
            return
        }

        let uniqueTargets = Dictionary(grouping: targets, by: \.id).compactMap(\.value.first)
        var remaining = uniqueTargets.count
        var succeeded = 0
        var failures = resolutionFailures
        for tab in uniqueTargets {
            tab.playShortcut(shortcut, onError: { error in
                failures.append(error.localizedDescription)
            }, validateStep: {
                let currentSafetyRuleSignatures = Self.safetyRuleSignatures(
                    for: commands,
                    customRulesText: workspace.preferences?.customDangerousCommandRules ?? ""
                )
                guard currentSafetyRuleSignatures == approvedSafetyRuleSignatures else {
                    throw TerminalAIControlError.inputRejected
                }
            }, completion: { result in
                switch result {
                case .success: succeeded += 1
                case .failure(let error): failures.append(error.localizedDescription)
                }
                remaining -= 1
                guard remaining == 0 else { return }
                completion(TerminalAutomationPlaybookRunReport(
                    targetCount: uniqueTargets.count,
                    succeeded: succeeded,
                    failures: failures
                ))
            })
        }
    }
}

struct TerminalAutomationPlaybookRunReport: Equatable {
    let targetCount: Int
    let succeeded: Int
    let failures: [String]

    var isSuccess: Bool { failures.isEmpty && succeeded == targetCount }
}

@MainActor
enum TerminalShortcutProtectedVault {
    // Legacy format is confined to the read-only importer. This compatibility
    // adapter has no separate key cache, old file writer, or Keychain fallback.
    @discardableResult
    static func save(_ bytes: [UInt8], account: String) -> Bool {
        do {
            try MuseTermUnifiedSecretLibrary(directory: TerminalShortcutStore.directory)
                .saveProtectedInput(Data(bytes), account: account, appendingReturn: false)
            return true
        } catch { NSLog("MuseTerm protected input save failed: \(error.localizedDescription)"); return false }
    }

    static func load(account: String) -> [UInt8]? {
        do { return try TerminalShortcutStore.recordingBytes(reference: account) }
        catch { NSLog("MuseTerm protected input load failed: \(error.localizedDescription)"); return nil }
    }

    @discardableResult
    static func delete(account: String) -> Bool { TerminalShortcutStore.deleteProtectedInput(account: account) }

    static func resetInMemoryKeyForTests() {} // No cached key exists in the unified store.
}

struct MuseTermKeychainError: LocalizedError, Equatable {
    let status: OSStatus

    var errorDescription: String? {
        SecCopyErrorMessageString(status, nil) as String? ?? "OSStatus \(status)"
    }
}

enum MuseTermKeychain {
    nonisolated private static let service = "com.museterm.credentials"
    nonisolated(unsafe) private static var testStorage: [String: String]?
    nonisolated(unsafe) private static var xctestStorage: [String: String] = [:]
    nonisolated(unsafe) private static var testSaveError: MuseTermKeychainError?

    nonisolated private static var isRunningUnderXCTest: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    nonisolated static var isUsingInMemoryTestStorage: Bool {
        testStorage != nil || isRunningUnderXCTest
    }

    static func _useTestStorage(_ enabled: Bool) {
        testStorage = enabled ? [:] : nil
        testSaveError = nil
    }

    static func _failNextTestSave(_ error: MuseTermKeychainError?) {
        testSaveError = error
    }

    @discardableResult
    nonisolated static func save(_ secret: String, account: String) -> Bool {
        (try? save(secret, account: account, serviceName: service)) != nil
    }

    @discardableResult
    nonisolated static func save(_ secret: String, account: String, serviceName: String) throws -> String {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else {
            delete(account: account, serviceName: serviceName)
            return ""
        }

        if testStorage != nil {
            if let testSaveError { throw testSaveError }
            testStorage?[storageKey(serviceName: serviceName, account: account)] = trimmed
            return trimmed
        }
        if isRunningUnderXCTest {
            xctestStorage[storageKey(serviceName: serviceName, account: account)] = trimmed
            return trimmed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess,
           load(account: account, serviceName: serviceName) == trimmed {
            return trimmed
        }
        if updateStatus != errSecItemNotFound {
            SecItemDelete(query as CFDictionary)
        }

        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess,
              load(account: account, serviceName: serviceName) == trimmed else {
            throw MuseTermKeychainError(status: addStatus)
        }
        return trimmed
    }

    nonisolated static func load(account: String) -> String {
        load(account: account, serviceName: service)
    }

    nonisolated static func load(account: String, serviceName: String) -> String {
        if let testStorage {
            return testStorage[storageKey(serviceName: serviceName, account: account)] ?? ""
        }
        if isRunningUnderXCTest {
            return xctestStorage[storageKey(serviceName: serviceName, account: account)] ?? ""
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    nonisolated static func delete(account: String) {
        delete(account: account, serviceName: service)
    }

    nonisolated static func delete(account: String, serviceName: String) {
        if testStorage != nil {
            testStorage?.removeValue(forKey: storageKey(serviceName: serviceName, account: account))
            return
        }
        if isRunningUnderXCTest {
            xctestStorage.removeValue(forKey: storageKey(serviceName: serviceName, account: account))
            return
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    nonisolated private static func storageKey(serviceName: String, account: String) -> String {
        "\(serviceName)\u{1F}\(account)"
    }
}
