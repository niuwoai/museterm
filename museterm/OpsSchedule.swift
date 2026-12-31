import Foundation

struct OpsCustomer: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var members = Set<UUID>()
    var brand: OpsBrand?
    var route: OpsRoute?

    func profiles(in store: [SSHConnectionProfile]) -> [SSHConnectionProfile] {
        store.filter { members.contains($0.id) }
    }
}

enum OpsFrequency: String, CaseIterable, Codable {
    case hourly, daily, weekly
    var title: String { L10n.string("ops.frequency.\(rawValue)") }
}

struct OpsSchedule: Identifiable, Codable, Equatable {
    var id = UUID()
    var customerID: UUID
    var frequency: OpsFrequency = .daily
    var hour = 9
    var minute = 0
    var weekday = 2
    var selection = OpsHealthSelection()
    var timeout = 60
    var enabled = false
    var nextRun: Date?
    var approval: String?
    var lastRun: Date?
    var lastStatus: OpsScheduleStatus?
    var reportFailed: Bool?

    var timeLabel: String {
        let minuteText = String(format: "%02d", minute)
        if frequency == .hourly { return L10n.format("ops.frequency.minute", minuteText) }
        let day = frequency == .weekly ? Calendar.current.shortWeekdaySymbols[weekday - 1] + " " : ""
        return frequency.title + " " + day + String(format: "%02d:%02d", hour, minute)
    }

    var validTime: Bool {
        (0...23).contains(hour) && (0...59).contains(minute) && (1...7).contains(weekday) && (10...600).contains(timeout)
    }

    func next(after date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date? {
        guard validTime else { return nil }
        var components = DateComponents()
        components.minute = minute
        components.second = 0
        if frequency != .hourly { components.hour = hour }
        if frequency == .weekly { components.weekday = weekday }
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime,
                                 repeatedTimePolicy: .first, direction: .forward)
    }

    // Bind the approval to the selected commands, customer, timing, login routes
    // and identities. Cosmetic profile names and recent connection counts can change.
    func signature(_ profiles: [SSHConnectionProfile]) -> String {
        var parts = [customerID.uuidString, frequency.rawValue, String(hour), String(minute),
                     String(weekday), String(timeout)]
        parts += selection.metrics.map(\.command)
        for host in profiles.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            parts.append(OpsHostSnapshot.fingerprint(host))
            parts.append(OpsHostSnapshot.digest(host.identityFiles))
            for hop in host.jumpHosts { parts.append(OpsHostSnapshot.digest(hop.identityFiles)) }
        }
        return OpsHostSnapshot.digest(parts)
    }

    func plan(customer: OpsCustomer, profiles: [SSHConnectionProfile], rules: String) throws -> OpsPlan {
        let selected = customer.profiles(in: profiles)
        guard validTime, customer.id == customerID, !selected.isEmpty, selected.count == customer.members.count,
              selected.allSatisfy(OpsScheduledTransport.supports), selection.error == nil else { throw OpsFailure.invalid }
        guard selection.metrics.allSatisfy({ OpsScheduledTransport.permitted($0, rules: rules) }) else {
            throw OpsFailure.rejected
        }
        var result = OpsPlan(healthProfiles: selected, selection: selection)
        result.customerID = customerID
        result.scheduleID = id
        return result
    }

    mutating func pause() {
        enabled = false
        nextRun = nil
        approval = nil
    }
}

enum OpsScheduleStatus: String, Codable {
    case passed, review, incomplete, changed, missed, interrupted, cancelled, recovered
    var title: String { L10n.string("ops.schedule.status.\(rawValue)") }
}

struct OpsNotice: Identifiable, Codable, Equatable {
    var id = UUID()
    let date: Date
    let status: OpsScheduleStatus
    let scheduleID: UUID?
    let snapshotID: UUID?
    var customerID: UUID?
    var review = 0
    var incomplete = 0
    var read = false
    var dispatch: OpsDispatch?
    var recovered: Int?

    var message: String {
        guard snapshotID != nil else { return status.title }
        let summary = L10n.format("ops.alert.summary", review, incomplete)
        guard let recovered, recovered > 0 else { return summary }
        let recovery = L10n.format("ops.alert.recovered", recovered)
        return status == .recovered ? recovery : summary + " · " + recovery
    }

    static func issue(in entry: OpsSnapshot) -> OpsNotice? {
        let review = entry.hosts.filter(\.review).count
        let incomplete = entry.hosts.filter { !$0.complete }.count
        guard review + incomplete > 0 else { return nil }
        return OpsNotice(date: entry.finishedAt, status: incomplete > 0 ? .incomplete : .review,
                         scheduleID: entry.scheduleID, snapshotID: entry.id, customerID: entry.customerID,
                         review: review, incomplete: incomplete)
    }
}

struct OpsAutomationState: Codable {
    var version = 1
    var customers: [OpsCustomer] = []
    var schedules: [OpsSchedule] = []
    var notices: [OpsNotice] = []
    var notify = false
    var background: Bool?
    var lastWake: Date?
    var inFlight: UUID?
    var incidents: OpsIncidentBook?

    func customer(_ id: UUID?) -> OpsCustomer? { customers.first { $0.id == id } }

    var valid: Bool {
        let members = customers.flatMap(\.members)
        return version == 1 && Set(customers.map(\.id)).count == customers.count &&
            Set(members).count == members.count && Set(schedules.map(\.id)).count == schedules.count &&
            schedules.allSatisfy { item in
                item.validTime && customer(item.customerID) != nil && item.selection.error == nil &&
                    (!item.enabled || (item.approval != nil && item.nextRun != nil))
            }
    }
}
