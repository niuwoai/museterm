import SwiftUI

struct OpsScheduleEditor: View {
    @ObservedObject var automation: OpsAutomation
    @ObservedObject var store: SSHConnectionStore
    @State var draft: OpsSchedule
    @Environment(\.dismiss) private var dismiss
    @State private var productionApproved = false
    @State private var approved = false
    @State private var error: String?

    var body: some View {
        let customer = automation.state.customer(draft.customerID)
        let targets = customer?.profiles(in: store.profiles) ?? []
        let production = targets.filter { $0.environment == .production }.count
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.string("ops.schedule.title")).font(.title2.bold())
            Text(L10n.string("ops.schedule.connection")).font(.callout).foregroundStyle(.secondary)
            Picker(L10n.string("ops.customer"), selection: $draft.customerID) {
                ForEach(automation.state.customers) { Text($0.name).tag($0.id) }
            }
            cadence
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading) {
                    Text(L10n.format("ops.targets", targets.count)).font(.headline)
                    List(targets) { profile in
                        HStack {
                            Text(OpsTarget(profile: profile).title).lineLimit(2)
                            Spacer()
                            EnvironmentBadge(environment: profile.environment)
                        }
                    }
                }
                OpsTemplatePicker(selection: $draft.selection)
            }.frame(minHeight: 150)
            if draft.selection.templates.contains(.certificate) {
                TextField(L10n.string("ops.certificate.path"), text: $draft.selection.certificatePath)
                    .textFieldStyle(.roundedBorder)
            }
            Text(L10n.string("ops.commands")).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(draft.selection.metrics, id: \.measure) { metric in
                        Text(metric.title).bold()
                        Text(verbatim: metric.command).font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 90)
            Toggle(L10n.string("ops.schedule.enabled"), isOn: $draft.enabled)
            if draft.enabled {
                Toggle(L10n.string("ops.schedule.approve"), isOn: $approved)
                if production > 0 {
                    Toggle(L10n.format("ops.production", production), isOn: $productionApproved).foregroundStyle(.orange)
                }
            }
            if let message = draft.selection.error ?? error { Text(message).font(.caption).foregroundStyle(.red) }
            HStack {
                if draft.enabled, let date = draft.next(after: Date()) {
                    Text(L10n.format("ops.schedule.next", date.formatted())).font(.caption)
                }
                Spacer()
                Button(L10n.string("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.string("ops.save")) {
                    do {
                        try automation.saveSchedule(draft, confirmed: targets, productionApproved: productionApproved)
                        dismiss()
                    } catch OpsFailure.invalid { error = automation.error ?? L10n.string("ops.schedule.invalid") }
                    catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
                    .disabled(draft.selection.error != nil || targets.isEmpty || targets.count != customer?.members.count ||
                              (draft.enabled && (!approved || (production > 0 && !productionApproved))))
            }
        }
        .frame(width: 745, height: 618).padding(18)
        .onChange(of: draft) { _ in reset() }
        .onChange(of: targets) { _ in reset() }
    }

    private var cadence: some View {
        HStack {
            Picker("", selection: $draft.frequency) {
                ForEach(OpsFrequency.allCases, id: \.self) { Text($0.title).tag($0) }
            }.labelsHidden().frame(width: 102)
            if draft.frequency == .weekly {
                Picker("", selection: $draft.weekday) {
                    ForEach(1...7, id: \.self) { Text(Calendar.current.shortWeekdaySymbols[$0 - 1]).tag($0) }
                }.labelsHidden().frame(width: 88)
            }
            if draft.frequency != .hourly {
                Picker(L10n.string("ops.schedule.hour"), selection: $draft.hour) {
                    ForEach(0...23, id: \.self) { Text(verbatim: String(format: "%02d", $0)).tag($0) }
                }.frame(width: 113)
            }
            Picker(L10n.string("ops.schedule.minute"), selection: $draft.minute) {
                ForEach(0...59, id: \.self) { Text(verbatim: String(format: "%02d", $0)).tag($0) }
            }.frame(width: 115)
            Spacer()
            Stepper(L10n.format("ops.timeout", draft.timeout), value: $draft.timeout, in: 10...600, step: 10)
                .fixedSize()
        }
    }

    private func reset() {
        approved = false
        productionApproved = false
        error = nil
    }
}
