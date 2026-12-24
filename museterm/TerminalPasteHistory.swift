import AppKit
import Foundation
import ImageIO

/// Host-side paste history store for text and image pastes.
///
/// - Text entries are always redacted through `TerminalSecretBoundary.redact` before persistence
///   and truncated to `maxTextBytes` on grapheme boundaries.
/// - Image entries are validated for byte size and pixel dimensions before being written as
///   standalone PNG files under `<directory>/images/<uuid>.png`; `index.json` stores only
///   filenames and metadata, never inline image binaries.
/// - All persistence uses `TerminalToolPrivateWriter` (0600 temporary file + atomic rename).
@MainActor
final class TerminalPasteHistory {
    static let shared = TerminalPasteHistory()

    static let schemaVersion = 1
    static let defaultMaxEntries = 500
    static let defaultMaxTextBytes = 64 * 1_024
    static let defaultPreviewMaxCharacters = 200
    static let defaultMaxImageBytes = 8 * 1_024 * 1_024
    static let defaultMaxImageDimension = 4_096
    static let defaultMaxImagePixels = 16_777_216
    static let defaultPageLimit = 50
    static let maxPageLimit = 200

    nonisolated enum Kind: String, Codable, Equatable, Sendable {
        case text
        case image
    }

    nonisolated struct Entry: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let kind: Kind
        let timestamp: TimeInterval
        let byteCount: Int
        /// Stored text, already redacted via `TerminalSecretBoundary.redact` and truncated.
        let text: String?
        let truncated: Bool?
        /// Standalone filename under `images/` (e.g. `<uuid>.png`), never a path or binary blob.
        let imageFilename: String?
        let imageWidth: Int?
        let imageHeight: Int?
    }

    nonisolated struct Summary: Equatable, Identifiable, Sendable {
        let id: String
        let kind: Kind
        let timestamp: TimeInterval
        let byteCount: Int
        let preview: String?
        let truncated: Bool
        let imageFilename: String?
        let imageWidth: Int?
        let imageHeight: Int?
    }

    nonisolated struct Page: Equatable, Sendable {
        let items: [Summary]
        let total: Int
        let offset: Int
        let limit: Int
        let hasMore: Bool
    }

    private nonisolated struct PersistedIndex: Codable {
        var schemaVersion: Int
        var entries: [Entry]
    }

    let directory: URL
    let maxEntries: Int
    let maxTextBytes: Int
    let previewMaxCharacters: Int
    let maxImageBytes: Int
    let maxImageDimension: Int
    let maxImagePixels: Int

    private let fileManager = FileManager.default
    private var entries: [Entry] = []

    var indexURL: URL {
        directory.appendingPathComponent("index.json")
    }

    var imagesDirectory: URL {
        directory.appendingPathComponent("images", isDirectory: true)
    }

    nonisolated static var defaultDirectory: URL {
        if let root = ProcessInfo.processInfo.environment["MUSETERM_PLUGIN_TEST_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root, isDirectory: true)
                .deletingLastPathComponent()
                .appendingPathComponent("PluginData", isDirectory: true)
                .appendingPathComponent("_shared", isDirectory: true)
                .appendingPathComponent("paste-history", isDirectory: true)
        }
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("MuseTerm-Tests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
                .appendingPathComponent("PluginData", isDirectory: true)
                .appendingPathComponent("_shared", isDirectory: true)
                .appendingPathComponent("paste-history", isDirectory: true)
        }
        return TerminalPluginStore.shared.pasteHistoryDirectory
    }

    init(
        directory: URL = TerminalPasteHistory.defaultDirectory,
        maxEntries: Int = TerminalPasteHistory.defaultMaxEntries,
        maxTextBytes: Int = TerminalPasteHistory.defaultMaxTextBytes,
        previewMaxCharacters: Int = TerminalPasteHistory.defaultPreviewMaxCharacters,
        maxImageBytes: Int = TerminalPasteHistory.defaultMaxImageBytes,
        maxImageDimension: Int = TerminalPasteHistory.defaultMaxImageDimension,
        maxImagePixels: Int = TerminalPasteHistory.defaultMaxImagePixels
    ) {
        self.directory = directory.standardizedFileURL
        self.maxEntries = max(1, maxEntries)
        self.maxTextBytes = max(1, maxTextBytes)
        self.previewMaxCharacters = max(1, previewMaxCharacters)
        self.maxImageBytes = max(1, maxImageBytes)
        self.maxImageDimension = max(1, maxImageDimension)
        self.maxImagePixels = max(1, maxImagePixels)
        self.entries = loadIndex()
    }

    var count: Int { entries.count }

    /// Records a pasted text entry after redacting secrets through `TerminalSecretBoundary.redact`
    /// and truncating to `maxTextBytes`.
    @discardableResult
    func recordText(_ rawText: String, timestamp: Date = Date()) -> Entry? {
        guard !rawText.isEmpty else { return nil }
        let redacted = TerminalSecretBoundary.redact(rawText)
        let (storedText, wasTruncated) = Self.truncateUTF8(redacted, maxBytes: maxTextBytes)
        let entry = Entry(
            id: UUID().uuidString.lowercased(),
            kind: .text,
            timestamp: timestamp.timeIntervalSince1970,
            byteCount: storedText.utf8.count,
            text: storedText,
            truncated: wasTruncated,
            imageFilename: nil,
            imageWidth: nil,
            imageHeight: nil
        )
        guard appendAndPersist(entry) else { return nil }
        return entry
    }

    /// Records a pasted PNG image as a standalone file under `images/<uuid>.png`.
    /// Skips recording if the image is invalid or exceeds byte or pixel-dimension limits.
    @discardableResult
    func recordImage(png: Data, image: NSImage? = nil, timestamp: Date = Date()) -> Entry? {
        guard !png.isEmpty, png.count <= maxImageBytes else { return nil }
        guard let dimensions = Self.imageDimensions(fromPNG: png, fallback: image) else { return nil }
        guard dimensions.width > 0, dimensions.height > 0,
              dimensions.width <= maxImageDimension,
              dimensions.height <= maxImageDimension,
              Int64(dimensions.width) * Int64(dimensions.height) <= Int64(maxImagePixels) else {
            return nil
        }

        let id = UUID().uuidString.lowercased()
        let filename = "\(id).png"
        let imageURL = imagesDirectory.appendingPathComponent(filename)
        do {
            try ensureDirectoriesExist()
            try TerminalToolPrivateWriter.write(png, to: imageURL)
        } catch {
            return nil
        }

        let entry = Entry(
            id: id,
            kind: .image,
            timestamp: timestamp.timeIntervalSince1970,
            byteCount: png.count,
            text: nil,
            truncated: nil,
            imageFilename: filename,
            imageWidth: dimensions.width,
            imageHeight: dimensions.height
        )
        guard appendAndPersist(entry) else {
            try? fileManager.removeItem(at: imageURL)
            return nil
        }
        return entry
    }

    /// Returns a paginated, newest-first list of paste history summaries.
    func list(offset: Int = 0, limit: Int = TerminalPasteHistory.defaultPageLimit, kind: Kind? = nil) -> Page {
        let clampedOffset = max(0, offset)
        let clampedLimit = min(max(1, limit), Self.maxPageLimit)
        let filtered: [Entry]
        if let kind {
            filtered = entries.filter { $0.kind == kind }
        } else {
            filtered = entries
        }
        let total = filtered.count
        guard clampedOffset < total else {
            return Page(items: [], total: total, offset: clampedOffset, limit: clampedLimit, hasMore: false)
        }
        let end = min(total, clampedOffset + clampedLimit)
        let slice = filtered[clampedOffset..<end]
        let items = slice.map { entry -> Summary in
            let preview: String?
            if entry.kind == .text, let text = entry.text {
                preview = String(text.prefix(previewMaxCharacters))
            } else {
                preview = nil
            }
            return Summary(
                id: entry.id,
                kind: entry.kind,
                timestamp: entry.timestamp,
                byteCount: entry.byteCount,
                preview: preview,
                truncated: entry.truncated ?? false,
                imageFilename: entry.imageFilename,
                imageWidth: entry.imageWidth,
                imageHeight: entry.imageHeight
            )
        }
        return Page(
            items: items,
            total: total,
            offset: clampedOffset,
            limit: clampedLimit,
            hasMore: end < total
        )
    }

    /// Looks up a text entry by ID.
    func textEntry(id: String) -> Entry? {
        guard !id.isEmpty else { return nil }
        return entries.first { $0.id == id && $0.kind == .text }
    }

    /// Looks up an image entry by ID and returns its verified absolute file URL under `images/`.
    func imageEntry(id: String) -> (entry: Entry, fileURL: URL)? {
        guard !id.isEmpty,
              let entry = entries.first(where: { $0.id == id && $0.kind == .image }),
              let filename = entry.imageFilename,
              Self.isSafeImageFilename(filename) else {
            return nil
        }
        let resolvedImagesDir = imagesDirectory.standardizedFileURL
        let url = resolvedImagesDir.appendingPathComponent(filename).standardizedFileURL
        guard url.path.hasPrefix(resolvedImagesDir.path + "/"),
              fileManager.fileExists(atPath: url.path) else {
            return nil
        }
        return (entry, url)
    }

    /// Reads a stored PNG image entry and writes its image data directly to the system pasteboard
    /// (both `.png` and `.tiff` representations, without text/path fallback).
    func copyImageToPasteboard(
        id: String,
        pasteboard: NSPasteboard = .general
    ) -> (entry: Entry, byteCount: Int)? {
        guard let resolved = imageEntry(id: id),
              let pngData = try? Data(contentsOf: resolved.fileURL),
              !pngData.isEmpty,
              pngData.count <= maxImageBytes,
              pngData.count >= Self.pngSignature.count,
              pngData.prefix(Self.pngSignature.count).elementsEqual(Self.pngSignature),
              let image = NSImage(data: pngData) else {
            return nil
        }
        pasteboard.clearContents()
        let wrotePNG = pasteboard.setData(pngData, forType: .png)
        if let tiffData = image.tiffRepresentation {
            _ = pasteboard.setData(tiffData, forType: .tiff)
        }
        return wrotePNG ? (resolved.entry, pngData.count) : nil
    }

    /// Clears all persisted paste history entries and deletes stored image files.
    func clear() {
        let removed = entries
        entries.removeAll()
        for entry in removed {
            removeImageFile(for: entry)
        }
        if let existingImages = try? fileManager.contentsOfDirectory(
            at: imagesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for file in existingImages {
                try? fileManager.removeItem(at: file)
            }
        }
        do {
            try ensureDirectoriesExist()
            try persistIndex()
        } catch {
            // Best-effort persistence on clear; in-memory state is already cleared.
        }
    }

    // MARK: - Persistence & Helpers

    private func appendAndPersist(_ entry: Entry) -> Bool {
        var updated = entries
        updated.insert(entry, at: 0)
        var evicted: [Entry] = []
        if updated.count > maxEntries {
            evicted = Array(updated[maxEntries...])
            updated.removeLast(updated.count - maxEntries)
        }
        do {
            try ensureDirectoriesExist()
            let payload = PersistedIndex(schemaVersion: Self.schemaVersion, entries: updated)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(payload)
            try TerminalToolPrivateWriter.write(data, to: indexURL)
            entries = updated
            for dropped in evicted {
                removeImageFile(for: dropped)
            }
            return true
        } catch {
            return false
        }
    }

    private func persistIndex() throws {
        let payload = PersistedIndex(schemaVersion: Self.schemaVersion, entries: entries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        try TerminalToolPrivateWriter.write(data, to: indexURL)
    }

    private func loadIndex() -> [Entry] {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(PersistedIndex.self, from: data),
              decoded.schemaVersion == Self.schemaVersion else {
            return []
        }
        let validated = decoded.entries.filter { entry in
            guard !entry.id.isEmpty else { return false }
            switch entry.kind {
            case .text:
                return entry.text != nil
            case .image:
                guard let name = entry.imageFilename, Self.isSafeImageFilename(name) else { return false }
                return true
            }
        }
        return Array(validated.prefix(maxEntries))
    }

    private func ensureDirectoriesExist() throws {
        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.createDirectory(
            at: imagesDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private func removeImageFile(for entry: Entry) {
        guard entry.kind == .image,
              let filename = entry.imageFilename,
              Self.isSafeImageFilename(filename) else { return }
        let url = imagesDirectory.appendingPathComponent(filename)
        try? fileManager.removeItem(at: url)
    }

    nonisolated static func truncateUTF8(_ text: String, maxBytes: Int) -> (text: String, truncated: Bool) {
        guard maxBytes > 0 else { return ("", !text.isEmpty) }
        if text.utf8.count <= maxBytes {
            return (text, false)
        }
        var result = ""
        result.reserveCapacity(min(text.count, maxBytes))
        var used = 0
        for character in text {
            let charBytes = character.utf8.count
            if used + charBytes > maxBytes {
                break
            }
            result.append(character)
            used += charBytes
        }
        return (result, true)
    }

    nonisolated static func isSafeImageFilename(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 128,
              name.hasSuffix(".png"),
              !name.contains("/"), !name.contains("\\"), !name.contains("..") else {
            return false
        }
        return name.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "A" && scalar <= "Z")
                || scalar == "-" || scalar == "_" || scalar == "."
        }
    }

    private nonisolated static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    private static func imageDimensions(fromPNG data: Data, fallback: NSImage?) -> (width: Int, height: Int)? {
        guard data.count >= pngSignature.count,
              data.prefix(pngSignature.count).elementsEqual(pngSignature) else {
            return nil
        }
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
           width > 0, height > 0 {
            return (width, height)
        }
        if let fallback {
            for rep in fallback.representations where rep.pixelsWide > 0 && rep.pixelsHigh > 0 {
                return (rep.pixelsWide, rep.pixelsHigh)
            }
            let width = Int(fallback.size.width.rounded())
            let height = Int(fallback.size.height.rounded())
            if width > 0, height > 0 {
                return (width, height)
            }
        }
        return nil
    }
}
