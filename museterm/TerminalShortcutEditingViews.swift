import SwiftUI

struct TerminalShortcutTagBadges: View {
    let tags: [String]
    let skin: TerminalVisualSkin
    private static let maxVisibleTags = 5
    private static let maxBadgeCharacters = 9

    var body: some View {
        ViewThatFits(in: .horizontal) {
            tagRow(upTo: Self.maxVisibleTags)
            tagRow(upTo: 4)
            tagRow(upTo: 3)
            tagRow(upTo: 2)
            tagRow(upTo: 1)
            tagRow(upTo: 0)
        }
        .accessibilityHidden(true)
    }

    private func tagRow(upTo count: Int) -> some View {
        let visible = min(count, tags.count)
        return HStack(spacing: 4) {
            ForEach(tags.prefix(visible), id: \.self) { label in
                let clipped = String(label.prefix(Self.maxBadgeCharacters))
                badge(clipped == label ? label : clipped + "…")
            }
            let hiddenCount = tags.count - visible
            if hiddenCount > 0 {
                badge(L10n.format("shortcut.tags.more", hiddenCount))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func badge(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(skin.accent.opacity(0.14), in: Capsule())
    }
}

struct TerminalShortcutTagsSheet: View {
    private struct TagField: Identifiable {
        let id = UUID()
        var label: String
    }

    let shortcut: TerminalShortcut
    let onCancel: () -> Void
    let onSave: ([String]) throws -> Void
    @State private var fields: [TagField]
    @State private var saveError: String?
    @FocusState private var focusedTag: UUID?
    @State private var lastFocusedTag: UUID?

    init(shortcut: TerminalShortcut, onCancel: @escaping () -> Void, onSave: @escaping ([String]) throws -> Void) {
        self.shortcut = shortcut
        self.onCancel = onCancel
        self.onSave = onSave
        _fields = State(initialValue: shortcut.tags.map { TagField(label: $0) })
    }

    private var labels: [String] { fields.map { TerminalShortcutTag.cleaned($0.label) } }
    private var hasDuplicates: Bool {
        let namedTags = labels.filter { !$0.isEmpty }
        return TerminalShortcutTag.normalized(namedTags).count != namedTags.count
    }

    private var validationMessage: String? {
        if labels.contains("") { return L10n.string("shortcut.tags.empty_name") }
        if hasDuplicates { return L10n.string("shortcut.tags.duplicate") }
        return saveError
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(L10n.string("shortcut.tags.title"), systemImage: "tag")
                    .font(.headline)
                Text(shortcut.title)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(shortcut.title)
            }

            if fields.isEmpty {
                Text(L10n.string("shortcut.tags.empty"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach($fields) { $field in
                                let tagID = field.id
                                HStack(spacing: 7) {
                                    TextField(L10n.string("shortcut.tags.name"), text: $field.label)
                                        .textFieldStyle(.roundedBorder)
                                        .focused($focusedTag, equals: tagID)
                                        .onChange(of: field.label) { value in
                                            if value.count > TerminalShortcutTag.maxLength {
                                                field.label = String(value.prefix(TerminalShortcutTag.maxLength))
                                            }
                                        }
                                    Button {
                                        fields.removeAll { $0.id == tagID }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.secondary)
                                            .frame(width: 24, height: 24)
                                    }
                                    .buttonStyle(.plain)
                                    .help(L10n.string("shortcut.tags.remove"))
                                    .accessibilityLabel(L10n.string("shortcut.tags.remove"))
                                }
                                .id(tagID)
                            }
                        }
                    }
                    .frame(height: min(174, CGFloat(fields.count) * 34))
                    .onChange(of: focusedTag) { id in
                        lastFocusedTag = id
                    }
                    .onChange(of: lastFocusedTag) { id in
                        guard let id else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            scroll.scrollTo(id, anchor: .bottom)
                        }
                    }
                }
            }

            HStack {
                Button {
                    let field = TagField(label: "")
                    fields.append(field)
                    focusedTag = field.id
                } label: {
                    Label(L10n.string("shortcut.tags.add"), systemImage: "plus")
                }
                .disabled(labels.contains("") || fields.count >= TerminalShortcutTag.maxCount)

                Spacer()
                Text(L10n.string("shortcut.tags.limit"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let message = validationMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button(L10n.string("action.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("action.save")) {
                    do {
                        try onSave(labels)
                    } catch {
                        saveError = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(hasDuplicates || labels.contains(""))
            }
        }
        .padding(18)
        .frame(width: 376)
        .onChange(of: labels) { _ in saveError = nil }
    }
}

struct TerminalShortcutExternalEditSheet: View {
    let draft: TerminalShortcutExternalDraft
    let initialEditor: TerminalShortcutExternalEditor?
    let onCancel: () -> Void
    let onApply: () throws -> Void
    @State private var didTryOpening = false
    @State private var isOpening = false
    @State private var openError: String?
    @State private var applyError: String?
    @State private var editors: [TerminalShortcutExternalEditor] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Label(L10n.string("shortcut.edit.external_title"), systemImage: "square.and.pencil")
                    .font(.headline)
                Text(draft.title)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help(draft.title)
            }

            Text(L10n.string("shortcut.edit.external_help"))
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)

            if let message = applyError ?? openError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Menu(L10n.string("shortcut.edit.open_with")) {
                    Button(L10n.string("shortcut.edit.open_default")) { openEditor() }
                    if !editors.isEmpty { Divider() }
                    ForEach(editors) { editor in
                        Button {
                            openEditor(editor)
                        } label: {
                            Label(editor.name, systemImage: editor.systemImage)
                        }
                    }
                }
                .fixedSize()
                .disabled(isOpening)

                Spacer()
                Button(L10n.string("action.cancel"), action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(L10n.string("shortcut.edit.apply")) {
                    do {
                        try onApply()
                    } catch {
                        applyError = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isOpening)
            }
        }
        .padding(18)
        .frame(width: 420)
        .onAppear {
            guard !didTryOpening else { return }
            didTryOpening = true
            editors = TerminalShortcutExternalEditor.installedEditors
            openEditor(initialEditor)
        }
        .onDisappear(perform: draft.removeFile)
    }

    private func openEditor(_ editor: TerminalShortcutExternalEditor? = nil) {
        let chosenEditor = editor ?? TerminalShortcutExternalEditor.preferredTextEditor(for: draft.fileURL)
        isOpening = true
        openError = nil
        applyError = nil
        TerminalShortcutExternalEditor.open(fileURL: draft.fileURL, with: chosenEditor) { success in
            isOpening = false
            if !success {
                let name = chosenEditor?.name ?? L10n.string("shortcut.open_external.default_app")
                openError = L10n.format("shortcut.open_external.failed", name)
            }
        }
    }
}
