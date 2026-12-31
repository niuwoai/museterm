import Foundation
import ImageIO
import UniformTypeIdentifiers

struct OpsBrand: Codable, Equatable {
    enum Language: String, Codable, CaseIterable { case system, en, zh }
    enum Accent: String, Codable, CaseIterable {
        case teal, blue, violet, graphite
        var hex: String {
            switch self {
            case .teal: "#087f77"
            case .blue: "#1754a2"
            case .violet: "#6042a1"
            case .graphite: "#344353"
            }
        }
    }

    var company = ""
    var customer = ""
    var author = ""
    var footer = ""
    var logo: Data?
    var language = Language.system
    var accent = Accent.teal
    var archive = false

    var valid: Bool {
        [company, customer, author].allSatisfy { $0.count <= 100 } && footer.count <= 240 &&
        (logo?.count ?? 0) <= Self.maxLogo
    }

    var bundle: Bundle? {
        guard language != .system,
              let path = Bundle.main.path(forResource: language == .en ? "en" : "zh-Hans", ofType: "lproj")
        else { return nil }
        return Bundle(path: path)
    }

    var details: OpsDeliveryDetails { OpsDeliveryDetails(customer: customer, author: author, brand: self) }
    private static let maxLogo = 256 * 1024

    // Decode pixels and produce a new thumbnail. Never copy EXIF, source paths,
    // SVG markup, or references to external resources into the report.
    static func thumbnail(_ url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard url.isFileURL, info.isRegularFile == true, let size = info.fileSize, size <= 5 * 1024 * 1024,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier].contains(type),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 384
              ] as CFDictionary) else { throw OpsFailure.invalid }
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        else { throw OpsFailure.invalid }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), output.length <= maxLogo else { throw OpsFailure.invalid }
        return output as Data
    }
}

extension OpsAutomation {
    func saveBrand(_ brand: OpsBrand?, for client: UUID) throws {
        if brand != nil { try state.authorizeBrand(for: client, plan: subscription.plan) }
        var next = state
        guard brand?.valid != false, let i = next.customers.firstIndex(where: { $0.id == client }) else {
            throw OpsFailure.invalid
        }
        next.customers[i].brand = brand
        guard persist(next) else { throw OpsFailure.invalid }
    }

    func reportFile(client: UUID, schedule: UUID) -> URL? {
        reportRoot?.appendingPathComponent(client.uuidString).appendingPathComponent("\(schedule).html")
    }

    func archiveReport(_ entry: OpsSnapshot, for client: OpsCustomer, scheduleID: UUID) {
        guard let brand = client.brand, let url = reportFile(client: client.id, schedule: scheduleID) else { return }
        enqueue { [weak self] in
            guard let self else { return }
            await self.run.history.flush()
            let previous = OpsComparison.candidates(for: entry, in: self.run.history.entries)
                .first { $0.scheduleID == scheduleID }
            let comparison = OpsComparison(entry, baseline: previous)
            let html = OpsDelivery(comparison: comparison, details: brand.details, advice: []).html
            var failed = false
            do { try await Self.saveHTML(html, to: url); ProductUsage.shared.record(.report) } catch { failed = true }
            var next = self.state
            guard let i = next.schedules.firstIndex(where: { $0.id == scheduleID && $0.customerID == client.id })
            else { return }
            next.schedules[i].reportFailed = failed
            self.persist(next)
        }
    }

    nonisolated private static func saveHTML(_ html: String, to url: URL) async throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        try Data(html.utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
