import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SSHProfileEditorSheet: View {
    @State private var id: UUID
    @State private var name: String
    @State private var groupName: String
    @State private var tagsText: String
    @State private var host: String
    @State private var user: String
    @State private var portText: String
    @State private var identityText: String
    @State private var jumpText: String
    @State private var portForwardText: String
    @State private var optionText: String
    @State private var startupText: String
    @State private var keepAliveEnabled: Bool
    @State private var keepAliveIntervalText: String
    @State private var keepAliveCountText: String
    @State private var connectionReuseEnabled: Bool
    @State private var connectionReusePersistText: String
    @State private var automaticReconnectEnabled: Bool
    @State private var automaticReconnectAttemptsText: String
    @State private var automaticReconnectDelayText: String
    @State private var remoteShellIntegrationEnabled: Bool
    @State private var environment: TerminalEnvironmentKind
    @State private var safetyPolicy: SSHSafetyConfirmationPolicy
    let onCancel: () -> Void
    let onSave: (SSHConnectionProfile) -> Void

    init(profile: SSHConnectionProfile, onCancel: @escaping () -> Void, onSave: @escaping (SSHConnectionProfile) -> Void) {
        let clean = profile.normalized
        _id = State(initialValue: clean.id)
        _name = State(initialValue: clean.name)
        _groupName = State(initialValue: clean.groupName)
        _tagsText = State(initialValue: clean.tags.joined(separator: ", "))
        _host = State(initialValue: clean.host)
        _user = State(initialValue: clean.user)
        _portText = State(initialValue: "\(clean.port)")
        _identityText = State(initialValue: clean.identityFiles.joined(separator: "\n"))
        _jumpText = State(initialValue: Self.jumpText(from: clean.jumpHosts))
        _portForwardText = State(initialValue: Self.portForwardText(from: clean.portForwards))
        _optionText = State(initialValue: clean.extraOptions.joined(separator: "\n"))
        _startupText = State(initialValue: clean.startupCommands.joined(separator: "\n"))
        _keepAliveEnabled = State(initialValue: clean.keepAliveEnabled)
        _keepAliveIntervalText = State(initialValue: "\(clean.keepAliveIntervalSeconds)")
        _keepAliveCountText = State(initialValue: "\(clean.keepAliveCountMax)")
        _connectionReuseEnabled = State(initialValue: clean.connectionReuseEnabled)
        _connectionReusePersistText = State(initialValue: "\(clean.connectionReusePersistMinutes)")
        _automaticReconnectEnabled = State(initialValue: clean.automaticReconnectEnabled)
        _automaticReconnectAttemptsText = State(initialValue: "\(clean.automaticReconnectAttempts)")
        _automaticReconnectDelayText = State(initialValue: "\(clean.automaticReconnectDelaySeconds)")
        _remoteShellIntegrationEnabled = State(initialValue: clean.remoteShellIntegrationEnabled)
        _environment = State(initialValue: clean.environment)
        _safetyPolicy = State(initialValue: clean.safetyPolicy)
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.string("ssh.editor.title"))
                .font(.headline)
                .padding(.bottom, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        textRow("ssh.name", text: $name)
                        textRow("ssh.group", text: $groupName)
                        textRow("ssh.tags", text: $tagsText)
                        textRow("ssh.host", text: $host)
                        textRow("ssh.user", text: $user)
                        textRow("ssh.port", text: $portText)
                        environmentRow
                        safetyPolicyRow
                        keepAliveRow
                        connectionReuseRow
                        automaticReconnectRow
                        remoteShellIntegrationRow
                    }

                    labeledEditor("ssh.identities", help: "ssh.identities.help", text: $identityText, height: 58)
                    labeledEditor("ssh.jumps", help: "ssh.jumps.help", text: $jumpText, height: 86)
                    routeSummaryView
                    labeledEditor("ssh.port_forwards", help: "ssh.port_forwards.help", text: $portForwardText, height: 86)
                    portForwardPreviewView
                    preflightIssuesView
                    labeledEditor("ssh.options", help: "ssh.options.help", text: $optionText, height: 62)
                    securityWarningsView
                    labeledEditor("ssh.startup", help: "ssh.startup.help", text: $startupText, height: 62)
                }
                .padding(.vertical, 12)
            }

            Divider()

            HStack {
                Spacer()
                Button(L10n.string("action.cancel"), action: onCancel)
                Button(L10n.string("action.save")) {
                    onSave(profile)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.top, 12)
        }
        .padding(18)
        .frame(width: 560, height: sheetHeight)
    }

    private var sheetHeight: CGFloat {
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 760
        return min(680, max(520, visibleHeight - 160))
    }

    private var profile: SSHConnectionProfile {
        SSHConnectionProfile(
            id: id,
            name: name,
            host: host,
            user: user,
            port: Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 22,
            identityFiles: identityText.lines,
            jumpHosts: Self.parseJumpHosts(jumpText),
            portForwards: Self.parsePortForwards(portForwardText),
            extraOptions: optionText.lines,
            startupCommands: startupText.lines,
            keepAliveEnabled: keepAliveEnabled,
            keepAliveIntervalSeconds: Int(keepAliveIntervalText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 30,
            keepAliveCountMax: Int(keepAliveCountText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 6,
            connectionReuseEnabled: connectionReuseEnabled,
            connectionReusePersistMinutes: Int(connectionReusePersistText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 10,
            automaticReconnectEnabled: automaticReconnectEnabled,
            automaticReconnectAttempts: Int(automaticReconnectAttemptsText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 3,
            automaticReconnectDelaySeconds: Int(automaticReconnectDelayText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 3,
            remoteShellIntegrationEnabled: remoteShellIntegrationEnabled,
            environment: environment,
            safetyPolicy: safetyPolicy,
            groupName: groupName,
            tags: Self.parseTags(tagsText)
        )
    }

    private var keepAliveRow: some View {
        GridRow {
            Text(L10n.string("ssh.keep_alive"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.string("ssh.keep_alive.enabled"), isOn: $keepAliveEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                HStack(spacing: 8) {
                    Text(L10n.string("ssh.keep_alive.interval"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("30", text: $keepAliveIntervalText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .disabled(!keepAliveEnabled)
                    Text(L10n.string("ssh.keep_alive.count"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("6", text: $keepAliveCountText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .disabled(!keepAliveEnabled)
                }

                Text(L10n.string("ssh.keep_alive.help"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var connectionReuseRow: some View {
        GridRow {
            Text(L10n.string("ssh.connection_reuse"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.string("ssh.connection_reuse.enabled"), isOn: $connectionReuseEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                HStack(spacing: 8) {
                    Text(L10n.string("ssh.connection_reuse.persist"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("10", text: $connectionReusePersistText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .disabled(!connectionReuseEnabled)
                }

                Text(L10n.string("ssh.connection_reuse.help"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var automaticReconnectRow: some View {
        GridRow {
            Text(L10n.string("ssh.reconnect"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            VStack(alignment: .leading, spacing: 6) {
                Toggle(L10n.string("ssh.reconnect.enabled"), isOn: $automaticReconnectEnabled)
                    .toggleStyle(.checkbox)
                    .font(.caption)

                HStack(spacing: 8) {
                    Text(L10n.string("ssh.reconnect.attempts"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("3", text: $automaticReconnectAttemptsText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .disabled(!automaticReconnectEnabled)
                    Text(L10n.string("ssh.reconnect.delay"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextField("3", text: $automaticReconnectDelayText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .disabled(!automaticReconnectEnabled)
                }

                Text(L10n.string("ssh.reconnect.help"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var remoteShellIntegrationRow: some View {
        GridRow {
            Text(L10n.string("ssh.remote_shell_integration"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            Toggle(L10n.string("ssh.remote_shell_integration.help"), isOn: $remoteShellIntegrationEnabled)
                .toggleStyle(.checkbox)
                .font(.caption)
        }
    }

    private var environmentRow: some View {
        GridRow {
            Text(L10n.string("ssh.environment"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            Picker(L10n.string("ssh.environment"), selection: $environment) {
                ForEach(TerminalEnvironmentKind.allCases.filter { $0 != .local }) { environment in
                    Text(environment.name).tag(environment)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: environment) { newEnvironment in
                if newEnvironment == .production, safetyPolicy == .inherit {
                    safetyPolicy = .forceConfirm
                }
            }
        }
    }

    private var safetyPolicyRow: some View {
        GridRow {
            Text(L10n.string("ssh.safety_policy"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            VStack(alignment: .leading, spacing: 4) {
                Picker(L10n.string("ssh.safety_policy"), selection: $safetyPolicy) {
                    ForEach(SSHSafetyConfirmationPolicy.allCases) { policy in
                        Text(policy.name).tag(policy)
                    }
                }
                .pickerStyle(.segmented)
                Text(safetyPolicy.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var routeSummaryView: some View {
        let summary = profile.routeSummary
        if !summary.isEmpty {
            Label(summary, systemImage: "point.3.connected.trianglepath.dotted")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .help(L10n.string("ssh.route.help"))
        }
    }

    @ViewBuilder
    private var securityWarningsView: some View {
        let warnings = profile.securityWarningKinds
        if !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(warnings, id: \.rawValue) { warning in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(warning.title)
                                .font(.caption2.weight(.semibold))
                            Text(warning.summary)
                                .font(.caption2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    .foregroundStyle(Color.orange)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.orange.opacity(0.10))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    @ViewBuilder
    private var preflightIssuesView: some View {
        let issues = profile.preflightIssues
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(issues) { issue in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(issue.kind.title)
                                .font(.caption2.weight(.semibold))
                            Text(issue.kind.summary(detail: issue.detail))
                                .font(.caption2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: "checklist.unchecked")
                    }
                    .foregroundStyle(Color.blue)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.blue.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    @ViewBuilder
    private var portForwardPreviewView: some View {
        let forwards = profile.usablePortForwards
        let hasInput = !portForwardText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if !forwards.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Label(L10n.format("ssh.port_forward.preview.title", forwards.count), systemImage: "tablecells")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                    GridRow {
                        previewHeader("ssh.port_forward.preview.kind")
                        previewHeader("ssh.port_forward.preview.listen")
                        previewHeader("ssh.port_forward.preview.target")
                        previewHeader("ssh.port_forward.preview.access")
                    }
                    ForEach(forwards) { forward in
                        let clean = forward.normalized
                        GridRow {
                            Text(clean.kind.displayName)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(portForwardColor(for: clean.kind))
                            Text(clean.listenEndpoint)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                            Text(clean.previewTargetText)
                                .font(.caption2.monospaced())
                                .lineLimit(1)
                            Text(clean.previewAccessText)
                                .font(.caption2.monospaced())
                                .foregroundStyle(clean.localAccessURLString == nil ? .secondary : .primary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(Color.teal.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else if hasInput {
            Label(L10n.string("ssh.port_forward.preview.empty"), systemImage: "exclamationmark.circle")
                .font(.caption2)
                .foregroundStyle(Color.orange)
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(Color.orange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }

    private func previewHeader(_ key: String) -> some View {
        Text(L10n.string(key))
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func portForwardColor(for kind: SSHPortForwardKind) -> Color {
        switch kind {
        case .local:
            return .teal
        case .remote:
            return .purple
        case .dynamic:
            return .blue
        }
    }

    private func textRow(_ key: String, text: Binding<String>) -> some View {
        GridRow {
            Text(L10n.string(key))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 96, alignment: .trailing)
            TextField(L10n.string(key), text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func labeledEditor(_ titleKey: String, help helpKey: String, text: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.string(titleKey))
                .font(.caption.weight(.semibold))
            Text(L10n.string(helpKey))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: text)
                .font(.system(.caption, design: .monospaced))
                .frame(height: height)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)
                )
        }
    }

    private static func jumpText(from jumps: [SSHJumpHost]) -> String {
        jumps.map { jump in
            let identity = jump.identityFiles.joined(separator: ",")
            let namePart = jump.name.isEmpty ? "" : "\(jump.name)|"
            return "\(namePart)\(jump.user)@\(jump.host):\(jump.port)|\(identity)"
        }
        .joined(separator: "\n")
    }

    private static func portForwardText(from forwards: [SSHPortForward]) -> String {
        forwards.map(\.editorLineText)
        .joined(separator: "\n")
    }

    private static func parseJumpHosts(_ text: String) -> [SSHJumpHost] {
        text.lines.compactMap { line in
            let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            let name: String
            let targetPart: String
            let identityPart: String
            if parts.count >= 3 {
                name = parts[0]
                targetPart = parts[1]
                identityPart = parts.dropFirst(2).joined(separator: "|")
            } else {
                name = ""
                targetPart = parts.first ?? ""
                identityPart = parts.dropFirst().first ?? ""
            }
            let parsed = parseTarget(targetPart)
            guard !parsed.host.isEmpty else { return nil }
            return SSHJumpHost(
                name: name,
                host: parsed.host,
                user: parsed.user,
                port: parsed.port,
                identityFiles: identityPart.split(separator: ",").map(String.init)
            )
        }
    }

    private static func parsePortForwards(_ text: String) -> [SSHPortForward] {
        text.lines.compactMap(SSHPortForward.parseEditorLine)
    }

    private static func parseTags(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",， \n\t"))
            .cleanedTagList()
    }

    private static func parseTarget(_ value: String) -> (user: String, host: String, port: Int) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let userAndRest = trimmed.split(separator: "@", maxSplits: 1).map(String.init)
        let user = userAndRest.count == 2 ? userAndRest[0] : ""
        let rest = userAndRest.count == 2 ? userAndRest[1] : userAndRest.first ?? ""
        let hostAndPort = rest.split(separator: ":", maxSplits: 1).map(String.init)
        let host = hostAndPort.first ?? ""
        let port = hostAndPort.count == 2 ? Int(hostAndPort[1]) ?? 22 : 22
        return (user, host, port)
    }
}

private extension String {
    var lines: [String] {
        components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}
