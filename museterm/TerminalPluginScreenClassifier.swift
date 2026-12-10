import Foundation

/// A plugin provider selected for one Agent kind. Selection is based on the manifest only; it
/// never starts a process.
nonisolated struct TerminalPluginScreenSelection: Equatable {
    let plugin: TerminalPlugin
    let provider: TerminalPluginScreenProvider
}

nonisolated enum TerminalPluginScreenRegistry {
    /// Enabled plugins that declared both `agent.screen.read` and at least one provider.
    static func eligiblePlugins(_ plugins: [TerminalPlugin]) -> [TerminalPlugin] {
        plugins.filter {
            $0.enabled && $0.permissions.contains("agent.screen.read") && !$0.screenProviders.isEmpty
        }
    }

    /// Picks the highest-priority provider that classifies this kind. Built-in rules have already
    /// returned unknown by the time this is called, so any declared provider is a fallback only.
    static func selection(for kind: TerminalAgentKind, plugins: [TerminalPlugin]) -> TerminalPluginScreenSelection? {
        eligiblePlugins(plugins)
            .flatMap { plugin in
                plugin.screenProviders
                    .filter { $0.kinds.contains(kind) }
                    .map { TerminalPluginScreenSelection(plugin: plugin, provider: $0) }
            }
            .sorted(by: precedes)
            .first
    }

    /// Maps a foreground executable to an existing kind through a plugin alias. Built-in names are
    /// validated against collisions, so this is only consulted when the built-in lookup returned nil.
    static func aliasKind(forExecutable executable: String, plugins: [TerminalPlugin]) -> TerminalAgentKind? {
        let name = URL(fileURLWithPath: executable).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !name.isEmpty else { return nil }
        return eligiblePlugins(plugins)
            .flatMap { plugin in
                plugin.screenProviders.compactMap { provider -> (TerminalPluginScreenSelection, TerminalAgentKind)? in
                    guard provider.executables.contains(name), let kind = provider.kinds.first else { return nil }
                    return (TerminalPluginScreenSelection(plugin: plugin, provider: provider), kind)
                }
            }
            .sorted { precedes($0.0, $1.0) }
            .first?.1
    }

    private static func precedes(_ lhs: TerminalPluginScreenSelection,
                                 _ rhs: TerminalPluginScreenSelection) -> Bool {
        if lhs.provider.priority != rhs.provider.priority {
            return lhs.provider.priority > rhs.provider.priority
        }
        if lhs.plugin.id != rhs.plugin.id { return lhs.plugin.id < rhs.plugin.id }
        return lhs.provider.id < rhs.provider.id
    }
}

/// The last classifier result for one tab screen. Reapplying it on each 1 Hz sample keeps the badge
/// stable and avoids starting a new plugin process while the evidence is still current.
nonisolated struct TerminalPluginScreenEvidence {
    static let lifetime: TimeInterval = 15

    let runID: UUID
    let kind: TerminalAgentKind
    let screen: String
    let detection: TerminalAgentScreenDetection
    let capturedAt: Date

    func matches(runID: UUID, kind: TerminalAgentKind, screen: String, now: Date) -> Bool {
        self.runID == runID
            && self.kind == kind
            && self.screen == screen
            && now.timeIntervalSince(capturedAt) < Self.lifetime
    }
}

/// Asynchronous, throttled screen classifier. It runs off the main thread, never overlaps
/// classifications, and backs off on plugin failures. A missing or broken plugin only means the
/// built-in result stands.
nonisolated final class TerminalPluginScreenClassifier: @unchecked Sendable {
    typealias Runner = @Sendable (TerminalPluginRunner.Call, URL, TerminalPluginSandbox.Context?) throws -> TerminalPluginResult

    static let shared = TerminalPluginScreenClassifier()
    static let defaultMinimumInterval: TimeInterval = 1.5
    static let defaultFailureBackoff: TimeInterval = 30

    private let lock = NSLock()
    private let workQueue = DispatchQueue(label: "com.museterm.plugin.screen", qos: .utility)
    private let minimumInterval: TimeInterval
    private let failureBackoff: TimeInterval
    private let now: @Sendable () -> TimeInterval
    private let nodePath: @Sendable () -> String
    private let runner: Runner
    private var inFlight = false
    private var lastAttemptByTab: [String: TimeInterval] = [:]
    private var backoffUntilByPlugin: [String: TimeInterval] = [:]

    init(minimumInterval: TimeInterval = TerminalPluginScreenClassifier.defaultMinimumInterval,
         failureBackoff: TimeInterval = TerminalPluginScreenClassifier.defaultFailureBackoff,
         now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         nodePath: @escaping @Sendable () -> String = {
             UserDefaults.standard.string(forKey: TerminalPluginSettings.nodePathKey) ?? ""
         },
         runner: @escaping Runner = { call, node, context in
             try TerminalPluginScreenSessionPool.shared.run(call, nodeExecutable: node,
                                                            sandboxContext: context)
         }) {
        self.minimumInterval = minimumInterval
        self.failureBackoff = failureBackoff
        self.now = now
        self.nodePath = nodePath
        self.runner = runner
    }

    /// Returns false when the request was dropped by the per-tab interval, the global single-flight
    /// gate, or a plugin failure backoff. The caller can rely on the next screen sample.
    @discardableResult
    func classify(selection: TerminalPluginScreenSelection,
                  kind: TerminalAgentKind,
                  screen: String,
                  tab: TerminalPluginTabContext,
                  tabKey: String,
                  sandboxContext: TerminalPluginSandbox.Context?,
                  completion: @escaping (TerminalAgentScreenDetection) -> Void) -> Bool {
        let time = now()
        lock.lock()
        lastAttemptByTab = lastAttemptByTab.filter { time - $0.value < 300 }
        let lastAttempt = lastAttemptByTab[tabKey] ?? -.infinity
        let backoffUntil = backoffUntilByPlugin[selection.plugin.id] ?? -.infinity
        guard !inFlight, time >= lastAttempt + minimumInterval, time >= backoffUntil else {
            lock.unlock()
            return false
        }
        inFlight = true
        lastAttemptByTab[tabKey] = time
        lock.unlock()

        let path = nodePath()
        workQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.inFlight = false
                self.lock.unlock()
            }
            do {
                guard !path.isEmpty else {
                    throw TerminalPluginError.failed(L10n.string("plugin.error.node"))
                }
                let result = try self.runner(
                    .screen(plugin: selection.plugin, provider: selection.provider,
                            kind: kind, screen: screen, tab: tab),
                    URL(fileURLWithPath: path),
                    sandboxContext
                )
                guard case let .screen(detection) = result else {
                    throw TerminalPluginError.invalidResponse(L10n.string("plugin.error.empty_response"))
                }
                DispatchQueue.main.async {
                    completion(detection)
                }
            } catch {
                self.lock.lock()
                self.backoffUntilByPlugin[selection.plugin.id] = self.now() + self.failureBackoff
                self.lock.unlock()
            }
        }
        return true
    }

    /// Test seam: clears throttle, in-flight, and backoff state.
    func reset() {
        lock.lock()
        inFlight = false
        lastAttemptByTab = [:]
        backoffUntilByPlugin = [:]
        lock.unlock()
    }
}
