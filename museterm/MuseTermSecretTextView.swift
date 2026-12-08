import AppKit
import SwiftUI

struct MuseTermSecretSelectableText: NSViewRepresentable {
    let value: String
    let onCopy: (String) -> Bool

    func makeNSView(context: Context) -> MuseTermSecretTextView {
        let view = MuseTermSecretTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.importsGraphics = false
        view.drawsBackground = false
        view.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        view.textColor = .labelColor
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.setAccessibilityLabel(L10n.string("secrets.revealed"))
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: MuseTermSecretTextView, context: Context) {
        if view.string != value { view.string = value }
        view.copySelection = Self.protectedCopyHandler(onCopy)
    }

    static func protectedCopyHandler(_ onCopy: @escaping (String) -> Bool) -> (String, NSPasteboard?) -> Bool {
        { text, pasteboard in
            // Services and drag pasteboards must not become alternate exports.
            guard pasteboard == nil || pasteboard?.name == .general else { return false }
            return onCopy(text)
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: MuseTermSecretTextView, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? 400)
        nsView.textContainer?.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        guard let container = nsView.textContainer, let layout = nsView.layoutManager else { return nil }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: max(NSFont.smallSystemFontSize * 1.5, layout.usedRect(for: container).height))
    }

    static func dismantleNSView(_ view: MuseTermSecretTextView, coordinator: ()) {
        view.clearSecret()
    }
}

/// Read-only selection without the standard text system's export shortcuts.
@MainActor
final class MuseTermSecretTextView: NSTextView {
    var copySelection: ((String, NSPasteboard?) -> Bool)?

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func copy(_ sender: Any?) { _ = exportSelection(to: nil) }
    override func cut(_ sender: Any?) {}

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return false }
        return exportSelection(to: pboard)
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard types.contains(.string) else { return false }
        return exportSelection(to: pboard)
    }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?,
                                returnType: NSPasteboard.PasteboardType?) -> Any? { nil }

    override func dragSelection(with event: NSEvent, offset mouseOffset: NSSize, slideBack: Bool) -> Bool { false }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        let copyItem = menu.addItem(withTitle: L10n.string("action.copy"), action: #selector(copy(_:)), keyEquivalent: "")
        copyItem.target = self
        copyItem.isEnabled = selectedRange().length > 0
        let selectAllItem = menu.addItem(withTitle: L10n.string("action.select_all"), action: #selector(selectAll(_:)), keyEquivalent: "")
        selectAllItem.target = self
        return menu
    }

    func clearSecret() {
        copySelection = nil
        setSelectedRange(NSRange(location: 0, length: 0))
        string = ""
    }

    private func exportSelection(to pasteboard: NSPasteboard?) -> Bool {
        let text = string as NSString
        let ranges = selectedRanges.map(\.rangeValue)
        guard !ranges.isEmpty, ranges.allSatisfy({
            $0.location != NSNotFound && $0.location <= text.length && $0.length <= text.length - $0.location
        }) else { return false }
        let selected = ranges.filter { $0.length > 0 }.map { text.substring(with: $0) }.joined(separator: "\n")
        guard !selected.isEmpty else { return false }
        return copySelection?(selected, pasteboard) ?? false
    }
}
