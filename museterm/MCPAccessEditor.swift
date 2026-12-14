import SwiftUI

struct MCPAccessDraft: Identifiable {
    let id = UUID()
    var tokenID: UUID?
    var name = ""
    var expiry = MCPExpiry.day
    var customExpiry = Date().addingTimeInterval(86_400)
    var permissions: Set<MCPToolPermission> = [.recordingMetadata, .recordingPlayback]
    var recordings = MCPRecordingPolicy()
    var executionContexts = MCPExecutionContextPolicy(deny: ["production"])
    var contextAllowEnabled = false
    var contextAllow = ""
    var contextDeny = "production"
    var transports: Set<MCPTransport> = [.stdio, .http]

    init() {}
    init(record: MCPTokenRecord) {
        tokenID = record.id; name = record.name; customExpiry = record.expiresAt
        permissions = record.permissions; recordings = record.recordings; transports = record.transports
        executionContexts = record.executionContexts ?? .init()
        contextAllowEnabled = executionContexts.allowOnly != nil
        contextAllow = (executionContexts.allowOnly ?? []).sorted().joined(separator: ", ")
        contextDeny = executionContexts.deny.sorted().joined(separator: ", ")
    }
}

enum MCPExpiry: String, CaseIterable {
    case hour, day, week, month, custom
    var interval: TimeInterval {
        switch self {
        case .hour: return 3_600
        case .day: return 86_400
        case .week: return 604_800
        case .month: return 2_592_000
        case .custom: return 0
        }
    }
}

struct MCPAccessEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State var draft: MCPAccessDraft
    let recordings: [MCPRecordingChoice]
    let store: MCPPrincipalStore
    var onPolicyChange: () -> Void
    @State private var rawToken = ""
    @State private var created = false
    @State private var errorMessage = ""
    @State private var uuidInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(MCPText.string(created ? "token.once.title" : "token.editor.title")).font(.title2)
            if created {
                Text(MCPText.string("token.once.help"))
                Text(rawToken).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                    .padding().background(.quaternary).accessibilityLabel(MCPText.string("token.once.title"))
                Button(MCPText.string("done")) { clearAndClose() }.keyboardShortcut(.defaultAction)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if draft.tokenID == nil { creationFields }
                        permissionFields
                        recordingFields
                        contextFields
                    }.padding(4)
                }
                if !errorMessage.isEmpty { Text(errorMessage).foregroundStyle(.red) }
                HStack {
                    Spacer()
                    Button(MCPText.string("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(MCPText.string(draft.tokenID == nil ? "tokens.create" : "save"), action: save)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20).frame(width: 620, height: created ? 280 : 680)
        .onDisappear { rawToken = "" }
        .onChange(of: scenePhase) { phase in
            if phase != .active && created { clearAndClose() }
        }
    }

    private var creationFields: some View {
        GroupBox(MCPText.string("token.identity")) {
            VStack(alignment: .leading, spacing: 8) {
                TextField(MCPText.string("token.name"), text: $draft.name)
                Picker(MCPText.string("token.expiry"), selection: $draft.expiry) {
                    ForEach(MCPExpiry.allCases, id: \.self) { value in
                        Text(MCPText.string("expiry." + value.rawValue)).tag(value)
                    }
                }
                if draft.expiry == .custom {
                    DatePicker(MCPText.string("token.expiry"), selection: $draft.customExpiry,
                               in: Date()..., displayedComponents: [.date, .hourAndMinute])
                }
                ForEach(MCPTransport.allCases, id: \.self) { transport in
                    Toggle(MCPText.string("transport." + transport.rawValue), isOn: Binding(
                        get: { draft.transports.contains(transport) },
                        set: { if $0 { draft.transports.insert(transport) } else { draft.transports.remove(transport) } }
                    ))
                }
            }.padding(8)
        }
    }

    private var permissionFields: some View {
        GroupBox(MCPText.string("permissions.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Button(MCPText.string("permissions.recordingRole")) {
                    draft.permissions = [.recordingMetadata, .recordingPlayback]
                }
                Text(MCPText.string("permissions.help")).font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading) {
                    ForEach(MCPToolPermission.allCases, id: \.self) { permission in
                        Toggle(MCPText.string("permission." + permission.rawValue), isOn: Binding(
                            get: { draft.permissions.contains(permission) },
                            set: { if $0 { draft.permissions.insert(permission) } else { draft.permissions.remove(permission) } }
                        ))
                    }
                }
            }.padding(8)
        }
    }

    private var recordingFields: some View {
        GroupBox(MCPText.string("recordings.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(MCPText.string("recordings.mode"), selection: $draft.recordings.mode) {
                    Text(MCPText.string("recordings.none")).tag(MCPRecordingPolicy.Mode.none)
                    Text(MCPText.string("recordings.allowOnly")).tag(MCPRecordingPolicy.Mode.allowOnly)
                    Text(MCPText.string("recordings.allExcept")).tag(MCPRecordingPolicy.Mode.allExcept)
                }
                Text(MCPText.string("recordings.help")).font(.caption).foregroundStyle(.secondary)
                if draft.recordings.mode == .allExcept {
                    Text(MCPText.string("recordings.future")).font(.caption).foregroundStyle(.orange)
                }
                ForEach(recordingChoices) { choice in
                    VStack(alignment: .leading) {
                        Text(choice.name)
                        Text(choice.id.uuidString.lowercased()).font(.caption.monospaced()).foregroundStyle(.secondary)
                        HStack {
                            if draft.recordings.mode == .allowOnly {
                                Toggle(MCPText.string("recordings.allow"), isOn: membership(choice.id, deny: false))
                            }
                            Toggle(MCPText.string("recordings.deny"), isOn: membership(choice.id, deny: true))
                        }
                    }
                }
                HStack {
                    TextField(MCPText.string("recordings.uuid"), text: $uuidInput)
                    Button(MCPText.string("recordings.addDeny")) { addUUID(deny: true) }
                    if draft.recordings.mode == .allowOnly {
                        Button(MCPText.string("recordings.addAllow")) { addUUID(deny: false) }
                    }
                }
            }.padding(8)
        }
    }

    private var recordingChoices: [MCPRecordingChoice] {
        var seen = Set<UUID>()
        let choices = recordings.filter { seen.insert($0.id).inserted }
        let retained = draft.recordings.allow.union(draft.recordings.deny).subtracting(seen)
        return choices + retained.sorted { $0.uuidString < $1.uuidString }.map {
            MCPRecordingChoice(id: $0, name: MCPText.string("recordings.unavailable"))
        }
    }

    private var contextFields: some View {
        GroupBox(MCPText.string("contexts.title")) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle(MCPText.string("contexts.allowEnabled"), isOn: $draft.contextAllowEnabled)
                if draft.contextAllowEnabled {
                    TextField(MCPText.string("contexts.allow"), text: $draft.contextAllow)
                }
                TextField(MCPText.string("contexts.deny"), text: $draft.contextDeny)
                Text(MCPText.string("contexts.help")).font(.caption).foregroundStyle(.secondary)
            }.padding(8)
        }
    }

    private func membership(_ id: UUID, deny: Bool) -> Binding<Bool> {
        Binding(get: { (deny ? draft.recordings.deny : draft.recordings.allow).contains(id) }, set: { value in
            if deny {
                if value { draft.recordings.deny.insert(id) } else { draft.recordings.deny.remove(id) }
            } else {
                if value { draft.recordings.allow.insert(id) } else { draft.recordings.allow.remove(id) }
            }
        })
    }

    private func addUUID(deny: Bool) {
        guard let id = UUID(uuidString: uuidInput.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            errorMessage = MCPText.string("recordings.invalidUUID"); return
        }
        if deny { draft.recordings.deny.insert(id) } else { draft.recordings.allow.insert(id) }
        uuidInput = ""; errorMessage = ""
    }

    private func save() {
        do {
            let contexts = MCPExecutionContextPolicy(
                allowOnly: draft.contextAllowEnabled ? try MCPContextIDs.parse(draft.contextAllow) : nil,
                deny: try MCPContextIDs.parse(draft.contextDeny))
            try contexts.validate()
            if let id = draft.tokenID {
                try store.updatePolicy(id: id, permissions: draft.permissions,
                                       recordings: draft.recordings, executionContexts: contexts)
                onPolicyChange(); dismiss()
            } else {
                let expiry = draft.expiry == .custom ? draft.customExpiry : Date().addingTimeInterval(draft.expiry.interval)
                let grant = try store.create(name: draft.name, expiresAt: expiry, transports: draft.transports,
                    permissions: draft.permissions, recordings: draft.recordings, executionContexts: contexts)
                rawToken = grant.token; created = true; onPolicyChange()
            }
        } catch { errorMessage = MCPText.string("tokens.write.failed") }
    }

    private func clearAndClose() { rawToken = ""; dismiss() }
}

enum MCPContextIDs {
    static func parse(_ text: String) throws -> Set<String> {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let labels = Set(parts)
        try TerminalExecutionSafetyState.validate(labels)
        return labels
    }
}
