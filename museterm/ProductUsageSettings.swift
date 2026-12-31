import SwiftUI

struct ProductUsageSettings: View {
    @ObservedObject private var usage = ProductUsage.shared
    @State private var confirming = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.string("usage.toggle"), isOn: Binding(
                get: { usage.ledger.enabled },
                set: { if $0 { usage.prompt() } else { usage.stop() } }
            )).disabled(usage.ledger.deleting)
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
