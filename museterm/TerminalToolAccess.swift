import Darwin
import Foundation
import Security

enum TerminalToolAccess {
    static let builtInClientID = "museterm-cli"
    static let builtInClientTokenFileName = "cli-access-token"
    static let mobileControlClientID = "museterm-mobile-control"
    static let mobileControlTokenFileName = "control-token"
    static let keychainServiceName = "im.some.museterm.tool-access"
    static let auditFileName = "access-audit.jsonl"

    private static let mobileTokenLock = NSLock()
    nonisolated(unsafe) private static var mobileControlToken: String?
    nonisolated(unsafe) private static var mobileControlTokenFile: URL?

    private static let builtInTokenLock = NSLock()
    nonisolated(unsafe) private static var builtInClientToken: String?
    nonisolated(unsafe) private static var builtInClientTokenFile: URL?

    static var auditFile: URL {
        TerminalToolPaths.rootDirectory.appendingPathComponent(auditFileName)
    }

    static func builtInClientTokenURL(at root: URL = TerminalToolPaths.rootDirectory) -> URL {
        root.appendingPathComponent(builtInClientTokenFileName)
    }

    static var defaultMobileControlRoot: URL {
        TerminalToolPaths.rootDirectory
            .deletingLastPathComponent()
            .appendingPathComponent("Mobile Control", isDirectory: true)
    }

    static func mobileControlTokenURL(at root: URL = defaultMobileControlRoot) -> URL {
        root.appendingPathComponent(mobileControlTokenFileName)
    }

    static func isPaired(clientID: String = builtInClientID) -> Bool {
        !storedToken(clientID: clientID).isEmpty
    }

    /// Generates an ephemeral per-launch token for the MuseTerm-owned mobile
    /// control MCP helper. Stored in memory and written atomically to a 0600
    /// file inside the 0700 Mobile Control directory instead of the macOS
    /// Login Keychain, avoiding repeated `/usr/bin/security` ACL password
    /// prompts when the gateway starts or restarts.
    @discardableResult
    static func pairMobileControl(at root: URL = defaultMobileControlRoot) throws -> String {
        let token = try generateRandomToken()
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)

        let tokenURL = mobileControlTokenURL(at: root)
        try TerminalToolPrivateWriter.write(Data(token.utf8), to: tokenURL)

        let previousURL: URL? = mobileTokenLock.withLock {
            let old = mobileControlTokenFile
            mobileControlToken = token
            mobileControlTokenFile = tokenURL
            return old
        }
        if let previousURL, previousURL.standardizedFileURL != tokenURL.standardizedFileURL {
            try? manager.removeItem(at: previousURL)
        }
        // Best-effort cleanup of any legacy Login Keychain item created by older builds.
        MuseTermKeychain.delete(account: mobileControlClientID, serviceName: keychainServiceName)
        return token
    }

    /// Stores the `museterm-cli` pairing token in an atomic 0600 file inside the 0700 Tools
    /// directory (and caches it in memory) so in-place App upgrades or code-signature updates
    /// never invalidate active CLI write pairing or fail with macOS Keychain error -67049.
    /// Also mirrors to the Login Keychain on a best-effort basis for older installed CLI scripts.
    @discardableResult
    static func pairBuiltInClient(at root: URL = TerminalToolPaths.rootDirectory) throws -> String {
        let token = try generateRandomToken()
        let tokenURL = try writePrivateToken(token, fileName: builtInClientTokenFileName, at: root)
        let previousURL: URL? = builtInTokenLock.withLock {
            let old = builtInClientTokenFile
            builtInClientToken = token
            builtInClientTokenFile = tokenURL
            return old
        }
        if let previousURL, previousURL.standardizedFileURL != tokenURL.standardizedFileURL {
            try? FileManager.default.removeItem(at: previousURL)
        }
        // Best-effort sync to Keychain for backwards compatibility with older CLI binaries.
        // Failures such as -67049 (app binary replaced on disk before restart) must not break pairing.
        if !MuseTermKeychain.isUsingInMemoryTestStorage {
            _ = try? MuseTermKeychain.save(token, account: builtInClientID, serviceName: keychainServiceName)
            MuseTermKeychain.delete(account: MuseTermLegacyCompatibility.legacyClientID, serviceName: keychainServiceName)
        }
        return token
    }

    @discardableResult
    static func pair(clientID: String = builtInClientID) throws -> String {
        if clientID == mobileControlClientID {
            return try pairMobileControl()
        }
        if clientID == builtInClientID, !MuseTermKeychain.isUsingInMemoryTestStorage {
            return try pairBuiltInClient()
        }
        let token = try generateRandomToken()
        let saved = try MuseTermKeychain.save(token, account: clientID, serviceName: keychainServiceName)
        if clientID == builtInClientID {
            MuseTermKeychain.delete(account: MuseTermLegacyCompatibility.legacyClientID, serviceName: keychainServiceName)
        }
        return saved
    }

    static func revoke(clientID: String = builtInClientID) {
        if clientID == mobileControlClientID {
            let previousURL: URL? = mobileTokenLock.withLock {
                let old = mobileControlTokenFile
                mobileControlToken = nil
                mobileControlTokenFile = nil
                return old
            }
            if let previousURL {
                try? FileManager.default.removeItem(at: previousURL)
            }
            let defaultURL = mobileControlTokenURL()
            if previousURL?.standardizedFileURL != defaultURL.standardizedFileURL {
                try? FileManager.default.removeItem(at: defaultURL)
            }
            MuseTermKeychain.delete(account: mobileControlClientID, serviceName: keychainServiceName)
            return
        }
        if clientID == builtInClientID {
            let previousURL: URL? = builtInTokenLock.withLock {
                let old = builtInClientTokenFile
                builtInClientToken = nil
                builtInClientTokenFile = nil
                return old
            }
            if let previousURL {
                try? FileManager.default.removeItem(at: previousURL)
            }
            if !MuseTermKeychain.isUsingInMemoryTestStorage {
                let defaultURL = builtInClientTokenURL()
                if previousURL?.standardizedFileURL != defaultURL.standardizedFileURL {
                    try? FileManager.default.removeItem(at: defaultURL)
                }
            }
        }
        MuseTermKeychain.delete(account: clientID, serviceName: keychainServiceName)
        if clientID == builtInClientID {
            MuseTermKeychain.delete(account: MuseTermLegacyCompatibility.legacyClientID, serviceName: keychainServiceName)
        }
    }

    private static func generateRandomToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let randomStatus = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard randomStatus == errSecSuccess else {
            throw MuseTermKeychainError(status: randomStatus)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func allowsAction(clientID: String?, action: String) -> Bool {
        let isMobile = normalizedClientID(clientID) == mobileControlClientID
        if action == TerminalAgentToolService.mobileBindAction || action == "create_mobile_tab" { return isMobile }
        guard isMobile else { return true }
        switch action {
        case "refresh_state",
             "read_history",
             "get_agent_state",
             "takeover_tab",
             "renew_tab_control",
             "resume_tab_control",
             "release_tab",
             "input",
             "send_text",
             "send_key":
            return true
        default:
            return false
        }
    }

    static func authorizes(clientID: String?, token: String?) -> Bool {
        guard
            let clientID = normalizedClientID(clientID),
            let token,
            !token.isEmpty,
            token.utf8.count <= 256
        else { return false }

        let expected = storedToken(clientID: clientID)
        guard !expected.isEmpty else { return false }
        return constantTimeEqual(expected, token)
    }

    private static func storedToken(clientID: String) -> String {
        if clientID == mobileControlClientID {
            let active = mobileTokenLock.withLock { mobileControlToken } ?? ""
            if !active.isEmpty { return active }
            // In production, mobile control never reads the macOS Login Keychain.
            guard MuseTermKeychain.isUsingInMemoryTestStorage else { return "" }
            return MuseTermKeychain.load(account: clientID, serviceName: keychainServiceName)
        }
        if clientID == builtInClientID {
            if let cached = builtInTokenLock.withLock({ builtInClientToken }), !cached.isEmpty {
                return cached
            }
            if !MuseTermKeychain.isUsingInMemoryTestStorage {
                if let fileToken = readPrivateToken(at: builtInClientTokenURL()) {
                    builtInTokenLock.withLock {
                        builtInClientToken = fileToken
                        builtInClientTokenFile = builtInClientTokenURL()
                    }
                    return fileToken
                }
            }
        }
        let token = MuseTermKeychain.load(account: clientID, serviceName: keychainServiceName)
        if !token.isEmpty {
            if clientID == builtInClientID, !MuseTermKeychain.isUsingInMemoryTestStorage {
                mirrorLegacyKeychainTokenToPrivateFile(token)
            }
            return token
        }
        guard clientID == builtInClientID else { return "" }
        let legacy = MuseTermKeychain.load(account: MuseTermLegacyCompatibility.legacyClientID, serviceName: keychainServiceName)
        if !legacy.isEmpty, !MuseTermKeychain.isUsingInMemoryTestStorage {
            mirrorLegacyKeychainTokenToPrivateFile(legacy)
        }
        return legacy
    }

    private static func mirrorLegacyKeychainTokenToPrivateFile(_ token: String) {
        let root = TerminalToolPaths.rootDirectory
        let mirroredURL = try? writePrivateToken(token, fileName: builtInClientTokenFileName, at: root)
        builtInTokenLock.withLock {
            builtInClientToken = token
            if let mirroredURL {
                builtInClientTokenFile = mirroredURL
            }
        }
    }

    private static func writePrivateToken(_ token: String, fileName: String, at root: URL) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let values = try root.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let tokenURL = root.appendingPathComponent(fileName)
        try TerminalToolPrivateWriter.write(Data(token.utf8), to: tokenURL)
        return tokenURL
    }

    static func readPrivateToken(at tokenURL: URL) -> String? {
        let dirURL = tokenURL.deletingLastPathComponent()
        var dirStat = Darwin.stat()
        guard lstat(dirURL.path, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == getuid(),
              (dirStat.st_mode & 0o077) == 0 else {
            return nil
        }
        let fd = Darwin.open(tokenURL.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var fileStat = Darwin.stat()
        guard fstat(fd, &fileStat) == 0,
              (fileStat.st_mode & S_IFMT) == S_IFREG,
              fileStat.st_uid == getuid(),
              (fileStat.st_mode & 0o077) == 0,
              fileStat.st_size > 0,
              fileStat.st_size <= 512 else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: 513)
        let count = Darwin.read(fd, &buffer, buffer.count)
        guard count > 0, count <= 512 else { return nil }
        let token = String(decoding: buffer.prefix(count), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.utf8.count <= 256 else { return nil }
        return token
    }

    static func recordAuthorization(clientID: String?, action: String, allowed: Bool) {
        let record = AuditRecord(
            timestamp: Date(),
            clientID: normalizedClientID(clientID) ?? "unpaired",
            action: action,
            result: allowed ? "authorized" : "denied"
        )
        guard let data = try? JSONEncoder.auditEncoder.encode(record) else { return }

        do {
            try TerminalToolPaths.ensureDirectories()
            if !FileManager.default.fileExists(atPath: auditFile.path) {
                FileManager.default.createFile(atPath: auditFile.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: auditFile)
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
            try handle.write(contentsOf: Data([0x0A]))
            try handle.close()
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: auditFile.path
            )
        } catch {
            NSLog("MuseTerm tool access audit failed: \(error.localizedDescription)")
        }
    }

    private static func normalizedClientID(_ clientID: String?) -> String? {
        let value = clientID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty, value.count <= 80 else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        guard value.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return value
    }

    private static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = UInt8(truncatingIfNeeded: left.count ^ right.count)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let leftByte = index < left.count ? left[index] : 0
            let rightByte = index < right.count ? right[index] : 0
            difference |= leftByte ^ rightByte
        }
        return difference == 0
    }

    private struct AuditRecord: Codable {
        let timestamp: Date
        let clientID: String
        let action: String
        let result: String
    }
}

private extension JSONEncoder {
    static var auditEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}
