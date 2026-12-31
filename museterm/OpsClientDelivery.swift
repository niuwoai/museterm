import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct OpsBackgroundPanel: View {
    @ObservedObject var automation: OpsAutomation
    @State private var status = OpsBackground.service.status
    @State private var failed = false
    @State private var confirm = false

    private var statusKey: String {
        if status == .requiresApproval { return "approval" }
        if status == .notFound { return "missing" }
        if automation.state.background == true { return status == .enabled ? "enabled" : "approval" }
        return "disabled"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L10n.string("ops.background." + statusKey), systemImage: "clock.badge.checkmark").font(.title3.bold())
            Text(L10n.string("ops.background.help"))
            if let last = automation.state.lastWake {
                Text(L10n.format("ops.background.last", last.formatted())).foregroundStyle(.secondary)
            }
            Text(L10n.format("ops.background.count", automation.state.schedules.filter(\.enabled).count)).bold()
            HStack {
                if automation.state.background == true || status == .enabled || status == .requiresApproval {
                    Button(L10n.string("ops.background.stop")) { change(false) }
                } else {
                    Button(L10n.string("ops.background.start")) { confirm = true }.buttonStyle(.borderedProminent)
                }
                Button(L10n.string("ops.background.settings")) { SMAppService.openSystemSettingsLoginItems() }
            }
            if failed { Text(L10n.string("ops.background.error")).foregroundStyle(.red) }
            Spacer()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            status = OpsBackground.service.status
        }
        .alert(L10n.string("ops.background.confirm"), isPresented: $confirm) {
            Button(L10n.string("ops.background.start")) { change(true) }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        } message: { Text(L10n.string("ops.background.help")) }
    }

    private func change(_ enabled: Bool) {
        do { try automation.setBackground(enabled); failed = false } catch { failed = true }
        status = OpsBackground.service.status
    }
}

struct OpsSavedReport: View {
    @ObservedObject var automation: OpsAutomation
    let item: OpsSchedule

    var body: some View {
        if item.reportFailed == true {
            Text(L10n.string("ops.brand.failed")).font(.caption).foregroundStyle(.red)
        } else if let url = automation.reportFile(client: item.customerID, schedule: item.id),
                  FileManager.default.fileExists(atPath: url.path) {
            Button(L10n.string("ops.brand.show")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
    }
}

struct OpsClientDelivery: View {
    @ObservedObject var automation: OpsAutomation
    let client: OpsCustomer
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(verbatim: client.name).font(.title2.bold()).lineLimit(1)
                Spacer()
                Button(L10n.string("ops.close")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("", selection: $page) {
                Text(L10n.string("ops.brand")).tag(0)
                Text(L10n.string("ops.external")).tag(1)
            }.labelsHidden().pickerStyle(.segmented)
            if page == 0 {
                OpsBrandEditor(automation: automation, client: client, draft: client.brand ?? OpsBrand())
            } else {
                OpsExternalEditor(automation: automation, client: client, channel: client.route?.channel ?? .webhook)
            }
        }.padding(20).frame(width: 620, height: 520)
    }
}

struct OpsReportLanguage: View {
    @Binding var language: OpsBrand.Language
    var body: some View {
        Picker(L10n.string("ops.brand.language"), selection: $language) {
            ForEach(OpsBrand.Language.allCases, id: \.self) { value in
                Text(L10n.string("ops.brand." + value.rawValue)).tag(value)
            }
        }
    }
}

private struct OpsBrandEditor: View {
    @ObservedObject var automation: OpsAutomation
    let client: OpsCustomer
    @State var draft: OpsBrand
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let data = draft.logo, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().scaledToFit().frame(width: 90, height: 44)
                    Button(L10n.string("ops.remove")) { draft.logo = nil }
                }
                Button(L10n.string("ops.brand.logo")) { chooseLogo() }
                Spacer()
                Picker(L10n.string("ops.brand.accent"), selection: $draft.accent) {
                    ForEach(OpsBrand.Accent.allCases, id: \.self) { value in
                        Text(L10n.string("ops.brand." + value.rawValue)).tag(value)
                    }
                }.frame(width: 170)
            }
            TextField(L10n.string("ops.brand.company"), text: $draft.company)
            TextField(L10n.string("ops.delivery.customer"), text: $draft.customer)
            TextField(L10n.string("ops.delivery.author"), text: $draft.author)
            TextField(L10n.string("ops.brand.footer"), text: $draft.footer)
            OpsReportLanguage(language: $draft.language)
            Toggle(L10n.string("ops.brand.auto"), isOn: $draft.archive)
            Text(L10n.string("ops.brand.help")).font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                if client.brand != nil { Button(L10n.string("ops.brand.reset")) { save(nil) } }
                Spacer()
                Button(L10n.string("ops.save")) { save(draft) }.buttonStyle(.borderedProminent)
            }
        }.textFieldStyle(.roundedBorder)
    }

    private func chooseLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { draft.logo = try OpsBrand.thumbnail(url); error = nil }
        catch { self.error = L10n.string("ops.brand.logoError") }
    }

    private func save(_ value: OpsBrand?) {
        do { try automation.saveBrand(value, for: client.id); dismiss() }
        catch OpsLicenseError.branding { self.error = OpsLicenseError.branding.localizedDescription }
        catch { self.error = L10n.string("ops.brand.invalid") }
    }
}

private struct OpsExternalEditor: View {
    @ObservedObject var automation: OpsAutomation
    let client: OpsCustomer
    @State var channel: OpsChannel
    @Environment(\.dismiss) private var dismiss
    @State private var draft = OpsDestination()
    @State private var feedback: String?
    @State private var sending = false
    @State private var confirmed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let route = client.route {
                HStack {
                    Text(L10n.format("ops.external.current", route.channel.title)).bold()
                    Spacer()
                    Button(L10n.string("ops.external.test")) { test(route) }.disabled(sending)
                    Button(L10n.string("ops.external.remove"), role: .destructive) { save(nil) }
                }
            }
            Text(L10n.string("ops.external.help")).foregroundStyle(.secondary)
            Picker(L10n.string("ops.external.channel"), selection: $channel) {
                ForEach(OpsChannel.allCases, id: \.self) { Text($0.title).tag($0) }
            }.onChange(of: channel) { _ in draft = OpsDestination(); confirmed = false; feedback = nil }
            SecureField(L10n.string("ops.external.secret." + channel.rawValue), text: $draft.secret)
            if channel == .telegram { TextField(L10n.string("ops.external.chat"), text: $draft.recipient) }
            if channel == .email {
                TextField(L10n.string("ops.external.from"), text: $draft.sender)
                TextField(L10n.string("ops.external.to"), text: $draft.recipient)
            }
            Toggle(L10n.string("ops.external.confirm"), isOn: $confirmed)
            Spacer()
            if let feedback { Text(feedback).font(.callout) }
            HStack {
                Spacer()
                Button(L10n.string("ops.external.enable")) { save(channel) }
                    .buttonStyle(.borderedProminent).disabled(!confirmed || draft.secret.isEmpty)
            }
        }.textFieldStyle(.roundedBorder).disabled(sending)
    }

    private func save(_ value: OpsChannel?) {
        do { try automation.configure(value, for: client.id, destination: draft); dismiss() }
        catch { feedback = L10n.string("ops.external.error") }
    }

    private func test(_ route: OpsRoute) {
        sending = true
        Task {
            defer { sending = false }
            do {
                try await automation.sendAlert(route, client.id, nil)
                feedback = L10n.string("ops.external.accepted")
            } catch { feedback = L10n.string("ops.external.testError") }
        }
    }
}
