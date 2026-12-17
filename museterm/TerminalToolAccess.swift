import Foundation
import Security

enum TerminalToolAccess {
    static let builtInClientID = "museterm-cli"
    static let mobileControlClientID = "museterm-mobile-control"
    static let mobileControlTokenFileName = "control-token"
    static let keychainServiceName = "im.some.museterm.tool-access"
    static let auditFileName = "access-audit.jsonl"

    private static let mobileTokenLock = NSLock()
    nonisolated(unsafe) private static var mobileControlToken: String?
    nonisolated(unsafe) private static var mobileControlTokenFile: URL?

    static var auditFile: URL {
        TerminalToolPaths.rootDirectory.appendingPathComponent(auditFileName)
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

    @discardableResult
    static func pair(clientID: String = builtInClientID) throws -> String {
        if clientID == mobileControlClientID {
            return try pairMobileControl()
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
        let token = MuseTermKeychain.load(account: clientID, serviceName: keychainServiceName)
        guard token.isEmpty, clientID == builtInClientID else { return token }
        return MuseTermKeychain.load(account: MuseTermLegacyCompatibility.legacyClientID, serviceName: keychainServiceName)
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
