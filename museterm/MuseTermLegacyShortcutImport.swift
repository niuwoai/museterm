import CryptoKit
import Darwin
import Foundation

/// Frozen legacy files are read only. This code never invokes the old vault's
/// save/delete methods or writes the legacy directory. Values that older builds
/// left only in the legacy Keychain are read once to seed the new vault.
@MainActor
enum MuseTermLegacyShortcutImport {
    struct CapturedValue {
        let name: String
        let bytes: Data
    }

    struct Snapshot {
        var recordings: [TerminalShortcut]
        var values: [String: CapturedValue]
    }

    static var defaultDirectories: [URL] {
        // Hosted unit tests must never import the real user recordings.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return [] }
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return [base.appendingPathComponent("WillDeep/terminal-shortcuts", isDirectory: true),
                base.appendingPathComponent("MuseTerm/TerminalShortcuts", isDirectory: true)]
    }

    private struct ProtectedPayload: Decodable {
        let version: Int
        let entries: [String: String]
    }

    static func read(directories: [URL]) throws -> Snapshot? {
        for directory in directories {
            guard let files = try ReadOnlyFiles(directory: directory) else { continue }
            defer { files.close() }
            guard let data = try files.read("shortcuts.json", secret: false) else { continue }
            do {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                var recordings = try decoder.decode([TerminalShortcut].self, from: data)
                guard Set(recordings.map(\.id)).count == recordings.count else { throw MuseTermSecretError.storage(.legacyImportFailed) }
                var names: [String: String] = [:]
                for index in recordings.indices {
                    guard Set(recordings[index].events.map(\.id)).count == recordings[index].events.count else {
                        throw MuseTermSecretError.storage(.legacyImportFailed)
                    }
                    for step in recordings[index].events.indices {
                        let event = recordings[index].events[step]
                        if event.requiresEchoOff {
                            let account = event.protectedBytesReference
                                ?? "terminal-shortcut/\(recordings[index].id.uuidString)/\(event.id.uuidString)"
                            guard !account.isEmpty else { throw MuseTermSecretError.storage(.legacyImportFailed) }
                            recordings[index].events[step].protectedBytesReference = account
                            names[account] = names[account] ?? L10n.format("secrets.recording_input_name", recordings[index].title, step + 1)
                        } else if event.protectedBytesReference != nil {
                            throw MuseTermSecretError.storage(.legacyImportFailed)
                        }
                    }
                }
                let encrypted = try files.read("protected-vault.json", secret: true)
                var values: [String: CapturedValue] = [:]
                if let encrypted {
                    // A corrupt or incomplete value file must not hide every
                    // recording. Unreadable values stay unresolved and stop
                    // playback only for the affected step.
                    if let payload = try? JSONDecoder().decode(ProtectedPayload.self, from: encrypted),
                       payload.version == 1,
                       !payload.entries.isEmpty,
                       let rawKey = try files.read("protected-vault.key", secret: true),
                       rawKey.count == 32 {
                        let key = SymmetricKey(data: rawKey)
                        for (account, encoded) in payload.entries {
                            guard !account.isEmpty,
                                  let sealed = Data(base64Encoded: encoded),
                                  let bytes = try? MuseTermLocalVaultCipher.open(sealed, using: key),
                                  !bytes.isEmpty else { continue }
                            values[account] = CapturedValue(name: names[account] ?? L10n.string("secrets.default_protected_input"), bytes: bytes)
                        }
                        guard try files.read("protected-vault.key", secret: true) == rawKey else {
                            throw MuseTermSecretError.storage(.inUse)
                        }
                    }
                }
                // Older builds stored some protected inputs only in the legacy
                // Keychain. Recover those before marking a step unresolved.
                for (account, name) in names where values[account] == nil {
                    let encoded = MuseTermKeychain.load(account: account)
                    guard let bytes = Data(base64Encoded: encoded), !bytes.isEmpty else { continue }
                    values[account] = CapturedValue(name: name, bytes: bytes)
                }
                // Old writers do not honor our lock. Reject an observed concurrent
                // rewrite rather than importing a mixed recording/value snapshot.
                guard try files.read("shortcuts.json", secret: false) == data,
                      try files.read("protected-vault.json", secret: true) == encrypted else {
                    throw MuseTermSecretError.storage(.inUse)
                }
                return Snapshot(recordings: recordings, values: values)
            } catch let error as MuseTermSecretError { throw error }
            catch { throw MuseTermSecretError.storage(.legacyImportFailed) }
        }
        return nil
    }

    private struct ReadOnlyFiles {
        private static let maximumBytes = 64 * 1024 * 1024
        private let descriptor: Int32

        init?(directory: URL) throws {
            let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { return nil }
                throw MuseTermSecretError.storage(.legacyImportFailed)
            }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else {
                Darwin.close(fd)
                throw MuseTermSecretError.storage(.unsafePermissions)
            }
            descriptor = fd
        }

        func close() { Darwin.close(descriptor) }

        func read(_ name: String, secret: Bool) throws -> Data? {
            let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                if errno == ENOENT { return nil }
                throw MuseTermSecretError.storage(.legacyImportFailed)
            }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid(), info.st_nlink == 1,
                  info.st_mode & (secret ? 0o077 : 0o022) == 0,
                  info.st_size >= 0, info.st_size <= Self.maximumBytes else {
                throw MuseTermSecretError.storage(.unsafePermissions)
            }
            // Legacy directories may be 0755 and shortcuts 0644, but secret files
            // must remain private, including their extended ACLs.
            if secret { try requirePrivateACL(fd) }
            let bytes = try file.read(upToCount: Int(info.st_size) + 1) ?? Data()
            guard bytes.count == info.st_size else { throw MuseTermSecretError.storage(.legacyImportFailed) }
            return bytes
        }

        private func requirePrivateACL(_ fd: Int32) throws {
            guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else {
                if errno == ENOENT || errno == ENOTSUP { return }
                throw MuseTermSecretError.storage(.unsafePermissions)
            }
            defer { acl_free(UnsafeMutableRawPointer(acl)) }
            var entry: acl_entry_t?
            var cursor = ACL_FIRST_ENTRY
            while acl_get_entry(acl, Int32(cursor.rawValue), &entry) == 0 {
                var tag = ACL_UNDEFINED_TAG
                guard acl_get_tag_type(entry, &tag) == 0, tag != ACL_EXTENDED_ALLOW else {
                    throw MuseTermSecretError.storage(.unsafePermissions)
                }
                cursor = ACL_NEXT_ENTRY
            }
        }
    }
}
