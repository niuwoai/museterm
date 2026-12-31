import Foundation

enum OpsChange: String {
    case first, newIssue, recovered, ongoing, missing, available, changed, same, omitted
    var title: String { L10n.string("ops.change.\(rawValue)") }
}

struct OpsFinding: Identifiable {
    let id: String
    let measure: OpsMeasure
    let current: OpsSample?
    let prior: OpsSample?

    var change: OpsChange {
        guard let current else { return .omitted }
        guard current.verified else { return .missing }
        guard let prior else { return .first }
        guard prior.verified else { return .available }
        if current.status.needsReview { return prior.status.needsReview ? .ongoing : .newIssue }
        if prior.status.needsReview { return .recovered }
        return current.value == prior.value ? .same : .changed
    }

    var delta: String? {
        guard let now = current?.value, let previous = prior?.value, now != previous else { return nil }
        let amount = now - previous
        let signed = amount > 0 ? "+\(amount)" : "\(amount)"
        if measure.percentage { return L10n.format("ops.delta.points", signed) }
        if measure == .certificate { return L10n.format("ops.delta.days", signed) }
        return signed
    }

    var trend: String { [change.title, delta].compactMap { $0 }.joined(separator: " · ") }
    var actionable: Bool {
        guard let current else { return false }
        return !current.verified || current.status.needsReview
    }
}

struct OpsHostComparison: Identifiable {
    let number: Int
    let host: OpsHostSnapshot
    let findings: [OpsFinding]
    var id: UUID { host.id }
    var name: String { L10n.format("ops.server", number) }

    init(number: Int, host: OpsHostSnapshot, previous: OpsHostSnapshot?) {
        self.number = number
        self.host = host
        let prior = previous?.endpoint == host.endpoint ? previous?.samples ?? [] : []
        var rows = [OpsFinding]()
        for (offset, sample) in host.samples.enumerated() {
            let old = prior.first { $0.id == sample.id && $0.scope == sample.scope }
            rows.append(.init(id: "H\(number)-M\(offset + 1)", measure: sample.id, current: sample, prior: old))
        }
        for old in prior where !host.samples.contains(where: { $0.id == old.id }) {
            rows.append(.init(id: "H\(number)-M\(rows.count + 1)", measure: old.id, current: nil, prior: old))
        }
        findings = rows
    }
}

struct OpsComparison {
    let snapshot: OpsSnapshot
    let baseline: OpsSnapshot?
    let hosts: [OpsHostComparison]
    let omittedHosts: Int

    init(_ snapshot: OpsSnapshot, baseline: OpsSnapshot?, including selection: Set<UUID>? = nil) {
        self.snapshot = snapshot
        let earlier = baseline.flatMap {
            $0.customerID == snapshot.customerID && $0.finishedAt <= snapshot.startedAt && $0.id != snapshot.id ? $0 : nil
        }
        let previous = Dictionary(uniqueKeysWithValues: (earlier?.hosts ?? []).map { ($0.id, $0) })
        let current = snapshot.hosts.filter { selection?.contains($0.id) ?? true }
        hosts = current.enumerated().map { index, host in
            OpsHostComparison(number: index + 1, host: host, previous: previous[host.id])
        }
        self.baseline = hosts.contains { $0.findings.contains { $0.prior != nil && $0.current != nil } } ? earlier : nil
        let ids = Set(current.map(\.id))
        omittedHosts = selection == nil ? previous.keys.filter { !ids.contains($0) }.count : 0
    }

    static func candidates(for snapshot: OpsSnapshot, in history: [OpsSnapshot]) -> [OpsSnapshot] {
        let targets = Dictionary(uniqueKeysWithValues: snapshot.hosts.map { ($0.id, $0) })
        return history.filter { older in
            guard older.customerID == snapshot.customerID, older.id != snapshot.id,
                  older.finishedAt <= snapshot.startedAt else { return false }
            return older.hosts.contains { previous in
                guard let now = targets[previous.id], now.endpoint == previous.endpoint else { return false }
                return now.samples.contains { sample in
                    previous.samples.contains { $0.id == sample.id && $0.scope == sample.scope }
                }
            }
        }
    }

    var findings: [OpsFinding] { hosts.flatMap(\.findings) }
    var issues: [OpsFinding] { findings.filter(\.actionable) }
    var summary: String {
        L10n.format("ops.summary", hosts.filter { $0.host.complete }.count, hosts.count, hosts.filter { $0.host.review }.count)
    }
    var changes: String {
        let rows = findings
        return L10n.format("ops.change.summary", rows.filter { $0.change == .newIssue }.count,
                           rows.filter { $0.change == .recovered }.count,
                           rows.filter { $0.change == .missing }.count,
                           rows.filter { $0.change == .omitted }.count)
    }
}
