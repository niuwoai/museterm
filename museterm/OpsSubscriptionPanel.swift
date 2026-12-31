import SwiftUI

struct OpsSubscriptionPanel: View {
    @ObservedObject var subscription: OpsSubscription
    @ObservedObject var automation: OpsAutomation
    @State private var key = ""
    @State private var confirmRelease = false
    @State private var annual = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(subscription.plan.title).font(.title2.bold())
                    Spacer()
                    Text(L10n.format("ops.plan.usage", automation.state.scheduledHosts().count,
                                     automation.state.customers.filter { $0.brand != nil }.count))
                }
                status
                Divider()
                if let catalog = subscription.catalog {
                    if catalog.mode == .test {
                        Label(L10n.string("ops.plan.test"), systemImage: "testtube.2").foregroundStyle(.orange)
                    }
                    Picker("", selection: $annual) {
                        Text(L10n.string("ops.plan.monthly")).tag(false)
                        Text(L10n.string("ops.plan.annual")).tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
                }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(OpsPlanTier.allCases, id: \.self) { tier in
                        card(tier)
                    }
                }
                Text(L10n.string("ops.plan.existing")).font(.caption).foregroundStyle(.secondary)
                if subscription.state.trialStarted == nil && subscription.state.grant == nil {
                    HStack {
                        Button(L10n.string("ops.plan.try")) { subscription.startTrial() }
                            .buttonStyle(.borderedProminent)
                        Text(L10n.string("ops.plan.trialNote")).font(.callout)
                    }
                }
                Divider()
                if subscription.catalog != nil {
                    credentials
                } else {
                    Label(L10n.string("ops.plan.notForSale"), systemImage: "info.circle")
                        .foregroundStyle(.secondary)
                }
                Link(L10n.string("ops.plan.manage"), destination: OpsCatalog.billingPortal)
                HStack {
                    Link(String("support@museterm.app"), destination: URL(string: "mailto:support@museterm.app")!)
                    Link(L10n.string("ops.plan.help"), destination: URL(string: "https://museterm.app/help.html")!)
                }
                if let error = subscription.error {
                    HStack {
                        Text(error.localizedDescription).foregroundStyle(.orange)
                        if error == .storage {
                            Button(L10n.string("ops.plan.reload")) { subscription.reload() }
                        }
                    }
                }
                if subscription.busy { ProgressView().controlSize(.small) }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(8).disabled(subscription.busy)
        }
        .alert(L10n.string("ops.plan.confirmRelease"), isPresented: $confirmRelease) {
            Button(L10n.string("ops.plan.release"), role: .destructive) { Task { await subscription.deactivate() } }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        } message: { Text(L10n.string("ops.plan.releaseNote")) }
    }

    private func card(_ tier: OpsPlanTier) -> some View {
        let selected = tier == subscription.plan
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tier.title).font(.headline)
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
            }
            Text(L10n.string("ops.plan.details." + tier.rawValue)).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let product = subscription.catalog?.products.first(where: { $0.plan == tier && $0.annual == annual }),
               subscription.state.grant == nil {
                Button(L10n.string("ops.plan.buy")) {
                    openURL(product.checkout) { accepted in
                        if accepted && subscription.catalog?.mode == .prod { ProductUsage.shared.record(.checkout) }
                    }
                }.buttonStyle(.link)
            }
        }.padding(12).frame(maxWidth: .infinity, minHeight: 114, alignment: .topLeading)
         .background((selected ? Color.accentColor : Color.secondary).opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var status: some View {
        if let grant = subscription.state.grant {
            if subscription.plan == .free {
                Text(L10n.string("ops.plan.inactive")).foregroundStyle(.orange)
            } else {
                Text(L10n.format("ops.plan.verified", grant.verified.formatted(), grant.validUntil.formatted()))
                if let end = grant.expires { Text(L10n.format("ops.plan.expires", end.formatted())) }
            }
        } else if let end = subscription.state.trialEnd {
            Text(L10n.format(subscription.plan == .agency ? "ops.plan.trialUntil" : "ops.plan.trialOver", end.formatted()))
        }
    }

    @ViewBuilder private var credentials: some View {
        if subscription.state.grant != nil {
            HStack {
                Button(L10n.string("ops.plan.validate")) { Task { await subscription.refresh() } }
                Button(L10n.string("ops.plan.release")) { confirmRelease = true }
            }
            Text(L10n.string("ops.plan.releaseNote")).font(.caption)
        } else {
            Text(L10n.string("ops.plan.disclosure")).font(.callout)
            HStack {
                SecureField(L10n.string("ops.plan.key"), text: $key).textFieldStyle(.roundedBorder)
                Button(L10n.string("ops.plan.activate")) {
                    let value = key
                    key = ""
                    Task { await subscription.activate(value) }
                }.disabled(key.isEmpty)
            }
        }
    }
}
