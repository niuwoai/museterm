import Foundation

// Independent of the bounded, user-clearable notification inbox. Each open
// incident belongs to one inspection source and one piece of evidence.
struct OpsIncident: Codable, Identifiable {
    let id: String
    let customerID: UUID?
    let scheduleID: UUID?
    let hostID: UUID?
    let endpoint: String?
    let measure: OpsMeasure?
    let opened: Date
    var lastSeen: Date
    var announced: Date
    var status: OpsScheduleStatus
    var snapshotID: UUID?
    var repeats = 0

    init(_ notice: OpsNotice, host: OpsHostSnapshot? = nil, sample: OpsSample? = nil) {
        customerID = notice.customerID
        scheduleID = notice.scheduleID
        hostID = host?.id
        endpoint = host?.endpoint
        measure = sample?.id
        let parts = [notice.customerID?.uuidString, notice.scheduleID?.uuidString, host?.id.uuidString,
                     host?.endpoint, sample?.id.rawValue, sample?.scope]
        id = OpsHostSnapshot.digest(parts.map { $0 ?? "" })
        opened = notice.date
        lastSeen = notice.date
        announced = notice.date
        status = notice.status
        snapshotID = notice.snapshotID
    }
}

struct OpsIncidentBook: Codable {
    static let reminder: TimeInterval = 24 * 60 * 60
    private(set) var active = [String: OpsIncident]()
    private var recent = [UUID]()

    mutating func remove(schedule id: UUID) { active = active.filter { $0.value.scheduleID != id } }
    mutating func remove(customer id: UUID) { active = active.filter { $0.value.customerID != id } }

    // The same snapshot can be delivered twice by a history observer. Ignore
    // replays even after the user has cleared notifications.
    mutating func evaluate(_ snapshot: OpsSnapshot) -> OpsNotice? {
        guard !recent.contains(snapshot.id),
              !snapshot.hosts.contains(where: { $0.status == .stopped(.cancelled) }) else { return nil }
        recent = Array(([snapshot.id] + recent).prefix(OpsHistory.limit))
        var notice = OpsNotice.issue(in: snapshot) ?? OpsNotice(
            date: snapshot.finishedAt, status: .recovered, scheduleID: snapshot.scheduleID,
            snapshotID: snapshot.id, customerID: snapshot.customerID)
        var changed = false
        var recovered = 0
        for host in snapshot.hosts {
            for sample in host.samples {
                var issue = OpsIncident(notice, host: host, sample: sample)
                if sample.status == .passed, sample.value != nil {
                    if resolve(issue) { recovered += 1 }
                } else if sample.status.needsReview || !sample.verified {
                    issue.status = sample.status.needsReview ? .review : .incomplete
                    if observe(issue) { changed = true }
                }
            }
        }
        // A missed or interrupted run only recovers after a complete batch.
        if snapshot.scheduleID != nil, !snapshot.hosts.isEmpty, notice.incomplete == 0,
           resolve(OpsIncident(notice)) { recovered += 1 }
        guard changed || recovered > 0 else { return nil }
        notice.recovered = recovered
        return notice
    }

    mutating func observe(_ issue: OpsIncident) -> Bool {
        guard var prior = active[issue.id] else {
            active[issue.id] = issue
            return true
        }
        guard issue.lastSeen >= prior.lastSeen else { return false }
        let notify = issue.status != prior.status || issue.lastSeen.timeIntervalSince(prior.announced) >= Self.reminder
        prior.lastSeen = issue.lastSeen
        prior.snapshotID = issue.snapshotID
        prior.status = issue.status
        if notify { prior.announced = issue.lastSeen }
        else { prior.repeats += 1 }
        active[issue.id] = prior
        return notify
    }

    private mutating func resolve(_ issue: OpsIncident) -> Bool {
        guard let prior = active[issue.id], prior.lastSeen <= issue.lastSeen else { return false }
        active[issue.id] = nil
        return true
    }
}
