import CryptoKit
import Foundation

/// Safe ZIP archive installer for MuseTerm plugins.
/// Guards against Zip Slip path traversal, symlink escapes, zip bombs,
/// lifecycle scripts, and invalid manifests before installing atomically.
nonisolated enum TerminalPluginArchiveInstaller {
    static let maxArchiveBytes: Int64 = 50 * 1024 * 1024
    static let maxExtractedBytes: Int64 = 100 * 1024 * 1024
    static let maxFileCount = 2_000

    struct ExtractedPlugin: Equatable, Sendable {
        let draft: TerminalPluginManifest.PluginDraft
        let rootDirectory: URL
        let hasDependencies: Bool
    }

    static func verifySHA256(of fileURL: URL, expectedHex: String) throws {
        let normalized = expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalized.count == 64, normalized.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.invalid_checksum"))
        }
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 65_536)
            if chunk.isEmpty { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        let actual = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard actual == normalized else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.checksum_mismatch"))
        }
    }

    /// Inspects and extracts `zipURL` into `stagingRoot` after verifying safety constraints.
    /// Caller owns cleanup of `stagingRoot`.
    static func extractAndValidate(
        zipURL: URL,
        into stagingRoot: URL,
        subpath: String? = nil,
        appVersion: String = AppVersion.value
    ) throws -> ExtractedPlugin {
        let fm = FileManager.default
        guard fm.fileExists(atPath: zipURL.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.archive_missing"))
        }
        let attrs = try fm.attributesOfItem(atPath: zipURL.path)
        let archiveSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard archiveSize > 0, archiveSize <= maxArchiveBytes else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.archive_too_large"))
        }

        // 1. Inspect zip entry names BEFORE extracting (prevents Zip Slip).
        let entries = try listZipEntries(zipURL)
        guard !entries.isEmpty, entries.count <= maxFileCount else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.archive_invalid"))
        }
        for entry in entries {
            guard isSafeRelativeArchivePath(entry) else {
                throw TerminalPluginError.failed(L10n.string("plugin.error.archive_unsafe_path"))
            }
        }

        // 2. Extract into isolated staging directory.
        try fm.createDirectory(at: stagingRoot, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try runUnzip(zipURL: zipURL, destination: stagingRoot)

        // 3. Reject any symlinks and enforce uncompressed byte/file limits.
        var totalBytes: Int64 = 0
        var totalFiles = 0
        if let enumerator = fm.enumerator(
            at: stagingRoot,
            includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                let values = try fileURL.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                if values.isSymbolicLink == true {
                    throw TerminalPluginError.failed(L10n.string("plugin.error.archive_symlink"))
                }
                if values.isRegularFile == true {
                    totalFiles += 1
                    totalBytes += Int64(values.fileSize ?? 0)
                    guard totalFiles <= maxFileCount, totalBytes <= maxExtractedBytes else {
                        throw TerminalPluginError.failed(L10n.string("plugin.error.archive_too_large"))
                    }
                }
            }
        }

        // 4. Locate package root (either stagingRoot/package.json or single top-level wrapper folder).
        let baseRoot = try resolvePackageRoot(in: stagingRoot)
        let pluginRoot: URL
        if let subpath, !subpath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let clean = subpath.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard isSafeRelativeArchivePath(clean) else {
                throw TerminalPluginError.failed(L10n.string("plugin.error.archive_unsafe_path"))
            }
            pluginRoot = baseRoot.appendingPathComponent(clean, isDirectory: true)
        } else {
            pluginRoot = baseRoot
        }

        let packageURL = pluginRoot.appendingPathComponent("package.json")
        guard fm.fileExists(atPath: packageURL.path) else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.missing_package_json"))
        }
        let packageData = try Data(contentsOf: packageURL)
        let draft: TerminalPluginManifest.PluginDraft
        switch TerminalPluginManifest.read(packageData: packageData, appVersion: appVersion) {
        case .success(let parsed):
            draft = parsed
        case .failure(let failure):
            let reason = failure.issues.first?.message ?? L10n.string("plugin.error.archive_invalid")
            throw TerminalPluginError.failed(reason)
        }
        let entryURL = pluginRoot.appendingPathComponent(draft.entry)
        guard fm.fileExists(atPath: entryURL.path) else {
            throw TerminalPluginError.missingExport(draft.entry)
        }
        let hasDependencies: Bool = {
            guard let json = try? JSONSerialization.jsonObject(with: packageData) as? [String: Any],
                  let deps = json["dependencies"] as? [String: Any] else { return false }
            return !deps.isEmpty
        }()
        return ExtractedPlugin(draft: draft, rootDirectory: pluginRoot, hasDependencies: hasDependencies)
    }

    static func isSafeRelativeArchivePath(_ path: String) -> Bool {
        guard !path.isEmpty,
              !path.hasPrefix("/"),
              !path.hasPrefix("\\"),
              !path.contains("\0"),
              !path.contains("\\") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") { return false }
        return true
    }

    private static func resolvePackageRoot(in stagingRoot: URL) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: stagingRoot.appendingPathComponent("package.json").path) {
            return stagingRoot
        }
        let children = (try? fm.contentsOfDirectory(
            at: stagingRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?.filter { $0.lastPathComponent != "__MACOSX" } ?? []
        if children.count == 1,
           (try? children[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           fm.fileExists(atPath: children[0].appendingPathComponent("package.json").path) {
            return children[0]
        }
        // Also support GitHub archive wrapper when a `subpath` will be applied inside it.
        if children.count == 1,
           (try? children[0].resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            return children[0]
        }
        throw TerminalPluginError.failed(L10n.string("plugin.error.missing_package_json"))
    }

    private static func listZipEntries(_ zipURL: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", zipURL.path]
        let output = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = output
        process.standardError = errorPipe
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw TerminalPluginError.failed(L10n.string("plugin.error.archive_invalid"))
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func runUnzip(zipURL: URL, destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-q", "-o", zipURL.path, "-d", destination.path]
        let errorPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errorPipe
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let reason = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? L10n.string("plugin.error.archive_invalid")
            throw TerminalPluginError.failed(String(reason.prefix(300)))
        }
    }
}
