import SwiftUI

struct OpsHistoryButton: View {
    @ObservedObject var history: OpsHistory
    let workspace: TerminalWorkspace
    let store: SSHConnectionStore
    var initial: UUID?
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label(L10n.string("ops.history"), systemImage: history.error == nil ? "clock.arrow.circlepath" : "exclamationmark.triangle")
        }.sheet(isPresented: $open) {
            OpsHistorySheet(history: history, workspace: workspace, store: store, initial: initial)
        }
    }
}

struct OpsHistorySheet: View {
    @ObservedObject var history: OpsHistory
    let workspace: TerminalWorkspace
    @ObservedObject var store: SSHConnectionStore
    let initial: UUID?
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var automation = OpsAutomation.shared
    @State private var customerID: UUID?
    @State private var selection: UUID?
    @State private var deleting: UUID?

    private var filtered: [OpsSnapshot] {
        history.entries.filter { customerID == nil || $0.customerID == customerID }
    }

    private var entry: OpsSnapshot? {
        filtered.first { $0.id == selection } ?? filtered.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.string("ops.history"), systemImage: "clock.arrow.circlepath").font(.title2.bold())
                Spacer()
                if !automation.state.customers.isEmpty {
                    OpsCustomerPicker(customers: automation.state.customers, selection: $customerID).frame(width: 240)
                }
                Text(L10n.format("ops.history.limit", OpsHistory.limit)).font(.caption).foregroundStyle(.secondary)
                Button(L10n.string("ops.close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.horizontal)
            if let error = history.error {
                Text(error).foregroundStyle(.red).padding(.horizontal)
            }
            Divider()
            if let entry {
                HStack(spacing: 0) {
                    archiveList(entry)
                    Divider()
                    OpsHistoryDetail(snapshot: entry, history: history.entries, store: store,
                                     preferences: workspace.preferences).id(entry.id)
                }
            } else {
                Spacer()
                if history.loading { ProgressView().frame(maxWidth: .infinity) }
                else {
                    Text(L10n.string("ops.history.empty")).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
                Spacer()
            }
        }
        .padding(.top, 16).frame(width: 980, height: 640)
        .onAppear { selection = initial ?? history.entries.first?.id }
        .onChange(of: customerID) { _ in selection = filtered.first?.id }
        .onChange(of: automation.state.customers) { _ in
            if automation.state.customer(customerID) == nil { customerID = nil }
        }
        .alert(L10n.string("ops.history.confirm"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { id in
            Button(L10n.string("ops.history.delete"), role: .destructive) { history.delete(id) }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        }
    }

    private func archiveList(_ selected: OpsSnapshot) -> some View {
        VStack(alignment: .leading) {
            List(filtered, selection: $selection) { item in
                VStack(alignment: .leading, spacing: 5) {
                    if let id = item.customerID {
                        Label(automation.state.customer(id)?.name ?? L10n.string("ops.customer.removed"),
                              systemImage: item.scheduleID == nil ? "person.2" : "clock")
                            .lineLimit(1).font(.caption)
                    }
                    Text(item.timestamp).fontWeight(.medium)
                    Text(item.summary).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 6).tag(item.id)
            }
            Button(role: .destructive) { deleting = selected.id } label: {
                Label(L10n.string("ops.history.delete"), systemImage: "trash")
            }.padding([.horizontal, .bottom])
        }.frame(width: 225)
    }
}

private struct OpsScopeKey: Hashable {
    let baseline: UUID?
    let hosts: Set<UUID>
}

private struct OpsHistoryDetail: View {
    let snapshot: OpsSnapshot
    let history: [OpsSnapshot]
    @ObservedObject var store: SSHConnectionStore
    let preferences: TerminalPreferences?
    @State private var selection: Set<UUID> = []
    @State private var manualBaseline: UUID?
    @State private var automatic = true

    private var scoped: OpsSnapshot {
        OpsSnapshot(id: snapshot.id, startedAt: snapshot.startedAt, finishedAt: snapshot.finishedAt,
                    hosts: snapshot.hosts.filter { selection.contains($0.id) },
                    customerID: snapshot.customerID, scheduleID: snapshot.scheduleID)
    }

    var body: some View {
        let choices = OpsComparison.candidates(for: scoped, in: history)
        let baseline = automatic ? choices.first : choices.first { $0.id == manualBaseline }
        let restricted = selection.count == snapshot.hosts.count ? nil : selection
        let comparison = OpsComparison(snapshot, baseline: baseline, including: restricted)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(snapshot.timestamp).font(.headline)
                Spacer()
                hostMenu
            }
            HStack {
                Picker(L10n.string("ops.baseline"), selection: Binding<UUID?>(
                    get: { baseline?.id }, set: { manualBaseline = $0; automatic = false }
                )) {
                    Text(L10n.string("ops.baseline.none")).tag(nil as UUID?)
                    ForEach(choices) { item in
                        Text(item.timestamp).tag(Optional(item.id))
                    }
                }
                Button(L10n.string("ops.baseline.auto")) { automatic = true }.disabled(automatic)
            }
            if selection.isEmpty {
                Text(L10n.string("ops.scope.empty")).foregroundStyle(.secondary)
                Spacer()
            } else {
                OpsReviewWorkspace(comparison: comparison, profiles: store.profiles, preferences: preferences)
                    .id(OpsScopeKey(baseline: baseline?.id, hosts: selection))
            }
        }
        .padding(16)
        .onAppear { selection = Set(snapshot.hosts.map(\.id)) }
    }

    private var hostMenu: some View {
        Menu {
            Button(L10n.string("ops.scope.all")) { selection = Set(snapshot.hosts.map(\.id)) }
            Button(L10n.string("ops.scope.clear")) { selection = [] }
            Divider()
            ForEach(Array(snapshot.hosts.enumerated()), id: \.element.id) { index, host in
                let title = host.currentTitle(store.profiles) ?? L10n.string("ops.scope.unknown")
                Toggle("\(L10n.format("ops.server", index + 1)) · \(title)", isOn: Binding(
                    get: { selection.contains(host.id) }, set: { include in
                        if include { selection.insert(host.id) } else { selection.remove(host.id) }
                    }))
            }
        } label: { Text(L10n.format("ops.scope", selection.count, snapshot.hosts.count)) }
        .fixedSize()
    }
}

private struct OpsReviewWorkspace: View {
    let comparison: OpsComparison
    let profiles: [SSHConnectionProfile]
    let preferences: TerminalPreferences?
    @State private var page = 0
    @StateObject private var analysis = OpsAnalysis()
    @State private var details: OpsDeliveryDetails

    init(comparison: OpsComparison, profiles: [SSHConnectionProfile], preferences: TerminalPreferences?) {
        self.comparison = comparison
        self.profiles = profiles
        self.preferences = preferences
        let saved = OpsAutomation.shared.state.customer(comparison.snapshot.customerID)?.brand
        _details = State(initialValue: saved?.details ?? OpsDeliveryDetails())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $page) {
                Text(L10n.string("ops.compare")).tag(0)
                Text(L10n.string("ops.ai")).tag(1)
                Text(L10n.string("ops.delivery")).tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            Text(comparison.summary).font(.headline)
            if page == 0 {
                comparisonList
            } else if page == 1 {
                OpsAnalysisPanel(comparison: comparison, preferences: preferences, analysis: analysis)
            } else {
                OpsDeliveryPanel(comparison: comparison, profiles: profiles, analysis: analysis, details: $details)
            }
        }.onDisappear { analysis.cancel() }
    }

    private var comparisonList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(comparison.changes).font(.callout).foregroundStyle(.secondary)
            if comparison.omittedHosts > 0 {
                Text(L10n.format("ops.change.hosts", comparison.omittedHosts)).foregroundStyle(.orange)
            }
            HStack {
                Text(L10n.string("ops.delivery.metric")).frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.string("ops.baseline")).frame(width: 135)
                Text(L10n.string("ops.delivery.current")).frame(width: 145)
                Text(L10n.string("ops.delivery.change")).frame(width: 155)
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 14)
            List {
                ForEach(comparison.hosts) { host in
                    Section {
                        ForEach(host.findings) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(item.measure.title).frame(maxWidth: .infinity, alignment: .leading)
                                    Text(item.prior?.label ?? "—").frame(width: 135).foregroundStyle(.secondary)
                                    Text(item.current?.label ?? "—").frame(width: 145)
                                        .foregroundStyle(item.actionable ? Color.orange : .primary)
                                    Text(item.trend).frame(width: 155)
                                        .foregroundStyle(item.change == .recovered ? Color.green : .primary)
                                }.monospacedDigit()
                                if item.actionable, let sample = item.current {
                                    Text(sample.check).font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 4)
                        }
                    } header: {
                        Text("\(host.name) · \(host.host.currentTitle(profiles) ?? L10n.string("ops.scope.unknown"))")
                    }
                }
            }
        }
    }
}
