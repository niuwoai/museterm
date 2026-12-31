import SwiftUI
import Charts

struct OpsDashboard {
    struct Server: Identifiable {
        let id: UUID
        let client: UUID?
        let profile: SSHConnectionProfile?
        let last: OpsSnapshot?
        let status: OpsScheduleStatus?
    }

    struct Day: Identifiable {
        let id: Date
        var checks = 0
        var issues = 0
    }

    let servers: [Server]
    let incidents: [OpsIncident]
    let days: [Day]
    let schedules: [OpsSchedule]
    let failures: Int
    let missingProfiles: Int

    init(state: OpsAutomationState, profiles: [SSHConnectionProfile], entries: [OpsSnapshot],
         client: UUID?, days count: Int, now: Date = Date(), calendar: Calendar = .current) {
        let groups = state.customers.filter { client == nil || $0.id == client }
        let owners = Dictionary(uniqueKeysWithValues: groups.flatMap { group in group.members.map { ($0, group.id) } })
        let selected = profiles.filter { client == nil || owners[$0.id] != nil }
        let endpoints = Dictionary(uniqueKeysWithValues: selected.map { ($0.id, OpsHostSnapshot.fingerprint($0)) })
        let snapshots = entries.filter { client == nil || $0.customerID == client }.sorted { $0.finishedAt > $1.finishedAt }
        let open = (state.incidents?.active.values.map { $0 } ?? []).filter { issue in
            guard client == nil || issue.customerID == client else { return false }
            guard let host = issue.hostID else { return true }
            return endpoints[host] == issue.endpoint && owners[host] == issue.customerID
        }
        incidents = open.sorted { $0.lastSeen > $1.lastSeen }
        schedules = state.schedules.filter { client == nil || $0.customerID == client }
        failures = state.notices.filter {
            (client == nil || $0.customerID == client) && $0.dispatch != nil && $0.dispatch?.outcome != .accepted
        }.count
        missingProfiles = Set(owners.keys).subtracting(endpoints.keys).count
        let byHost = Dictionary(grouping: open, by: \.hostID)
        var latest = [UUID: (OpsSnapshot, OpsHostSnapshot)]()
        for entry in snapshots {
            for host in entry.hosts where latest[host.id] == nil && endpoints[host.id] == host.endpoint &&
                owners[host.id] == entry.customerID {
                latest[host.id] = (entry, host)
            }
        }
        servers = selected.map { profile in
            let last = latest[profile.id]
            let issues = byHost[profile.id] ?? []
            let status: OpsScheduleStatus?
            if issues.contains(where: { $0.status == .incomplete }) { status = .incomplete }
            else if !issues.isEmpty { status = .review }
            else if let host = last?.1 { status = host.complete ? (host.review ? .review : .passed) : .incomplete }
            else { status = nil }
            return Server(id: profile.id, client: owners[profile.id], profile: profile, last: last?.0, status: status)
        }
        let today = calendar.startOfDay(for: now)
        let buckets = Dictionary(grouping: snapshots, by: { calendar.startOfDay(for: $0.finishedAt) })
        days = (0..<count).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let batch = buckets[date] ?? []
            return Day(id: date, checks: batch.count, issues: batch.filter { OpsNotice.issue(in: $0) != nil }.count)
        }
    }
}

struct OpsDashboardView: View {
    @ObservedObject var automation: OpsAutomation
    @ObservedObject var history: OpsHistory
    @ObservedObject var store: SSHConnectionStore
    @ObservedObject var subscription: OpsSubscription
    let workspace: TerminalWorkspace
    @Binding var page: Int
    @State private var client: UUID?
    @State private var period = 7
    @State private var detail: OpsSnapshot?
    @State private var onlyProblems = false

    var body: some View {
        let extended = subscription.plan != .free
        let model = OpsDashboard(state: automation.state, profiles: store.profiles, entries: history.entries,
                                 client: client, days: extended ? period : 7)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                OpsCustomerPicker(customers: automation.state.customers, selection: $client).frame(width: 235)
                Spacer()
                Button(L10n.format("ops.board.schedules", model.schedules.filter(\.enabled).count,
                                   model.schedules.count)) { page = 1 }
                Button(L10n.format("ops.board.failures", model.failures)) { page = 2 }
                    .foregroundStyle(model.failures == 0 ? Color.secondary : .orange)
            }
            HStack(spacing: 10) {
                card("ops.board.total", model.servers.count + model.missingProfiles, .primary)
                card("ops.passed", model.servers.filter { $0.status == .passed }.count, .green)
                card("ops.board.attention", model.servers.filter { $0.status == .review || $0.status == .incomplete }.count, .orange)
                card("ops.board.unknown", model.servers.filter { $0.status == nil }.count + model.missingProfiles, .secondary)
            }
            if let error = history.error { Text(error).foregroundStyle(.red) }
            HStack {
                Text(L10n.string("ops.board.trend")).font(.headline)
                Spacer()
                if extended {
                    Picker("", selection: $period) {
                        ForEach([7, 30], id: \.self) { Text(L10n.format("ops.board.days", $0)).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 155)
                } else { Button(L10n.string("ops.board.upgrade")) { page = 5 }.buttonStyle(.link) }
            }
            chart(model.days)
            HStack {
                Text(L10n.format("ops.board.open", model.incidents.count)).font(.headline)
                Spacer()
                Toggle(L10n.string("ops.board.only"), isOn: $onlyProblems)
            }
            rows(model)
            Text(L10n.string("ops.board.scope")).font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $detail) { item in
            OpsHistorySheet(history: history, workspace: workspace, store: store, initial: item.id)
        }
    }

    private func card(_ key: String, _ number: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.string(key)).foregroundStyle(.secondary).font(.callout)
            Text(String(number)).font(.title2.bold().monospacedDigit()).foregroundStyle(color)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
    }

    private func chart(_ days: [OpsDashboard.Day]) -> some View {
        Chart(days) { day in
            BarMark(x: .value(L10n.string("ops.board.date"), day.id, unit: .day),
                    y: .value(L10n.string("ops.board.batches"), day.checks - day.issues))
                .foregroundStyle(Color.accentColor.opacity(0.55))
            BarMark(x: .value(L10n.string("ops.board.date"), day.id, unit: .day),
                    y: .value(L10n.string("ops.board.issues"), day.issues))
                .foregroundStyle(Color.orange)
        }.frame(height: 86)
        .overlay { if days.allSatisfy({ $0.checks == 0 }) { Text(L10n.string("ops.board.noData")).foregroundStyle(.secondary) } }
    }

    private func rows(_ model: OpsDashboard) -> some View {
        List {
            ForEach(model.incidents) { item in
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(automation.state.customer(item.customerID)?.name ?? "—").lineLimit(1)
                    if let server = model.servers.first(where: { $0.id == item.hostID }) {
                        Text(server.profile?.displayName ?? "—").lineLimit(1)
                    }
                    Text(item.measure?.title ?? item.status.title)
                    Spacer()
                    Text(L10n.format("ops.board.merged", item.repeats)).foregroundStyle(.secondary)
                    if let entry = history.entries.first(where: { $0.id == item.snapshotID }) {
                        Button(L10n.string("ops.alert.details")) { detail = entry }
                    } else if item.scheduleID != nil { Button(L10n.string("ops.schedules")) { page = 1 } }
                }.help(item.opened.formatted() + " — " + item.lastSeen.formatted())
            }
            if model.missingProfiles > 0 {
                Button(L10n.format("ops.board.missing", model.missingProfiles)) { page = 0 }
            }
            if !onlyProblems {
                ForEach(model.servers) { row in
                    HStack {
                        Text(automation.state.customer(row.client)?.name ?? "—").foregroundStyle(.secondary)
                        Text(row.profile?.displayName ?? "—").lineLimit(1)
                        Spacer()
                        Text(row.status?.title ?? L10n.string("ops.board.unknown"))
                        if let entry = row.last {
                            Text(entry.finishedAt.formatted()).foregroundStyle(.secondary)
                            Button(L10n.string("ops.alert.details")) { detail = entry }
                        }
                    }
                }
            }
        }.overlay {
            if model.incidents.isEmpty && model.missingProfiles == 0 && (onlyProblems || model.servers.isEmpty) {
                Text(L10n.string(onlyProblems ? "ops.board.noIssues" : "ops.board.noData")).foregroundStyle(.secondary)
            }
        }
    }
}
