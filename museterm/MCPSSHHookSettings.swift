import SwiftUI

/// Local-only editor. File access happens on appearance / explicit user actions,
/// never during initialization; callers may inject a sandbox Runtime directory.
struct MCPSSHHookSettings: View {
    var directory = TerminalRuntimeService.rootDirectory
    @State private var rules: [TerminalExecutionHookRule] = []
    @State private var snapshot: Data?
    @State private var loaded = false
    @State private var editingID: UUID?
    @State private var host = ""
    @State private var port = "22"
    @State private var user = ""
    @State private var contexts = ""
    @State private var message = ""
    @State private var removal: UUID?

    private var file: URL { directory.appendingPathComponent("execution-hooks.json") }

    var body: some View {
        GroupBox(MCPText.string("hooks.title")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(MCPText.string("hooks.help")).font(.caption).foregroundStyle(.secondary)
                ForEach(rules, id: \.id) { rule in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading) {
                            Text(rule.host).font(.headline)
                            Text(summary(rule)).font(.caption).textSelection(.enabled)
                        }
                        Spacer()
                        Button(MCPText.string("edit")) { edit(rule) }
                        Button(MCPText.string("remove"), role: .destructive) { removal = rule.id }
                    }
                }
                if loaded && rules.isEmpty { Text(MCPText.string("hooks.empty")).foregroundStyle(.secondary) }
                Divider()
                Text(MCPText.string(editingID == nil ? "hooks.add" : "hooks.edit")).font(.headline)
                TextField(MCPText.string("hooks.host"), text: $host)
                HStack {
                    TextField(MCPText.string("hooks.port"), text: $port)
                    TextField(MCPText.string("hooks.user"), text: $user)
                }
                TextField(MCPText.string("hooks.contexts"), text: $contexts)
                HStack {
                    Button(MCPText.string("refresh"), action: load)
                    if editingID != nil { Button(MCPText.string("cancel"), action: reset) }
                    Spacer()
                    Button(MCPText.string("save"), action: save).disabled(!loaded)
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            }.padding(8)
        }
        .onAppear(perform: load)
        .alert(MCPText.string("hooks.remove.confirm"), isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        )) {
            Button(MCPText.string("cancel"), role: .cancel) { removal = nil }
            Button(MCPText.string("remove"), role: .destructive) {
                guard let id = removal else { return }
                persist(replacing: nil, removing: id); removal = nil
            }
        } message: { Text(MCPText.string("hooks.remove.help")) }
    }

    private func summary(_ rule: TerminalExecutionHookRule) -> String {
        [rule.user ?? MCPText.string("hooks.anyUser"),
         rule.port.map(String.init) ?? MCPText.string("hooks.anyPort"),
         rule.contexts.sorted().joined(separator: ", ")].joined(separator: " · ")
    }

    private func readFile() throws -> Data? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let maximumBytes = 1_048_576
        guard let data = try handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes else {
            throw MCPHookEditorError.invalid
        }
        return data
    }

    private func decode(_ data: Data?) throws -> [TerminalExecutionHookRule] {
        guard let data else { return [] }
        let result = try JSONDecoder().decode([TerminalExecutionHookRule].self, from: data)
        guard result.count <= TerminalExecutionContextHooks.maximumRules,
              Set(result.map(\.id)).count == result.count,
              result.allSatisfy({ $0.isValid() && !Self.containsWildcard($0.user ?? "") }) else {
            throw MCPHookEditorError.invalid
        }
        return result
    }

    private func load() {
        do {
            let data = try readFile()
            rules = try decode(data); snapshot = data; loaded = true; message = ""; reset()
        } catch {
            loaded = false; rules = []; message = MCPText.string("hooks.read.failed")
        }
    }

    private func edit(_ rule: TerminalExecutionHookRule) {
        editingID = rule.id; host = rule.host; port = rule.port.map(String.init) ?? ""
        user = rule.user ?? ""; contexts = rule.contexts.sorted().joined(separator: ", ")
    }

    private func reset() {
        editingID = nil; host = ""; port = "22"; user = ""; contexts = ""
    }

    private func save() {
        do {
            let rawHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawUser = user.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Self.containsWildcard(rawUser),
                  let normalized = TerminalSSHConnectionEvidence.normalizeHost(rawHost),
                  let number = Int(port), (1...65_535).contains(number), !rawUser.isEmpty else {
                throw MCPHookEditorError.invalid
            }
            let rule = TerminalExecutionHookRule(id: editingID ?? UUID(), host: normalized,
                port: number, user: rawUser, contexts: try MCPContextIDs.parse(contexts))
            guard rule.isValid() else { throw MCPHookEditorError.invalid }
            persist(replacing: rule, removing: nil)
        } catch { message = MCPText.string("hooks.invalid") }
    }

    private static func containsWildcard(_ value: String) -> Bool {
        value.rangeOfCharacter(from: CharacterSet(charactersIn: "*?[]!\\")) != nil
    }

    private func persist(replacing rule: TerminalExecutionHookRule?, removing id: UUID?) {
        guard loaded else { return }
        do {
            // Re-read before mutation; a changed or malformed file is never overwritten.
            let current = try readFile()
            guard current == snapshot else { throw MCPHookEditorError.changed }
            var next = try decode(current)
            if let id { next.removeAll { $0.id == id } }
            if let rule {
                if let index = next.firstIndex(where: { $0.id == rule.id }) { next[index] = rule }
                else { next.append(rule) }
            }
            guard next.count <= TerminalExecutionContextHooks.maximumRules else { throw MCPHookEditorError.invalid }
            // Preserve unrecognized fields on all existing rules, including an edited rule.
            var objects: [[String: Any]] = []
            if let current {
                guard let existing = try JSONSerialization.jsonObject(with: current) as? [[String: Any]] else {
                    throw MCPHookEditorError.invalid
                }
                objects = existing
            }
            if let id {
                objects.removeAll { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == id }
            }
            if let rule {
                let encoded = try JSONEncoder().encode(rule)
                guard let replacement = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
                    throw MCPHookEditorError.invalid
                }
                if let index = objects.firstIndex(where: { ($0["id"] as? String).flatMap(UUID.init(uuidString:)) == rule.id }) {
                    for key in ["id", "host", "port", "user", "contexts"] { objects[index].removeValue(forKey: key) }
                    objects[index].merge(replacement) { _, new in new }
                } else { objects.append(replacement) }
            }
            let data = try JSONSerialization.data(withJSONObject: objects, options: [.sortedKeys])
            guard data.count <= 1_048_576 else { throw MCPHookEditorError.invalid }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try TerminalToolPrivateWriter.write(data, to: file)
            rules = next; snapshot = data; reset(); message = MCPText.string("hooks.saved")
        } catch MCPHookEditorError.changed { message = MCPText.string("hooks.changed") }
        catch { message = MCPText.string("hooks.write.failed") }
    }
}

private enum MCPHookEditorError: Error { case invalid, changed }
