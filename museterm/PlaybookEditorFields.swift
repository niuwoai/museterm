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

enum PlaybookPlaceholderCompletion {
    private static let examplePrefixes = [
        "例如：",
        "例如:",
        "For example: ",
        "For example:",
        "e.g. ",
        "e.g., "
    ]

    static func exampleText(from placeholder: String) -> String {
        let trimmed = placeholder.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in examplePrefixes {
            if trimmed.hasPrefix(prefix) {
                let stripped = String(trimmed.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !stripped.isEmpty {
                    return stripped
                }
            }
        }
        return trimmed
    }
}

nonisolated enum PlaybookTabCompletionResolver {
    private static let tabKeyCode: UInt16 = 48

    static func shouldComplete(
        keyCode: UInt16,
        modifierFlags: NSEvent.ModifierFlags,
        isFocused: Bool,
        isEmpty: Bool,
        hasMarkedText: Bool,
        isEnabled: Bool
    ) -> Bool {
        guard isEnabled, isFocused, isEmpty, !hasMarkedText, keyCode == tabKeyCode else {
            return false
        }
        let modifiers = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting(.capsLock)
        return modifiers.isEmpty
    }
}

struct PlaybookTabCompletionMonitor: NSViewRepresentable {
    let isFocused: Bool
    let isEmpty: Bool
    let isEnabled: Bool
    let onComplete: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isFocused: isFocused, isEmpty: isEmpty, isEnabled: isEnabled, onComplete: onComplete)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.installMonitor()
        DispatchQueue.main.async { context.coordinator.window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isFocused = isFocused
        context.coordinator.isEmpty = isEmpty
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onComplete = onComplete
        DispatchQueue.main.async { context.coordinator.window = nsView.window }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.removeMonitor()
    }

    @MainActor
    final class Coordinator {
        weak var window: NSWindow?
        var isFocused: Bool
        var isEmpty: Bool
        var isEnabled: Bool
        var onComplete: () -> Void
        private var monitor: Any?

        init(isFocused: Bool, isEmpty: Bool, isEnabled: Bool, onComplete: @escaping () -> Void) {
            self.isFocused = isFocused
            self.isEmpty = isEmpty
            self.isEnabled = isEnabled
            self.onComplete = onComplete
        }

        func installMonitor() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === window else { return event }
                let textView = event.window?.firstResponder as? NSTextView
                let hasMarkedText = textView?.hasMarkedText() ?? false
                guard PlaybookTabCompletionResolver.shouldComplete(
                    keyCode: event.keyCode,
                    modifierFlags: event.modifierFlags,
                    isFocused: isFocused,
                    isEmpty: isEmpty,
                    hasMarkedText: hasMarkedText,
                    isEnabled: isEnabled
                ) else {
                    return event
                }
                onComplete()
                DispatchQueue.main.async { [weak window] in
                    guard let editor = window?.firstResponder as? NSTextView else { return }
                    let end = (editor.string as NSString).length
                    editor.setSelectedRange(NSRange(location: end, length: 0))
                }
                return nil
            }
        }

        func removeMonitor() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }

        deinit {
            if let monitor { NSEvent.removeMonitor(monitor) }
        }
    }
}

struct PlaybookAIModelPickers: View {
    @ObservedObject var assistant: TerminalAutomationPlaybookAssistant
    let preferences: TerminalPreferences?
    let skin: TerminalVisualSkin

    var body: some View {
        let models = assistant.modelChoice.models(discovered: assistant.discoveredModels)
        HStack(spacing: 10) {
            labeledMenu(
                title: L10n.string("ai_command.provider"),
                value: providerDisplayName(assistant.modelChoice.provider),
                width: 140,
                enabled: true,
                isLoading: false,
                menu: providerMenu
            )

            labeledMenu(
                title: L10n.string("ai_command.model"),
                value: assistant.isLoadingModels && assistant.modelChoice.model.isEmpty
                    ? L10n.string("ai_command.model.loading")
                    : assistant.modelChoice.model,
                width: 196,
                enabled: !models.isEmpty,
                isLoading: assistant.isLoadingModels,
                menu: { modelMenu(models: models) }
            )
        }
    }

    private func providerDisplayName(_ provider: AIProviderKind) -> String {
        if provider == .custom, let preferences, preferences.aiProvider == .custom {
            return preferences.aiDisplayProviderName
        }
        return provider.name
    }

    private func providerMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for provider in AIProviderKind.allCases {
            let item = NSMenuItem(title: providerDisplayName(provider), action: nil, keyEquivalent: "")
            item.state = provider == assistant.modelChoice.provider ? .on : .off
            installAICommandMenuPick(item) { [assistant, preferences] in
                assistant.selectProvider(provider, preferences: preferences)
            }
            menu.addItem(item)
        }
        return menu
    }

    private func modelMenu(models: [String]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for name in models {
            let item = NSMenuItem(title: name, action: nil, keyEquivalent: "")
            item.state = name == assistant.modelChoice.model ? .on : .off
            installAICommandMenuPick(item) { [assistant] in
                assistant.selectModel(name)
            }
            menu.addItem(item)
        }
        return menu
    }

    private func labeledMenu(
        title: String,
        value: String,
        width: CGFloat,
        enabled: Bool,
        isLoading: Bool,
        menu: @escaping () -> NSMenu
    ) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize()
            HStack(spacing: 5) {
                Text(value.isEmpty ? L10n.string("ai_command.model.none") : value)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .frame(width: width, alignment: .leading)
            .background(skin.controlFill, in: Capsule())
            .overlay(Capsule().strokeBorder(skin.hairline, lineWidth: 1))
            .overlay {
                PlaybookPopupMenuButton(enabled: enabled, title: title, value: value, menu: menu)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .opacity(enabled ? 1 : 0.55)
        .help(title)
    }
}

private struct PlaybookPopupMenuButton: NSViewRepresentable {
    let enabled: Bool
    let title: String
    let value: String
    let menu: () -> NSMenu

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: PlaybookPopupMenuButtonView,
        context: Context
    ) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> PlaybookPopupMenuButtonView {
        let view = PlaybookPopupMenuButtonView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.popUpButton)
        return view
    }

    func updateNSView(_ view: PlaybookPopupMenuButtonView, context: Context) {
        view.isEnabled = enabled && context.environment.isEnabled
        view.menuProvider = menu
        view.setAccessibilityLabel(title)
        view.setAccessibilityValue(value)
    }
}

private final class PlaybookPopupMenuButtonView: NSView {
    var isEnabled = true
    var menuProvider: (() -> NSMenu)?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let menu = menuProvider?(), menu.numberOfItems > 0 else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: self)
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
