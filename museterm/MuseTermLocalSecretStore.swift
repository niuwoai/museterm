import CryptoKit
import Darwin
import Foundation

/// Asynchronous facade over the coordinator also used by recording mutations.
actor MuseTermLocalSecretStore {
    nonisolated static var defaultDirectory: URL {
        // Hosted unit tests must never read or write the real user vault.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("MuseTerm-Tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
                .appendingPathComponent("Secrets", isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MuseTerm/Secrets", isDirectory: true)
    }

    private let directory: URL
    private let legacyDirectories: [URL]?

    /// Explicit temporary directories never implicitly inspect real legacy data.
    init(directory: URL = MuseTermLocalSecretStore.defaultDirectory, legacyDirectories: [URL]? = nil) {
        self.directory = directory
        self.legacyDirectories = legacyDirectories
    }

    func list() async throws -> [MuseTermSecretEntry] {
        let directory = directory, legacy = legacyDirectories
        return try await MainActor.run { try MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacy).list() }
    }

    @discardableResult
    func add(_ entry: MuseTermSecretEntry, value: Data, authorization: MuseTermSecretAuthorization,
             requestProof: MuseTermSecretRequestProof?) async throws -> MuseTermSecretEntry {
        try authorization.consume()
        try requestProof?.check()
        let directory = directory, legacy = legacyDirectories
        return try await MainActor.run {
            try MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacy)
                .add(entry, value: value) {
                    try authorization.checkDeadline()
                    try requestProof?.check()
                }
        }
    }

    func read(_ id: UUID, authorization: MuseTermSecretAuthorization) async throws -> String {
        try authorization.consume()
        let directory = directory, legacy = legacyDirectories
        return try await MainActor.run {
            let value = try MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacy).readText(id)
            try authorization.checkDeadline()
            return value
        }
    }

    @discardableResult
    func update(_ entry: MuseTermSecretEntry, replacement: Data?, authorization: MuseTermSecretAuthorization) async throws -> MuseTermSecretEntry {
        try authorization.consume()
        let directory = directory, legacy = legacyDirectories
        return try await MainActor.run {
            try MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacy)
                .update(entry, replacement: replacement) { try authorization.checkDeadline() }
        }
    }

    func delete(_ id: UUID, authorization: MuseTermSecretAuthorization) async throws {
        try authorization.consume()
        let directory = directory, legacy = legacyDirectories
        try await MainActor.run {
            try MuseTermUnifiedSecretLibrary(directory: directory, legacyDirectories: legacy)
                .delete(id) { try authorization.checkDeadline() }
        }
    }
}

/// Relative syscalls pin operations to a checked directory. The read-only mode
/// neither creates the directory nor a lock file; empty-list requests have no writes.
nonisolated struct MuseTermSecretStoreFiles {
    private static let directoryMode: mode_t = 0o700
    private static let fileMode: mode_t = 0o600
    private static let permissionMask: mode_t = 0o7777
    private static let maximumFileBytes = 64 * 1024 * 1024
    private let descriptor: Int32

    init?(directory: URL, create: Bool) throws {
        if create {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: Int(Self.directoryMode)])
            } catch { throw MuseTermSecretError.storage(.unavailable) }
        }
        let descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            if !create, errno == ENOENT { return nil }
            throw Self.openFailure(errno)
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_uid == geteuid(), info.st_mode & Self.permissionMask == Self.directoryMode else {
            Darwin.close(descriptor)
            throw MuseTermSecretError.storage(.unsafePermissions)
        }
        do { try Self.requirePrivateACL(descriptor) }
        catch {
            Darwin.close(descriptor)
            throw error
        }
        self.descriptor = descriptor
    }

    func close() { Darwin.close(descriptor) }

    func withLock<T>(_ perform: () throws -> T) throws -> T {
        let lock = openat(descriptor, ".vault.lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, Self.fileMode)
        guard lock >= 0 else { throw Self.openFailure(errno) }
        defer { Darwin.close(lock) }
        _ = try Self.checkedFile(lock)
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
            throw MuseTermSecretError.storage(errno == EWOULDBLOCK ? .inUse : .unavailable)
        }
        return try perform()
    }

    func read(_ name: String, limit: Int = Self.maximumFileBytes) throws -> Data? {
        let fd = openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw Self.openFailure(errno)
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let size = try Self.checkedFile(fd)
        guard size >= 0, size <= limit else { throw MuseTermSecretError.storage(.corrupt) }
        do {
            let data = try file.read(upToCount: size + 1) ?? Data()
            guard data.count == size else { throw MuseTermSecretError.storage(.corrupt) }
            return data
        } catch let error as MuseTermSecretError { throw error }
        catch { throw MuseTermSecretError.storage(.unavailable) }
    }

    func write(_ data: Data, to name: String, beforeCommit: () throws -> Void = {}) throws {
        guard data.count <= Self.maximumFileBytes else { throw MuseTermSecretError.storage(.tooLarge) }
        let temporary = ".museterm-vault-\(UUID().uuidString).tmp"
        let fd = openat(descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, Self.fileMode)
        guard fd >= 0 else { throw Self.openFailure(errno) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var didCommit = false
        defer { if !didCommit { _ = unlinkat(descriptor, temporary, 0) } }
        guard fchmod(fd, Self.fileMode) == 0 else { throw MuseTermSecretError.storage(.unsafePermissions) }
        _ = try Self.checkedFile(fd)
        do {
            try file.write(contentsOf: data)
            try file.synchronize()
            try file.close()
        } catch { throw MuseTermSecretError.storage(.unavailable) }
        try beforeCommit()
        guard renameat(descriptor, temporary, descriptor, name) == 0 else { throw Self.openFailure(errno) }
        didCommit = true
        var syncResult: Int32
        repeat { syncResult = fsync(descriptor) } while syncResult != 0 && errno == EINTR
        guard syncResult == 0 else { throw MuseTermSecretError.storage(.commitUncertain) }
    }

    private static func checkedFile(_ fd: Int32) throws -> Int {
        var info = stat()
        guard fstat(fd, &info) == 0,
              info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1,
              info.st_mode & permissionMask == fileMode else {
            throw MuseTermSecretError.storage(.unsafePermissions)
        }
        try requirePrivateACL(fd)
        return Int(info.st_size)
    }

    private static func requirePrivateACL(_ fd: Int32) throws {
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

    private static func openFailure(_ code: Int32) -> MuseTermSecretError {
        .storage(code == ELOOP || code == ENOTDIR ? .unsafePermissions : .unavailable)
    }
}
