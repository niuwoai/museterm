import CryptoKit
import Foundation

/// All callers reload under the same cross-process lock. No window-local list is
/// authoritative for references; recordings and encrypted entries commit together.
@MainActor
final class MuseTermUnifiedSecretLibrary {
    private static let keyFile = "vault.key"
    private static let dataFile = "vault.json"
    private static let version = 2
    private static let keyByteCount = 32
    private let directory: URL
    private let legacyDirectories: [URL]

    private struct Record: Codable {
        var name: String
        var sealedValue: Data
        var source: MuseTermSecretSource?
        var valueType: MuseTermSecretValueType?
        var legacyAccount: String?
        // Temporary old-editor handoff: a value can be saved before its draft
        // event is committed. On alias binding this becomes a step attribute.
        var legacyDraftAppendedReturn: Bool?
    }

    private struct Payload: Codable {
        var version: Int
        var keyFingerprint: Data
        var entries: [String: Record]
        // nil is accepted only for v1. An empty v2 array is a committed snapshot,
        // including an empty import, and must never trigger legacy import again.
        var recordings: [TerminalShortcut]?
        // Only the legacy importer can grant permission to retain a missing
        // reference. Arbitrary missing aliases in the current library stay invalid.
        var unresolvedLegacyReferences: Set<String>? = nil
    }

    init(directory: URL = MuseTermLocalSecretStore.defaultDirectory, legacyDirectories: [URL]? = nil) {
        self.directory = directory
        self.legacyDirectories = legacyDirectories ?? (directory.standardizedFileURL == MuseTermLocalSecretStore.defaultDirectory.standardizedFileURL
            ? MuseTermLegacyShortcutImport.defaultDirectories : [])
    }

    static func id(from reference: String) throws -> UUID {
        let prefix = "muse-secret-ref:"
        guard reference.hasPrefix(prefix), let id = UUID(uuidString: String(reference.dropFirst(prefix.count))),
              reference == MuseTermSecretEntry(id: id, name: "").reference else {
            throw MuseTermSecretError.storage(.corrupt)
        }
        return id
    }

    func list() throws -> [MuseTermSecretEntry] {
        try withPayload(write: false) { payload, _ in
            try payload.entries.map { id, record in
                let uuid = try Self.canonicalID(id)
                let references = (payload.recordings ?? []).compactMap { shortcut -> MuseTermSecretRecordingReference? in
                    let count = shortcut.events.filter { $0.requiresEchoOff && $0.protectedBytesReference == Self.reference(uuid) }.count
                    return count == 0 ? nil : .init(recordingID: shortcut.id, title: shortcut.title, eventCount: count)
                }
                return MuseTermSecretEntry(id: uuid, name: record.name, source: record.source ?? .manual,
                                           valueType: record.valueType ?? .text, references: references)
            }.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
        }
    }

    /// Metadata-only lookup, including imported account aliases. It never returns
    /// decrypted values; reference counts come from the complete locked snapshot.
    func metadata(reference: String) throws -> MuseTermSecretEntry {
        try withPayload(write: false) { payload, _ in
            let id = try Self.lookup(reference, in: payload)
            guard let record = payload.entries[id.uuidString] else { throw MuseTermSecretError.storage(.notFound) }
            let references = (payload.recordings ?? []).compactMap { shortcut -> MuseTermSecretRecordingReference? in
                let count = shortcut.events.filter { $0.requiresEchoOff && $0.protectedBytesReference == Self.reference(id) }.count
                return count == 0 ? nil : .init(recordingID: shortcut.id, title: shortcut.title, eventCount: count)
            }
            return MuseTermSecretEntry(id: id, name: record.name, source: record.source ?? .manual,
                                       valueType: record.valueType ?? .text, references: references)
        }
    }

    @discardableResult
    func add(_ entry: MuseTermSecretEntry, value: Data, beforeCommit: () throws -> Void = {}) throws -> MuseTermSecretEntry {
        try withPayload(write: true, beforeCommit: beforeCommit) { payload, key in
            guard payload.entries[entry.id.uuidString] == nil else { throw MuseTermSecretError.storage(.conflict) }
            payload.entries[entry.id.uuidString] = try Self.record(entry: entry, value: value, key: key)
            return try Self.committedEntry(entry.id, in: payload)
        }
    }

    private static func committedEntry(_ id: UUID, in payload: Payload) throws -> MuseTermSecretEntry {
        guard let record = payload.entries[id.uuidString] else { throw MuseTermSecretError.storage(.notFound) }
        let references = (payload.recordings ?? []).compactMap { shortcut -> MuseTermSecretRecordingReference? in
            let count = shortcut.events.filter { $0.requiresEchoOff && $0.protectedBytesReference == reference(id) }.count
            return count == 0 ? nil : .init(recordingID: shortcut.id, title: shortcut.title, eventCount: count)
        }
        return MuseTermSecretEntry(id: id, name: record.name, source: record.source ?? .manual,
                                   valueType: record.valueType ?? .text, references: references)
    }

    func readText(_ id: UUID) throws -> String {
        try withPayload(write: false) { payload, key in
            guard let record = payload.entries[id.uuidString] else { throw MuseTermSecretError.storage(.notFound) }
            guard record.valueType ?? .text == .text else { throw MuseTermSecretError.storage(.protectedInput) }
            let bytes = try Self.open(record, id: id.uuidString, key: key)
            guard Self.isSimpleText(bytes), let value = String(data: bytes, encoding: .utf8) else {
                throw MuseTermSecretError.storage(.protectedInput)
            }
            return value
        }
    }

    /// Native playback only. It preserves arbitrary bytes, with no text decoding,
    /// Keychain fallback, newline conversion, or write side effects.
    func recordingBytes(reference: String) throws -> [UInt8] {
        try withPayload(write: false) { payload, key in
            let id = try Self.lookup(reference, in: payload)
            guard let record = payload.entries[id.uuidString] else { throw MuseTermSecretError.storage(.notFound) }
            return Array(try Self.open(record, id: id.uuidString, key: key))
        }
    }

    @discardableResult
    func update(_ entry: MuseTermSecretEntry, replacement: Data?, beforeCommit: () throws -> Void = {}) throws -> MuseTermSecretEntry {
        try withPayload(write: true, beforeCommit: beforeCommit) { payload, key in
            let id = entry.id.uuidString
            guard var record = payload.entries[id] else { throw MuseTermSecretError.storage(.notFound) }
            if let replacement {
                guard !replacement.isEmpty else { throw MuseTermSecretError.invalidValue }
                record.sealedValue = try Self.seal(replacement, id: id, key: key)
                record.valueType = Self.isSimpleText(replacement) ? .text : .protectedInput
            }
            record.name = entry.name
            payload.entries[id] = record
            return try Self.committedEntry(entry.id, in: payload)
        }
    }

    func delete(_ id: UUID, beforeCommit: () throws -> Void = {}) throws {
        try withPayload(write: true, beforeCommit: beforeCommit) { payload, _ in
            guard payload.entries[id.uuidString] != nil else { throw MuseTermSecretError.storage(.notFound) }
            guard !(payload.recordings ?? []).contains(where: { shortcut in
                shortcut.events.contains { $0.requiresEchoOff && $0.protectedBytesReference == Self.reference(id) }
            }) else { throw MuseTermSecretError.storage(.referenced) }
            payload.entries.removeValue(forKey: id.uuidString)
        }
    }

    func delete(reference: String) throws {
        // Resolve aliases and check references in the very same transaction.
        try withPayload(write: true) { payload, _ in
            let id = try Self.lookup(reference, in: payload)
            guard !(payload.recordings ?? []).contains(where: { shortcut in
                shortcut.events.contains { $0.requiresEchoOff && $0.protectedBytesReference == Self.reference(id) }
            }) else { throw MuseTermSecretError.storage(.referenced) }
            payload.entries.removeValue(forKey: id.uuidString)
        }
    }

    func recordings() throws -> [TerminalShortcut] {
        try withPayload(write: false) { payload, _ in payload.recordings ?? [] }
    }

    /// Read/modify/write is wholly inside the lock. Call this for removals,
    /// additions and bindings, rather than saving a stale window snapshot.
    @discardableResult
    func mutateRecordings(_ mutation: (inout [TerminalShortcut]) throws -> Void) throws -> [TerminalShortcut] {
        try withPayload(write: true) { payload, key in
            var shortcuts = payload.recordings ?? []
            try mutation(&shortcuts)
            payload.recordings = try Self.prepare(shortcuts, payload: &payload, key: key)
            Self.pruneUnresolvedReferences(in: &payload)
            return payload.recordings ?? []
        }
    }

    /// Conservative compatibility save: add new rows and accept identical rows.
    /// Without a baseline an existing edited row could be stale, so refuse it.
    /// Missing rows are preserved. Updates/removals use mutateRecordings or CAS.
    @discardableResult
    func upsertRecordings(_ shortcuts: [TerminalShortcut]) throws -> [TerminalShortcut] {
        guard Set(shortcuts.map(\.id)).count == shortcuts.count else { throw MuseTermSecretError.storage(.corrupt) }
        return try mutateRecordings { current in
            for shortcut in shortcuts {
                if let existing = current.first(where: { $0.id == shortcut.id }) {
                    guard existing == shortcut else { throw MuseTermSecretError.storage(.conflict) }
                } else { current.append(shortcut) }
            }
        }
    }

    /// Whole-library editor commit with a complete baseline from strict reload.
    /// Compare under the lock, so a second instance's new binding cannot be lost.
    @discardableResult
    func replaceRecordings(_ replacement: [TerminalShortcut], expected: [TerminalShortcut]) throws -> [TerminalShortcut] {
        guard Set(expected.map(\.id)).count == expected.count else { throw MuseTermSecretError.storage(.corrupt) }
        return try mutateRecordings { current in
            let baseline = Dictionary(uniqueKeysWithValues: expected.map { ($0.id, $0) })
            let live = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
            guard baseline == live else { throw MuseTermSecretError.storage(.conflict) }
            current = replacement
        }
    }

    /// Compatibility for the old editor. It has a real throwing failure path;
    /// existing aliases resolve by identity, never by comparing plaintext values.
    func saveProtectedInput(_ value: Data, account: String, appendingReturn: Bool) throws {
        guard !value.isEmpty, !account.isEmpty else { throw MuseTermSecretError.invalidValue }
        try withPayload(write: true) { payload, key in
            let id: UUID
            if let existing = try Self.lookupIfPresent(account, in: payload) { id = existing }
            else {
                id = account.hasPrefix("muse-secret-ref:") ? try Self.id(from: account) : UUID()
                let entry = MuseTermSecretEntry(id: id, name: L10n.string("secrets.default_protected_input"), source: .recording)
                var record = try Self.record(entry: entry, value: value, key: key)
                record.legacyAccount = account.hasPrefix("muse-secret-ref:") ? nil : account
                payload.entries[id.uuidString] = record
            }
            guard var record = payload.entries[id.uuidString] else { throw MuseTermSecretError.storage(.notFound) }
            record.sealedValue = try Self.seal(value, id: id.uuidString, key: key)
            record.valueType = Self.isSimpleText(value) ? .text : .protectedInput
            if record.legacyAccount != nil { record.legacyDraftAppendedReturn = appendingReturn }
            payload.entries[id.uuidString] = record
            // A repaired alias may already be referenced by imported recordings.
            // Canonicalize those references in the same commit so reference
            // counts and deletion protection immediately include every binding.
            payload.recordings = try Self.prepare(payload.recordings ?? [], payload: &payload, key: key)
            Self.pruneUnresolvedReferences(in: &payload)
        }
    }

    private static func pruneUnresolvedReferences(in payload: inout Payload) {
        let referenced = Set((payload.recordings ?? []).flatMap { $0.events.compactMap(\.protectedBytesReference) })
        payload.unresolvedLegacyReferences = (payload.unresolvedLegacyReferences ?? []).intersection(referenced)
    }

    private static func prepare(_ shortcuts: [TerminalShortcut], payload: inout Payload, key: SymmetricKey) throws -> [TerminalShortcut] {
        try shortcuts.map { shortcut in
            var copy = shortcut.normalized
            for index in copy.events.indices where copy.events[index].requiresEchoOff {
                var event = copy.events[index]
                guard event.bytes.isEmpty else { throw MuseTermSecretError.storage(.corrupt) }
                if !event.transientProtectedBytes.isEmpty {
                    // Capturing creates a distinct entry. Explicitly binding an
                    // existing value never overwrites that value from transient data.
                    guard event.protectedBytesReference == nil else { throw MuseTermSecretError.storage(.conflict) }
                    let split = splitCaptured(Data(event.transientProtectedBytes))
                    let entry = MuseTermSecretEntry(id: UUID(), name: L10n.format("secrets.recording_input_label", copy.title, index + 1),
                                                   source: .recording, valueType: split.type)
                    payload.entries[entry.id.uuidString] = try record(entry: entry, value: split.value, key: key)
                    event.protectedBytesReference = entry.reference
                    event.appendedReturn = split.appendedReturn
                } else {
                    guard let reference = event.protectedBytesReference else { throw MuseTermSecretError.storage(.notFound) }
                    if let id = try Self.lookupIfPresent(reference, in: payload) {
                        if !reference.hasPrefix("muse-secret-ref:"), let action = payload.entries[id.uuidString]?.legacyDraftAppendedReturn {
                            event.appendedReturn = action
                        }
                        event.protectedBytesReference = Self.reference(id)
                    } else if reference.hasPrefix("muse-secret-ref:") ||
                                payload.unresolvedLegacyReferences?.contains(reference) != true {
                        throw MuseTermSecretError.storage(.notFound)
                    }
                    // Unresolved legacy aliases stay in place; playback reports
                    // the missing value until the user binds or replaces it.
                }
                event.transientProtectedBytes = []
                event.bytes = []
                copy.events[index] = event
            }
            copy.hasProtectedInput = copy.events.contains(where: \.requiresEchoOff)
            return copy
        }
    }

    static func splitCaptured(_ bytes: Data) -> (value: Data, type: MuseTermSecretValueType, appendedReturn: Bool) {
        if bytes.last == 0x0D, isSimpleText(Data(bytes.dropLast())) {
            return (Data(bytes.dropLast()), .text, true)
        }
        return (bytes, isSimpleText(bytes) ? .text : .protectedInput, false)
    }

    private static func isSimpleText(_ data: Data) -> Bool {
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return false }
        return text.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    private static func reference(_ id: UUID) -> String { MuseTermSecretEntry(id: id, name: "").reference }

    private static func canonicalID(_ text: String) throws -> UUID {
        guard let id = UUID(uuidString: text), id.uuidString == text else { throw MuseTermSecretError.storage(.corrupt) }
        return id
    }

    private static func lookupIfPresent(_ reference: String, in payload: Payload) throws -> UUID? {
        if reference.hasPrefix("muse-secret-ref:") {
            let id = try id(from: reference)
            return payload.entries[id.uuidString] == nil ? nil : id
        }
        guard let match = payload.entries.first(where: { $0.value.legacyAccount == reference }) else { return nil }
        return try canonicalID(match.key)
    }

    private static func lookup(_ reference: String, in payload: Payload) throws -> UUID {
        guard let id = try lookupIfPresent(reference, in: payload) else { throw MuseTermSecretError.storage(.notFound) }
        return id
    }

    private static func record(entry: MuseTermSecretEntry, value: Data, key: SymmetricKey) throws -> Record {
        guard !value.isEmpty else { throw MuseTermSecretError.invalidValue }
        return Record(name: entry.name, sealedValue: try seal(value, id: entry.id.uuidString, key: key),
                      source: entry.source, valueType: isSimpleText(value) ? .text : .protectedInput)
    }

    private static func seal(_ data: Data, id: String, key: SymmetricKey) throws -> Data {
        do { return try MuseTermLocalVaultCipher.seal(data, using: key, authenticating: Data(id.utf8)) }
        catch { throw MuseTermSecretError.storage(.unavailable) }
    }

    private static func open(_ record: Record, id: String, key: SymmetricKey) throws -> Data {
        do { return try MuseTermLocalVaultCipher.open(record.sealedValue, using: key, authenticating: Data(id.utf8)) }
        catch { throw MuseTermSecretError.storage(.corrupt) }
    }

    private func validate(_ payload: Payload, key: SymmetricKey) throws {
        var aliases = Set<String>()
        for (id, record) in payload.entries {
            _ = try Self.canonicalID(id)
            guard !record.name.isEmpty else { throw MuseTermSecretError.storage(.corrupt) }
            let bytes = try Self.open(record, id: id, key: key)
            guard !bytes.isEmpty else { throw MuseTermSecretError.storage(.corrupt) }
            if let alias = record.legacyAccount {
                guard !alias.isEmpty, !alias.hasPrefix("muse-secret-ref:"), aliases.insert(alias).inserted else {
                    throw MuseTermSecretError.storage(.corrupt)
                }
            }
        }
        let shortcuts = payload.recordings ?? []
        guard Set(shortcuts.map(\.id)).count == shortcuts.count else { throw MuseTermSecretError.storage(.corrupt) }
        for shortcut in shortcuts {
            guard Set(shortcut.events.map(\.id)).count == shortcut.events.count,
                  shortcut.hasProtectedInput == shortcut.events.contains(where: \.requiresEchoOff) else {
                throw MuseTermSecretError.storage(.corrupt)
            }
            for event in shortcut.events {
                guard event.transientProtectedBytes.isEmpty else { throw MuseTermSecretError.storage(.corrupt) }
                if event.requiresEchoOff {
                    guard event.bytes.isEmpty, let reference = event.protectedBytesReference, !reference.isEmpty else {
                        throw MuseTermSecretError.storage(.corrupt)
                    }
                    if reference.hasPrefix("muse-secret-ref:") {
                        let id = try Self.id(from: reference)
                        guard payload.entries[id.uuidString] != nil else {
                            throw MuseTermSecretError.storage(.corrupt)
                        }
                    } else {
                        guard payload.unresolvedLegacyReferences?.contains(reference) == true,
                              try Self.lookupIfPresent(reference, in: payload) == nil else {
                            throw MuseTermSecretError.storage(.corrupt)
                        }
                    }
                    // Only explicitly imported missing aliases may remain unresolved.
                } else if event.protectedBytesReference != nil || event.appendedReturn {
                    throw MuseTermSecretError.storage(.corrupt)
                }
            }
        }
    }

    private func decode(_ data: Data) throws -> Payload {
        let payload: Payload
        do {
            // v2 uses Codable's lossless Double dates so mutation results can be
            // used as CAS baselines without ISO-8601 subsecond truncation. v1
            // contained no recordings; its key/entry encoding is unchanged.
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch { throw MuseTermSecretError.storage(.corrupt) }
        guard payload.version == 1 || payload.version == Self.version else { throw MuseTermSecretError.storage(.unsupportedVersion) }
        guard payload.version == 1 || payload.recordings != nil else { throw MuseTermSecretError.storage(.corrupt) }
        return payload
    }

    private func loadKey(files: MuseTermSecretStoreFiles, payload: Payload?) throws -> (key: SymmetricKey, raw: Data?, fingerprint: Data) {
        let existing = try files.read(Self.keyFile, limit: Self.keyByteCount)
        if let existing, existing.count != Self.keyByteCount { throw MuseTermSecretError.storage(.corrupt) }
        guard existing != nil || payload == nil else { throw MuseTermSecretError.storage(.missingKey) }
        let raw = existing ?? SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let fingerprint = Data(SHA256.hash(data: raw))
        if let payload, payload.keyFingerprint != fingerprint { throw MuseTermSecretError.storage(.corrupt) }
        return (SymmetricKey(data: raw), existing == nil ? raw : nil, fingerprint)
    }

    private func importLegacy(_ imported: MuseTermLegacyShortcutImport.Snapshot, into payload: inout Payload, key: SymmetricKey) throws {
        var ids: [String: UUID] = [:]
        for (account, captured) in imported.values {
            let id = UUID()
            ids[account] = id
            let split = Self.splitCaptured(captured.bytes)
            let entry = MuseTermSecretEntry(id: id, name: captured.name, source: .legacyRecording, valueType: split.type)
            var record = try Self.record(entry: entry, value: split.value, key: key)
            record.legacyAccount = account.hasPrefix("muse-secret-ref:") ? nil : account
            payload.entries[id.uuidString] = record
        }
        var unresolvedReferences = Set<String>()
        let reservedAccounts = Set(imported.recordings.flatMap { $0.events.compactMap(\.protectedBytesReference) })
            .union(imported.values.keys)
        var unresolvedAliases: [String: String] = [:]
        payload.recordings = try imported.recordings.map { shortcut in
            var copy = shortcut
            for index in copy.events.indices where copy.events[index].requiresEchoOff {
                guard let account = copy.events[index].protectedBytesReference else {
                    throw MuseTermSecretError.storage(.legacyImportFailed)
                }
                if let id = ids[account], let captured = imported.values[account] {
                    copy.events[index].protectedBytesReference = Self.reference(id)
                    copy.events[index].appendedReturn = Self.splitCaptured(captured.bytes).appendedReturn
                } else {
                    // Keep the legacy alias unresolved. Playback stops only at
                    // this step, while the recording and library stay usable.
                    // A user-edited legacy alias can look like a canonical ID.
                    // Wrap it to keep missing legacy values separate from the
                    // strict integrity check for real canonical references.
                    let unresolved: String
                    if let mapped = unresolvedAliases[account] {
                        unresolved = mapped
                    } else {
                        var candidate = account
                        if account.hasPrefix("muse-secret-ref:") {
                            repeat { candidate = "legacy-unresolved:\(candidate)" }
                            while reservedAccounts.contains(candidate) || unresolvedReferences.contains(candidate)
                        }
                        unresolvedAliases[account] = candidate
                        unresolved = candidate
                    }
                    unresolvedReferences.insert(unresolved)
                    copy.events[index].protectedBytesReference = unresolved
                    copy.events[index].appendedReturn = false
                }
            }
            return copy
        }
        payload.unresolvedLegacyReferences = unresolvedReferences
    }

    private func withPayload<T>(write: Bool, beforeCommit: () throws -> Void = {},
                                _ perform: (inout Payload, SymmetricKey) throws -> T) throws -> T {
        let existingFiles = try MuseTermSecretStoreFiles(directory: directory, create: false)
        // Looking for a snapshot is read-only. Missing legacy sources are normal.
        // No mkdir or lock creation occurs for an untouched empty library.
        let initialData: Data?
        do { initialData = try existingFiles?.read(Self.dataFile) }
        catch { existingFiles?.close(); throw error }
        existingFiles?.close()
        let initialImport = initialData == nil ? try MuseTermLegacyShortcutImport.read(directories: legacyDirectories) : nil
        if !write, initialData == nil, initialImport == nil {
            var empty = Payload(version: Self.version, keyFingerprint: Data(), entries: [:], recordings: [])
            return try perform(&empty, SymmetricKey(size: .bits256))
        }
        guard let files = try MuseTermSecretStoreFiles(directory: directory, create: true) else {
            throw MuseTermSecretError.storage(.unavailable)
        }
        defer { files.close() }
        return try files.withLock {
            let existing = try files.read(Self.dataFile).map(decode)
            let material = try loadKey(files: files, payload: existing)
            var payload = existing ?? Payload(version: Self.version, keyFingerprint: material.fingerprint, entries: [:], recordings: nil)
            var upgraded = false
            if payload.recordings == nil {
                let imported: MuseTermLegacyShortcutImport.Snapshot?
                if let initialImport { imported = initialImport }
                else { imported = try MuseTermLegacyShortcutImport.read(directories: legacyDirectories) }
                if let imported { try importLegacy(imported, into: &payload, key: material.key) }
                else { payload.recordings = [] }
                payload.version = Self.version
                upgraded = true
            }
            try validate(payload, key: material.key)
            let result = try perform(&payload, material.key)
            try validate(payload, key: material.key)
            if write || upgraded {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data: Data
                do { data = try encoder.encode(payload) }
                catch { throw MuseTermSecretError.storage(.unavailable) }
                try files.write(data, to: Self.dataFile) {
                    if let raw = material.raw {
                        // Once the key is published, finish the data rename without
                        // another approval/cancellation point. Orphan keys are safe.
                        try files.write(raw, to: Self.keyFile, beforeCommit: beforeCommit)
                    } else { try beforeCommit() }
                }
            }
            return result
        }
    }
}
