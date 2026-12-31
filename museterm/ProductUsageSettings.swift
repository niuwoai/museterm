import SwiftUI

struct InstallationCountNotice: View {
    @ObservedObject private var usage = ProductUsage.shared

    var body: some View {
        if usage.started && usage.ledger.needsNotice {
            HStack(spacing: 12) {
                Text(L10n.string("usage.install.notice"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                InstallationPrivacyInfo()
                Button(L10n.string("usage.install.decline")) { usage.stop() }
                Button(L10n.string("usage.install.accept")) { usage.setInstallation(true) }
            }
            .controlSize(.small)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.regularMaterial)
        }
    }
}

private struct InstallationPrivacyInfo: View {
    @State private var showingInfo = false

    var body: some View {
        Button(L10n.string("usage.install.info")) { showingInfo = true }
            .buttonStyle(.link)
            .popover(isPresented: $showingInfo) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.string("usage.install.help"))
                    Text(L10n.string("usage.install.processing"))
                    Text(L10n.format("usage.install.region", regionName))
                        .foregroundStyle(.secondary)
                    Link(L10n.string("usage.install.policy"), destination: Self.privacyURL)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 340, alignment: .leading)
                .padding()
            }
    }

    // The system preference is informational only. It cannot verify physical presence
    // or authorize default collection. No region has been cleared for that purpose.
    private var regionName: String {
        let locale = Locale.autoupdatingCurrent
        guard let region = locale.region?.identifier,
              let name = locale.localizedString(forRegionCode: region) else {
            return L10n.string("usage.install.unknown")
        }
        return name
    }

    private static let privacyURL = URL(string: "https://museterm.app/privacy.html")!
}

struct ProductUsageSettings: View {
    @ObservedObject private var usage = ProductUsage.shared
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.string("usage.install.toggle"), isOn: Binding(
                get: { usage.ledger.sharesInstallation },
                set: { usage.setInstallation($0) }
            )).disabled(!usage.started || usage.ledger.deleting)
            Text(L10n.string("usage.install.help")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            InstallationPrivacyInfo()
            if UsagePolicy.detailedReporting {
                Toggle(L10n.string("usage.toggle"), isOn: Binding(
                    get: { usage.ledger.enabled },
                    set: { if $0 { usage.prompt() } else { usage.stopDetails() } }
                )).disabled(!usage.started || !usage.ledger.sharesInstallation)
                Text(L10n.string("usage.help")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if usage.ledger.id != nil {
                Button(L10n.string("usage.delete")) { confirming = true }
                    .disabled(usage.ledger.deleting && !usage.retrying)
            }
            if usage.ledger.deleting {
                Text(L10n.string("usage.deleting")).font(.caption)
            } else if usage.erased {
                Text(L10n.string("usage.erased")).font(.caption)
            }
        }
        .alert(L10n.string("usage.confirm"), isPresented: $confirming) {
            Button(L10n.string("usage.delete"), role: .destructive) { usage.stop(erase: true) }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        }
    }
}
