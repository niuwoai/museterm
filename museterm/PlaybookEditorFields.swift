import AppKit
import SwiftUI

/// SwiftUI can match Shift-Command-Return to Command-Return when the run button is absent.
/// Route both equivalents locally so a review window can never interpret Run as Save.
struct PlaybookEditorShortcuts: NSViewRepresentable {
    let save: () -> Void
    let run: (() -> Void)?

    final class Handler: NSView {
        var shortcuts: PlaybookEditorShortcuts?

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard let shortcuts, event.type == .keyDown,
                  event.charactersIgnoringModifiers == "\r" else { return false }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            switch flags {
            case .command: shortcuts.save()
            case [.command, .shift]:
                guard let run = shortcuts.run else { return false }
                run()
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> Handler { Handler() }

    func updateNSView(_ view: Handler, context: Context) {
        view.shortcuts = context.environment.isEnabled ? self : nil
    }
}

extension View {
    func playbookField(_ skin: TerminalVisualSkin) -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(skin.controlFill, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(skin.hairline).allowsHitTesting(false))
    }
}

struct PlaybookCodeField: View {
    @Binding var text: String
    let hint: String
    let skin: TerminalVisualSkin

    var body: some View {
        TextEditor(text: $text)
            .scrollContentBackground(.hidden)
            .frame(height: 44)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(hint).foregroundStyle(.secondary).padding(.horizontal, 5).allowsHitTesting(false)
                }
            }
            .font(.system(.body, design: .monospaced))
            .playbookField(skin)
            .accessibilityLabel(hint)
            .help(hint)
    }
}

struct PlaybookTargetGrid: View {
    typealias Target = TerminalAutomationPlaybookTarget
    private static let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10, alignment: .leading), count: 3)
    let profiles: [SSHConnectionProfile]
    @Binding var targets: [Target]
    let skin: TerminalVisualSkin

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L10n.string("automation.playbook.editor.targets")).font(.headline)
                Text(L10n.format("automation.playbook.editor.selected_count", targets.count))
                    .font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 6) {
                option(.selectedTab, title: L10n.string("automation.playbook.target.selected"))
                ForEach(profiles) { profile in
                    option(.sshProfile(profile.id), title: profile.name.isEmpty ? profile.host : profile.name, host: profile.host)
                }
                // Never silently drop an unresolved imported target or redirect it to the current tab.
                ForEach(targets, id: \.self) { target in
                    switch target {
                    case .sshProfileName(let name): missing(target, name: name)
                    case .sshProfile(let id) where !profiles.contains(where: { $0.id == id }): missing(target, name: id.uuidString)
                    default: EmptyView()
                    }
                }
            }
            .toggleStyle(.checkbox)
            .padding(10)
            .background(skin.panelFill, in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private func missing(_ target: Target, name: String) -> some View {
        option(target, title: name, host: L10n.string("automation.playbook.editor.unresolved"))
            .foregroundStyle(.orange)
    }

    private func option(_ target: Target, title: String, host: String? = nil) -> some View {
        let selected = Binding(get: { targets.contains(target) }, set: { enabled in
            if enabled {
                if !targets.contains(target) { targets.append(target) }
            } else {
                targets.removeAll { $0 == target }
            }
        })
        return Toggle(isOn: selected) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let host, host != title { Text(host).font(.caption2).foregroundStyle(.secondary) }
            }
            .lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .help([title, host == title ? nil : host].compactMap { $0 }.joined(separator: "\n"))
    }
}

struct PlaybookStepFields: View {
    @Binding var step: TerminalAutomationPlaybookStep
    let number: Int
    let skin: TerminalVisualSkin
    let onDelete: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                TextField(L10n.format("automation.playbook.test.step", number), text: $step.name)
                    .playbookField(skin)
                    .accessibilityLabel(L10n.string("automation.playbook.editor.step_name"))
                Button { expanded.toggle() } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 22, height: 22)
                }
                .help(L10n.string("automation.playbook.editor.step_options"))
                .accessibilityLabel(L10n.string("automation.playbook.editor.step_options"))
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash").frame(width: 22, height: 22)
                }
                .help(L10n.string("automation.playbook.editor.delete_step"))
                .accessibilityLabel(L10n.string("automation.playbook.editor.delete_step"))
            }
            .buttonStyle(.borderless)
            PlaybookCodeField(text: $step.command, hint: L10n.string("automation.playbook.editor.command"), skin: skin)
            if expanded {
                HStack {
                    if number > 1 {
                        Text(L10n.string("automation.playbook.editor.delay"))
                        TextField(L10n.string("automation.playbook.editor.delay"), value: $step.delayMilliseconds, format: .number)
                            .playbookField(skin).frame(width: 100)
                    }
                    Toggle(L10n.string("automation.playbook.editor.continue_on_error"), isOn: $step.continueOnError)
                        .toggleStyle(.checkbox)
                }
                .font(.caption)
            }
        }
        .onAppear { expanded = step.delayMilliseconds != 0 || step.continueOnError }
    }
}
