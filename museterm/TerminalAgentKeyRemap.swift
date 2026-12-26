import AppKit
import Carbon.HIToolbox
import Foundation

/// Condition controlling when a declarative plugin key remap triggers.
nonisolated enum TerminalPluginKeyRemapCondition: String, Equatable, Sendable {
    case always
    case clipboardImage = "clipboard_image"
}

/// Canonical modifier + lowercase ASCII letter chord used by declarative Agent key remaps.
/// Return/Enter and general Command shortcuts are excluded so plugins cannot hijack system
/// shortcuts or inject command execution. `command+char:v` is permitted only as a source chord
/// gated by `when: "clipboard_image"` so clipboard image paste can be forwarded to an Agent.
nonisolated struct TerminalPluginKeyChord: Equatable, Sendable {
    let command: Bool
    let control: Bool
    let option: Bool
    let shift: Bool
    let letter: Character

    var storageValue: String {
        var parts: [String] = []
        if command { parts.append("command") }
        if control { parts.append("control") }
        if option { parts.append("option") }
        if shift { parts.append("shift") }
        parts.append("char:\(letter)")
        return parts.joined(separator: "+")
    }

    var isCommandPaste: Bool {
        command && !control && !option && !shift && letter == "v"
    }

    var isControlPaste: Bool {
        control && !command && !option && !shift && letter == "v"
    }

    var isAllowedTarget: Bool {
        !command && (control || option)
    }

    func isAllowedSource(when condition: TerminalPluginKeyRemapCondition) -> Bool {
        if isAllowedTarget { return true }
        return condition == .clipboardImage && isCommandPaste
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if command { flags.insert(.command) }
        if control { flags.insert(.control) }
        if option { flags.insert(.option) }
        if shift { flags.insert(.shift) }
        return flags
    }

    var virtualKeyCode: UInt16? {
        Self.ansiLetterKeyCodes[letter]
    }

    /// Characters reported on a synthesized `NSEvent` for this chord.
    var eventCharacters: String {
        guard let ascii = letter.asciiValue else { return String(letter) }
        if control {
            let controlScalar = UnicodeScalar(ascii - 96)
            return String(controlScalar)
        }
        return shift ? String(letter).uppercased() : String(letter)
    }

    var eventCharactersIgnoringModifiers: String {
        shift ? String(letter).uppercased() : String(letter)
    }

    init?(storageValue: String) {
        if storageValue == "command+char:v" {
            self.command = true
            self.control = false
            self.option = false
            self.shift = false
            self.letter = "v"
            return
        }
        let pattern = #"^(?:control\+)?(?:option\+)?(?:shift\+)?char:([a-z])$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(storageValue.startIndex..<storageValue.endIndex, in: storageValue)
        guard let match = regex.firstMatch(in: storageValue, range: range),
              match.range == range,
              let letterRange = Range(match.range(at: 1), in: storageValue),
              let letter = storageValue[letterRange].first else {
            return nil
        }
        let hasControl = storageValue.contains("control+")
        let hasOption = storageValue.contains("option+")
        guard hasControl || hasOption else { return nil }
        self.command = false
        self.control = hasControl
        self.option = hasOption
        self.shift = storageValue.contains("shift+")
        self.letter = letter
    }

    func matches(_ event: NSEvent) -> Bool {
        let relevant = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard relevant == modifierFlags else { return false }
        return TerminalKeyBinding(storageValue: storageValue)?.matches(event) == true
    }

    /// Builds a synthetic AppKit key event preserving timing/window metadata so SwiftTerm encodes
    /// it accurately under both legacy mode (`0x16`) and Kitty keyboard protocol (`CSI 118;5u`).
    @MainActor
    func synthesizeEvent(from original: NSEvent, type: NSEvent.EventType) -> NSEvent? {
        guard isAllowedTarget, let keyCode = virtualKeyCode else { return nil }
        let preserved = original.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .subtracting([.control, .option, .shift, .command])
        let flags = preserved.union(modifierFlags)
        return NSEvent.keyEvent(
            with: type,
            location: original.locationInWindow,
            modifierFlags: flags,
            timestamp: original.timestamp,
            windowNumber: original.windowNumber,
            context: nil,
            characters: eventCharacters,
            charactersIgnoringModifiers: eventCharactersIgnoringModifiers,
            isARepeat: type == .keyDown ? original.isARepeat : false,
            keyCode: keyCode
        )
    }

    private static let ansiLetterKeyCodes: [Character: UInt16] = [
        "a": UInt16(kVK_ANSI_A), "b": UInt16(kVK_ANSI_B), "c": UInt16(kVK_ANSI_C),
        "d": UInt16(kVK_ANSI_D), "e": UInt16(kVK_ANSI_E), "f": UInt16(kVK_ANSI_F),
        "g": UInt16(kVK_ANSI_G), "h": UInt16(kVK_ANSI_H), "i": UInt16(kVK_ANSI_I),
        "j": UInt16(kVK_ANSI_J), "k": UInt16(kVK_ANSI_K), "l": UInt16(kVK_ANSI_L),
        "m": UInt16(kVK_ANSI_M), "n": UInt16(kVK_ANSI_N), "o": UInt16(kVK_ANSI_O),
        "p": UInt16(kVK_ANSI_P), "q": UInt16(kVK_ANSI_Q), "r": UInt16(kVK_ANSI_R),
        "s": UInt16(kVK_ANSI_S), "t": UInt16(kVK_ANSI_T), "u": UInt16(kVK_ANSI_U),
        "v": UInt16(kVK_ANSI_V), "w": UInt16(kVK_ANSI_W), "x": UInt16(kVK_ANSI_X),
        "y": UInt16(kVK_ANSI_Y), "z": UInt16(kVK_ANSI_Z),
    ]
}

/// One declarative key remap declared by a plugin with the `agent.key_remap` permission.
/// Executed natively by the Swift host without spawning a Node process on keypress.
nonisolated struct TerminalPluginKeyRemap: Equatable, Sendable {
    let id: String
    let kinds: [TerminalAgentKind]
    let from: TerminalPluginKeyChord
    let to: TerminalPluginKeyChord
    let when: TerminalPluginKeyRemapCondition
    let preferenceName: String?
    let priority: Int
    let galleryUploadPreview: Bool

    var shouldPreviewClipboardImage: Bool {
        galleryUploadPreview && when == .clipboardImage && to.isControlPaste
    }

    init(
        id: String,
        kinds: [TerminalAgentKind],
        from: TerminalPluginKeyChord,
        to: TerminalPluginKeyChord,
        when: TerminalPluginKeyRemapCondition,
        preferenceName: String?,
        priority: Int,
        galleryUploadPreview: Bool = false
    ) {
        self.id = id
        self.kinds = kinds
        self.from = from
        self.to = to
        self.when = when
        self.preferenceName = preferenceName
        self.priority = priority
        self.galleryUploadPreview = galleryUploadPreview
    }
}

nonisolated struct TerminalPluginKeyRemapMatch: Equatable, Sendable {
    let pluginID: String
    let remap: TerminalPluginKeyRemap
}

/// Host-owned resolver for declarative plugin Agent key remaps.
enum TerminalAgentKeyRemapCoordinator {
    private static let clipboardImageTypes: [NSPasteboard.PasteboardType] = [
        .png,
        .tiff,
        NSPasteboard.PasteboardType("public.jpeg"),
        NSPasteboard.PasteboardType("com.compuserve.gif"),
        NSPasteboard.PasteboardType("public.heic"),
        NSPasteboard.PasteboardType("org.webmproject.webp"),
    ]

    static func hasClipboardImage(pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.availableType(from: clipboardImageTypes) != nil
    }

    static func resolve(
        event: NSEvent,
        agentStatus: TerminalAgentSnapshot?,
        isLocalShell: Bool,
        isAttachOnly: Bool = false,
        hasMarkedText: Bool = false,
        plugins: [TerminalPlugin],
        preferenceLookup: (TerminalPlugin, String) -> Bool = defaultBooleanPreference,
        clipboardHasImage: () -> Bool = { hasClipboardImage() }
    ) -> TerminalPluginKeyRemapMatch? {
        guard isLocalShell, !isAttachOnly, !hasMarkedText else { return nil }
        guard let status = agentStatus, status.activity != .exited else { return nil }
        let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        if modifiers.contains(.command) && modifiers != .command {
            return nil
        }

        let candidates = plugins
            .filter { $0.enabled && $0.permissions.contains("agent.key_remap") }
            .flatMap { plugin in
                plugin.keyRemaps
                    .filter {
                        $0.kinds.contains(status.kind)
                            && $0.from.isAllowedSource(when: $0.when)
                            && $0.to.isAllowedTarget
                    }
                    .map { (plugin: plugin, remap: $0) }
            }
            .sorted { lhs, rhs in
                if lhs.remap.priority != rhs.remap.priority {
                    return lhs.remap.priority > rhs.remap.priority
                }
                if lhs.plugin.id != rhs.plugin.id {
                    return lhs.plugin.id < rhs.plugin.id
                }
                return lhs.remap.id < rhs.remap.id
            }

        var cachedClipboardImage: Bool?
        for candidate in candidates {
            guard candidate.remap.from.matches(event) else { continue }
            if let prefName = candidate.remap.preferenceName,
               !preferenceLookup(candidate.plugin, prefName) {
                continue
            }
            if candidate.remap.when == .clipboardImage {
                let hasImage = cachedClipboardImage ?? clipboardHasImage()
                cachedClipboardImage = hasImage
                guard hasImage else { continue }
            }
            return TerminalPluginKeyRemapMatch(pluginID: candidate.plugin.id, remap: candidate.remap)
        }
        return nil
    }

    /// Only a fresh Ctrl+V press can preview a clipboard image without remapping the event.
    static func shouldTriggerDirectGalleryUploadPreview(
        event: NSEvent,
        agentStatus: TerminalAgentSnapshot?,
        isLocalShell: Bool,
        isAttachOnly: Bool = false,
        hasMarkedText: Bool = false,
        plugins: [TerminalPlugin],
        preferenceLookup: (TerminalPlugin, String) -> Bool = defaultBooleanPreference,
        clipboardHasImage: () -> Bool = { hasClipboardImage() }
    ) -> Bool {
        guard event.type == .keyDown, !event.isARepeat else { return false }
        guard isLocalShell, !isAttachOnly, !hasMarkedText else { return false }
        guard let status = agentStatus, status.activity != .exited else { return false }
        let modifiers = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard modifiers == .control else { return false }

        for plugin in plugins where plugin.enabled && plugin.permissions.contains("agent.key_remap") {
            for remap in plugin.keyRemaps where remap.shouldPreviewClipboardImage {
                guard remap.kinds.contains(status.kind), remap.to.matches(event) else { continue }
                if let name = remap.preferenceName, !preferenceLookup(plugin, name) { continue }
                return clipboardHasImage()
            }
        }
        return false
    }

    static func defaultBooleanPreference(plugin: TerminalPlugin, name: String) -> Bool {
        let values = TerminalPluginRunner.preferenceValues(plugin)
        if let value = values[name] as? Bool {
            return value
        }
        return plugin.preferences.first(where: { $0.name == name })?.defaultBool ?? false
    }
}
