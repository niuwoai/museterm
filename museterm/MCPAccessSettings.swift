import SwiftUI

/// Integration slot: the host owns HTTP lifecycle, persistence and reported status.
struct MCPAccessSettings: View {
    @Binding var httpEnabled: Bool
    @Binding var httpPort: Int
    var httpStatus: String
    var stdioStatus: String
    var recordings: [MCPRecordingChoice] = []
    var store = MCPPrincipalStore()
    var onPolicyChange: () -> Void = {}

    @State private var tokens: [MCPTokenMetadata] = []
    @State private var draft: MCPAccessDraft?
    @State private var revokeTarget: MCPTokenMetadata?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox(MCPText.string("transport.title")) {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent(MCPText.string("transport.stdio"), value: stdioStatus)
                    Toggle(MCPText.string("transport.http"), isOn: $httpEnabled)
                    Stepper(value: $httpPort, in: 1...65_535) {
                        LabeledContent(MCPText.string("transport.port"), value: String(httpPort))
                    }
                    Text(httpStatus).font(.caption).textSelection(.enabled)
                    Text(MCPText.string("transport.help")).font(.caption).foregroundStyle(.secondary)
                }.padding(8)
            }
            HStack {
                Text(MCPText.string("tokens.title")).font(.headline)
                Spacer()
                Button(MCPText.string("refresh"), action: reload)
                Button(MCPText.string("tokens.create")) { draft = MCPAccessDraft() }
            }
            if tokens.isEmpty { Text(MCPText.string("tokens.empty")).foregroundStyle(.secondary) }
            ForEach(tokens) { token in
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(token.name).font(.headline)
                            Spacer()
                            Button(MCPText.string("tokens.edit")) { edit(token.id) }
                                .disabled(token.revokedAt != nil || token.expiresAt <= Date())
                            Button(MCPText.string("tokens.revoke"), role: .destructive) { revokeTarget = token }
                                .disabled(token.revokedAt != nil)
                        }
                        Text(token.id.uuidString.lowercased()).font(.caption.monospaced())
                        LabeledContent(MCPText.string("tokens.created")) { Text(token.createdAt, style: .date) }
                        LabeledContent(MCPText.string("tokens.expires")) { Text(token.expiresAt, style: .date); Text(token.expiresAt, style: .time) }
                        LabeledContent(MCPText.string("tokens.lastuse")) {
                            if let date = token.lastUsedAt { Text(date, style: .relative) }
                            else { Text(MCPText.string("tokens.never")) }
                        }
                        if let date = token.revokedAt {
                            LabeledContent(MCPText.string("tokens.revoked")) { Text(date, style: .date); Text(date, style: .time) }
                        } else if token.expiresAt <= Date() {
                            Text(MCPText.string("tokens.expired")).foregroundStyle(.secondary)
                        }
                    }.padding(8)
                }
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            MCPSSHHookSettings()
        }
        .onAppear(perform: reload)
        .sheet(item: $draft, onDismiss: reload) { value in
            MCPAccessEditor(draft: value, recordings: recordings, store: store, onPolicyChange: onPolicyChange)
        }
        .alert(MCPText.string("tokens.revoke.confirm"), isPresented: Binding(
            get: { revokeTarget != nil }, set: { if !$0 { revokeTarget = nil } }
        )) {
            Button(MCPText.string("cancel"), role: .cancel) { revokeTarget = nil }
            Button(MCPText.string("tokens.revoke"), role: .destructive) {
                guard let target = revokeTarget else { return }
                do { try store.revoke(id: target.id); onPolicyChange(); reload() }
                catch { message = MCPText.string("tokens.write.failed") }
                revokeTarget = nil
            }
        } message: { Text(MCPText.string("tokens.revoke.help")) }
    }

    private func reload() {
        do { tokens = try store.list().map(MCPTokenMetadata.init); message = "" }
        catch { tokens = []; message = MCPText.string("tokens.read.failed") }
    }

    private func edit(_ id: UUID) {
        do {
            guard let record = try store.list().first(where: { $0.id == id }) else {
                message = MCPText.string("tokens.read.failed"); return
            }
            draft = MCPAccessDraft(record: record)
        } catch { message = MCPText.string("tokens.read.failed") }
    }
}

struct MCPRecordingChoice: Identifiable {
    let id: UUID
    let name: String
}

private struct MCPTokenMetadata: Identifiable {
    let id: UUID
    let name: String
    let createdAt: Date
    let expiresAt: Date
    let revokedAt: Date?
    let lastUsedAt: Date?

    init(_ record: MCPTokenRecord) {
        id = record.id; name = record.name; createdAt = record.createdAt
        expiresAt = record.expiresAt; revokedAt = record.revokedAt; lastUsedAt = record.lastUsedAt
    }
}

enum MCPText {
    static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: "MCP", bundle: .main, comment: "")
    }
}
