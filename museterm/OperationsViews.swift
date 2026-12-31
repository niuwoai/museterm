import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct OperationsControls: View {
    let workspace: TerminalWorkspace
    @ObservedObject var store: SSHConnectionStore
    @ObservedObject var run: OperationsRun
    let showHealth: Bool
    @State private var selecting = false
    @State private var details = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHealth {
                Button { selecting = true } label: {
                    Label(L10n.string("ops.health"), systemImage: "heart.text.square")
                }
                .disabled(run.running || store.profiles.isEmpty)
                .sheet(isPresented: $selecting) {
                    OpsReviewSheet(plan: nil, workspace: workspace, store: store, run: run)
                }
                OpsHistoryButton(history: run.history, workspace: workspace, store: store)
                OpsAutomationButton(workspace: workspace, store: store)
            }
            if let plan = run.plan {
                HStack {
                    Button { details = true } label: {
                        VStack(alignment: .leading) {
                            Label(plan.title, systemImage: "list.bullet.rectangle").lineLimit(1)
                            Text(run.summary).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .sheet(isPresented: $details) {
                        OpsResultsSheet(plan: plan, run: run, workspace: workspace, store: store)
                    }
                    if run.running {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Button { run.cancel() } label: { Image(systemName: "stop.circle") }
                            .accessibilityLabel(L10n.string("ops.stop"))
                            .help(L10n.string("ops.stop"))
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .font(.caption)
    }
}

struct OpsReviewSheet: View {
    let plan: OpsPlan?
    let workspace: TerminalWorkspace
    @ObservedObject var store: SSHConnectionStore
    @ObservedObject var run: OperationsRun
    @Environment(\.dismiss) private var dismiss
    @State private var selected = Set<UUID>()
    @ObservedObject private var automation = OpsAutomation.shared
    @State private var customerID: UUID?
    @State private var health = OpsHealthSelection()
    @State private var seconds = 60
    @State private var productionApproved = false

    private var choices: [SSHConnectionProfile] {
        guard let customerID else { return store.profiles }
        return automation.state.customer(customerID)?.profiles(in: store.profiles) ?? []
    }

    private var candidate: OpsPlan {
        if let plan { return plan }
        var batch = OpsPlan(healthProfiles: choices.filter { selected.contains($0.id) }, selection: health)
        batch.customerID = customerID
        return batch
    }

    var body: some View {
        let review = candidate
        let production = review.targets.filter { $0.environment == .production }.count
        VStack(alignment: .leading, spacing: 14) {
            Label(review.title, systemImage: review.health ? "heart.text.square" : "list.number")
                .font(.title2.weight(.semibold))
            Text(L10n.string(review.health ? "ops.health.hint" : "ops.playbook.hint"))
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if plan == nil {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading) {
                        Text(L10n.format("ops.targets", review.targets.count)).font(.headline)
                        if !automation.state.customers.isEmpty {
                            OpsCustomerPicker(customers: automation.state.customers, selection: $customerID)
                        }
                        List(choices) { profile in
                            HStack {
                                Toggle(isOn: binding(profile.id)) {
                                    Text(OpsTarget(profile: profile).title).lineLimit(1).truncationMode(.middle)
                                }.toggleStyle(.checkbox)
                                Spacer()
                                EnvironmentBadge(environment: profile.environment)
                            }
                        }
                    }
                    OpsTemplatePicker(selection: $health)
                }.frame(minHeight: 180)
                if health.templates.contains(.certificate) {
                    TextField(L10n.string("ops.certificate.path"), text: $health.certificatePath)
                        .textFieldStyle(.roundedBorder)
                }
                if let error = health.error {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } else {
                Text(L10n.format("ops.targets", review.targets.count)).font(.headline)
                List(review.targets) { target in
                    HStack {
                        Text(target.title)
                        Spacer()
                        EnvironmentBadge(environment: target.environment)
                    }
                }.frame(minHeight: 60, maxHeight: 120)
            }
            Text(L10n.string("ops.commands")).font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(review.steps) { step in
                        HStack {
                            Text(step.name).fontWeight(.medium)
                            if !review.health {
                                let level = TerminalCommandRiskAnalyzer.profile(for: step.command).level
                                Text(L10n.string("ai_command.risk.\(level.rawValue)"))
                                    .font(.caption).foregroundStyle(level == .readOnly ? Color.secondary : .orange)
                            }
                        }
                        Text(RunbookSensitiveRedactor.redact(step.command))
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 96, maxHeight: review.health ? 142 : 190)
            if production > 0 {
                Toggle(L10n.format("ops.production", production), isOn: $productionApproved)
                    .toggleStyle(.checkbox).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Stepper(L10n.format("ops.timeout", seconds), value: $seconds, in: 10...600, step: 10)
                    .fixedSize()
                Spacer()
                Button(L10n.string("action.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L10n.string("ops.start")) {
                    run.start(review, workspace: workspace, store: store, seconds: seconds)
                    dismiss()
                }.buttonStyle(.borderedProminent)
                    .disabled(run.running || review.targets.isEmpty || review.steps.isEmpty ||
                              (production > 0 && !productionApproved))
            }
        }
        .padding(22).frame(width: review.health ? 790 : 640, height: review.health ? 640 : 580)
        .onChange(of: customerID) { id in
            selected = id == nil ? [] : Set(choices.map(\.id))
            productionApproved = false
        }
        .onChange(of: automation.state.customers) { _ in
            selected = []
            productionApproved = false
            if automation.state.customer(customerID) == nil { customerID = nil }
        }
        .onChange(of: health) { _ in productionApproved = false }
        .onChange(of: selected) { _ in productionApproved = false }
        .onChange(of: store.profiles) { _ in productionApproved = false }
    }

    private func binding(_ id: UUID) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { enabled in
            if enabled { selected.insert(id) } else { selected.remove(id) }
        })
    }
}

struct OpsTemplatePicker: View {
    @Binding var selection: OpsHealthSelection

    var body: some View {
        VStack(alignment: .leading) {
            Text(L10n.string("ops.templates")).font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(OpsTemplate.allCases) { template in
                        Toggle(isOn: binding(template)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.title).fontWeight(.medium)
                                Text(template.hint).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.toggleStyle(.checkbox)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }.frame(width: 355)
    }

    private func binding(_ template: OpsTemplate) -> Binding<Bool> {
        Binding(get: { selection.templates.contains(template) }, set: { enabled in
            if enabled { selection.templates.insert(template) }
            else { selection.templates.remove(template) }
        })
    }
}

private struct OpsResultsSheet: View {
    let plan: OpsPlan
    @ObservedObject var run: OperationsRun
    let workspace: TerminalWorkspace
    let store: SSHConnectionStore
    @Environment(\.dismiss) private var dismiss
    @State private var exportError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(plan.title).font(.title2.bold())
            Text(run.summary).font(.headline)
            if plan.health {
                Text(plan.rules.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
            }
            List {
                ForEach(Array(run.rows.enumerated()), id: \.element.id) { index, row in
                    Section {
                        ForEach(Array(zip(plan.steps, row.results)), id: \.0.id) { step, result in
                            HStack {
                                Text(step.name)
                                Spacer()
                                Text(result.label).monospacedDigit().foregroundStyle(color(result.status))
                            }
                        }
                    } header: {
                        HStack {
                            Text("\(L10n.format("ops.server", index + 1)) · \(row.target.title)")
                            Spacer()
                            Text(row.status.label).foregroundStyle(color(row.status))
                        }
                    }
                }
            }
            if !exportError.isEmpty { Text(exportError).foregroundStyle(.red) }
            Text(L10n.string("ops.stop.hint")).font(.caption).foregroundStyle(.secondary)
            HStack {
                if run.running {
                    Button(L10n.string("ops.stop"), role: .destructive) { run.cancel() }
                } else if plan.health {
                    Button(L10n.string("ops.export")) { export() }
                    OpsHistoryButton(history: run.history, workspace: workspace, store: store, initial: run.lastSnapshotID)
                }
                Spacer()
                Button(L10n.string("ops.close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 700, height: 540)
    }

    private func color(_ status: OpsStatus) -> Color {
        switch status {
        case .failed, .stopped, .incomplete, .unavailable: .red
        case .review, .noRunningContainers: .orange
        case .passed: .green
        case .running: .accentColor
        default: .secondary
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MuseTerm-Health.md"
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try run.report.write(to: url, atomically: true, encoding: .utf8)
            exportError = ""
        } catch { exportError = error.localizedDescription }
    }
}
