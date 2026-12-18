import SwiftUI

struct RuntimeRecoveryIssueBanner: View {
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("runtime.workspace.recovery_issue.title"))
                .font(.caption.weight(.semibold))
            Text(L10n.string("runtime.workspace.recovery_issue.detail"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer(minLength: 8)
                Button(L10n.string("runtime.dismiss"), action: onDismiss)
            }
        }
        .padding(10)
        .frame(maxWidth: 420, alignment: .leading)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct AppUpgradeStatusBanner: View {
    @ObservedObject var monitor: AppUpgradeStatusMonitor

    var body: some View {
        VStack(spacing: 8) {
            if let diskUpdate = monitor.visibleDiskAppUpdate {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.string("upgrade.disk_app.title"), systemImage: "arrow.triangle.2.circlepath.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text(L10n.format("upgrade.disk_app.detail", diskUpdate.diskVersion, diskUpdate.runningVersion))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Spacer(minLength: 8)
                        Button(L10n.string("upgrade.later")) {
                            monitor.dismissDiskAppUpdate()
                        }
                        Button(L10n.string("upgrade.relaunch_keep_terminals")) {
                            monitor.relaunchAppPreservingRuntime()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .frame(maxWidth: 460, alignment: .leading)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else if let mismatch = monitor.visibleRuntimeVersionMismatch {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.string("upgrade.runtime_mismatch.title"), systemImage: "info.circle.fill")
                        .font(.caption.weight(.semibold))
                    Text(L10n.format("upgrade.runtime_mismatch.detail", mismatch.runtimeVersion, mismatch.appVersion))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer(minLength: 8)
                        Button(L10n.string("runtime.dismiss")) {
                            monitor.dismissRuntimeVersionMismatch()
                        }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .frame(maxWidth: 460, alignment: .leading)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }
}
