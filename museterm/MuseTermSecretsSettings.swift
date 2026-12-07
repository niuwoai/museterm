import AppKit
import SwiftUI

struct MuseTermSecretsSettings: View {
    private enum Editor: Identifiable {
        case create, edit(MuseTermSecretEntry)

        var id: String { entry?.id.uuidString ?? "new" }
        var entry: MuseTermSecretEntry? {
            if case .edit(let entry) = self { return entry }
            return nil
        }
    }

    @State private var entries: [MuseTermSecretEntry] = []
    @State private var didLoad = false
    @State private var listError: String?
    @State private var listRevision = 0
    @State private var status: String?
    @State private var statusIsError = false
    @State private var editor: Editor?
    @State private var deleting: MuseTermSecretEntry?
    @State private var requesting = false
    @State private var action: Task<Void, Never>?
    @State private var hideTask: Task<Void, Never>?
    @State private var revealed: (id: UUID, value: String)?

    private let vault = MuseTermSecretVault.shared
    private let spacing: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            HStack {
                Label(L10n.string("settings.tab.secrets"), systemImage: "key.fill")
                    .font(.headline)
                Spacer()
                Button { Task { await reload() } } label: {
                    Label(L10n.string("secrets.retry"), systemImage: "arrow.clockwise")
                }
                .disabled(requesting || !didLoad)
                Button { editor = .create } label: {
                    Label(L10n.string("secrets.add"), systemImage: "plus")
                }
                .disabled(requesting || !didLoad || listError != nil)
            }
            Text(L10n.string("secrets.description"))
                .font(.callout)
                .foregroundStyle(.secondary)
            Text(L10n.string("secrets.storage_notice"))
                .font(.caption)
                .foregroundStyle(.secondary)
            if requesting || !didLoad {
                HStack(spacing: spacing) {
                    ProgressView().controlSize(.small)
                    Text(L10n.string(requesting ? "secrets.waiting" : "secrets.loading"))
                        .font(.callout)
                }
            }
            if let status {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(statusIsError ? Color.red : Color.secondary)
            }
            if let listError {
                Text(listError)
                    .font(.callout)
                    .foregroundStyle(Color.red)
            }
            if didLoad && entries.isEmpty && listError == nil {
                Text(L10n.string("secrets.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { entry in
                Divider()
                row(entry)
            }
        }
        .task { await reload() }
        .onReceive(NotificationCenter.default.publisher(for: .museTermSecretVaultDidChange)) { _ in
            conceal()
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in conceal() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in conceal() }
        .onDisappear {
            action?.cancel()
            conceal()
        }
        .sheet(item: $editor) { choice in
            MuseTermSecretEditor(entry: choice.entry) { name, value, rotate in
                run {
                    let saved: MuseTermSecretEntry
                    if let entry = choice.entry {
                        saved = try await vault.update(entry, name: name, replacement: value, rotate: rotate)
                    } else {
                        saved = try await vault.create(name: name, importedValue: value,
                                                       reason: L10n.string("secrets.auth.create"))
                    }
                    record(saved)
                    showStatus("secrets.saved")
                }
            }
        }
        .alert(L10n.string("secrets.delete.title"), isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { entry in
            Button(L10n.string("action.delete"), role: .destructive) {
                run {
                    try await vault.delete(entry)
                    listRevision += 1
                    entries.removeAll { $0.id == entry.id }
                    showStatus("secrets.deleted")
                }
            }
            Button(L10n.string("action.cancel"), role: .cancel) {}
        } message: { entry in
            Text(L10n.format("secrets.delete.message", entry.name))
        }
    }

    private func row(_ entry: MuseTermSecretEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(entry.name).font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    if revealed?.id == entry.id { conceal(); return }
                    run {
                        guard let window = NSApp.keyWindow else { return }
                        let value = try await vault.read(entry, reason: L10n.format("secrets.auth.reveal", entry.name))
                        try Task.checkCancellation()
                        guard NSApp.isActive, NSApp.keyWindow === window else { return }
                        revealed = (entry.id, value)
                        hideTask = Task {
                            try? await Task.sleep(for: MuseTermSecretVault.displayLifetime)
                            guard !Task.isCancelled else { return }
                            conceal()
                        }
                    }
                } label: {
                    Label(L10n.string(revealed?.id == entry.id ? "secrets.hide" : "secrets.reveal"), systemImage: "eye")
                }
                Button {
                    run {
                        guard let window = NSApp.keyWindow else { return }
                        let value = try await vault.read(entry, reason: L10n.format("secrets.auth.copy", entry.name))
                        try Task.checkCancellation()
                        guard NSApp.isActive, NSApp.keyWindow === window else { return }
                        try MuseTermSecretClipboard.copy(value)
                        showStatus("secrets.copied")
                    }
                } label: {
                    Label(L10n.string("secrets.copy"), systemImage: "doc.on.doc")
                }
                Menu {
                    Button(L10n.string("secrets.copy_reference")) {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(entry.reference, forType: .string)
                        showStatus("secrets.reference_copied")
                    }
                    Button(L10n.string("secrets.edit")) { editor = .edit(entry) }
                    Button(L10n.string("action.delete"), role: .destructive) { deleting = entry }
                        .disabled(!entry.references.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .accessibilityLabel(L10n.string("secrets.actions"))
                }
                .fixedSize()
            }
            .disabled(requesting || listError != nil)
            if let revealed, revealed.id == entry.id {
                Text(revealed.value)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.disabled)
                    .accessibilityLabel(L10n.string("secrets.revealed"))
            }
            HStack(spacing: 8) {
                Text(L10n.string("secrets.source.\(entry.source.rawValue)"))
                if entry.valueType == .protectedInput {
                    Text(L10n.string("secrets.type.protected_input"))
                }
                if !entry.references.isEmpty {
                    Text(L10n.format("secrets.references.count", entry.references.count))
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            if !entry.references.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(entry.references, id: \.recordingID) { reference in
                        Text(L10n.format("secrets.references.item", reference.title, reference.eventCount))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 8)
            }
            Text(entry.reference)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !requesting else { return }
        conceal()
        status = nil
        requesting = true
        action = Task {
            defer { requesting = false; action = nil }
            do { try await operation() }
            catch is CancellationError { return }
            catch { showError(error) }
        }
    }

    private func conceal() {
        hideTask?.cancel()
        hideTask = nil
        revealed = nil
    }

    private func reload() async {
        listRevision += 1
        let revision = listRevision
        do {
            let loaded = try await vault.list()
            guard !Task.isCancelled, revision == listRevision else { return }
            entries = loaded
            listError = nil
            didLoad = true
        } catch {
            guard !Task.isCancelled, revision == listRevision else { return }
            listError = error.localizedDescription
            didLoad = true
        }
    }

    private func record(_ entry: MuseTermSecretEntry) {
        listRevision += 1
        entries.removeAll { $0.id == entry.id }
        entries.append(entry)
        entries.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func showStatus(_ key: String) {
        statusIsError = false
        status = L10n.string(key)
    }

    private func showError(_ error: Error) {
        statusIsError = true
        status = error.localizedDescription
    }
}

private struct MuseTermSecretEditor: View {
    private enum ValueMode: String, CaseIterable, Identifiable {
        case keep, generate, enter
        var id: Self { self }
        var title: String { L10n.string("secrets.mode.\(rawValue)") }
    }

    let entry: MuseTermSecretEntry?
    let onSave: (String, String?, Bool) -> Void
    @State private var name = ""
    @State private var value = ""
    @State private var mode: ValueMode = .generate
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.string(entry == nil ? "secrets.add" : "secrets.edit"))
                .font(.headline)
            TextField(L10n.string("secrets.name"), text: $name)
            if let entry, !entry.references.isEmpty, mode != .keep {
                Text(L10n.format("secrets.edit.references_warning", entry.references.count))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker(L10n.string("secrets.value"), selection: $mode) {
                ForEach(ValueMode.allCases.filter { entry != nil || $0 != .keep }) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            if mode == .enter {
                SecureField(L10n.string("secrets.value"), text: $value)
            }
            HStack {
                Spacer()
                Button(L10n.string("action.cancel"), role: .cancel) { dismiss() }
                Button(L10n.string("secrets.save")) {
                    let replacement = mode == .enter ? value : nil
                    onSave(name, replacement, mode == .generate)
                    value = ""
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (mode == .enter && value.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 400)
        .onAppear {
            name = entry?.name ?? ""
            mode = entry == nil ? .generate : .keep
        }
    }
}

@MainActor
private enum MuseTermSecretClipboard {
    static func copy(_ value: String) throws {
        let pasteboard = NSPasteboard.general
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        item.setString("", forType: .init("org.nspasteboard.TransientType"))
        let changeCount = pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.writeObjects([item]) else { throw MuseTermSecretError.denied }
        ownedChangeCount = changeCount
        clearTask?.cancel()
        clearTask = Task {
            do { try await Task.sleep(for: MuseTermSecretVault.displayLifetime) }
            catch { return }
            clear()
        }
        _ = exitObserver
    }

    private static var ownedChangeCount: Int?
    private static var clearTask: Task<Void, Never>?
    private static let exitObserver = NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { _ in
        MainActor.assumeIsolated { clear() }
    }

    private static func clear() {
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount == ownedChangeCount { pasteboard.clearContents() }
        ownedChangeCount = nil
        clearTask = nil
    }
}
