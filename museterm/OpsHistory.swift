import Combine
import CryptoKit
import Foundation

// Persist only typed evidence. Never encode the SSH profile, the plan, shell
// input, a certificate path or any user/model text into the archive.
nonisolated enum OpsMeasure: String, Codable, Sendable, CaseIterable {
    case disk, inodes, memory, load1, load5, load15, docker, nginx, certificate

    var title: String {
        switch self {
        case .load1: return L10n.format("ops.metric.load", 1)
        case .load5: return L10n.format("ops.metric.load", 5)
        case .load15: return L10n.format("ops.metric.load", 15)
        default: return L10n.string("ops.metric.\(rawValue)")
        }
    }

    var percentage: Bool {
        switch self {
        case .docker, .nginx, .certificate: return false
        default: return true
        }
    }

    func display(_ value: Int) -> String {
        if percentage { return "\(value)%" }
        guard self == .certificate else { return String(value) }
        return value == 0 ? L10n.string("ops.certificate.expired") : L10n.format("ops.certificate.days", value)
    }

    var check: String {
        switch self {
        case .load1, .load5, .load15: return L10n.string("ops.check.load")
        default: return L10n.string("ops.check.\(rawValue)")
        }
    }
}

nonisolated struct OpsSample: Codable, Sendable, Identifiable, Equatable {
    let id: OpsMeasure
    let scope: String?
    let value: Int?
    let status: OpsStatus

    var verified: Bool { status == .passed || status.needsReview }
    var label: String { value.map { "\(id.display($0)) · \(status.label)" } ?? status.label }
    var check: String { verified ? id.check : L10n.string("ops.check.missing") }
}

nonisolated struct OpsHostSnapshot: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let endpoint: String
    let status: OpsStatus
    let samples: [OpsSample]

    var complete: Bool { status == .passed || status == .review }
    var review: Bool { samples.contains { $0.status.needsReview } }

    @MainActor static func fingerprint(_ profile: SSHConnectionProfile) -> String {
        var parts = [profile.id.uuidString, profile.user, profile.host, String(profile.port), profile.environment.rawValue]
        for hop in profile.jumpHosts { parts += [hop.user, hop.host, String(hop.port)] }
        parts += profile.extraOptions
        return digest(parts)
    }

    static func digest(_ parts: [String]) -> String {
        let framed = parts.map { "\($0.utf8.count):\($0)" }.joined()
        return Data(SHA256.hash(data: Data(framed.utf8))).base64EncodedString()
    }

    @MainActor func currentTitle(_ profiles: [SSHConnectionProfile]) -> String? {
        guard let profile = profiles.first(where: { $0.id == id }), Self.fingerprint(profile) == endpoint else { return nil }
        return profile.displayName
    }
}

nonisolated struct OpsSnapshot: Codable, Sendable, Identifiable, Equatable {
    let id: UUID
    let startedAt: Date
    let finishedAt: Date
    let hosts: [OpsHostSnapshot]
    var customerID: UUID?
    var scheduleID: UUID?

    var summary: String {
        L10n.format("ops.summary", hosts.filter(\.complete).count, hosts.count, hosts.filter(\.review).count)
    }

    var timestamp: String { startedAt.formatted(date: .abbreviated, time: .standard) }

    @MainActor static func capture(_ plan: OpsPlan, rows: [OpsRow], startedAt: Date) -> OpsSnapshot? {
        guard plan.health, !rows.isEmpty else { return nil }
        var hosts = [OpsHostSnapshot]()
        for row in rows {
            guard let profile = row.target.profile, row.results.count == plan.steps.count else { return nil }
            var samples = [OpsSample]()
            for (step, result) in zip(plan.steps, row.results) {
                guard let metric = step.metric else { return nil }
                var scope: String?
                if case .certificate(let file) = metric {
                    scope = OpsHostSnapshot.digest([profile.id.uuidString, file.path])
                }
                samples.append(.init(id: metric.measure, scope: scope, value: result.reading, status: result.status))
            }
            hosts.append(.init(id: profile.id, endpoint: OpsHostSnapshot.fingerprint(profile),
                               status: row.status, samples: samples))
        }
        return OpsSnapshot(id: UUID(), startedAt: startedAt, finishedAt: Date(), hosts: hosts,
                           customerID: plan.customerID, scheduleID: plan.scheduleID)
    }
}

private actor OpsArchiveFile {
    private struct Contents: Codable {
        let version: Int
        let snapshots: [OpsSnapshot]
    }

    private let url: URL
    init(url: URL) { self.url = url }

    func read() throws -> [OpsSnapshot] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let file = try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
        guard file.version == 1, Set(file.snapshots.map(\.id)).count == file.snapshots.count,
              file.snapshots.allSatisfy(Self.valid) else { throw CocoaError(.fileReadCorruptFile) }
        return file.snapshots
    }

    private static func valid(_ snapshot: OpsSnapshot) -> Bool {
        guard !snapshot.hosts.isEmpty, Set(snapshot.hosts.map(\.id)).count == snapshot.hosts.count else { return false }
        return snapshot.hosts.allSatisfy { host in
            !host.samples.isEmpty && Set(host.samples.map(\.id)).count == host.samples.count &&
            host.samples.allSatisfy { sample in
                if let value = sample.value {
                    return sample.verified && (0...9_999_999).contains(value)
                }
                return !sample.verified || sample.status == .noRunningContainers
            }
        }
    }

    func write(_ snapshots: [OpsSnapshot]) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(Contents(version: 1, snapshots: snapshots))
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

@MainActor
final class OpsHistory: ObservableObject {
    static let limit = 100
    static let shared: OpsHistory = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            Bundle.main.bundleIdentifier?.hasPrefix("im.some.museterm.goaltests") == true {
            return OpsHistory(file: nil)
        }
        #endif
        return OpsHistory(file: MuseTermLegacyCompatibility.directory("Ops").appendingPathComponent("history-v1.json"),
                          needsLease: true)
    }()

    @Published private(set) var entries: [OpsSnapshot] = []
    @Published private(set) var error: String?
    @Published private(set) var loading = true
    private let archive: OpsArchiveFile?
    private var readable = true
    private var pending: Task<Void, Never>?

    init(file: URL?, needsLease: Bool = false) {
        archive = file.map { OpsArchiveFile(url: $0) }
        pending = Task {
            defer { loading = false }
            do {
                if needsLease {
                    while try !OpsBackground.claim() { try await Task.sleep(for: .seconds(1)) }
                }
                entries = Array(try await (archive?.read() ?? []).prefix(Self.limit))
            }
            catch {
                readable = false
                self.error = L10n.string("ops.history.readError")
            }
        }
    }

    var onCapture: ((OpsSnapshot) -> Void)?

    func append(_ entry: OpsSnapshot) {
        update(adding: entry, deleting: nil)
        onCapture?(entry)
    }
    func delete(_ id: UUID) { update(adding: nil, deleting: id) }
    func flush() async { await pending?.value }

    // Serialize read/modify/write across windows, including a launch-time read.
    private func update(adding: OpsSnapshot?, deleting: UUID?) {
        let previous = pending
        pending = Task {
            await previous?.value
            var next = entries.filter { $0.id != deleting && $0.id != adding?.id }
            if let adding { next.insert(adding, at: 0) }
            next = Array(next.sorted { $0.finishedAt > $1.finishedAt }.prefix(Self.limit))
            if adding != nil { entries = next }
            guard readable else { return }
            do {
                try await archive?.write(next)
                if deleting != nil { entries = next }
                self.error = nil
            } catch {
                self.error = L10n.string("ops.history.writeError")
            }
        }
    }
}
