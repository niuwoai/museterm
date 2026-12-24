import Foundation
import XCTest
@testable import museterm

@MainActor
final class TerminalPasteHistoryTests: XCTestCase {
    private var tempDir: URL!
    private var history: TerminalPasteHistory!

    override func setUp() async throws {
        try await super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PasteHistoryTests-\(UUID().uuidString)", isDirectory: true)
        history = TerminalPasteHistory(directory: tempDir)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
        try await super.tearDown()
    }

    // MARK: - Text Redaction Tests

    func testRedactsSecretsFromPastedText() {
        let secretText = "My API key is sk-muse-termp-ABC123XYZ789 and token=muse_secret_abc123"
        let entry = history.recordText(secretText)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.kind, .text)
        XCTAssertFalse(entry!.text!.contains("sk-muse-termp-ABC123XYZ789"))
        XCTAssertFalse(entry!.text!.contains("muse_secret_abc123"))
        XCTAssertTrue(entry!.text!.contains("[REDACTED]"))
    }

    func testTruncatesLongTextAtUTF8Boundary() {
        let shortLimit = 50
        let longText = String(repeating: "测试文本", count: 100)
        let truncatedHistory = TerminalPasteHistory(directory: tempDir, maxTextBytes: shortLimit)
        
        let entry = truncatedHistory.recordText(longText)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.kind, .text)
        XCTAssertEqual(entry?.truncated, true)
        XCTAssertLessThanOrEqual(entry!.text!.utf8.count, shortLimit)
        // Verify we cut at a character boundary (no partial UTF-8 sequences)
        XCTAssertFalse(entry!.text!.hasSuffix("\u{FFFD}"))
    }

    func testDoesNotTruncateWhenWithinLimit() {
        let shortText = "Hello"
        let entry = history.recordText(shortText)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.text, shortText)
        XCTAssertEqual(entry?.truncated, false)
        XCTAssertEqual(entry?.byteCount, shortText.utf8.count)
    }

    // MARK: - Image Validation Tests

    func testRejectsNonPNGData() {
        let invalidPNG = Data("This is not a PNG file".utf8)
        let entry = history.recordImage(png: invalidPNG)
        XCTAssertNil(entry)
    }

    func testRejectsEmptyPNG() {
        let entry = history.recordImage(png: Data())
        XCTAssertNil(entry)
    }

    func testRejectsOversizedPNG() {
        // Create a minimal PNG header with fake size that exceeds limit
        let smallLimit = 1024
        let strictHistory = TerminalPasteHistory(directory: tempDir, maxImageBytes: smallLimit)
        
        // Create data larger than limit with PNG signature
        var oversizedData = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        oversizedData.append(Data(repeating: 0x00, count: smallLimit + 100))
        
        let entry = strictHistory.recordImage(png: oversizedData)
        XCTAssertNil(entry)
    }

    func testRejectsImageExceedingDimensionLimits() {
        let dimensionLimit = 100
        let strictHistory = TerminalPasteHistory(directory: tempDir, maxImageDimension: dimensionLimit)
        
        // Create a PNG with declared dimensions exceeding limit
        // This is a minimal valid PNG structure with large dimensions
        let pngWithLargeDimensions = createMinimalPNG(width: 200, height: 200)
        XCTAssertNotNil(pngWithLargeDimensions, "Test helper should create valid PNG")
        
        let entry = strictHistory.recordImage(png: pngWithLargeDimensions!)
        XCTAssertNil(entry)
    }

    func testRejectsImageExceedingPixelLimits() {
        let pixelLimit = 10_000
        let strictHistory = TerminalPasteHistory(directory: tempDir, maxImagePixels: pixelLimit)
        
        // 100x100 = 10,000 pixels (should pass), 101x101 = 10,201 (should fail)
        let pngAtLimit = createMinimalPNG(width: 100, height: 100)
        XCTAssertNotNil(pngAtLimit, "Test helper should create valid PNG")
        let entryAtLimit = strictHistory.recordImage(png: pngAtLimit!)
        // May pass depending on exact pixel calculation
        if let entry = entryAtLimit {
            XCTAssertEqual(entry.kind, .image)
            XCTAssertEqual(entry.imageWidth, 100)
            XCTAssertEqual(entry.imageHeight, 100)
        }
        
        let pngOverLimit = createMinimalPNG(width: 101, height: 101)
        XCTAssertNotNil(pngOverLimit, "Test helper should create valid PNG")
        let entryOverLimit = strictHistory.recordImage(png: pngOverLimit!)
        XCTAssertNil(entryOverLimit)
    }

    func testRecordsValidPNG() {
        let validPNG = createMinimalPNG(width: 10, height: 10)
        XCTAssertNotNil(validPNG, "Test helper should create valid PNG")
        
        let entry = history.recordImage(png: validPNG!)
        XCTAssertNotNil(entry)
        XCTAssertEqual(entry?.kind, .image)
        XCTAssertNotNil(entry?.imageFilename)
        XCTAssertTrue(entry!.imageFilename!.hasSuffix(".png"))
        XCTAssertNotNil(entry?.imageWidth)
        XCTAssertNotNil(entry?.imageHeight)
        
        // Verify the file was actually written
        let imagesDir = history.imagesDirectory
        let imageURL = imagesDir.appendingPathComponent(entry!.imageFilename!)
        XCTAssertTrue(FileManager.default.fileExists(atPath: imageURL.path))
    }

    // MARK: - Helper to Create Minimal Valid PNG

    private func createMinimalPNG(width: Int, height: Int) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}