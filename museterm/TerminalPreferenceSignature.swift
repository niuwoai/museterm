import AppKit

struct TerminalPreferenceSignature: Equatable {
    let skin: TerminalVisualSkin
    /// `.custom` 本身只是一个稳定标记；实际配色变化也要触发终端重新安装颜色。
    let customSkin: CustomTerminalSkin?
    let fontFamily: String
    let fallbackFontFamilies: [String]
    let fontSize: Double
    let lineHeight: Double
    let glassEnabled: Bool
    let glassMaterial: GlassMaterial
    let glassOpacity: Double
    let windowOpacity: Double
    let terminalOpacity: Double
    let tintOpacity: Double
    let optionAsMeta: Bool
    let mouseReporting: Bool
    let scrollbackLines: Int
    let imageCacheMegabytes: Int
    let cursorShape: TerminalCursorShape
    let cursorBlink: Bool

    init(preferences: TerminalPreferences) {
        skin = preferences.skin
        customSkin = preferences.activeCustomSkin
        fontFamily = preferences.fontFamily
        fallbackFontFamilies = preferences.fallbackFontFamilies
        fontSize = preferences.fontSize
        lineHeight = preferences.lineHeight
        glassEnabled = preferences.glassEnabled
        glassMaterial = preferences.glassMaterial
        glassOpacity = preferences.glassOpacity
        windowOpacity = preferences.windowOpacity
        terminalOpacity = preferences.terminalOpacity
        tintOpacity = preferences.tintOpacity
        optionAsMeta = preferences.optionAsMeta
        mouseReporting = preferences.mouseReporting
        scrollbackLines = preferences.scrollbackLines
        imageCacheMegabytes = preferences.imageCacheMegabytes
        cursorShape = preferences.cursorShape
        cursorBlink = preferences.cursorBlink
    }
}
