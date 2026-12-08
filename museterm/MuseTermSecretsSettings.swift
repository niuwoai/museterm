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
    /// Set when the app deactivates while an approved operation is still waiting
    /// for Touch ID; the cached read approval is dropped once it finishes.
    @State private var revokeAfterAction = false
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
            vault.invalidateReadApproval()
            conceal()
            Task { await reload() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in conceal() }
        // The system Touch ID dialog runs in its own process and takes activation.
        // Cancelling the in-flight request here would abort the authentication we
        // just asked for, so only drop the approval cache once it has finished.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if requesting {
                revokeAfterAction = true
                conceal()
            } else {
                revokeReadApproval()
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in revokeReadApproval() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in revokeReadApproval() }
        .onDisappear { revokeReadApproval() }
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
                        let value = try await vault.readForSettings(entry, reason: L10n.format("secrets.auth.reveal", entry.name))
                        try Task.checkCancellation()
                        guard await Self.resumedActive(window) else { showStatus("secrets.not_foreground"); return }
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
                        let value = try await vault.readForSettings(entry, reason: L10n.format("secrets.auth.copy", entry.name))
                        try Task.checkCancellation()
                        guard await Self.resumedActive(window) else { showStatus("secrets.not_foreground"); return }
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
                MuseTermSecretSelectableText(value: revealed.value) { selected in
                    do {
                        try vault.copySettingsSelection(selected, entryID: entry.id, write: MuseTermSecretClipboard.copy)
                        showStatus("secrets.copied")
                        return true
                    } catch {
                        conceal()
                        showError(error)
                        return false
                    }
                }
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
            defer {
                requesting = false
                action = nil
                if revokeAfterAction {
                    revokeAfterAction = false
                    // The Touch ID dialog deactivates us too; only drop the cache
                    // when the user is still away at the end of the operation.
                    if !NSApp.isActive { vault.invalidateReadApproval() }
                }
            }
            do { try await operation() }
            catch is CancellationError { vault.invalidateReadApproval(); return }
            catch { vault.invalidateReadApproval(); showError(error) }
        }
    }

    /// The system Touch ID dialog deactivates the app while it is up; activation
    /// comes back a moment after the dialog closes. Wait briefly instead of
    /// dropping an otherwise successful read. Switching to another app really
    /// stays inactive, so the value is not shown there.
    @MainActor
    private static func resumedActive(_ window: NSWindow, timeout: Duration = .milliseconds(1_500)) async -> Bool {
        if NSApp.isActive, NSApp.keyWindow === window { return true }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return false }
            if NSApp.isActive, NSApp.keyWindow === window { return true }
        }
        return false
    }

    private func revokeReadApproval() {
        vault.invalidateReadApproval()
        action?.cancel()
        conceal()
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
