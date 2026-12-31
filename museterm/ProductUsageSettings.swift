import SwiftUI

struct InstallationCountNotice: View {
    @ObservedObject private var usage = ProductUsage.shared
    @Environment(\.scenePhase) private var scenePhase
    private static let noticeDuration: Duration = .seconds(20)

    var body: some View {
        if usage.started && usage.ledger.needsNotice {
            HStack(spacing: 12) {
                Text(L10n.string("usage.install.notice"))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(L10n.string("usage.install.disable")) { usage.stop() }
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.regularMaterial)
            .task(id: scenePhase) {
                guard scenePhase == .active else { return }
                do { try await Task.sleep(for: Self.noticeDuration) }
                catch { return } // Window closed, backgrounded, or the user opted out.
                guard !Task.isCancelled else { return }
                usage.finishNotice()
            }
        }
    }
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
            Toggle(L10n.string("usage.toggle"), isOn: Binding(
                get: { usage.ledger.enabled },
                set: { if $0 { usage.prompt() } else { usage.stopDetails() } }
            )).disabled(!usage.started || !usage.ledger.sharesInstallation)
            Text(L10n.string("usage.help")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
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
