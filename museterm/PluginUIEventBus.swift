import AppKit
import Combine
import Foundation
import SwiftUI

/// Extracts CSS-ready color tokens from MuseTerm's active `TerminalVisualSkin` so plugin WebViews
/// blend seamlessly into all 40 built-in and custom skins.
enum PluginSkinTokens {
    static func dictionary(for skin: TerminalVisualSkin) -> [String: Any] {
        let spec = skin.spec
        return [
            "id": skin.rawValue,
            "isDark": spec.isDark,
            "accent": hexString(spec.accent),
            "secondaryAccent": hexString(spec.secondaryAccent),
            "panelFill": rgbaString(spec.panelFill),
            "controlFill": rgbaString(spec.controlFill),
            "hoverFill": rgbaString(spec.hoverFill),
            "hairline": rgbaString(spec.hairline),
            "background": hexString(rgbInt: spec.backgroundHex),
            "foreground": hexString(rgbInt: spec.foregroundHex),
            "caret": hexString(rgbInt: spec.caretHex),
            "windowStop0": hexString(spec.windowStops.first ?? spec.panelFill),
            "windowStop1": hexString(spec.windowStops.last ?? spec.panelFill),
        ]
    }

    static func cssVariablesBlock(for skin: TerminalVisualSkin) -> String {
        let tokens = dictionary(for: skin)
        let isDark = (tokens["isDark"] as? Bool) ?? false
        return """
        :root {
          --mt-is-dark: \(isDark ? "1" : "0");
          --mt-accent: \(tokens["accent"] as? String ?? "#5A8F7B");
          --mt-accent-2: \(tokens["secondaryAccent"] as? String ?? "#E39B8B");
          --mt-panel: \(tokens["panelFill"] as? String ?? "rgba(255,252,245,0.95)");
          --mt-control: \(tokens["controlFill"] as? String ?? "rgba(0,0,0,0.06)");
          --mt-hover: \(tokens["hoverFill"] as? String ?? "rgba(0,0,0,0.10)");
          --mt-hairline: \(tokens["hairline"] as? String ?? "rgba(0,0,0,0.12)");
          --mt-bg: \(tokens["background"] as? String ?? "#FFF9EC");
          --mt-fg: \(tokens["foreground"] as? String ?? "#244C3C");
          --mt-caret: \(tokens["caret"] as? String ?? "#5A8F7B");
          --mt-window-0: \(tokens["windowStop0"] as? String ?? "#FFF9EC");
          --mt-window-1: \(tokens["windowStop1"] as? String ?? "#F4F2E3");
        }
        """
    }

    private static func hexString(rgbInt: Int) -> String {
        let r = (rgbInt >> 16) & 0xFF
        let g = (rgbInt >> 8) & 0xFF
        let b = rgbInt & 0xFF
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func hexString(_ color: Color) -> String {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.controlAccentColor.usingColorSpace(.sRGB)
        guard let c = nsColor else { return "#5A8F7B" }
        let r = Int(round(min(max(c.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(c.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(c.blueComponent, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func rgbaString(_ color: Color) -> String {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.windowBackgroundColor.usingColorSpace(.sRGB)
        guard let c = nsColor else { return "rgba(128,128,128,0.18)" }
        let r = Int(round(min(max(c.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(c.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(c.blueComponent, 0), 1) * 255))
        let a = String(format: "%.3f", min(max(c.alphaComponent, 0), 1))
        return "rgba(\(r),\(g),\(b),\(a))"
    }
}

/// Core-owned guide progress flags and quiet-mode enforcement for plugin UI surfaces.
/// Contains zero onboarding copy and zero pet art; only sanitized booleans & timestamps.
@MainActor
final class PluginGuidePreferences: ObservableObject {
    static let shared = PluginGuidePreferences()

    private enum Keys {
        static let hasShownFirstLaunchModal = "plugin.guide.hasShownFirstLaunchModal.v1"
        static let hasUsedAICommand = "plugin.guide.hasUsedAICommand"
        static let hasUsedPalette = "plugin.guide.hasUsedPalette"
        static let hasUsedSessionTunnel = "plugin.guide.hasUsedSessionTunnel"
        static let hasUsedFileTransfer = "plugin.guide.hasUsedFileTransfer"
        static let hasUsedRecording = "plugin.guide.hasUsedRecording"
        static let hasCustomizedSkin = "plugin.guide.hasCustomizedSkin"
        static let hasCelebratedAllTodos = "plugin.guide.hasCelebratedAllTodos"
        static let stageHidden = "plugin.stage.hidden"
        static let stageQuietUntil = "plugin.stage.quietUntil"
        static let stageActivePluginID = "plugin.stage.activePluginID"
        static let stageOriginX = "plugin.stage.originX"
        static let stageOriginY = "plugin.stage.originY"
    }

    private let defaults: UserDefaults

    @Published var stageHidden: Bool {
        didSet { defaults.set(stageHidden, forKey: Keys.stageHidden) }
    }

    @Published var stageQuietUntil: Date? {
        didSet {
            if let stageQuietUntil {
                defaults.set(stageQuietUntil.timeIntervalSince1970, forKey: Keys.stageQuietUntil)
            } else {
                defaults.removeObject(forKey: Keys.stageQuietUntil)
            }
        }
    }

    @Published var hasUsedAICommand: Bool {
        didSet { defaults.set(hasUsedAICommand, forKey: Keys.hasUsedAICommand) }
    }

    @Published var hasUsedPalette: Bool {
        didSet { defaults.set(hasUsedPalette, forKey: Keys.hasUsedPalette) }
    }

    @Published var hasUsedSessionTunnel: Bool {
        didSet { defaults.set(hasUsedSessionTunnel, forKey: Keys.hasUsedSessionTunnel) }
    }

    @Published var hasUsedFileTransfer: Bool {
        didSet { defaults.set(hasUsedFileTransfer, forKey: Keys.hasUsedFileTransfer) }
    }

    @Published var hasUsedRecording: Bool {
        didSet { defaults.set(hasUsedRecording, forKey: Keys.hasUsedRecording) }
    }

    @Published var hasCustomizedSkin: Bool {
        didSet { defaults.set(hasCustomizedSkin, forKey: Keys.hasCustomizedSkin) }
    }

    var hasCelebratedAllTodos: Bool {
        get { defaults.bool(forKey: Keys.hasCelebratedAllTodos) }
        set { defaults.set(newValue, forKey: Keys.hasCelebratedAllTodos) }
    }

    private(set) var didScheduleFirstLaunchModalThisRun = false

    var hasShownFirstLaunchModal: Bool {
        get { defaults.bool(forKey: Keys.hasShownFirstLaunchModal) }
        set {
            didScheduleFirstLaunchModalThisRun = newValue
            defaults.set(newValue, forKey: Keys.hasShownFirstLaunchModal)
        }
    }

    var activeStagePluginID: String? {
        get { defaults.string(forKey: Keys.stageActivePluginID) }
        set { defaults.set(newValue, forKey: Keys.stageActivePluginID) }
    }

    var savedStageOrigin: CGPoint? {
        get {
            guard defaults.object(forKey: Keys.stageOriginX) != nil,
                  defaults.object(forKey: Keys.stageOriginY) != nil else { return nil }
            return CGPoint(
                x: defaults.double(forKey: Keys.stageOriginX),
                y: defaults.double(forKey: Keys.stageOriginY)
            )
        }
        set {
            if let newValue {
                defaults.set(Double(newValue.x), forKey: Keys.stageOriginX)
                defaults.set(Double(newValue.y), forKey: Keys.stageOriginY)
            } else {
                defaults.removeObject(forKey: Keys.stageOriginX)
                defaults.removeObject(forKey: Keys.stageOriginY)
            }
        }
    }

    var isQuietActive: Bool {
        guard let until = stageQuietUntil else { return false }
        return until > Date()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.stageHidden = defaults.bool(forKey: Keys.stageHidden)
        let quietTs = defaults.double(forKey: Keys.stageQuietUntil)
        self.stageQuietUntil = quietTs > 0 ? Date(timeIntervalSince1970: quietTs) : nil
        self.hasUsedAICommand = defaults.bool(forKey: Keys.hasUsedAICommand)
        self.hasUsedPalette = defaults.bool(forKey: Keys.hasUsedPalette)
        self.hasUsedSessionTunnel = defaults.bool(forKey: Keys.hasUsedSessionTunnel)
        self.hasUsedFileTransfer = defaults.bool(forKey: Keys.hasUsedFileTransfer)
        self.hasUsedRecording = defaults.bool(forKey: Keys.hasUsedRecording)
        self.hasCustomizedSkin = defaults.bool(forKey: Keys.hasCustomizedSkin)
    }

    func setQuiet(minutes: Int) {
        if minutes <= 0 {
            stageQuietUntil = nil
        } else {
            stageQuietUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        }
        PluginUIEventBus.shared.emitQuietChanged(quietUntil: stageQuietUntil)
    }
}

/// Sanitized semantic event bus feeding active modal & desktop-stage WebView plugins.
/// Never carries secrets, PTY bytes, command text, or user credentials.
@MainActor
final class PluginUIEventBus {
    static let shared = PluginUIEventBus()

    struct Event {
        let name: String
        let payload: [String: Any]
    }

    private var subscribers: [UUID: (Event) -> Void] = [:]
    private var consecutiveFailuresByTab: [UUID: Int] = [:]
    private var lastActivityDate = Date()
    private var isCurrentlyIdle = false
    private var idleTimer: Timer?
    private let idleThresholdSeconds: TimeInterval = 180

    private init() {
        startIdleTimerIfNeeded()
    }

    @discardableResult
    func subscribe(_ handler: @escaping (Event) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    func emit(_ name: String, payload: [String: Any] = [:]) {
        let event = Event(name: name, payload: payload)
        for handler in subscribers.values {
            handler(event)
        }
    }

    func recordUserActivity() {
        lastActivityDate = Date()
        if isCurrentlyIdle {
            isCurrentlyIdle = false
            emit("app.idle_changed", payload: ["idle": false])
        }
    }

    func emitAIConfigured(provider: AIProviderKind) {
        recordUserActivity()
        emit("app.ai.configured", payload: [
            "provider": provider.rawValue,
            "providerName": provider.name,
        ])
    }

    func emitAICommandGenerated() {
        recordUserActivity()
        PluginGuidePreferences.shared.hasUsedAICommand = true
        emit("app.ai.command_generated", payload: [:])
    }

    func emitCommandPaletteOpened() {
        recordUserActivity()
        if !PluginGuidePreferences.shared.hasUsedPalette {
            PluginGuidePreferences.shared.hasUsedPalette = true
        }
        emit("app.palette.opened", payload: [:])
    }

    func emitSessionTunnelUsed() {
        recordUserActivity()
        PluginGuidePreferences.shared.hasUsedSessionTunnel = true
        emit("app.tunnel.used", payload: [:])
    }

    func emitFileTransferUsed() {
        recordUserActivity()
        PluginGuidePreferences.shared.hasUsedFileTransfer = true
        emit("app.file_transfer.used", payload: [:])
    }

    func emitRecordingUsed() {
        recordUserActivity()
        PluginGuidePreferences.shared.hasUsedRecording = true
        emit("app.recording.used", payload: [:])
    }

    func emitPluginsChanged() {
        let store = TerminalPluginStore.shared
        let enabledExtra = store.plugins.filter { $0.enabled && (!$0.isBundled || !$0.defaultEnabled) }.count
        emit("app.plugin.changed", payload: [
            "installedCount": store.plugins.count,
            "enabledCount": store.plugins.filter(\.enabled).count,
            "enabledExtraPluginCount": enabledExtra,
        ])
    }

    func emitSkinChanged(_ skin: TerminalVisualSkin) {
        PluginGuidePreferences.shared.hasCustomizedSkin = true
        emit("app.skin.changed", payload: [
            "skin": PluginSkinTokens.dictionary(for: skin),
        ])
    }

    func emitQuietChanged(quietUntil: Date?) {
        emit("app.quiet.changed", payload: [
            "quietUntil": quietUntil.map { Int($0.timeIntervalSince1970 * 1000) } ?? NSNull(),
            "isQuiet": PluginGuidePreferences.shared.isQuietActive,
        ])
    }

    func emitModalHandoff(remainingSteps: Int) {
        recordUserActivity()
        emit("app.modal.handoff", payload: [
            "remainingSteps": max(0, remainingSteps),
        ])
    }

    func emitCommandFinished(tabID: UUID, tabTitle: String, succeeded: Bool, durationSeconds: Double, exitCode: Int?) {
        recordUserActivity()
        if succeeded {
            consecutiveFailuresByTab[tabID] = 0
            if durationSeconds >= 18 {
                emit("terminal.command.long_succeeded", payload: [
                    "tabID": tabID.uuidString,
                    "tabTitle": TerminalSecretBoundary.redact(tabTitle),
                    "durationSeconds": Int(round(durationSeconds)),
                ])
            }
        } else {
            let count = (consecutiveFailuresByTab[tabID] ?? 0) + 1
            consecutiveFailuresByTab[tabID] = count
            emit("terminal.command.failed", payload: [
                "tabID": tabID.uuidString,
                "tabTitle": TerminalSecretBoundary.redact(tabTitle),
                "consecutiveFailures": count,
                "exitCode": exitCode ?? -1,
            ])
        }
    }

    func emitAgentAttention(tabID: UUID, tabTitle: String, agentName: String, kind: String, attentionID: UUID? = nil) {
        recordUserActivity()
        var payload: [String: Any] = [
            "tabID": tabID.uuidString,
            "tabTitle": TerminalSecretBoundary.redact(tabTitle),
            "agentName": agentName,
            "kind": kind,
        ]
        if let attentionID {
            payload["attentionID"] = attentionID.uuidString
        }
        emit("agent.attention_needed", payload: payload)
    }

    func emitAgentAttentionResolved(tabID: UUID, attentionID: UUID) {
        emit("agent.attention_resolved", payload: [
            "tabID": tabID.uuidString,
            "attentionID": attentionID.uuidString,
        ])
    }

    private func startIdleTimerIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let elapsed = Date().timeIntervalSince(self.lastActivityDate)
                if !self.isCurrentlyIdle && elapsed >= self.idleThresholdSeconds {
                    self.isCurrentlyIdle = true
                    self.emit("app.idle_changed", payload: ["idle": true])
                }
            }
        }
    }
}
