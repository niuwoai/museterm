import SwiftUI

struct OpsCustomerPicker: View {
    let customers: [OpsCustomer]
    @Binding var selection: UUID?

    var body: some View {
        Picker(L10n.string("ops.customer"), selection: $selection) {
            Text(L10n.string("ops.customer.all")).tag(nil as UUID?)
            ForEach(customers) { Text($0.name).tag(Optional($0.id)) }
        }
    }
}

struct OpsAutomationButton: View {
    let workspace: TerminalWorkspace
    @ObservedObject var store: SSHConnectionStore
    @ObservedObject private var automation = OpsAutomation.shared
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: {
            HStack {
                Label(L10n.string("ops.automation"), systemImage: "calendar.badge.clock")
                if automation.error != nil { Image(systemName: "exclamationmark.triangle").foregroundStyle(.red) }
                else if automation.unread > 0 {
                    Label(String(automation.unread), systemImage: "bell.fill").foregroundStyle(.orange)
                }
            }
        }
        .sheet(isPresented: $presented) {
            OpsAutomationPanel(automation: automation, workspace: workspace, store: store)
        }
    }
}

struct OpsAutomationPanel: View {
    @ObservedObject var automation: OpsAutomation
    let workspace: TerminalWorkspace
    @ObservedObject var store: SSHConnectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var page = 4
    @State private var customer: OpsCustomer?
    @State private var schedule: OpsSchedule?
    @State private var removeCustomer: OpsCustomer?
    @State private var removeSchedule: OpsSchedule?
    @State private var delivery: OpsCustomer?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L10n.string("ops.automation")).font(.title2.bold())
                Spacer()
                Button(L10n.string("ops.close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("", selection: $page) {
                Text(L10n.string("ops.board")).tag(4)
                Text(L10n.string("ops.customers")).tag(0)
                Text(L10n.string("ops.schedules")).tag(1)
                Text(L10n.format("ops.alerts", automation.unread)).tag(2)
                Text(L10n.string("ops.background")).tag(3)
                Text(L10n.string("ops.plan")).tag(5)
            }.pickerStyle(.segmented).labelsHidden()
            if let error = automation.error { Text(error).foregroundStyle(.red) }
            if automation.waiting { ProgressView(L10n.string("ops.background.wait")) }
            else if page == 4 {
                OpsDashboardView(automation: automation, history: automation.run.history, store: store,
                                 subscription: automation.subscription, workspace: workspace, page: $page)
            }
            else if page == 5 { OpsSubscriptionPanel(subscription: automation.subscription, automation: automation) }
            else if page == 3 { OpsBackgroundPanel(automation: automation) }
            else if page == 0 { customerList }
            else if page == 1 { scheduleList }
            else {
                OpsNoticeList(automation: automation, history: automation.run.history, workspace: workspace, store: store)
            }
        }
        .frame(width: 815, height: 555).padding(20)
        .sheet(item: $delivery) { item in
            OpsClientDelivery(automation: automation, client: item)
        }
        .sheet(item: $customer) { item in
            OpsCustomerEditor(automation: automation, store: store, draft: item)
        }
        .sheet(item: $schedule) { item in
            OpsScheduleEditor(automation: automation, store: store, draft: item)
        }
        .alert(L10n.string("ops.customer.confirm"), isPresented: Binding(
            get: { removeCustomer != nil }, set: { if !$0 { removeCustomer = nil } }
        ), presenting: removeCustomer) { item in
            Button(L10n.string("ops.remove"), role: .destructive) { automation.deleteCustomer(item.id) }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        }
        .alert(L10n.string("ops.schedule.confirm"), isPresented: Binding(
            get: { removeSchedule != nil }, set: { if !$0 { removeSchedule = nil } }
        ), presenting: removeSchedule) { item in
            Button(L10n.string("ops.remove"), role: .destructive) { automation.deleteSchedule(item.id) }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        }
    }

    private var customerList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("ops.customer.help")).font(.callout).foregroundStyle(.secondary)
            List(automation.state.customers) { item in
                let plans = automation.state.schedules.filter { $0.customerID == item.id }
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.name).font(.headline)
                        Text(L10n.format("ops.customer.count", item.profiles(in: store.profiles).count,
                                         item.members.count, plans.count)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(L10n.string("ops.client.settings")) { delivery = item }
                    Button(L10n.string("ops.edit")) { customer = item }
                    Button(L10n.string("ops.remove"), role: .destructive) { removeCustomer = item }
                        .disabled(!plans.isEmpty)
                }.padding(.vertical, 6)
            }.overlay { if automation.state.customers.isEmpty { Text(L10n.string("ops.customer.empty")) } }
            Button(L10n.string("ops.customer.add")) { customer = OpsCustomer() }.buttonStyle(.borderedProminent)
        }
    }

    private var scheduleList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("ops.schedule.help")).font(.callout).foregroundStyle(.secondary)
            List(automation.state.schedules) { item in
                let active = automation.state.inFlight == item.id
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("\(automation.state.customer(item.customerID)?.name ?? "") · \(item.timeLabel)")
                            .font(.headline)
                        Text(OpsTemplate.allCases.filter(item.selection.templates.contains).map(\.title)
                            .joined(separator: " · ")).font(.caption)
                        if active { Text(L10n.string("ops.running")).foregroundStyle(.orange) }
                        if let next = item.nextRun {
                            Text(L10n.format("ops.schedule.next", next.formatted())).foregroundStyle(.secondary)
                        } else { Text(L10n.string("ops.schedule.paused")).foregroundStyle(.secondary) }
                        if let status = item.lastStatus {
                            Text([item.lastRun?.formatted(), status.title].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(status == .passed ? Color.secondary : .orange)
                        }
                    }
                    Spacer()
                    OpsSavedReport(automation: automation, item: item)
                    if item.enabled {
                        Button(L10n.string(active ? "ops.schedule.stop" : "ops.schedule.pause")) { automation.pause(item.id) }
                    }
                    Button(L10n.string(item.enabled ? "ops.edit" : "ops.schedule.configure")) { schedule = item }
                        .disabled(active)
                    Button(L10n.string("ops.remove"), role: .destructive) { removeSchedule = item }.disabled(active)
                }.padding(.vertical, 6)
            }.overlay { if automation.state.schedules.isEmpty { Text(L10n.string("ops.schedule.empty")) } }
            Button(L10n.string("ops.schedule.add")) {
                if let first = automation.state.customers.first { schedule = OpsSchedule(customerID: first.id) }
            }.buttonStyle(.borderedProminent).disabled(automation.state.customers.isEmpty)
        }
    }
}

private struct OpsCustomerEditor: View {
    @ObservedObject var automation: OpsAutomation
    @ObservedObject var store: SSHConnectionStore
    @State var draft: OpsCustomer
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        let used = automation.state.customers.filter { $0.id != draft.id }
        let available = Set(store.profiles.map(\.id))
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.string("ops.customer")).font(.title2.bold())
            TextField(L10n.string("ops.customer.name"), text: $draft.name).textFieldStyle(.roundedBorder)
            Text(L10n.string("ops.customer.members")).font(.caption).foregroundStyle(.secondary)
            List(store.profiles) { profile in
                let owner = used.first { $0.members.contains(profile.id) }
                HStack {
                    Toggle(isOn: Binding(get: { draft.members.contains(profile.id) }, set: { include in
                        if include { draft.members.insert(profile.id) } else { draft.members.remove(profile.id) }
                    })) { Text(OpsTarget(profile: profile).title) }.toggleStyle(.checkbox).disabled(owner != nil)
                    Spacer()
                    if let owner { Text(owner.name).foregroundStyle(.secondary) }
                    EnvironmentBadge(environment: profile.environment)
                }
            }
            if !draft.members.isSubset(of: available) {
                Button(L10n.string("ops.customer.prune")) { draft.members.formIntersection(available) }
            }
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L10n.string("action.cancel")) { dismiss() }
                Button(L10n.string("ops.save")) {
                    do { try automation.saveCustomer(draft); dismiss() }
                    catch OpsFailure.busy { error = L10n.string("ops.failure.busy") }
                    catch { self.error = automation.error ?? L10n.string("ops.customer.invalid") }
                }.buttonStyle(.borderedProminent)
            }
        }.frame(width: 560, height: 410).padding(20)
    }
}

private struct OpsNoticeList: View {
    @ObservedObject var automation: OpsAutomation
    @ObservedObject var history: OpsHistory
    let workspace: TerminalWorkspace
    let store: SSHConnectionStore
    @ObservedObject private var coordinator = TerminalNotificationCoordinator.shared
    @State private var detail: OpsSnapshot?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Toggle(L10n.string("ops.alert.system"), isOn: Binding(
                    get: { automation.state.notify }, set: { automation.setSystemNotices($0) }))
                Spacer()
                Text(coordinator.authorizationStatusLabel)
                Button(L10n.string(coordinator.canRequestAuthorization ?
                    "settings.notifications.request_permission" : "settings.notifications.open_system_settings")) {
                    if coordinator.canRequestAuthorization { coordinator.requestAuthorization() }
                    else { coordinator.openNotificationSettings() }
                }
            }
            Text(L10n.string("ops.alert.help")).font(.caption).foregroundStyle(.secondary)
            if automation.state.notify && workspace.preferences?.notificationsEnabled != true {
                Text(L10n.string("ops.alert.disabled")).foregroundStyle(.orange)
            }
            List(automation.state.notices) { notice in
                HStack {
                    Image(systemName: notice.status == .recovered ? "checkmark.circle.fill" :
                            (notice.read ? "bell" : "bell.fill"))
                        .foregroundStyle(notice.status == .recovered ? Color.green : .orange)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notice.message)
                        if let dispatch = notice.dispatch {
                            Text(dispatch.label + " · " + notice.id.uuidString.prefix(8)).font(.caption)
                                .foregroundStyle(dispatch.outcome == .accepted ? Color.secondary : .orange)
                        }
                        Text(notice.date.formatted()).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let customer = automation.state.customer(notice.customerID) {
                        Text(customer.name).lineLimit(1)
                    }
                    if let entry = history.entries.first(where: { $0.id == notice.snapshotID }) {
                        Button(L10n.string("ops.alert.details")) { detail = entry }
                    }
                }.padding(.vertical, 4)
            }.overlay { if automation.state.notices.isEmpty { Text(L10n.string("ops.alert.empty")) } }
            HStack {
                Button(L10n.string("ops.alert.read")) { automation.markRead() }.disabled(automation.unread == 0)
                Spacer()
                Button(L10n.string("ops.alert.clear")) { automation.markRead(clear: true) }
                    .disabled(automation.state.notices.isEmpty)
            }
        }
        .onAppear { coordinator.refreshAuthorizationStatus() }
        .sheet(item: $detail) { entry in
            OpsHistorySheet(history: automation.run.history, workspace: workspace, store: store, initial: entry.id)
        }
    }
}
