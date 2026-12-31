import AppKit

enum TerminalIMECommitPolicy {
    private static let returnKeyCodes: Set<UInt16> = [36, 76]
    private static let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]

    static func shouldForwardReturnAfterCommit(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        hadMarkedText: Bool,
        hasMarkedText: Bool
    ) -> Bool {
        hadMarkedText
            && !hasMarkedText
            && returnKeyCodes.contains(keyCode)
            && modifiers.intersection(disallowedModifiers).isEmpty
    }
}
