import Foundation
import os

/// Everything a developer-initiated classifier test needs. The screen tail is deliberately kept
/// out of logs and out of the returned message.
nonisolated struct TerminalPluginScreenDebugContext: Sendable {
    let plugin: TerminalPlugin
    let provider: TerminalPluginScreenProvider
    let kind: TerminalAgentKind
    let screen: String
    let tab: TerminalPluginTabContext
    let nodePath: String
    let sandboxContext: TerminalPluginSandbox.Context
}

nonisolated enum TerminalPluginScreenLog {
    private static let logger = Logger(subsystem: "im.some.museterm", category: "AgentScreenPlugins")

    /// Only metadata: plugin id, Agent kind, result enum, elapsed time, error category.
    static func summary(pluginID: String, kind: String, result: String,
                        elapsedMilliseconds: Int, errorCategory: String? = nil) -> String {
        "plugin=\(pluginID) kind=\(kind) result=\(result) ms=\(elapsedMilliseconds) error=\(errorCategory ?? "-")"
    }

    static func record(pluginID: String, kind: String, result: String,
                       elapsedMilliseconds: Int, errorCategory: String? = nil) {
        let message = summary(pluginID: pluginID, kind: kind, result: result,
                              elapsedMilliseconds: elapsedMilliseconds,
                              errorCategory: errorCategory)
        logger.info("\(message, privacy: .public)")
    }
}

/// Runs one plugin classifier against one screen snapshot for diagnostics. This bypasses the
/// production throttle and never writes into the Agent snapshot.
nonisolated enum TerminalPluginScreenDebug {
    struct Outcome: Sendable {
        let ok: Bool
        let message: String
        let logSummary: String
    }

    typealias Runner = @Sendable (TerminalPluginRunner.Call, URL,
                                  TerminalPluginSandbox.Context?) throws -> TerminalPluginResult

    static func run(_ context: TerminalPluginScreenDebugContext,
                    runner: Runner = { call, node, sandbox in
                        try TerminalPluginRunner.run(call, nodeExecutable: node, sandbox: true,
                                                     sandboxContext: sandbox)
                    }) -> Outcome {
        let started = ProcessInfo.processInfo.systemUptime
        func elapsed() -> Int {
            max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1_000).rounded()))
        }
        do {
            guard !context.nodePath.isEmpty else {
                return failure(context: context, elapsed: elapsed(), category: "node")
            }
            let result = try runner(
                .screen(plugin: context.plugin, provider: context.provider, kind: context.kind,
                        screen: context.screen, tab: context.tab),
                URL(fileURLWithPath: context.nodePath),
                context.sandboxContext
            )
            guard case let .screen(detection) = result else {
                return failure(context: context, elapsed: elapsed(), category: "invalid_response")
            }
            let milliseconds = elapsed()
            let payload: [String: Any] = [
                "plugin": context.plugin.id,
                "provider": context.provider.id,
                "kind": context.kind.rawValue,
                "activity": detection.activity.rawValue,
                "blockReason": detection.blockReason?.rawValue ?? NSNull(),
                "confidence": "low",
                "reason": detection.reason.rawValue,
                "elapsedMilliseconds": milliseconds,
            ]
            let json = (try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            let summary = TerminalPluginScreenLog.summary(
                pluginID: context.plugin.id, kind: context.kind.rawValue,
                result: resultName(detection), elapsedMilliseconds: milliseconds
            )
            TerminalPluginScreenLog.record(
                pluginID: context.plugin.id, kind: context.kind.rawValue,
                result: resultName(detection), elapsedMilliseconds: milliseconds
            )
            return Outcome(ok: true, message: json, logSummary: summary)
        } catch {
            return failure(context: context, elapsed: elapsed(), category: errorCategory(error))
        }
    }

    private static func failure(context: TerminalPluginScreenDebugContext,
                                elapsed: Int, category: String) -> Outcome {
        let summary = TerminalPluginScreenLog.summary(
            pluginID: context.plugin.id, kind: context.kind.rawValue,
            result: "failed", elapsedMilliseconds: elapsed, errorCategory: category
        )
        TerminalPluginScreenLog.record(
            pluginID: context.plugin.id, kind: context.kind.rawValue,
            result: "failed", elapsedMilliseconds: elapsed, errorCategory: category
        )
        return Outcome(ok: false, message: "plugin_screen_test_failed: \(category)", logSummary: summary)
    }

    private static func resultName(_ detection: TerminalAgentScreenDetection) -> String {
        if let blockReason = detection.blockReason {
            return "\(detection.activity.rawValue)/\(blockReason.rawValue)"
        }
        return detection.activity.rawValue
    }

    private static func errorCategory(_ error: Error) -> String {
        guard let error = error as? TerminalPluginError else { return "error" }
        switch error {
        case .notInstalled: return "not_installed"
        case .disabled: return "disabled"
        case .missingExport: return "missing_export"
        case .missingPermission: return "permission"
        case .timedOut: return "timeout"
        case .failed: return "failed"
        case .invalidResponse: return "invalid_response"
        }
    }
}
