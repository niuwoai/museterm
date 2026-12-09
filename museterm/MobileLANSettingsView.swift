import AppKit
import Combine
import SwiftUI

/// Settings › Connections › Mobile Access.
struct MobileLANSettingsView: View {
    @ObservedObject var manager: MobileLANGatewayManager
    @State private var revokeTarget: MobileLANDevice?
    @State private var appeared = false
    @State private var showsAdvancedSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            connectionHelp
            enableRow
            keepAwakeRow
            if shouldShowGuidance {
                Divider()
                guidanceSection
            }
            if manager.isEnabled {
                Divider()
                runningSection
            }
            if let error = manager.error {
                errorBanner(error)
            }
            Divider()
            DisclosureGroup(L10n.string("settings.mobile_lan.advanced"), isExpanded: $showsAdvancedSettings) {
                VStack(alignment: .leading, spacing: 12) {
                    modePicker
                    if manager.mode == .lan { bindSection }
                    probeSection
                }
                .padding(.top, 8)
            }
        }
        .onAppear {
            guard !appeared else { return }
            appeared = true
            manager.refreshEnvironment()
            if manager.probe == nil && !manager.isEnabled {
                manager.refreshProbe()
            }
        }
        .confirmationDialog(
            L10n.string("settings.mobile_lan.devices.revoke.confirm"),
            isPresented: Binding(
                get: { revokeTarget != nil },
                set: { if !$0 { revokeTarget = nil } }
            ),
            presenting: revokeTarget
        ) { device in
            Button(L10n.string("settings.mobile_lan.devices.revoke"), role: .destructive) {
                manager.revoke(deviceID: device.id)
                revokeTarget = nil
            }
            Button(L10n.string("action.cancel"), role: .cancel) {
                revokeTarget = nil
            }
        } message: { device in
            Text(L10n.format("settings.mobile_lan.devices.revoke.message", device.name))
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string("settings.mobile_lan.title"))
                .font(.headline)
            Text(L10n.string("settings.mobile_lan.summary"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L10n.string("settings.mobile_lan.mode.title"), selection: Binding(
                get: { manager.mode },
                set: { manager.selectMode($0) }
            )) {
                Text(L10n.string("settings.mobile_lan.mode.lan")).tag(MobileLANAccessMode.lan)
                Text(L10n.string("settings.mobile_lan.mode.internet")).tag(MobileLANAccessMode.internet)
            }
            .pickerStyle(.segmented)
            .disabled(!manager.canChangeMode)

            if manager.isEnabled {
                Text(L10n.string("settings.mobile_lan.mode.stop_to_switch"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var connectionHelp: some View {
        Label(
            L10n.string(manager.mode == .internet
                ? "settings.mobile_lan.mode.internet.help"
                : "settings.mobile_lan.mode.lan.help"),
            systemImage: manager.mode == .internet ? "globe" : "wifi"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var enableRow: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { manager.accessRequested },
                set: { manager.setEnabled($0) }
            )) {
                Text(L10n.string("settings.mobile_lan.enable"))
            }
            .disabled(!manager.canToggleAccess)
            Spacer()
            statusBadge
        }
    }

    private var keepAwakeRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(L10n.string("settings.mobile_lan.keep_awake"), isOn: Binding(
                get: { manager.preventIdleSleep },
                set: { manager.setPreventIdleSleep($0) }
            ))
            Text(L10n.string("settings.mobile_lan.keep_awake.help"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if manager.idleSleepAssertionFailed {
                Text(L10n.string("settings.mobile_lan.keep_awake.failed"))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
            if manager.isBusy {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private var statusColor: Color {
        switch manager.phase {
        case .running: return .green
        case .starting, .startingDaemon, .probing: return .orange
        case .failed: return .red
        case .disabled, .ready: return .secondary
        }
    }

    private var statusText: String {
        switch manager.phase {
        case .running: return L10n.string("settings.mobile_lan.status.running")
        case .starting: return L10n.string("settings.mobile_lan.status.starting")
        case .startingDaemon: return L10n.string("settings.mobile_lan.status.starting_daemon")
        case .probing: return L10n.string("settings.mobile_lan.status.probing")
        case .failed:
            return L10n.string(manager.accessRequested ? "settings.mobile_lan.status.recovering" : "settings.mobile_lan.status.failed")
        case .ready: return L10n.string("settings.mobile_lan.status.ready")
        case .disabled: return L10n.string("settings.mobile_lan.status.disabled")
        }
    }

    private var shouldShowGuidance: Bool {
        guard manager.phase != .running else { return false }
        guard let probe = manager.probe else { return false }
        return probe.availability != .ready
    }

    // MARK: - Probe

    private var probeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("settings.mobile_lan.probe.title"))
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 8) {
                TextField(
                    L10n.string("settings.mobile_lan.path.placeholder"),
                    text: $manager.willdeepPath
                )
                .textFieldStyle(.roundedBorder)
                .disabled(manager.isEnabled || manager.isChangingProcess)
                Button(L10n.string("settings.mobile_lan.choose")) {
                    chooseWilldeepExecutable()
                }
                .disabled(manager.isEnabled || manager.isChangingProcess)
                Button(L10n.string("settings.mobile_lan.probe")) {
                    manager.refreshProbe()
                }
                .disabled(manager.isEnabled || manager.isBusy)
            }
            if let probe = manager.probe {
                probeDetails(probe)
            } else {
                Text(L10n.string("settings.mobile_lan.probe.not_run"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func probeDetails(_ probe: MobileLANProbe) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            detailRow(
                L10n.string("settings.mobile_lan.probe.executable"),
                probe.executablePath ?? L10n.string("settings.mobile_lan.probe.not_found")
            )
            if let version = probe.version {
                detailRow(L10n.string("settings.mobile_lan.probe.version"), version)
            }
            if manager.mode == .lan {
                detailRow(
                    L10n.string("settings.mobile_lan.probe.daemon"),
                    daemonDescription(probe.daemon)
                )
            }
            detailRow(
                L10n.string("settings.mobile_lan.probe.gateway"),
                probe.cliSupportsGateway
                    ? L10n.string("settings.mobile_lan.probe.gateway.supported")
                    : L10n.string("settings.mobile_lan.probe.gateway.unsupported")
            )
            if let capabilities = probe.capabilities {
                detailRow(
                    L10n.string("settings.mobile_lan.probe.protocol"),
                    capabilities.serverVersion ?? capabilities.protocolVersion ?? "-"
                )
            }
        }
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Text(value)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .lineLimit(2)
        }
    }

    private func daemonDescription(_ state: MobileLANProbe.DaemonState) -> String {
        switch state {
        case .running(let pid, let address, let version):
            let pidText = pid.map(String.init) ?? "-"
            let addressText = address ?? "-"
            let versionText = version ?? "-"
            return L10n.format(
                "settings.mobile_lan.probe.daemon.running",
                versionText,
                pidText,
                addressText
            )
        case .stopped:
            return L10n.string("settings.mobile_lan.probe.daemon.stopped")
        case .unavailable:
            return L10n.string("settings.mobile_lan.probe.daemon.unavailable")
        }
    }

    private var guidanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("settings.mobile_lan.guidance.title"))
                .font(.subheadline.weight(.semibold))
            if let probe = manager.probe {
                switch probe.availability {
                case .missingExecutable:
                    Text(L10n.string("settings.mobile_lan.guidance.missing"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    commandRow("brew install niuwoai/tap/willdeep-cli")
                case .unsupportedGateway:
                    Text(L10n.string("settings.mobile_lan.guidance.update"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .daemonStopped:
                    Text(L10n.string("settings.mobile_lan.guidance.daemon"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .probeFailed:
                    Text(L10n.string("settings.mobile_lan.guidance.probe_failed"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .ready:
                    EmptyView()
                }
            }
            if manager.canStartDaemon || manager.phase == .startingDaemon {
                Button(L10n.string("settings.mobile_lan.daemon.start")) {
                    manager.startDaemon()
                }
                .disabled(!manager.canStartDaemon)
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
        }
    }

    private func commandRow(_ command: String) -> some View {
        Text(command)
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.black.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    // MARK: - Bind address

    private var bindSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("settings.mobile_lan.bind.title"))
                .font(.subheadline.weight(.semibold))
            HStack(spacing: 10) {
                Picker(L10n.string("settings.mobile_lan.bind.address"), selection: $manager.bindAddress) {
                    Text(L10n.string("settings.mobile_lan.bind.placeholder")).tag("")
                    ForEach(manager.addresses) { address in
                        Text(address.displayName).tag(address.address)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 300, alignment: .leading)
                .disabled(manager.isEnabled)

                Text(L10n.string("settings.mobile_lan.port.title"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    L10n.string("settings.mobile_lan.port.placeholder"),
                    value: $manager.port,
                    format: .number
                )
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
                .disabled(manager.isEnabled)
            }
            if manager.addresses.isEmpty {
                Text(L10n.string("settings.mobile_lan.bind.none"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !manager.bindAddress.isEmpty && !manager.selectedAddressIsAvailable {
                Text(L10n.string("settings.mobile_lan.bind.stale"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.string("settings.mobile_lan.bind.help"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.string("settings.mobile_lan.exposure.warning"))
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Running

    private var runningSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if manager.mode == .lan, let baseURL = manager.baseURL {
                detailRow(L10n.string("settings.mobile_lan.base_url"), baseURL)
            }
            pairingSection
            if manager.mode == .lan {
                Divider()
                workspaceSection
                Divider()
                sessionsSection
            }
            Divider()
            devicesSection
            if manager.mode == .lan {
                Divider()
                grantSection
            }
            HStack {
                if let refreshed = manager.lastRefreshedAt {
                    Text(L10n.format(
                        "settings.mobile_lan.last_refreshed",
                        refreshed.formatted(date: .omitted, time: .standard)
                    ))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.string("settings.mobile_lan.refresh_all")) {
                    manager.refreshAll()
                }
                .disabled(manager.isBusy)
            }
        }
    }

    private var pairingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.string("settings.mobile_lan.pairing.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(L10n.string("settings.mobile_lan.pairing.refresh")) {
                    manager.refreshPairing()
                }
                .disabled(manager.isBusy)
            }
            if let pairing = manager.pairing, let expires = pairing.expiresAtDate {
                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                    if expires > timeline.date {
                        PairingCodeDetails(
                            pairing: pairing,
                            mode: manager.mode,
                            remaining: expires.timeIntervalSince(timeline.date)
                        )
                    } else {
                        Text(L10n.string("settings.mobile_lan.pairing.expired"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(L10n.string("settings.mobile_lan.pairing.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var workspaceSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.string("settings.mobile_lan.workspaces.title"))
                .font(.subheadline.weight(.semibold))
            if manager.workspaces.isEmpty {
                Text(L10n.string("settings.mobile_lan.workspaces.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    Picker(L10n.string("settings.mobile_lan.workspaces.picker"), selection: $manager.workspaceID) {
                        Text(L10n.string("settings.mobile_lan.workspaces.placeholder")).tag("")
                        ForEach(manager.workspaces) { workspace in
                            Text(verbatim: workspace.name).tag(workspace.id)
                        }
                    }
                    .frame(maxWidth: 300, alignment: .leading)
                    Button(L10n.string("settings.mobile_lan.sessions.create")) {
                        manager.createSession()
                    }
                    .disabled(!manager.hasSelectedWorkspace)
                }
                .disabled(manager.isBusy)
                Text(L10n.string("settings.mobile_lan.workspaces.help"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sessionsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.string("settings.mobile_lan.sessions.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(L10n.string("settings.mobile_lan.sessions.refresh")) {
                    manager.refreshDevices()
                }
                .disabled(manager.isBusy)
            }
            if manager.sessions.isEmpty {
                Text(L10n.string("settings.mobile_lan.sessions.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.sessions) { session in
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .foregroundStyle(.secondary)
                        Text(session.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer()
                        Text(session.id)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.string("settings.mobile_lan.devices.title"))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(L10n.string("settings.mobile_lan.devices.refresh")) {
                    manager.refreshDevices()
                }
                .disabled(manager.isBusy)
            }
            if manager.devices.isEmpty {
                Text(L10n.string("settings.mobile_lan.devices.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(manager.devices) { device in
                    deviceRow(device)
                }
            }
        }
    }

    private func deviceRow(_ device: MobileLANDevice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "iphone").foregroundStyle(.secondary)
                Text(verbatim: device.name).font(.caption.weight(.medium))
                Spacer()
                Button(L10n.string("settings.mobile_lan.devices.revoke"), role: .destructive) {
                    revokeTarget = device
                }
            }
            if manager.mode == .lan {
                localDeviceGrants(device)
            } else {
                if device.supportsTerminalCreate {
                    Toggle(L10n.string("settings.mobile_lan.devices.terminal_create"), isOn: Binding(
                        get: { device.canCreateTerminalTab },
                        set: { manager.setTerminalCreationAllowed($0, deviceID: device.id) }
                    ))
                    Text(L10n.string("settings.mobile_lan.devices.terminal_create.help"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if device.supportsTerminalControl {
                    Toggle(L10n.string("settings.mobile_lan.devices.terminal_control"), isOn: Binding(
                        get: { device.canControlTerminal },
                        set: { manager.setTerminalControlAllowed($0, deviceID: device.id) }
                    ))
                    Text(L10n.string("settings.mobile_lan.devices.terminal_control.help"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.caption)
        .buttonStyle(.borderless)
        .disabled(manager.isBusy)
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func localDeviceGrants(_ device: MobileLANDevice) -> some View {
            HStack(spacing: 8) {
                if device.createWorkspaceID.isEmpty {
                    Text(L10n.string("settings.mobile_lan.devices.create.none"))
                        .foregroundStyle(.secondary)
                } else {
                    Text(L10n.format("settings.mobile_lan.devices.create.allowed", workspaceName(for: device.createWorkspaceID)))
                }
                Spacer()
                if !device.createWorkspaceID.isEmpty {
                    Button(L10n.string("settings.mobile_lan.devices.create.revoke")) {
                        manager.revokeCreate(deviceID: device.id)
                    }
                }
                if device.createWorkspaceID.isEmpty || (manager.hasSelectedWorkspace && device.createWorkspaceID != manager.workspaceID) {
                    Button(L10n.string(device.createWorkspaceID.isEmpty
                        ? "settings.mobile_lan.devices.create.grant"
                        : "settings.mobile_lan.devices.create.update")) {
                        manager.grantCreate(deviceID: device.id)
                    }
                    .disabled(!manager.hasSelectedWorkspace)
                }
            }
            if device.grants.isEmpty {
                Text(L10n.string("settings.mobile_lan.devices.sessions.none"))
                    .foregroundStyle(.secondary)
            }
            ForEach(device.grants) { grant in
                HStack(spacing: 8) {
                    Text(sessionTitle(for: grant.sessionID)).lineLimit(1)
                    Spacer()
                    Text(L10n.string(grant.canSend
                        ? "settings.mobile_lan.devices.can_send"
                        : "settings.mobile_lan.devices.read_only"))
                        .foregroundStyle(.secondary)
                    Button(L10n.string("settings.mobile_lan.devices.unshare")) {
                        manager.unshare(deviceID: device.id, sessionID: grant.sessionID)
                    }
                    .accessibilityLabel(L10n.format("settings.mobile_lan.devices.unshare.label", sessionTitle(for: grant.sessionID)))
                }
            }
    }

    private var grantSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.string("settings.mobile_lan.grant.title"))
                .font(.subheadline.weight(.semibold))
            if manager.devices.isEmpty || manager.sessions.isEmpty {
                Text(L10n.string("settings.mobile_lan.grant.empty"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 10) {
                    Picker(L10n.string("settings.mobile_lan.grant.device"), selection: $manager.grantDeviceID) {
                        ForEach(manager.devices) { device in
                            Text(device.name).tag(device.id)
                        }
                    }
                    .frame(maxWidth: 220, alignment: .leading)
                    Picker(L10n.string("settings.mobile_lan.grant.session"), selection: $manager.grantSessionID) {
                        ForEach(manager.sessions) { session in
                            Text(session.title).tag(session.id)
                        }
                    }
                    .frame(maxWidth: 260, alignment: .leading)
                }
                Toggle(L10n.string("settings.mobile_lan.grant.send"), isOn: $manager.grantSend)
                Text(L10n.string("settings.mobile_lan.grant.send.help"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.string("settings.mobile_lan.grant.action")) {
                    manager.grant()
                }
            }
        }
        .disabled(manager.isBusy)
    }

    private func sessionTitle(for id: String) -> String {
        manager.sessions.first { $0.id == id }?.title
            ?? L10n.string("settings.mobile_lan.sessions.unknown")
    }

    private func workspaceName(for id: String) -> String {
        manager.workspaces.first { $0.id == id }?.name
            ?? L10n.string("settings.mobile_lan.workspaces.unavailable")
    }

    private func errorBanner(_ error: MobileLANGatewayError) -> some View {
        Text(errorText(error))
            .font(.caption)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func errorText(_ error: MobileLANGatewayError) -> String {
        switch error {
        case .local(let code):
            switch code {
            case .bindAddressRequired:
                return L10n.string("settings.mobile_lan.error.bind_required")
            case .bindAddressNotPrivate:
                return L10n.string("settings.mobile_lan.error.bind_not_private")
            case .portOutOfRange:
                return L10n.string("settings.mobile_lan.error.port")
            case .notRunning:
                return L10n.string("settings.mobile_lan.error.not_running")
            case .gatewayStopped:
                return L10n.string("settings.mobile_lan.error.gateway_stopped")
            case .gatewayTimeout:
                return L10n.string("settings.mobile_lan.error.timeout")
            case .malformedReply:
                return L10n.string("settings.mobile_lan.error.malformed")
            case .launchFailed:
                return L10n.string("settings.mobile_lan.error.launch")
            case .invalidPairing:
                return L10n.string("settings.mobile_lan.error.invalid_pairing")
            case .executableMissing:
                return L10n.string("settings.mobile_lan.error.executable_missing")
            case .daemonStopped:
                return L10n.string("settings.mobile_lan.error.daemon_stopped")
            case .daemonStartFailed:
                return L10n.string("settings.mobile_lan.error.daemon_start")
            case .gatewayUnsupported:
                return L10n.string("settings.mobile_lan.error.gateway_unsupported")
            case .internetGatewayUnsupported:
                return L10n.string("settings.mobile_lan.error.internet_gateway_unsupported")
            case .probeFailed:
                return L10n.string("settings.mobile_lan.error.probe_failed")
            case .invalidRequest, .alreadyRunning:
                return L10n.string("settings.mobile_lan.error.invalid_request")
            }
        case .remote(let code):
            switch code {
            case "access_state_commit_uncertain":
                return L10n.string("settings.mobile_lan.error.access_uncertain")
            case "access_state_not_saved":
                return L10n.string("settings.mobile_lan.error.access_not_saved")
            default:
                return L10n.format("settings.mobile_lan.error.remote", code)
            }
        case .malformedReply:
            return L10n.string("settings.mobile_lan.error.malformed")
        case .timedOut:
            return L10n.string("settings.mobile_lan.error.timeout")
        }
    }

    private func chooseWilldeepExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.string("settings.mobile_lan.choose")
        panel.message = L10n.string("settings.mobile_lan.choose.message")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        manager.willdeepPath = url.path
        manager.refreshProbe()
    }
}

private struct PairingCodeDetails: View {
    let pairing: MobileLANPairingPayload
    let mode: MobileLANAccessMode
    let remaining: TimeInterval
    @State private var compatibility = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            PairingQRCodeView(pairing: pairing, mode: mode, compatibility: compatibility)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.string("settings.mobile_lan.pairing.hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if mode == .internet {
                    Text(L10n.string("settings.mobile_lan.control_scope"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(L10n.format(
                    "settings.mobile_lan.pairing.remaining",
                    Duration.seconds(remaining.rounded(.up)).formatted(.time(pattern: .minuteSecond))
                ))
                .font(.caption.monospacedDigit())
                Text(L10n.string("settings.mobile_lan.pairing.warning"))
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if mode == .lan {
                    Toggle(L10n.string("settings.mobile_lan.pairing.compatibility"), isOn: $compatibility)
                        .font(.caption)
                }
            }
        }
    }
}

private struct PairingQRCodeView: View {
    let pairing: MobileLANPairingPayload
    let mode: MobileLANAccessMode
    let compatibility: Bool
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 240, height: 240)
                    .padding(12)
                    .background(.white)
                    .accessibilityLabel(L10n.string("settings.mobile_lan.pairing.qr_label"))
            } else if failed {
                Text(L10n.string(mode == .internet
                    ? "settings.mobile_lan.pairing.internet_unavailable"
                    : "settings.mobile_lan.pairing.too_large"))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(width: 240, height: 240)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView()
                    .frame(width: 240, height: 240)
            }
        }
        .onAppear(perform: render)
        .onChange(of: pairing) { _ in render() }
        .onChange(of: mode) { _ in render() }
        .onChange(of: compatibility) { _ in render() }
    }

    private func render() {
        image = MobileLANQRCode.image(for: pairing, mode: mode, compatibility: compatibility)
        failed = image == nil
    }
}
