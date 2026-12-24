import AppKit
import Combine
import Darwin
import Foundation

nonisolated struct TerminalToolPaths {
    static let supportDirectoryName = "MuseTerm/Tools"
    static let stateFileName = "state.json"
    static let requestDirectoryName = "requests"
    static let responseDirectoryName = "responses"

    static var isIsolatedTesting: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-ui-testing-agent-state")
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || Bundle.main.bundleIdentifier?.hasPrefix("im.some.museterm.goaltests") == true
        #else
        false
        #endif
    }

    static var rootDirectory: URL {
        #if DEBUG
        if isIsolatedTesting {
            let path = ProcessInfo.processInfo.environment["MUSETERM_AGENT_TEST_TOOL_ROOT"]
            return path.map { URL(fileURLWithPath: $0, isDirectory: true) }
                ?? FileManager.default.temporaryDirectory.appendingPathComponent("museterm-agent-ui-\(ProcessInfo.processInfo.processIdentifier)")
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return MuseTermLegacyCompatibility.directory("Tools", base: base)
    }

    static var stateFile: URL {
        rootDirectory.appendingPathComponent(stateFileName)
    }

    static var requestDirectory: URL {
        rootDirectory.appendingPathComponent(requestDirectoryName, isDirectory: true)
    }

    static var responseDirectory: URL {
        rootDirectory.appendingPathComponent(responseDirectoryName, isDirectory: true)
    }

    static func ensureDirectories() throws {
        let manager = FileManager.default
        try manager.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: requestDirectory, withIntermediateDirectories: true)
        try manager.createDirectory(at: responseDirectory, withIntermediateDirectories: true)
        for directory in [rootDirectory, requestDirectory, responseDirectory] {
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
    }
}

struct TerminalToolState: Codable {
    var projectLayout: TerminalProjectLayout? = nil
    var attentionItems: [TerminalAttentionItem]? = nil
    var capabilities: [String]? = nil
    var eventCursor: TerminalEventCursor? = nil
    var sessions: [TerminalRegisteredSessionSnapshot]? = nil
    let schemaVersion: Int
    let app: String
    let version: String
    let snapshotSequence: Int
    let updatedAt: Date
    let selectedTabID: String?
    let sessionTunnelPresets: [SessionTunnelPreset]
    let tabs: [TerminalToolTabSnapshot]

    init(
        schemaVersion: Int = 1,
        app: String,
        version: String,
        snapshotSequence: Int = 0,
        updatedAt: Date,
        selectedTabID: String?,
        sessionTunnelPresets: [SessionTunnelPreset] = [],
        tabs: [TerminalToolTabSnapshot]
    ) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.version = version
        self.snapshotSequence = snapshotSequence
        self.updatedAt = updatedAt
        self.selectedTabID = selectedTabID
        self.sessionTunnelPresets = sessionTunnelPresets
        self.tabs = tabs
    }
}

struct TerminalToolTabSnapshot: Codable, Equatable {
    var agent: TerminalAgentSnapshot? = nil
    var runtime: TerminalToolRuntimeSnapshot? = nil
    var aiControlled: Bool? = nil
    var aiLeaseID: String? = nil
    var aiLeaseExpiresAt: Date? = nil
    var aiRequiresTakeover: Bool? = nil
    var aiLastLeaseReleaseReason: String? = nil
    var aiHumanIntervened: Bool? = nil
    let id: String
    var shortID: String? = nil
    let index: Int
    let title: String
    let subtitle: String?
    let currentDirectory: String?
    let shellName: String?
    let sessionTunnelStatus: TerminalToolSessionTunnelSnapshot?
    let isSelected: Bool
    let state: String
    let columns: Int
    let rows: Int
    let screen: String
    let history: String
    let commandDiagnostics: TerminalToolCommandDiagnosticsSnapshot
    let commandBlocks: [TerminalToolCommandBlockSnapshot]
    let updatedAt: Date
}

struct TerminalToolRuntimeSnapshot: Codable, Equatable {
    let pid: Int32
    let generation: UUID
    let connected: Bool
    var errorCode: String? = nil
    var errorStage: String? = nil
    var attachOnly: Bool? = nil
    var eventCursor: TerminalEventCursor? = nil
    var outputRevision: Int? = nil
    var commands: [TerminalRuntimeCommandInfo]? = nil
    var pendingInputBytes: Int? = nil
}

struct TerminalToolSessionTunnelSnapshot: Codable, Equatable {
    let phase: String
    let name: String
    let localEndpoint: String
    let remoteEndpoint: String
    let targetHost: String
    let targetPort: Int
    let localPort: Int
    let startedAt: Date?
    let uploadedBytes: Int64
    let downloadedBytes: Int64
    let totalTransferredBytes: Int64
    let clientCount: Int
    let clients: [TerminalToolSessionTunnelClientSnapshot]
    let errorMessage: String?
    let occupiesTerminal: Bool

    init(status: SessionTunnelStatus) {
        phase = status.phase.rawValue
        name = status.configuration.displayName
        localEndpoint = status.configuration.localEndpoint
        remoteEndpoint = status.configuration.remoteEndpoint
        targetHost = status.configuration.targetHost
        targetPort = status.configuration.targetPort
        localPort = status.configuration.localPort
        startedAt = status.startedAt
        uploadedBytes = status.uploadedBytes
        downloadedBytes = status.downloadedBytes
        totalTransferredBytes = status.totalTransferredBytes
        clientCount = status.clients.count
        clients = status.clients.map(TerminalToolSessionTunnelClientSnapshot.init(client:))
        errorMessage = status.errorMessage
        occupiesTerminal = status.occupiesTerminal
    }
}

struct TerminalToolSessionTunnelClientSnapshot: Codable, Equatable {
    let id: UInt32
    let endpoint: String
    let connectedAt: Date
    let uploadedBytes: Int64
    let downloadedBytes: Int64

    nonisolated init(client: SessionTunnelClientSnapshot) {
        id = client.id
        endpoint = client.endpoint
        connectedAt = client.connectedAt
        uploadedBytes = client.uploadedBytes
        downloadedBytes = client.downloadedBytes
    }
}

struct TerminalToolCommandDiagnosticsSnapshot: Codable, Equatable {
    let schemaVersion: Int
    let failedCommandCount: Int
    let diagnosticPriorityScore: Int
    let diagnosticPriorityFactors: [String]
    let diagnosticSeverity: String
    let diagnosticCategory: String
    let diagnosticCategoryEvidence: String?
    let diagnosticCategoryConfidence: String
    let latestFailedCommandID: String?
    let latestFailedCommand: String?
    let latestFailedWorkingDirectory: String?
    let latestFailedExitCode: Int?
    let latestFailedDurationMilliseconds: Int?
    let latestFailedCommandLifecycleState: String?
    let latestFailedCommandRiskLevel: String?
    let latestFailedCommandRiskReasons: [String]
    let latestFailedCommandStartSource: String?
    let latestFailedCompletionSource: String?
    let latestFailedCommandBoundaryConfidence: String?
    let latestFailedCommandBoundaryReasons: [String]
    let recentFailureCommandID: String?
    let recentFailureWorkingDirectory: String?
    let recentFailureDiagnostic: String?
    let recentFailureFingerprint: String?
    let recentFailureOutputTailLineNumber: Int?
    let recentFailureOutputTailLineText: String?
    let repeatedFailureDiagnostic: TerminalToolRepeatedFailureSnapshot?
    let suggestedNextInspection: String?
    let suggestedNextCommand: String?
    let suggestedNextAction: TerminalToolDiagnosticActionSnapshot?

    init(schemaVersion: Int = 1, diagnostics: CommandBlockDiagnostics) {
        self.schemaVersion = schemaVersion
        failedCommandCount = diagnostics.failedCommandCount
        diagnosticPriorityScore = diagnostics.diagnosticPriorityScore
        diagnosticPriorityFactors = diagnostics.diagnosticPriorityFactors.map(\.rawValue)
        diagnosticSeverity = diagnostics.diagnosticSeverity.rawValue
        diagnosticCategory = diagnostics.diagnosticCategory.rawValue
        diagnosticCategoryEvidence = diagnostics.diagnosticCategoryEvidence
        diagnosticCategoryConfidence = diagnostics.diagnosticCategoryConfidence.rawValue
        latestFailedCommandID = diagnostics.latestFailedCommandID?.uuidString
        latestFailedCommand = diagnostics.latestFailedCommand
        latestFailedWorkingDirectory = diagnostics.latestFailedWorkingDirectory
        latestFailedExitCode = diagnostics.latestFailedExitCode.map(Int.init)
        latestFailedDurationMilliseconds = diagnostics.latestFailedDurationMilliseconds
        latestFailedCommandLifecycleState = diagnostics.latestFailedCommandLifecycleState?.contextLabel
        latestFailedCommandRiskLevel = diagnostics.latestFailedCommandRiskLevel?.contextLabel
        latestFailedCommandRiskReasons = diagnostics.latestFailedCommandRiskReasons.map(\.contextLabel)
        latestFailedCommandStartSource = diagnostics.latestFailedCommandStartSource?.contextLabel
        latestFailedCompletionSource = diagnostics.latestFailedCompletionSource?.contextLabel
        latestFailedCommandBoundaryConfidence = diagnostics.latestFailedCommandBoundaryConfidence?.contextLabel
        latestFailedCommandBoundaryReasons = diagnostics.latestFailedCommandBoundaryReasons.map(\.contextLabel)
        recentFailureCommandID = diagnostics.recentFailureCommandID?.uuidString
        recentFailureWorkingDirectory = diagnostics.recentFailureWorkingDirectory
        recentFailureDiagnostic = diagnostics.recentFailureDiagnostic
        recentFailureFingerprint = diagnostics.recentFailureFingerprint
        recentFailureOutputTailLineNumber = diagnostics.recentFailureOutputTailLineNumber
        recentFailureOutputTailLineText = diagnostics.recentFailureOutputTailLineText
        if let repeatedFailureDiagnostic = diagnostics.repeatedFailureDiagnostic {
            self.repeatedFailureDiagnostic = TerminalToolRepeatedFailureSnapshot(
                diagnostic: repeatedFailureDiagnostic.diagnostic,
                fingerprint: repeatedFailureDiagnostic.fingerprint,
                matchKind: repeatedFailureDiagnostic.matchKind.rawValue,
                commandIDs: repeatedFailureDiagnostic.commandIDs.map(\.uuidString),
                uniqueCommands: repeatedFailureDiagnostic.uniqueCommands,
                uniqueWorkingDirectories: repeatedFailureDiagnostic.uniqueWorkingDirectories,
                contextChanged: repeatedFailureDiagnostic.contextChanged,
                contextStability: repeatedFailureDiagnostic.contextStability.rawValue,
                contextChangeReasons: repeatedFailureDiagnostic.contextChangeReasons.map(\.rawValue),
                firstCommandID: repeatedFailureDiagnostic.firstCommandID.uuidString,
                latestCommandID: repeatedFailureDiagnostic.latestCommandID.uuidString,
                firstCommand: repeatedFailureDiagnostic.firstCommand,
                latestCommand: repeatedFailureDiagnostic.latestCommand,
                firstWorkingDirectory: repeatedFailureDiagnostic.firstWorkingDirectory,
                latestWorkingDirectory: repeatedFailureDiagnostic.latestWorkingDirectory,
                firstOutputTailLineNumber: repeatedFailureDiagnostic.firstOutputTailLineNumber,
                firstOutputTailLineText: repeatedFailureDiagnostic.firstOutputTailLineText,
                latestOutputTailLineNumber: repeatedFailureDiagnostic.latestOutputTailLineNumber,
                latestOutputTailLineText: repeatedFailureDiagnostic.latestOutputTailLineText,
                firstOccurredAt: repeatedFailureDiagnostic.firstOccurredAt,
                latestOccurredAt: repeatedFailureDiagnostic.latestOccurredAt,
                durationMilliseconds: repeatedFailureDiagnostic.durationMilliseconds,
                averageIntervalMilliseconds: repeatedFailureDiagnostic.averageIntervalMilliseconds,
                latestIntervalMilliseconds: repeatedFailureDiagnostic.latestIntervalMilliseconds,
                latestIntervalTrend: repeatedFailureDiagnostic.latestIntervalTrend.rawValue,
                cadence: repeatedFailureDiagnostic.cadence.rawValue,
                retryPauseRecommended: repeatedFailureDiagnostic.retryPauseRecommended,
                retryPauseSeverity: repeatedFailureDiagnostic.retryPauseSeverity.rawValue,
                retryPauseDecision: repeatedFailureDiagnostic.retryPauseDecision.rawValue,
                retryPauseDecisionConfidence: repeatedFailureDiagnostic.retryPauseDecisionConfidence.rawValue,
                retryPauseDecisionAnchorCommandID: repeatedFailureDiagnostic.retryPauseDecisionAnchorCommandID?.uuidString,
                retryPauseDecisionReasons: repeatedFailureDiagnostic.retryPauseDecisionReasons.map(\.rawValue),
                retryPauseDecisionRefreshTriggers: repeatedFailureDiagnostic.retryPauseDecisionRefreshTriggers.map(\.rawValue),
                retryPauseCooldownMilliseconds: repeatedFailureDiagnostic.retryPauseCooldownMilliseconds,
                retryPauseUntil: repeatedFailureDiagnostic.retryPauseUntil,
                retryPauseReasons: repeatedFailureDiagnostic.retryPauseReasons.map(\.rawValue),
                count: repeatedFailureDiagnostic.count
            )
        } else {
            self.repeatedFailureDiagnostic = nil
        }
        suggestedNextInspection = diagnostics.suggestedNextInspection
        suggestedNextCommand = diagnostics.suggestedNextCommand
        if let suggestedNextAction = diagnostics.suggestedNextAction {
            self.suggestedNextAction = TerminalToolDiagnosticActionSnapshot(action: suggestedNextAction)
        } else {
            self.suggestedNextAction = nil
        }
    }
}

struct TerminalToolDiagnosticActionSnapshot: Codable, Equatable {
    let id: String
    let sourceCategory: String
    let confidence: String
    let priorityScore: Int
    let priorityFactors: [String]
    let evidenceAnchors: [String]
    let actionScope: String
    let expectedResultKind: String
    let expectedResultFields: [String]
    let expectedResultSignals: [String]
    let resultParsingHints: [String]
    let resultInterpretationHints: [String]
    let resultDecisionHints: [String]
    let resultCaveats: [String]
    let sensitiveResultFields: [String]
    let resultRedactionHints: [String]
    let resultRefreshTriggers: [String]
    let resultPrivacyLevel: String
    let resultSharingPolicy: String
    let resultRetentionPolicy: String
    let title: String
    let rationale: String
    let command: String
    let expectedSignals: [String]
    let preflightChecks: [String]
    let automationGuardrails: [String]
    let userDecisionPoints: [String]
    let completionCriteria: [String]
    let fallbackNextSteps: [String]
    let safety: String
    let executionMode: String
    let executionTarget: String
    let resultValidityScope: String
    let resultFreshnessPolicy: String
    let resultReuseKeyFields: [String]
    let resultReusePolicy: String
    let resultReuseValidationChecks: [String]
    let retryCondition: String
    let confirmationReasons: [String]
    let requiresConfirmation: Bool

    init(action: CommandDiagnosticAction) {
        id = action.id.rawValue
        sourceCategory = action.sourceCategory.rawValue
        confidence = action.confidence.rawValue
        priorityScore = action.priorityScore
        priorityFactors = action.priorityFactors.map(\.rawValue)
        evidenceAnchors = action.evidenceAnchors.map(\.rawValue)
        actionScope = action.actionScope.rawValue
        expectedResultKind = action.expectedResultKind.rawValue
        expectedResultFields = action.expectedResultFields.map(\.rawValue)
        expectedResultSignals = action.expectedResultSignals.map(\.rawValue)
        resultParsingHints = action.resultParsingHints.map(\.rawValue)
        resultInterpretationHints = action.resultInterpretationHints.map(\.rawValue)
        resultDecisionHints = action.resultDecisionHints.map(\.rawValue)
        resultCaveats = action.resultCaveats.map(\.rawValue)
        sensitiveResultFields = action.sensitiveResultFields.map(\.rawValue)
        resultRedactionHints = action.resultRedactionHints.map(\.rawValue)
        resultRefreshTriggers = action.resultRefreshTriggers.map(\.rawValue)
        resultPrivacyLevel = action.resultPrivacyLevel.rawValue
        resultSharingPolicy = action.resultSharingPolicy.rawValue
        resultRetentionPolicy = action.resultRetentionPolicy.rawValue
        title = action.title
        rationale = action.rationale
        command = action.command
        expectedSignals = action.expectedSignals
        preflightChecks = action.preflightChecks
        automationGuardrails = action.automationGuardrails
        userDecisionPoints = action.userDecisionPoints
        completionCriteria = action.completionCriteria
        fallbackNextSteps = action.fallbackNextSteps
        safety = action.safety.rawValue
        executionMode = action.executionMode.rawValue
        executionTarget = action.executionTarget.rawValue
        resultValidityScope = action.resultValidityScope.rawValue
        resultFreshnessPolicy = action.resultFreshnessPolicy.rawValue
        resultReuseKeyFields = action.resultReuseKeyFields.map(\.rawValue)
        resultReusePolicy = action.resultReusePolicy.rawValue
        resultReuseValidationChecks = action.resultReuseValidationChecks.map(\.rawValue)
        retryCondition = action.retryCondition.rawValue
        confirmationReasons = action.confirmationReasons.map(\.rawValue)
        requiresConfirmation = action.requiresConfirmation
    }
}

struct TerminalToolRepeatedFailureSnapshot: Codable, Equatable {
    let diagnostic: String
    let fingerprint: String
    let matchKind: String
    let commandIDs: [String]
    let uniqueCommands: [String]
    let uniqueWorkingDirectories: [String]
    let contextChanged: Bool
    let contextStability: String
    let contextChangeReasons: [String]
    let firstCommandID: String
    let latestCommandID: String
    let firstCommand: String
    let latestCommand: String
    let firstWorkingDirectory: String?
    let latestWorkingDirectory: String?
    let firstOutputTailLineNumber: Int?
    let firstOutputTailLineText: String?
    let latestOutputTailLineNumber: Int?
    let latestOutputTailLineText: String?
    let firstOccurredAt: Date
    let latestOccurredAt: Date
    let durationMilliseconds: Int
    let averageIntervalMilliseconds: Int
    let latestIntervalMilliseconds: Int
    let latestIntervalTrend: String
    let cadence: String
    let retryPauseRecommended: Bool
    let retryPauseSeverity: String
    let retryPauseDecision: String
    let retryPauseDecisionConfidence: String
    let retryPauseDecisionAnchorCommandID: String?
    let retryPauseDecisionReasons: [String]
    let retryPauseDecisionRefreshTriggers: [String]
    let retryPauseCooldownMilliseconds: Int
    let retryPauseUntil: Date?
    let retryPauseReasons: [String]
    let count: Int
}

struct TerminalToolCommandBlockSnapshot: Codable, Equatable {
    let id: String
    let command: String
    let workingDirectory: String?
    let startedAt: Date
    let endedAt: Date?
    let exitCode: Int32?
    let commandLifecycleState: String
    let commandRiskLevel: String
    let commandRiskReasons: [String]
    let commandStartSource: String?
    let completionSource: String?
    let commandBoundaryConfidence: String
    let commandBoundaryReasons: [String]
    let durationMilliseconds: Int?
    let outputTail: String
    let outputCharacterCount: Int
    let outputSummary: TerminalOutputSummary?
    let isInteractive: Bool
}

struct TerminalToolSecretSummary: Codable, Equatable {
    let id: String
    let name: String
    let reference: String
    let source: String
    let valueType: String

    init(entry: MuseTermSecretEntry) {
        self.id = entry.id.uuidString.lowercased()
        self.name = entry.name
        self.reference = entry.reference
        self.source = entry.source.rawValue
        self.valueType = entry.valueType.rawValue
    }
}

struct TerminalToolRequest: Codable {
    var scopedTokenID: UUID? = nil
    var transport: MCPTransport? = nil
    var profileID: UUID? = nil
    var secretBindings: [String: String]? = nil
    var secretSlotEncodings: [String: String]? = nil
    var operationArguments: [String: TerminalSecretOperationValue]? = nil
    var captureRequest: TerminalSecretCaptureRequest? = nil
    var plugin: String? = nil
    var secretName: String? = nil
    var secretPurpose: String? = nil
    var secretQuery: String? = nil
    var secretCommand: String? = nil
    var secretExpiresAt: TimeInterval? = nil
    var expiresAt: TimeInterval? = nil
    var submit: Bool? = nil
    var idempotencyKey: String? = nil
    var previewRequest: TerminalPreviewRequest? = nil
    var projectRequest: TerminalProjectToolRequest? = nil
    var playbookRequest: MCPHTTPJSON? = nil
    var nativeAgentToken: String? = nil
    var noResponse: Bool? = nil
    var waitSpec: TerminalWaitSpec? = nil
    var waitID: String? = nil
    var attentionID: UUID? = nil
    var attentionVersion: Int? = nil
    var agentKind: TerminalAgentKind? = nil
    var agentReport: TerminalAgentReport? = nil
    var eventCursor: TerminalEventCursor? = nil
    var eventLimit: Int? = nil
    var controlID: String? = nil
    var leaseID: String? = nil
    let id: String
    let action: String
    let tab: String?
    var chars: Int? = nil
    let text: String?
    let key: String?
    let bytes: [UInt8]?
    let directory: String?
    let profile: String?
    let shortcut: String?
    let steps: [TerminalShortcutStep]?
    let replace: String?
    let requiresUserAuthentication: Bool?
    let allowsAutomationPlayback: Bool?
    let tunnelName: String?
    let targetHost: String?
    let targetPort: Int?
    let localPort: Int?
    let column: Int?
    let row: Int?
    let button: String?
    let clientID: String?
    let authToken: String?
}

struct TerminalToolShortcutSummary: Codable {
    let id: String
    let title: String
    let eventCount: Int
    let durationMilliseconds: Int
    let hasProtectedInput: Bool
    let requiresUserAuthentication: Bool
    let allowsAutomationPlayback: Bool
    let canPlay: Bool
    let createdAt: Date
    let updatedAt: Date

    init(shortcut: TerminalShortcut, canPlay: Bool) {
        self.id = shortcut.id.uuidString
        self.title = shortcut.title
        self.eventCount = shortcut.eventCount
        self.durationMilliseconds = shortcut.durationMilliseconds
        self.hasProtectedInput = shortcut.hasProtectedInput
        self.requiresUserAuthentication = shortcut.requiresUserAuthentication
        self.allowsAutomationPlayback = shortcut.allowsAutomationPlayback
        self.canPlay = canPlay
        self.createdAt = shortcut.createdAt
        self.updatedAt = shortcut.updatedAt
    }
}

struct TerminalToolResponse: Codable {
    var secretReference: String? = nil
    var secretName: String? = nil
    var secrets: [TerminalToolSecretSummary]? = nil
    var secretRedactedCommand: String? = nil
    var secretBindingsUsed: [String]? = nil
    var secretOperationStatus: String? = nil
    var secretOperationFields: [String: TerminalRuntimeProtectedValue]? = nil
    var projectResult: TerminalProjectToolResult? = nil
    var waitResult: TerminalWaitResult? = nil
    var attentionItems: [TerminalAttentionItem]? = nil
    var agentGrant: TerminalAgentGrant? = nil
    var agentReportRoot: String? = nil
    var agent: TerminalAgentSnapshot? = nil
    var eventBatch: TerminalEventBatch? = nil
    var aiControlled: Bool? = nil
    var aiLeaseID: String? = nil
    var aiLeaseExpiresAt: Date? = nil
    var aiLastLeaseReleaseReason: String? = nil
    var releaseReason: String? = nil
    var previousOwnerMatches: Bool? = nil
    var humanIntervened: Bool? = nil
    var canAutoReacquire: Bool? = nil
    var resumeDeniedReason: String? = nil
    var deduplicated: Bool? = nil
    var submitted: Bool? = nil
    let schemaVersion: Int
    let app: String
    let version: String
    let id: String
    let ok: Bool
    let snapshotSequence: Int
    let action: String?
    let tabID: String?
    let shortcuts: [TerminalToolShortcutSummary]?
    var tabs: [TerminalToolTabSnapshot]? = nil
    let sessionTunnel: TerminalToolSessionTunnelSnapshot?
    let sessionTunnels: [TerminalToolSessionTunnelSnapshot]?
    let message: String?
    let error: String?

    init(
        schemaVersion: Int = 1,
        app: String = "MuseTerm",
        version: String = AppVersion.value,
        id: String,
        ok: Bool,
        snapshotSequence: Int,
        action: String? = nil,
        tabID: String? = nil,
        shortcuts: [TerminalToolShortcutSummary]? = nil,
        sessionTunnel: TerminalToolSessionTunnelSnapshot? = nil,
        sessionTunnels: [TerminalToolSessionTunnelSnapshot]? = nil,
        message: String?,
        error: String?
    ) {
        self.schemaVersion = schemaVersion
        self.app = app
        self.version = version
        self.id = id
        self.ok = ok
        self.snapshotSequence = snapshotSequence
        self.action = action
        self.tabID = tabID
        self.shortcuts = shortcuts
        self.sessionTunnel = sessionTunnel
        self.sessionTunnels = sessionTunnels
        self.message = message
        self.error = error
    }
}

enum TerminalToolMouseButton: String {
    case left, middle, right

    var swiftTermButton: Int {
        switch self {
        case .left: 0
        case .middle: 1
        case .right: 2
        }
    }
}

enum TerminalToolInput {
    static func bytes(text: String?, key: String?, rawBytes: [UInt8]?, submit: Bool = false) -> [UInt8]? {
        if let rawBytes, !rawBytes.isEmpty {
            return rawBytes
        }

        if let key, !key.isEmpty {
            return bytes(forKey: key)
        }

        guard let text else { return nil }
        var bytes = Array(text.utf8)
        if submit {
            // Normalize a single trailing line ending to CR (0x0D) so submit: true
            // executes once atomically even if the caller included a trailing \n or \r\n,
            // while preserving internal newlines (e.g. heredocs) intact.
            if bytes.count >= 2 && bytes[bytes.count - 2] == 0x0D && bytes[bytes.count - 1] == 0x0A {
                bytes.removeLast()
            } else if bytes.last == 0x0A {
                bytes[bytes.count - 1] = 0x0D
            } else if bytes.last != 0x0D {
                bytes.append(0x0D)
            }
        }
        return bytes.isEmpty ? nil : bytes
    }

    static func bytes(forKey key: String) -> [UInt8]? {
        let normalized = key
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")

        switch normalized {
        case "enter", "return":
            return [0x0D]
        case "linefeed", "newline", "lf":
            return [0x0A]
        case "tab":
            return [0x09]
        case "escape", "esc":
            return [0x1B]
        case "backspace", "delete":
            return [0x7F]
        case "ctrl-c", "control-c", "ctl-c", "c-c":
            return [0x03]
        case "ctrl-d", "control-d", "ctl-d", "c-d":
            return [0x04]
        case "ctrl-z", "control-z", "ctl-z", "c-z":
            return [0x1A]
        case "ctrl-l", "control-l", "ctl-l", "c-l":
            return [0x0C]
        case "up":
            return Array("\u{1B}[A".utf8)
        case "down":
            return Array("\u{1B}[B".utf8)
        case "right":
            return Array("\u{1B}[C".utf8)
        case "left":
            return Array("\u{1B}[D".utf8)
        default:
            return nil
        }
    }
}

/// Bounded TTL idempotency tracker for MCP terminal input calls.
/// Coalesces concurrent in-flight retries and replays cached success for
/// completed retries with the same (owner, tab, key, payload) without writing
/// duplicate bytes or Enter to the PTY.
final class TerminalToolInputIdempotencyStore {
    struct Key: Hashable {
        let owner: String
        let tabID: String
        let key: String
    }

    struct Fingerprint: Equatable {
        let actionGroup: String
        let bytes: [UInt8]
    }

    enum BeginOutcome {
        case execute
        case duplicateInFlight
        case duplicateCompleted
        case conflict
    }

    private struct Waiter {
        let isDuplicate: Bool
        let callback: (Result<Void, Error>, Bool) -> Void
    }

    private enum Entry {
        case inFlight(fingerprint: Fingerprint, waiters: [Waiter])
        case completed(fingerprint: Fingerprint, recordedAt: Date)
    }

    static let defaultTTL: TimeInterval = 300
    static let maximumKeyBytes = 128

    private let ttl: TimeInterval
    private let maximumCompletedEntries: Int
    private var entries: [Key: Entry] = [:]
    private var completionOrder: [Key] = []

    init(ttl: TimeInterval = defaultTTL, maximumCompletedEntries: Int = 256) {
        self.ttl = ttl
        self.maximumCompletedEntries = maximumCompletedEntries
    }

    static func normalizedKey(_ raw: String?) throws -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.count <= maximumKeyBytes,
              trimmed.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }) else {
            throw TerminalAIControlError.invalidIdempotencyKey
        }
        return trimmed
    }

    static func actionGroup(for action: String) -> String {
        switch action {
        case "input", "send_text": return "input"
        default: return action
        }
    }

    func begin(
        key: Key,
        fingerprint: Fingerprint,
        now: Date = Date(),
        onSettled: @escaping (Result<Void, Error>, Bool) -> Void
    ) -> BeginOutcome {
        prune(now: now)
        if let existing = entries[key] {
            switch existing {
            case .inFlight(let existingFingerprint, var waiters):
                guard existingFingerprint == fingerprint else { return .conflict }
                waiters.append(Waiter(isDuplicate: true, callback: onSettled))
                entries[key] = .inFlight(fingerprint: existingFingerprint, waiters: waiters)
                return .duplicateInFlight
            case .completed(let existingFingerprint, _):
                guard existingFingerprint == fingerprint else { return .conflict }
                return .duplicateCompleted
            }
        }
        entries[key] = .inFlight(
            fingerprint: fingerprint,
            waiters: [Waiter(isDuplicate: false, callback: onSettled)]
        )
        return .execute
    }

    func finish(key: Key, result: Result<Void, Error>, now: Date = Date()) {
        guard case .inFlight(let fingerprint, let waiters) = entries[key] else { return }
        switch result {
        case .success:
            entries[key] = .completed(fingerprint: fingerprint, recordedAt: now)
            completionOrder.removeAll { $0 == key }
            completionOrder.append(key)
            prune(now: now)
        case .failure:
            entries.removeValue(forKey: key)
        }
        for waiter in waiters {
            waiter.callback(result, waiter.isDuplicate)
        }
    }

    private func prune(now: Date) {
        let cutoff = now.addingTimeInterval(-ttl)
        completionOrder.removeAll { key in
            guard case .completed(_, let recordedAt) = entries[key] else { return true }
            if recordedAt < cutoff {
                entries.removeValue(forKey: key)
                return true
            }
            return false
        }
        while completionOrder.count > maximumCompletedEntries {
            let oldest = completionOrder.removeFirst()
            if case .completed = entries[oldest] {
                entries.removeValue(forKey: oldest)
            }
        }
    }
}

@MainActor
final class TerminalToolBridge {
    static let shared = TerminalToolBridge()
    let playbookInbox = PlaybookDraftInbox()
    private let location: TerminalToolLocation

    private static let requestPollingInterval: TimeInterval = 0.35
    private static let minimumStateWriteInterval: TimeInterval = 2
    private static let realtimeStateWriteInterval: TimeInterval = 0.35
    private static let mobileRealtimeWindowDuration: TimeInterval = 60

    var isMobileAccessRequested: () -> Bool = { MobileLANGatewayManager.shared.accessRequested }

    private weak var workspace: TerminalWorkspace?
    private var timer: Timer?
    private var workspaceCancellables: Set<AnyCancellable> = []
    private var bridgeActivity: NSObjectProtocol?
    private var requestDirectoryWatcher: DispatchSourceFileSystemObject?
    private let requestWatchQueue = DispatchQueue(
        label: "im.some.museterm.toolbridge.request-watch",
        qos: .userInitiated
    )
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let maxHistoryCharacters = 240_000
    private var snapshotSequence = 0
    private var lastPersistedSignature: Int?
    private var lastPersistedSequence = 0
    private var lastWrittenStructuralSignature: Int?
    private var lastResponsePrune = Date.distantPast
    private var lastRuntimeWrite = Date.distantPast
    private var pendingSecretGeneration: (requestFile: URL, task: Task<Void, Never>)?
    private var pendingSecretInteraction: (requestFile: URL, task: Task<Void, Never>)?
    var secretVaultOverride: MuseTermSecretVault?
    var requestSecretPromptOverride: ((String, String?, [MuseTermSecretEntry]) async -> MuseTermSecretRequestChoice)?
    var approveSecretRunPromptOverride: ((MuseTermSecretRunApprovalRequest) async -> Bool)?
    var approveSecretRunWithDecisionOverride: ((MuseTermSecretRunApprovalRequest) async -> MuseTermSecretRunApprovalDecision)?
    private let inputIdempotency = TerminalToolInputIdempotencyStore()
    // 状态发布同时做脏检查与合并：内容没变时跳过；持续输出时最多每 2 秒生成一次
    // “快照 + JSON + 写盘”。请求仍可强制立即刷新，文件 IO 继续放在后台队列。
    private var stateWriteThrottle = TerminalToolStateWriteThrottle(
        minimumInterval: minimumStateWriteInterval
    )
    private var mobileActivityWindow = TerminalToolRealtimeActivityWindow(
        activeDuration: mobileRealtimeWindowDuration
    )
    private let stateWriteQueue = DispatchQueue(
        label: "im.some.museterm.toolbridge.state-write",
        qos: .utility
    )

    init(rootDirectory: URL? = nil) {
        location = TerminalToolLocation(root: rootDirectory ?? TerminalToolPaths.rootDirectory)
        principalStore = MCPPrincipalStore(directory: location.root)
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
    }

    private let principalStore: MCPPrincipalStore
    var rootDirectory: URL { location.root }
    var principalRegistry: MCPPrincipalStore { principalStore }

    /// The presented identity for this request. A token record claiming the
    /// client ID but presenting a stale/revoked secret is rejected rather than
    /// silently downgraded to legacy pairing.
    private func principal(for request: TerminalToolRequest) -> MCPPrincipal? {
        MCPPrincipal.resolve(clientID: request.clientID, scopedTokenID: request.scopedTokenID,
                             token: request.authToken, transport: request.transport ?? .stdio, store: principalStore)
    }

    /// A token principal carries its own credential and policy; legacy callers
    /// continue to satisfy the existing keychain pairing check.
    private func requestAuthorized(_ request: TerminalToolRequest) -> Bool {
        guard let identity = principal(for: request) else { return false }
        return !identity.denies(action: request.action)
    }

    private func runtimeTransport(_ request: TerminalToolRequest) -> TerminalRuntimeExecutionTransport {
        (request.transport ?? .stdio) == .http ? .http : .stdio
    }

    /// A request is scoped when the App authenticated a bearer token, whether
    /// through the HTTP pipeline (token ID only) or a stdio environment bearer.
    private func isScoped(_ request: TerminalToolRequest) -> Bool {
        if request.scopedTokenID != nil { return true }
        guard request.authToken != nil else { return false }
        if case .token = principal(for: request) { return true }
        return false
    }

    /// Scoped tokens only reach a runtime-backed tab whose authoritative context
    /// currently permits this identity. A local non-runtime tab has no proven
    /// context and is denied rather than treated as safe.
    private func scopedTargetAllowed(_ tab: TerminalSession, _ request: TerminalToolRequest) -> Bool {
        guard isScoped(request) else { return true }
        guard let identity = principal(for: request), case .token = identity,
              let info = tab.runtimeInfo, info.running, let safety = info.executionSafety else { return false }
        return identity.allowsExecution(in: safety, generation: info.generation)
    }

    private func scopedOwner(_ request: TerminalToolRequest) -> (String?, TerminalRuntimeExecutionIdentity?) {
        guard let identity = principal(for: request), case .token(let record) = identity else {
            return (request.controlID, nil)
        }
        do {
            let runtime = try identity.runtimeExecutionIdentity(connectionID: record.id)
            return (runtime?.owner ?? request.controlID, runtime)
        } catch { return (request.controlID, nil) }
    }

    private func policyDenial(for request: TerminalToolRequest) -> TerminalToolResponse? {
        guard let tokenID = request.scopedTokenID ?? {
            guard let identity = principal(for: request), case .token(let record) = identity else { return nil }
            return record.id
        }() else { return nil }
        // Scoped execution is opt-in per route. Do not expose legacy routes until
        // they enforce the new resource and in-flight authorization boundaries.
        if request.action == "list_shortcuts", request.clientID == nil,
           let identity = principal(for: request), !identity.denies(action: request.action) {
            do { try principalStore.recordUse(id: tokenID) }
            catch { NSLog("MuseTerm MCP token usage metadata could not be saved") }
            return nil
        }
        if request.clientID == nil, let identity = principal(for: request),
           ["list_tabs", "read_screen", "read_history", "read_commands", "play_shortcut",
            "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab", "send_text", "send_key",
            "input", "get_agent_state", "bind_agent", "report_agent_state",
            "secret_list", "secret_request", "secret_run_in_tab",
            "secret_use", "secret_capture_kubernetes", PlaybookDraftTool.action].contains(request.action),
           !identity.denies(action: request.action) {
            do { try principalStore.recordUse(id: tokenID) }
            catch { NSLog("MuseTerm MCP token usage metadata could not be saved") }
            return nil
        }
        TerminalToolAccess.recordAuthorization(clientID: tokenID.uuidString, action: "mcp.scoped_request", allowed: false)
        return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
            action: request.action, tabID: nil, message: nil,
            error: TerminalToolError.accessDenied.localizedDescription)
    }

    /// Filtering happens at execution, not only in tools/list.
    private func permittedShortcuts(for request: TerminalToolRequest, workspace: TerminalWorkspace) -> [TerminalShortcut] {
        guard isScoped(request) else { return workspace.shortcuts }
        guard let identity = principal(for: request), case .token = identity else { return [] }
        return workspace.shortcuts.filter { identity.allows(recording: $0.id, access: .discover) }
    }

    func attach(workspace: TerminalWorkspace) {
        self.workspace = workspace
        lastWrittenStructuralSignature = nil
        observeWorkspace(workspace)
        start()
        pushLiveTabsNow()
    }

    /// Builds a diagnostic classifier test for the selected (or explicitly addressed) local tab.
    /// The caller runs `TerminalPluginScreenDebug.run` off the main thread.
    func pluginScreenDebugContext(pluginID: String,
                                  tabSelector: String?) -> TerminalPluginScreenDebugContext? {
        guard let workspace,
              let session = try? workspace.toolTab(matching: tabSelector),
              case .localShell = session.launchConfiguration else { return nil }
        guard let plugin = TerminalPluginStore.shared.plugins.first(where: {
            $0.id == pluginID && $0.enabled && $0.permissions.contains("agent.screen.read")
        }) else { return nil }
        session.controller.sampleAgentForeground(force: true)
        let kind = session.controller.agentForegroundKind ?? session.agentStatus?.kind
        guard let kind,
              let selection = TerminalPluginScreenRegistry.selection(for: kind, plugins: [plugin]) else {
            return nil
        }
        let screen = session.controller.pluginScreenTailForDebug()
        guard !screen.isEmpty else { return nil }
        return TerminalPluginScreenDebugContext(
            plugin: plugin,
            provider: selection.provider,
            kind: kind,
            screen: screen,
            tab: TerminalPluginTabContext(
                id: session.id.uuidString,
                targetKind: "local",
                environment: "local",
                targetName: "",
                user: nil,
                host: nil,
                workingDirectory: nil,
                shell: nil
            ),
            nodePath: UserDefaults.standard.string(forKey: TerminalPluginSettings.nodePathKey) ?? "",
            sandboxContext: TerminalPluginSandbox.context()
        )
    }

    func pushLiveTabsNow() {
        guard let workspace else { return }
        let selectedID = workspace.selectedTab?.id
        let pushed = workspace.tabs.map { tab in
            MobileLANPushedTab(
                id: tab.id.uuidString,
                title: tab.tabTitle,
                state: tab.toolStateText,
                isSelected: tab.id == selectedID,
                agentKind: tab.agentStatus?.kind.rawValue,
                agentActivity: tab.agentStatus?.activity.rawValue
            )
        }
        MobileLANGatewayManager.shared.pushLiveTabs(pushed)
    }

    func attachIfDifferent(workspace: TerminalWorkspace) {
        guard self.workspace !== workspace else { return }
        attach(workspace: workspace)
    }

    private func observeWorkspace(_ workspace: TerminalWorkspace) {
        workspaceCancellables.removeAll()
        workspace.$tabs
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.writeStateIfNeeded(force: true)
            }
            .store(in: &workspaceCancellables)
        workspace.$selectedID
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.writeStateIfNeeded(force: true)
            }
            .store(in: &workspaceCancellables)
    }

    func start() {
        do {
            try location.prepare()
            writeRuntimeMetadataIfNeeded(force: true, synchronous: true)
            writeStateIfNeeded(force: true)
        } catch {
            NSLog("MuseTerm tool bridge failed to prepare directories: \(error.localizedDescription)")
        }

        if bridgeActivity == nil {
            bridgeActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "MuseTerm MCP tool bridge request processing"
            )
        }
        startRequestDirectoryWatcherIfNeeded()
        guard timer == nil else { return }
        let timer = Timer(
            timeInterval: Self.requestPollingInterval,
            repeats: true
        ) { [weak self] _ in
            guard let bridge = self else { return }
            Task { @MainActor in
                bridge.tick()
            }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        workspaceCancellables.removeAll()
        requestDirectoryWatcher?.cancel()
        requestDirectoryWatcher = nil
        if let bridgeActivity {
            ProcessInfo.processInfo.endActivity(bridgeActivity)
            self.bridgeActivity = nil
        }
        mobileActivityWindow.reset()
        pendingSecretGeneration?.task.cancel()
    }

    private func startRequestDirectoryWatcherIfNeeded() {
        guard requestDirectoryWatcher == nil else { return }
        let fd = Darwin.open(location.requestDirectory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename],
            queue: requestWatchQueue
        )
        source.setEventHandler { [weak self] in
            guard let bridge = self else { return }
            Task { @MainActor in
                let handled = bridge.processRequests()
                bridge.flushWaitResponses()
                if handled > 0 {
                    bridge.writeStateIfNeeded(force: true)
                }
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        requestDirectoryWatcher = source
        source.resume()
    }

    private func writeRuntimeMetadataIfNeeded(force: Bool = false, synchronous: Bool = false) {
        guard let registry = workspace?.sessionRegistry,
              force || Date().timeIntervalSince(lastRuntimeWrite) >= 1 else { return }
        lastRuntimeWrite = Date()
        let metadata = TerminalToolRuntime(appEpoch: registry.events.appEpoch,
            pid: ProcessInfo.processInfo.processIdentifier, version: AppVersion.value, cursor: registry.events.cursor,
            backend: backendEventSource(registry))
        do {
            let data = try encoder.encode(metadata)
            let url = location.runtimeFile
            let persist = {
                do { try TerminalToolPrivateWriter.write(data, to: url) }
                catch { NSLog("MuseTerm could not write runtime metadata") }
            }
            if synchronous {
                stateWriteQueue.sync(execute: persist)
            } else {
                stateWriteQueue.async(execute: persist)
            }
        } catch { NSLog("MuseTerm could not encode runtime metadata") }
    }

    private func tick() {
        writeRuntimeMetadataIfNeeded()
        if Date().timeIntervalSince(lastResponsePrune) >= 30 {
            lastResponsePrune = Date()
            do { try TerminalToolResponseRetention.prune(directory: location.responseDirectory) }
            catch { NSLog("MuseTerm could not prune expired tool responses") }
        }
        if let registry = workspace?.sessionRegistry {
            registry.setAgentMonitoringEnabled(workspace?.preferences?.agentMonitoringEnabled ?? true)
            registry.refreshAgents()
            if registry.agentMonitoringEnabled {
                for session in registry.sessions.values { session.sampleAgentIfControllerExists() }
            }
            registry.waits.expire()
        }
        let handledRequestCount = processRequests()
        flushWaitResponses()
        writeStateIfNeeded(force: handledRequestCount > 0)
    }

    private func backendEventSource(_ registry: TerminalSessionRegistry) -> TerminalToolBackendRuntime? {
        let sources = registry.sessions.values.filter { $0.runtimeInfo != nil }
            .compactMap { $0.controller.runtimeHandle?.backendEventSource }
        guard let first = sources.first,
              sources.allSatisfy({ $0.root == first.root && $0.cursor.appEpoch == first.cursor.appEpoch }) else { return nil }
        return first
    }

    private func writeStateIfNeeded(force: Bool, synchronous: Bool = false) {
        guard let workspace else { return }
        let structuralSignature = structuralStateSignature(workspace: workspace)
        let structuralChanged = structuralSignature != lastWrittenStructuralSignature
        let signature = stateSignature(workspace: workspace)
        let effectiveInterval = currentMinimumStateWriteInterval(workspace: workspace)
        guard stateWriteThrottle.shouldWrite(
            signature: signature,
            force: force || structuralChanged,
            now: Date(),
            minimumIntervalOverride: effectiveInterval
        ) else { return }
        lastWrittenStructuralSignature = structuralSignature
        if structuralChanged || force {
            pushLiveTabsNow()
        }
        writeState(synchronous: synchronous)
    }

    // 仅在存在活跃 AI 接管租约，或移动端开关开启且近期（60s 热窗口）收到过已授权移动端请求时，
    // 才把正文写盘节流从 2 秒降到 0.35 秒；日常仅开启移动端开关但无手机操作时维持低频省电。
    func currentMinimumStateWriteInterval(
        workspace: TerminalWorkspace,
        now: Date = Date()
    ) -> TimeInterval {
        if workspace.tabs.contains(where: { $0.aiLease != nil }) {
            return Self.realtimeStateWriteInterval
        }
        guard isMobileAccessRequested() else {
            mobileActivityWindow.reset()
            return Self.minimumStateWriteInterval
        }
        if mobileActivityWindow.isActive(at: now) {
            return Self.realtimeStateWriteInterval
        }
        return Self.minimumStateWriteInterval
    }

    private func isMobileControlClient(_ clientID: String?) -> Bool {
        clientID?.trimmingCharacters(in: .whitespacesAndNewlines) == TerminalToolAccess.mobileControlClientID
    }

    private func recordMobileActivityIfApplicable(for request: TerminalToolRequest, at now: Date = Date()) {
        guard isMobileControlClient(request.clientID) else { return }
        mobileActivityWindow.recordActivity(at: now)
    }

    private func boundedHistoryLimit(_ requested: Int?) -> Int {
        guard let requested, requested > 0 else { return maxHistoryCharacters }
        return min(requested, maxHistoryCharacters)
    }

    // 标签集合、焦点、Agent 状态或接管租约发生结构变化时绕过内容节流立即落盘。
    private func structuralStateSignature(workspace: TerminalWorkspace) -> Int {
        var hasher = Hasher()
        hasher.combine(workspace.selectedTab?.id)
        hasher.combine(workspace.projectLayoutRevision)
        hasher.combine(workspace.tabs.count)
        for tab in workspace.tabs {
            hasher.combine(tab.id)
            hasher.combine(tab.aiLease != nil)
            hasher.combine(tab.agentStatus?.activity.rawValue)
            hasher.combine(tab.agentStatus?.kind.rawValue)
        }
        return hasher.finalize()
    }

    // 轻量内容签名：只 hash 元数据与 contentRevision，不触碰历史 buffer。
    // 标题/目录/命令块变化都伴随终端输出，已被 contentRevision 覆盖，
    // 单独并入是为了保险与可读性。
    private func stateSignature(workspace: TerminalWorkspace) -> Int {
        var hasher = Hasher()
        hasher.combine(workspace.selectedTab?.id)
        hasher.combine(workspace.projectLayoutRevision)
        hasher.combine(workspace.sessionTunnelPresets)
        hasher.combine(workspace.sessionRegistry.events.sequence)
        for session in workspace.sessionRegistry.sessions.values.sorted(by: { $0.sequence < $1.sequence }) {
            // Hash semantic Agent evidence (matching TerminalAgentSnapshot.sameEvidence)
            // rather than heartbeat-only updatedAt/expiresAt timestamps, so idle polling
            // does not force continuous full state.json rewrites.
            if let agent = session.agentStatus {
                hasher.combine(true)
                hasher.combine(agent.instanceID)
                hasher.combine(agent.runID)
                hasher.combine(agent.kind)
                hasher.combine(agent.activity)
                hasher.combine(agent.blockReason)
                hasher.combine(agent.lastResult)
                hasher.combine(agent.source)
                hasher.combine(agent.confidence)
                hasher.combine(agent.reason)
                hasher.combine(agent.context?.sessionID)
                hasher.combine(agent.context?.taskID)
                hasher.combine(agent.context?.gateID)
                hasher.combine(agent.context?.title)
            } else {
                hasher.combine(false)
            }
        }
        for tab in workspace.tabs {
            hasher.combine(tab.id)
            tab.expireAIControlIfNeeded()
            hasher.combine(tab.aiLease?.expiresAt)
            hasher.combine(tab.aiRequiresTakeover)
            hasher.combine(tab.lastAILeaseReleaseReason)
            hasher.combine(tab.runtimeInfo?.generation)
            hasher.combine(tab.runtimeInfo?.pendingInputBytes)
            hasher.combine(tab.controller.runtimeHandle?.connected)
            hasher.combine(tab.controller.runtimeHandle?.lastError?.diagnosticCode)
            hasher.combine(tab.controller.runtimeHandle?.lastErrorStage)
            hasher.combine(tab.controller.contentRevision)
            hasher.combine(tab.tabTitle)
            hasher.combine(tab.toolStateText)
            hasher.combine(tab.commandBlocks.count)
            hasher.combine(tab.sessionTunnelStatus)
            hasher.combine(tab.controller.terminalColumns)
            hasher.combine(tab.controller.terminalRows)
        }
        return hasher.finalize()
    }

    @discardableResult
    private func writeState(synchronous: Bool = false) -> Bool {
        guard let workspace else { return false }
        snapshotSequence += 1
        let sequence = snapshotSequence
        var state = TerminalToolState(
            app: "MuseTerm",
            version: AppVersion.value,
            snapshotSequence: sequence,
            updatedAt: Date(),
            selectedTabID: workspace.selectedTab?.id.uuidString,
            sessionTunnelPresets: workspace.sessionTunnelPresets,
            // 常态 state.json 不再内联每个标签 240 KB 历史；历史正文改为通过 read_history 请求按需单标签拉取。
            tabs: workspace.toolSnapshots(maxHistoryCharacters: 0)
        )
        state.eventCursor = workspace.sessionRegistry.events.cursor
        state.sessions = workspace.sessionRegistry.snapshots
        state.attentionItems = workspace.sessionRegistry.attention.activeItems
        state.projectLayout = workspace.projectLayout
        state.capabilities = [
            "agent-state-v1",
            "session-events-v1",
            "attention-v1",
            "wait-v1",
            "on-demand-history-v1",
            "lease-resume-v1",
            "secret-collaboration-v1"
        ]
        // Building the first snapshot materializes the history cache and advances
        // contentRevision; record what was actually published, not the earlier signature.
        let publishedSignature = stateSignature(workspace: workspace)
        let data: Data
        do {
            // JSON 编码依赖默认 MainActor 隔离下生成的 Codable conformance；先在主线程完成，
            // 后台队列负责脱敏与写盘。最终 prettyPrinted / sortedKeys 由 redactJSON 统一生成，
            // 避免主线程做一次无用的美化排序后立刻被 JSONSerialization 重解析。
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            data = try encoder.encode(state)
        } catch {
            NSLog("MuseTerm tool bridge failed to encode state: \(error.localizedDescription)")
            return false
        }
        let destination = location.stateFile
        let persist = { () -> Bool in
            do {
                // `screen`, `history`, and `outputTail` are already redacted (and cached) before
                // snapshot encoding; skip re-scanning them here while keeping full defense-in-depth
                // redaction across all other JSON fields.
                let safe = try TerminalSecretBoundary.redactJSON(
                    data,
                    prettyPrinted: true,
                    skipKeys: ["screen", "history", "outputTail"]
                )
                try TerminalToolPrivateWriter.write(safe, to: destination)
                return true
            } catch {
                NSLog("MuseTerm tool bridge failed to write state: \(error.localizedDescription)")
                return false
            }
        }
        if synchronous {
            let persisted = stateWriteQueue.sync(execute: persist)
            if persisted { markPersisted(signature: publishedSignature, sequence: sequence) }
            return persisted
        }
        stateWriteQueue.async { [weak self] in
            guard persist() else { return }
            Task { @MainActor [weak self] in
                self?.markPersisted(signature: publishedSignature, sequence: sequence)
            }
        }
        return true
    }

    private func markPersisted(signature: Int, sequence: Int) {
        // A queued completion may arrive after a newer synchronous write.
        guard sequence >= lastPersistedSequence else { return }
        lastPersistedSignature = signature
        lastPersistedSequence = sequence
    }

    /// A refresh with unchanged state only needs a new file timestamp. Wait for any
    /// pending write first so the response never precedes its published snapshot.
    private func refreshStateSynchronously() {
        guard let workspace else { return }
        let signature = stateSignature(workspace: workspace)
        if lastPersistedSignature == signature,
           lastPersistedSequence == snapshotSequence,
           lastWrittenStructuralSignature == structuralStateSignature(workspace: workspace) {
            let stateFile = location.stateFile
            let refreshed = stateWriteQueue.sync { () -> Bool in
                // A replaced, widened or symlinked file must go back through the private writer.
                guard Self.isPrivateRegularFile(stateFile) else { return false }
                do {
                    try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: stateFile.path)
                    return true
                } catch {
                    NSLog("MuseTerm tool bridge could not refresh state timestamp: \(error.localizedDescription)")
                    return false
                }
            }
            if refreshed { return }
        }
        writeStateIfNeeded(force: true, synchronous: true)
    }

    private nonisolated static func isPrivateRegularFile(_ url: URL) -> Bool {
        // lstat deliberately does not follow links: a symlink is not a publishable state file.
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG
            && (info.st_mode & 0o777) == 0o600
            && info.st_uid == getuid()
    }

    @discardableResult
    private func processRequests() -> Int {
        let manager = FileManager.default
        guard
            let rawFiles = try? manager.contentsOfDirectory(
                at: location.requestDirectory,
                includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey]
            )
        else { return 0 }
        let files = rawFiles.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]))
                .flatMap { $0.creationDate ?? $0.contentModificationDate } ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey]))
                .flatMap { $0.creationDate ?? $0.contentModificationDate } ?? .distantPast
            if lDate != rDate { return lDate < rDate }
            return lhs.lastPathComponent < rhs.lastPathComponent
        }

        if let pending = pendingSecretGeneration, !manager.fileExists(atPath: pending.requestFile.path) {
            pending.task.cancel()
        }
        if let pending = pendingSecretInteraction, !manager.fileExists(atPath: pending.requestFile.path) {
            pending.task.cancel()
        }
        var handledCount = 0
        let nowTimestamp = Date().timeIntervalSince1970
        for file in files where file.pathExtension == "json" {
            if file == pendingSecretGeneration?.requestFile || file == pendingSecretInteraction?.requestFile { continue }
            var response: TerminalToolResponse?
            var suppressResponse = false
            do {
                let data = try Data(contentsOf: file)
                let request = try decoder.decode(TerminalToolRequest.self, from: data)
                suppressResponse = request.noResponse == true && ["cancel_wait", "cancel_all_waits"].contains(request.action)
                let isSecretPlaceholderInput = ["input", "send_text"].contains(request.action)
                    && (request.text.map(TerminalSecretPlaceholder.containsPlaceholder) == true)
                if let expiresAt = request.expiresAt, !["secret_generate", "secret_request", "secret_run_in_tab"].contains(request.action), !isSecretPlaceholderInput, nowTimestamp > expiresAt {
                    response = TerminalToolResponse(
                        id: request.id,
                        ok: false,
                        snapshotSequence: snapshotSequence,
                        action: request.action,
                        tabID: request.tab,
                        message: nil,
                        error: L10n.string("tools.error.request_expired")
                    )
                    suppressResponse = false
                } else if let policy = policyDenial(for: request) {
                    response = policy
                    suppressResponse = false
                } else if !TerminalToolAccess.allowsAction(clientID: request.clientID, action: request.action) {
                    TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: false)
                    response = TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                        action: request.action, tabID: nil, message: nil, error: TerminalToolError.accessDenied.localizedDescription)
                    suppressResponse = false
                } else if try TerminalSecretBoundary.rejectsRequestJSON(data, bytes: request.bytes) {
                    response = TerminalToolResponse(id: file.deletingPathExtension().lastPathComponent, ok: false,
                        snapshotSequence: snapshotSequence, message: nil, error: TerminalSecretBoundary.rejectionGuidance)
                } else if request.action == "plugin_screen_test" {
                    if let rejection = startPluginScreenTest(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_list" {
                    if let rejection = startSecretList(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_request" {
                    if let rejection = startSecretRequest(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_run_in_tab" {
                    if let rejection = startSecretRunInTab(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if isSecretPlaceholderInput {
                    if let rejection = startSecretPlaceholderSendText(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_generate" {
                    if let rejection = startSecretGeneration(request, file: file, data: data) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_use" {
                    if let rejection = startSecretUse(request, file: file) { response = rejection }
                    else { handledCount += 1; continue }
                } else if request.action == "secret_capture_kubernetes" {
                    response = handleSecretCapture(request)
                } else if handleRuntimeAgentRequest(request) || handleRuntimeControlRequest(request) || handleRuntimeInputRequest(request) {
                    response = nil
                } else if let waiting = try handleWaitRequest(request) {
                    response = waiting
                } else if request.action != "wait_session" {
                    response = perform(request: request)
                }
                if response?.ok == true {
                    recordMobileActivityIfApplicable(for: request)
                }
            } catch {
                response = TerminalToolResponse(
                    id: file.deletingPathExtension().lastPathComponent,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    message: nil,
                    error: (error as? TerminalWaitError)?.rawValue ?? error.localizedDescription
                )
            }

            if let response, !suppressResponse { write(response: response) }
            try? manager.removeItem(at: file)
            // These actions either publish their own synchronous state or are pure reads.
            if response?.action != "refresh_state"
                && response?.action != "create_mobile_tab"
                && response?.action != "read_history" {
                handledCount += 1
            }
        }
        return handledCount
    }

    /// Starts an asynchronous diagnostic classifier run. The request file is retired immediately;
    /// only this method's background task writes the response.
    private func startPluginScreenTest(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        func rejection(_ code: String) -> TerminalToolResponse {
            TerminalToolResponse(
                id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, tabID: request.tab, message: nil, error: code
            )
        }
        guard requestAuthorized(request), !isScoped(request),
              request.clientID == TerminalToolAccess.builtInClientID,
              let pluginID = request.plugin?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pluginID.isEmpty else {
            TerminalToolAccess.recordAuthorization(
                clientID: request.clientID, action: request.action, allowed: false
            )
            return rejection("plugin_screen_test_denied")
        }
        guard let context = pluginScreenDebugContext(pluginID: pluginID, tabSelector: request.tab) else {
            TerminalToolAccess.recordAuthorization(
                clientID: request.clientID, action: request.action, allowed: true
            )
            return rejection("plugin_screen_test_unavailable")
        }
        TerminalToolAccess.recordAuthorization(
            clientID: request.clientID, action: request.action, allowed: true
        )
        do { try FileManager.default.removeItem(at: file) }
        catch { /* A cancelled CLI job may already have removed it. */ }
        let requestID = request.id
        let action = request.action
        let tabID = context.tab.id
        let sequence = snapshotSequence
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = TerminalPluginScreenDebug.run(context)
            DispatchQueue.main.async {
                guard let self else { return }
                self.write(response: TerminalToolResponse(
                    id: requestID, ok: outcome.ok, snapshotSequence: sequence,
                    action: action, tabID: tabID,
                    message: outcome.message, error: outcome.ok ? nil : outcome.message
                ))
            }
        }
        return nil
    }

    private func startSecretGeneration(_ request: TerminalToolRequest, file: URL, data: Data) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        func result(reference: String? = nil, error: String? = nil) -> TerminalToolResponse {
            var response = TerminalToolResponse(id: fileID, ok: reference != nil, snapshotSequence: snapshotSequence,
                action: "secret_generate", message: nil, error: error)
            response.secretReference = reference
            return response
        }
        let allowedFields: Set<String> = ["id", "action", "secretName", "secretExpiresAt", "clientID", "controlID", "authToken"]
        guard request.id == fileID, UUID(uuidString: fileID) != nil,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              Set(object.keys).isSubset(of: allowedFields),
              let name = request.secretName.flatMap({ try? MuseTermSecretFormat.name($0) }),
              let expiresAt = request.secretExpiresAt else { return result(error: "invalid_secret_request") }
        let remaining = expiresAt - Date().timeIntervalSince1970
        guard remaining > 0, remaining <= Self.maximumSecretRequestLifetime else { return result(error: "secret_request_expired") }
        let deadline = ContinuousClock.now + .seconds(remaining)
        func authorized() -> Bool {
            workspace?.preferences?.toolBridgeWritesEnabled == true
                && requestAuthorized(request)
        }
        let allowed = authorized()
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        guard allowed else { return result(error: "secret_access_denied") }
        guard pendingSecretGeneration == nil else { return result(error: "secret_request_busy") }

        let task = Task { @MainActor in
            defer { pendingSecretGeneration = nil }
            let reply: TerminalToolResponse
            do {
                let entry = try await MuseTermSecretVault.shared.create(name: name,
                    reason: L10n.format("secrets.auth.tool_generate", name),
                    requestProof: .init(file: file, deadline: deadline)) {
                    ContinuousClock.now < deadline && FileManager.default.fileExists(atPath: file.path) && authorized()
                }
                NotificationCenter.default.post(name: .museTermSecretVaultDidChange, object: nil)
                reply = result(reference: entry.reference)
            } catch let error as MuseTermSecretError {
                reply = result(error: error.toolCode)
            } catch is CancellationError {
                reply = result(error: "secret_request_cancelled")
            } catch {
                reply = result(error: "secret_generation_failed")
            }
            // A cancelled CLI job unlinks its request; do not publish a stale reply.
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            do { try FileManager.default.removeItem(at: file) }
            catch {
                NSLog("MuseTerm could not retire a secret generation request")
                return
            }
            write(response: reply)
        }
        pendingSecretGeneration = (file, task)
        return nil
    }

    private static let maximumSecretRequestLifetime: TimeInterval = 40
    private static let maximumSecretInteractionLifetime: TimeInterval = 150

    private var activeSecretVault: MuseTermSecretVault {
        secretVaultOverride ?? MuseTermSecretVault.shared
    }

    private func isMobileControlClient(_ request: TerminalToolRequest) -> Bool {
        request.clientID?.trimmingCharacters(in: .whitespacesAndNewlines) == TerminalToolAccess.mobileControlClientID
    }

    private func startSecretList(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        func result(secrets: [TerminalToolSecretSummary]? = nil, error: String? = nil) -> TerminalToolResponse {
            var response = TerminalToolResponse(
                id: fileID,
                ok: secrets != nil && error == nil,
                snapshotSequence: snapshotSequence,
                action: "secret_list",
                message: nil,
                error: error
            )
            response.secrets = secrets
            return response
        }
        guard !isMobileControlClient(request), requestAuthorized(request) else {
            TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: false)
            return result(error: "secret_access_denied")
        }
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: true)
        let query = request.secretQuery?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let vault = activeSecretVault
        try? FileManager.default.removeItem(at: file)
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                var entries = try await vault.list()
                if let query, !query.isEmpty {
                    entries = entries.filter { $0.name.lowercased().contains(query) }
                }
                let summaries = entries.map(TerminalToolSecretSummary.init(entry:))
                self.write(response: result(secrets: summaries))
            } catch {
                self.write(response: result(error: "secret_vault_unavailable"))
            }
        }
        return nil
    }

    private func startSecretRequest(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        func result(reference: String? = nil, name: String? = nil, status: String? = nil, error: String? = nil) -> TerminalToolResponse {
            var response = TerminalToolResponse(
                id: fileID,
                ok: reference != nil && error == nil,
                snapshotSequence: snapshotSequence,
                action: "secret_request",
                message: status,
                error: error
            )
            response.secretReference = reference
            response.secretName = name
            response.secretOperationStatus = status
            return response
        }
        guard request.id == fileID, UUID(uuidString: fileID) != nil,
              let suggestedName = request.secretName.flatMap({ try? MuseTermSecretFormat.name($0) }),
              let expiresAt = request.secretExpiresAt else {
            return result(error: "invalid_secret_request")
        }
        let purpose = request.secretPurpose?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let purpose, purpose.count > TerminalSecretTabCommandSpec.maxPurposeLength || purpose.rangeOfCharacter(from: .controlCharacters) != nil {
            return result(error: "invalid_secret_request")
        }
        let remaining = expiresAt - Date().timeIntervalSince1970
        guard remaining > 0, remaining <= Self.maximumSecretInteractionLifetime else {
            return result(error: "secret_request_expired")
        }
        let deadline = ContinuousClock.now + .seconds(remaining)
        func authorized() -> Bool {
            !isMobileControlClient(request)
                && workspace?.preferences?.toolBridgeWritesEnabled == true
                && requestAuthorized(request)
        }
        let allowed = authorized()
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        guard allowed else { return result(error: "secret_access_denied") }
        guard pendingSecretInteraction == nil, pendingSecretGeneration == nil else {
            return result(error: "secret_request_busy")
        }

        let vault = activeSecretVault
        let prompt = requestSecretPromptOverride ?? MuseTermSecretPrompts.requestSecret
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.pendingSecretInteraction = nil }
            let reply: TerminalToolResponse
            do {
                let existing = try await vault.list()
                let choice = await prompt(suggestedName, purpose, existing)
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw MuseTermSecretError.expired }
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                guard authorized() else { throw MuseTermSecretError.denied }
                switch choice {
                case .cancelled:
                    reply = result(error: TerminalSecretTabError.cancelled.rawValue)
                case .existing(let entry):
                    self.auditSecretOperation([
                        "action": "secret_request",
                        "status": "selected",
                        "secretID": entry.id.uuidString.lowercased()
                    ])
                    reply = result(reference: entry.reference, name: entry.name, status: "selected")
                case .enterNew(let chosenName, let enteredValue):
                    let saved = try await vault.create(
                        name: chosenName,
                        importedValue: enteredValue,
                        reason: L10n.format("secrets.auth.tool_request_create", chosenName),
                        requestProof: .init(file: file, deadline: deadline)
                    ) {
                        ContinuousClock.now < deadline && FileManager.default.fileExists(atPath: file.path) && authorized()
                    }
                    TerminalSecretBoundary.registerDynamicSecret(enteredValue)
                    self.auditSecretOperation([
                        "action": "secret_request",
                        "status": "created",
                        "secretID": saved.id.uuidString.lowercased()
                    ])
                    reply = result(reference: saved.reference, name: saved.name, status: "created")
                case .generateNew(let chosenName):
                    let saved = try await vault.create(
                        name: chosenName,
                        importedValue: nil,
                        reason: L10n.format("secrets.auth.tool_generate", chosenName),
                        requestProof: .init(file: file, deadline: deadline)
                    ) {
                        ContinuousClock.now < deadline && FileManager.default.fileExists(atPath: file.path) && authorized()
                    }
                    self.auditSecretOperation([
                        "action": "secret_request",
                        "status": "created",
                        "secretID": saved.id.uuidString.lowercased()
                    ])
                    reply = result(reference: saved.reference, name: saved.name, status: "created")
                }
            } catch let error as MuseTermSecretError {
                reply = result(error: error.toolCode)
            } catch is CancellationError {
                reply = result(error: TerminalSecretTabError.cancelled.rawValue)
            } catch {
                reply = result(error: "secret_request_failed")
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            try? FileManager.default.removeItem(at: file)
            self.write(response: reply)
        }
        pendingSecretInteraction = (file, task)
        return nil
    }

    private func startSecretRunInTab(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        func result(
            tabID: String? = request.tab,
            status: String? = nil,
            submitted: Bool? = nil,
            redactedCommand: String? = nil,
            bindingsUsed: [String]? = nil,
            error: String? = nil
        ) -> TerminalToolResponse {
            var response = TerminalToolResponse(
                id: fileID,
                ok: error == nil && status == "sent",
                snapshotSequence: snapshotSequence,
                action: "secret_run_in_tab",
                tabID: tabID,
                message: status,
                error: error
            )
            response.submitted = submitted
            response.secretOperationStatus = status
            response.secretRedactedCommand = redactedCommand
            response.secretBindingsUsed = bindingsUsed
            return response
        }
        guard request.id == fileID, UUID(uuidString: fileID) != nil,
              let workspace,
              let rawTab = request.tab?.trimmingCharacters(in: .whitespacesAndNewlines),
              let tabUUID = UUID(uuidString: rawTab),
              let tab = workspace.sessionRegistry.sessions[tabUUID],
              let command = request.secretCommand,
              let rawBindings = request.secretBindings,
              let expiresAt = request.secretExpiresAt else {
            return result(error: TerminalSecretTabError.invalidCommand.rawValue)
        }
        let remaining = expiresAt - Date().timeIntervalSince1970
        guard remaining > 0, remaining <= Self.maximumSecretInteractionLifetime else {
            return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.expired.rawValue)
        }
        let deadline = ContinuousClock.now + .seconds(remaining)
        let (ownerValue, _) = scopedOwner(request)
        func authorized() -> Bool {
            !isMobileControlClient(request)
                && workspace.preferences?.toolBridgeWritesEnabled == true
                && requestAuthorized(request)
                && scopedTargetAllowed(tab, request)
        }
        let allowed = authorized()
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        guard allowed else { return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.denied.rawValue) }
        guard pendingSecretInteraction == nil, pendingSecretGeneration == nil else {
            return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.busy.rawValue)
        }
        do {
            try tab.authorizeAIInput(owner: ownerValue)
        } catch {
            var reply = result(tabID: tab.id.uuidString, error: error.localizedDescription)
            populateControlMetadata(on: &reply, tab: tab, owner: ownerValue, failure: error)
            return reply
        }
        let spec: TerminalSecretTabCommandSpec
        do {
            spec = try TerminalSecretTabCommandSpec(
                command: command,
                rawBindings: rawBindings,
                rawEncodings: request.secretSlotEncodings,
                submit: request.submit ?? true,
                purpose: request.secretPurpose
            )
        } catch let error as TerminalSecretTabError {
            return result(
                tabID: tab.id.uuidString,
                error: error == .plaintextRejected ? TerminalSecretBoundary.rejectionGuidance : error.rawValue
            )
        } catch {
            return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.invalidCommand.rawValue)
        }

        let vault = activeSecretVault
        let approvePrompt = approveSecretRunPromptOverride ?? MuseTermSecretPrompts.approveSecretRun
        let task = Task { @MainActor [weak self, weak tab] in
            guard let self else { return }
            defer { self.pendingSecretInteraction = nil }
            let reply: TerminalToolResponse
            do {
                guard let tab else { throw TerminalSecretTabError.tabUnavailable }
                let entries = try await vault.list()
                var resolvedEntries: [String: MuseTermSecretEntry] = [:]
                var previewBindings: [MuseTermSecretRunPreviewBinding] = []
                for binding in spec.bindings {
                    guard let entry = entries.first(where: { $0.id == binding.secretID }) else {
                        throw TerminalSecretTabError.secretNotFound
                    }
                    guard entry.valueType == .text else {
                        throw TerminalSecretTabError.secretProtectedInput
                    }
                    resolvedEntries[binding.slot] = entry
                    previewBindings.append(MuseTermSecretRunPreviewBinding(
                        slot: binding.slot,
                        secretName: entry.name,
                        reference: entry.reference,
                        encoding: binding.encoding
                    ))
                }
                let approvalRequest = MuseTermSecretRunApprovalRequest(
                    tabTitle: tab.tabTitle,
                    command: spec.command,
                    purpose: spec.purpose,
                    bindings: previewBindings,
                    riskWarnings: spec.riskWarnings
                )
                let approved = await approvePrompt(approvalRequest)
                try Task.checkCancellation()
                guard ContinuousClock.now < deadline else { throw TerminalSecretTabError.expired }
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                guard approved else { throw TerminalSecretTabError.cancelled }
                guard authorized() else { throw TerminalSecretTabError.denied }
                try tab.authorizeAIInput(owner: ownerValue)

                var secretsBySlot: [String: String] = [:]
                var secretNamesBySlot: [String: String] = [:]
                for binding in spec.bindings {
                    guard let entry = resolvedEntries[binding.slot] else {
                        throw TerminalSecretTabError.secretNotFound
                    }
                    let value = try await vault.read(
                        entry,
                        reason: L10n.format("secrets.auth.tool_run_in_tab", entry.name, tab.tabTitle)
                    )
                    try Task.checkCancellation()
                    secretsBySlot[binding.slot] = value
                    secretNamesBySlot[binding.slot] = entry.name
                }

                guard ContinuousClock.now < deadline else { throw TerminalSecretTabError.expired }
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                guard authorized() else { throw TerminalSecretTabError.denied }
                try tab.authorizeAIInput(owner: ownerValue)

                let expansion = try spec.expand(
                    secretsBySlot: secretsBySlot,
                    secretNamesBySlot: secretNamesBySlot
                )
                // Register all raw & encoded secret values for dynamic redaction AND terminal
                // screen display masking BEFORE the first byte ever touches the PTY.
                for secretValue in expansion.valuesToRedact {
                    TerminalSecretBoundary.registerDynamicSecret(secretValue)
                }
                var displayRules: [TerminalSecretDisplayRule] = []
                for binding in spec.bindings {
                    if let rawSecret = secretsBySlot[binding.slot],
                       let secretName = secretNamesBySlot[binding.slot] {
                        let label = TerminalSecretPlaceholder.displayLabel(forSecretName: secretName)
                        displayRules.append(TerminalSecretDisplayRule(secret: rawSecret, placeholderLabel: label))
                        let encoded = binding.encoding.encode(rawSecret)
                        if encoded != rawSecret {
                            displayRules.append(TerminalSecretDisplayRule(secret: encoded, placeholderLabel: label))
                        }
                    }
                }
                tab.controller.registerDisplaySecretMasks(displayRules)

                let sendTimeout: TimeInterval = 15.0
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    tab.controller.sendApprovedSecretInput(
                        bytes: expansion.expandedBytes,
                        redactedBytes: expansion.redactedBytes,
                        owner: ownerValue,
                        inputTimeout: sendTimeout
                    ) { sendResult in
                        continuation.resume(with: sendResult)
                    }
                }
                self.auditSecretOperation([
                    "action": "secret_run_in_tab",
                    "tab": tab.id.uuidString,
                    "status": "sent",
                    "bindings": spec.bindings.map(\.secretID.uuidString).sorted().joined(separator: ",")
                ])
                reply = result(
                    tabID: tab.id.uuidString,
                    status: "sent",
                    submitted: spec.submit,
                    redactedCommand: expansion.redactedCommand,
                    bindingsUsed: spec.bindings.map(\.slot)
                )
                self.writeStateIfNeeded(force: true)
            } catch let error as TerminalSecretTabError {
                self.auditSecretOperation([
                    "action": "secret_run_in_tab",
                    "tab": rawTab,
                    "status": error.rawValue
                ])
                reply = result(tabID: rawTab, error: error.rawValue)
            } catch let error as MuseTermSecretError {
                self.auditSecretOperation([
                    "action": "secret_run_in_tab",
                    "tab": rawTab,
                    "status": error.toolCode
                ])
                reply = result(tabID: rawTab, error: error.toolCode)
            } catch is CancellationError {
                reply = result(tabID: rawTab, error: TerminalSecretTabError.cancelled.rawValue)
            } catch {
                var failureReply = result(tabID: rawTab, error: error.localizedDescription)
                if let tab {
                    self.populateControlMetadata(on: &failureReply, tab: tab, owner: ownerValue, failure: error)
                }
                reply = failureReply
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            try? FileManager.default.removeItem(at: file)
            self.write(response: reply)
        }
        pendingSecretInteraction = (file, task)
        return nil
    }

    /// Resolves `${SECRET:<name>}` (and optional `:json`/`:base64`/`:shell` encoding) inside
    /// ordinary `send_text` / `input` tool calls after human approval (or per-tab session trust
    /// for non-outbound commands), sends the real secret bytes to the PTY, masks the terminal
    /// screen echo back to `${SECRET:<name>}`, and dynamically redacts all future MCP reads.
    private func startSecretPlaceholderSendText(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        let submit = request.submit == true
        func result(
            tabID: String? = request.tab,
            status: String? = nil,
            message: String? = nil,
            redactedCommand: String? = nil,
            bindingsUsed: [String]? = nil,
            error: String? = nil
        ) -> TerminalToolResponse {
            var response = TerminalToolResponse(
                id: fileID,
                ok: error == nil && status == "sent",
                snapshotSequence: snapshotSequence,
                action: request.action,
                tabID: tabID,
                message: message ?? status,
                error: error
            )
            if error == nil && submit { response.submitted = true }
            response.secretOperationStatus = status
            response.secretRedactedCommand = redactedCommand
            response.secretBindingsUsed = bindingsUsed
            return response
        }

        guard request.id == fileID, UUID(uuidString: fileID) != nil,
              let workspace,
              let text = request.text,
              !text.isEmpty,
              text.utf8.count <= TerminalSecretTabCommandSpec.maxCommandBytes,
              !text.contains("\0") else {
            return result(error: TerminalSecretTabError.invalidCommand.rawValue)
        }
        let tokens = TerminalSecretPlaceholder.parse(text)
        guard !tokens.isEmpty, tokens.count <= 16 else {
            return result(error: TerminalSecretTabError.invalidBindings.rawValue)
        }
        let tab: TerminalSession
        do {
            tab = try workspace.toolTab(matching: request.tab)
            if request.controlID != nil, tab.aiLease != nil || tab.aiRequiresTakeover {
                guard TabShortID.matchesExplicitIdentifier(request.tab, tabID: tab.id) else {
                    throw TerminalAIControlError.explicitUUIDRequired
                }
            }
        } catch {
            return result(error: error.localizedDescription)
        }

        let effectiveExpiresAt = request.secretExpiresAt
            ?? request.expiresAt
            ?? (Date().timeIntervalSince1970 + 120.0)
        let remaining = min(Self.maximumSecretInteractionLifetime, effectiveExpiresAt - Date().timeIntervalSince1970)
        guard remaining > 0 else {
            return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.expired.rawValue)
        }
        let deadline = ContinuousClock.now + .seconds(remaining)
        let (ownerValue, _) = scopedOwner(request)
        func authorized() -> Bool {
            !isMobileControlClient(request)
                && workspace.preferences?.toolBridgeWritesEnabled == true
                && requestAuthorized(request)
                && scopedTargetAllowed(tab, request)
        }
        let allowed = authorized()
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        guard allowed else { return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.denied.rawValue) }
        guard pendingSecretInteraction == nil, pendingSecretGeneration == nil else {
            return result(tabID: tab.id.uuidString, error: TerminalSecretTabError.busy.rawValue)
        }
        do {
            try tab.authorizeAIInput(owner: ownerValue)
        } catch {
            var reply = result(tabID: tab.id.uuidString, error: error.localizedDescription)
            populateControlMetadata(on: &reply, tab: tab, owner: ownerValue, failure: error)
            return reply
        }

        let vault = activeSecretVault
        let tabUUIDString = tab.id.uuidString
        let approveDecisionPrompt: (MuseTermSecretRunApprovalRequest) async -> MuseTermSecretRunApprovalDecision
        if let override = approveSecretRunWithDecisionOverride {
            approveDecisionPrompt = override
        } else if let boolOverride = approveSecretRunPromptOverride {
            approveDecisionPrompt = { req in
                let approved = await boolOverride(req)
                return MuseTermSecretRunApprovalDecision(approved: approved, trustInTabSession: false)
            }
        } else {
            approveDecisionPrompt = MuseTermSecretPrompts.approveSecretRunWithDecision
        }

        let task = Task { @MainActor [weak self, weak tab] in
            guard let self else { return }
            defer { self.pendingSecretInteraction = nil }
            let reply: TerminalToolResponse
            do {
                guard let tab else { throw TerminalSecretTabError.tabUnavailable }
                let entries = try await vault.list()
                var resolvedEntriesByTokenIndex: [Int: MuseTermSecretEntry] = [:]
                var uniqueEntries: [MuseTermSecretEntry] = []
                var seenEntryIDs: Set<UUID> = []
                var previewBindings: [MuseTermSecretRunPreviewBinding] = []
                var seenPreviewKeys: Set<String> = []

                for (index, token) in tokens.enumerated() {
                    switch TerminalSecretPlaceholder.resolve(name: token.secretName, in: entries) {
                    case .found(let entry):
                        resolvedEntriesByTokenIndex[index] = entry
                        if seenEntryIDs.insert(entry.id).inserted {
                            uniqueEntries.append(entry)
                        }
                        let previewKey = "\(token.rawToken):\(entry.id.uuidString)"
                        if seenPreviewKeys.insert(previewKey).inserted {
                            previewBindings.append(MuseTermSecretRunPreviewBinding(
                                slot: token.secretName,
                                displayToken: token.rawToken,
                                secretName: entry.name,
                                reference: entry.reference,
                                encoding: token.encoding
                            ))
                        }
                    case .protectedInputUnsupported:
                        throw TerminalSecretTabError.secretProtectedInput
                    case .ambiguous(let matches):
                        let message = TerminalSecretPlaceholder.ambiguousSecretErrorMessage(
                            requestedName: token.secretName,
                            matches: matches
                        )
                        throw NSError(domain: "MuseTermSecretPlaceholder", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
                    case .notFound:
                        let message = TerminalSecretPlaceholder.missingSecretErrorMessage(
                            requestedName: token.secretName,
                            entries: entries
                        )
                        throw NSError(domain: "MuseTermSecretPlaceholder", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
                    }
                }

                let forcedReapproval = TerminalSecretPlaceholder.requiresForcedReapproval(for: text)
                let allTrustedInTab = !forcedReapproval
                    && uniqueEntries.allSatisfy { tab.trustedSessionSecretValue(for: $0.id) != nil }

                var shouldTrustInTabSession = false
                if !allTrustedInTab {
                    let approvalRequest = MuseTermSecretRunApprovalRequest(
                        tabTitle: tab.tabTitle,
                        command: text,
                        purpose: request.secretPurpose,
                        bindings: previewBindings,
                        riskWarnings: TerminalSecretTabCommandSpec.riskWarnings(for: text),
                        allowsTrustInTabSession: !forcedReapproval,
                        forcedReapprovalReason: forcedReapproval
                            ? L10n.string("mcp.secret_run.forced_reapproval_network")
                            : nil
                    )
                    let decision = await approveDecisionPrompt(approvalRequest)
                    try Task.checkCancellation()
                    guard ContinuousClock.now < deadline else { throw TerminalSecretTabError.expired }
                    guard FileManager.default.fileExists(atPath: file.path) else { return }
                    guard decision.approved else { throw TerminalSecretTabError.cancelled }
                    guard authorized() else { throw TerminalSecretTabError.denied }
                    try tab.authorizeAIInput(owner: ownerValue)
                    shouldTrustInTabSession = !forcedReapproval && decision.trustInTabSession
                }

                var valuesByEntryID: [UUID: String] = [:]
                for entry in uniqueEntries {
                    if let cached = tab.trustedSessionSecretValue(for: entry.id) {
                        valuesByEntryID[entry.id] = cached
                    } else {
                        let value = try await vault.read(
                            entry,
                            reason: L10n.format("secrets.auth.tool_run_in_tab", entry.name, tab.tabTitle)
                        )
                        try Task.checkCancellation()
                        valuesByEntryID[entry.id] = value
                        if shouldTrustInTabSession {
                            tab.trustSessionSecret(id: entry.id, value: value)
                        }
                    }
                }

                guard ContinuousClock.now < deadline else { throw TerminalSecretTabError.expired }
                guard FileManager.default.fileExists(atPath: file.path) else { return }
                guard authorized() else { throw TerminalSecretTabError.denied }
                try tab.authorizeAIInput(owner: ownerValue)

                var resolvedByTokenIndex: [Int: (entry: MuseTermSecretEntry, value: String)] = [:]
                for (index, entry) in resolvedEntriesByTokenIndex {
                    guard let value = valuesByEntryID[entry.id] else {
                        throw TerminalSecretTabError.secretNotFound
                    }
                    resolvedByTokenIndex[index] = (entry: entry, value: value)
                }

                let expansion = try TerminalSecretPlaceholder.expand(
                    text: text,
                    tokens: tokens,
                    resolvedByTokenIndex: resolvedByTokenIndex,
                    addHistorySpaceIfSubmitting: true,
                    submit: submit
                )

                // Register BOTH dynamic MCP redaction AND live terminal screen display masking
                // BEFORE the first secret byte reaches the PTY.
                for secretValue in expansion.valuesToRedact {
                    TerminalSecretBoundary.registerDynamicSecret(secretValue)
                }
                tab.controller.registerDisplaySecretMasks(expansion.displayRules)

                let sendTimeout: TimeInterval = 15.0
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    tab.controller.sendApprovedSecretInput(
                        bytes: expansion.expandedBytes,
                        redactedBytes: expansion.redactedBytes,
                        owner: ownerValue,
                        inputTimeout: sendTimeout
                    ) { sendResult in
                        continuation.resume(with: sendResult)
                    }
                }
                self.auditSecretOperation([
                    "action": "send_text_secret",
                    "tab": tab.id.uuidString,
                    "status": "sent",
                    "trusted": allTrustedInTab ? "true" : "false",
                    "forcedReapproval": forcedReapproval ? "true" : "false",
                    "bindings": uniqueEntries.map(\.id.uuidString).sorted().joined(separator: ",")
                ])
                reply = result(
                    tabID: tab.id.uuidString,
                    status: "sent",
                    message: L10n.format("tools.response.input_sent", tab.tabTitle),
                    redactedCommand: expansion.redactedText,
                    bindingsUsed: uniqueEntries.map(\.name)
                )
                self.writeStateIfNeeded(force: true)
            } catch let error as TerminalSecretTabError {
                self.auditSecretOperation([
                    "action": "send_text_secret",
                    "tab": tabUUIDString,
                    "status": error.rawValue
                ])
                reply = result(tabID: tabUUIDString, error: error.rawValue)
            } catch let error as MuseTermSecretError {
                self.auditSecretOperation([
                    "action": "send_text_secret",
                    "tab": tabUUIDString,
                    "status": error.toolCode
                ])
                reply = result(tabID: tabUUIDString, error: error.toolCode)
            } catch is CancellationError {
                reply = result(tabID: tabUUIDString, error: TerminalSecretTabError.cancelled.rawValue)
            } catch {
                var failureReply = result(tabID: tabUUIDString, error: error.localizedDescription)
                if let tab {
                    self.populateControlMetadata(on: &failureReply, tab: tab, owner: ownerValue, failure: error)
                }
                reply = failureReply
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            try? FileManager.default.removeItem(at: file)
            self.write(response: reply)
        }
        pendingSecretInteraction = (file, task)
        return nil
    }

    /// Agent submits references and a template ID only. The App reads the
    /// plaintext, shows a value-free approval, and delivers it to the template
    /// over the runtime's stdin channel. Nothing secret enters this request file.
    private func startSecretUse(_ request: TerminalToolRequest, file: URL) -> TerminalToolResponse? {
        let fileID = file.deletingPathExtension().lastPathComponent
        func result(status: String? = nil, fields: [String: TerminalRuntimeProtectedValue]? = nil,
                    error: String? = nil) -> TerminalToolResponse {
            var response = TerminalToolResponse(id: fileID, ok: error == nil && status == "succeeded",
                snapshotSequence: snapshotSequence, action: "secret_use", message: status, error: error)
            response.secretOperationStatus = status
            response.secretOperationFields = fields
            return response
        }
        guard workspace?.preferences?.toolBridgeWritesEnabled == true,
              let tabID = request.tab.flatMap(UUID.init),
              let tab = workspace?.sessionRegistry.sessions[tabID],
              let handle = tab.controller.runtimeHandle,
              let info = handle.info, info.running, handle.connected,
              let safety = info.executionSafety,
              let profileID = request.profileID,
              let principal = principal(for: request), case .token(let record) = principal,
              principal.allows(tool: .secretUse) else {
            return result(error: "secret_use_denied")
        }
        guard principal.allowsExecution(in: safety, generation: info.generation) else {
            return result(error: "secret_use_denied")
        }
        let registry = TerminalSecretOperationRegistry(directory: location.root)
        let template: TerminalSecretOperationTemplate
        do {
            guard let found = try registry.template(id: profileID) else {
                return result(error: "template_unavailable")
            }
            template = found
        } catch { return result(error: "template_unavailable") }
        let rawBindings = request.secretBindings ?? [:]
        var bindings: [String: UUID] = [:]
        for (slot, reference) in rawBindings {
            let prefix = "muse-secret-ref:"
            guard reference.hasPrefix(prefix), let id = UUID(uuidString: String(reference.dropFirst(prefix.count))) else {
                return result(error: "invalid_binding")
            }
            bindings[slot] = id
        }
        let parameters = request.operationArguments ?? [:]
        let target = TerminalSecretUseCoordinator.Target(tabID: tabID, generation: info.generation,
            controlEpoch: info.controlEpoch, tabTitle: tab.tabTitle)
        let runtimeIdentity: TerminalRuntimeExecutionIdentity
        do {
            guard let identity = try principal.runtimeExecutionIdentity(connectionID: record.id,
                    transport: runtimeTransport(request), purpose: .secretUse) else {
                return result(error: "secret_use_denied")
            }
            runtimeIdentity = identity
        } catch { return result(error: "secret_use_denied") }
        let coordinator = TerminalSecretUseCoordinator(
            readSecret: { secretID, maximumBytes in
                let entries = try await MuseTermSecretVault.shared.list()
                guard let entry = entries.first(where: { $0.id == secretID }) else {
                    throw TerminalSecretOperationError.invalidBinding
                }
                let value = try await MuseTermSecretVault.shared.read(entry,
                    reason: L10n.format("secrets.auth.tool_use", template.name))
                let data = Data(value.utf8)
                guard !data.isEmpty, data.count <= maximumBytes else {
                    throw TerminalSecretOperationError.invalidBinding
                }
                return data
            },
            approve: { approval in
                let alert = NSAlert()
                alert.messageText = L10n.format("mcp.secret_use.title", approval.templateName)
                alert.informativeText = L10n.format("mcp.secret_use.message", approval.targetSummary, approval.tabTitle)
                alert.addButton(withTitle: L10n.string("mcp.secret_use.confirm"))
                alert.addButton(withTitle: L10n.string("action.cancel"))
                return alert.runModal() == .alertFirstButtonReturn
            },
            execute: { protectedRequest, identity in
                try await withCheckedThrowingContinuation { continuation in
                    handle.protectedOperation(protectedRequest, executionIdentity: identity) {
                        continuation.resume(with: $0)
                    }
                }
            },
            audit: { [weak self] record in self?.auditSecretOperation(record) }
        )
        let requestFile = file
        Task { [weak self] in
            let outcome = await coordinator.run(template: template, parameters: parameters, bindings: bindings,
                identity: runtimeIdentity, target: target,
                currentPrincipal: { [weak self] in self?.principal(for: request) },
                currentTarget: { [weak tab, weak handle] in
                    guard let tab, let info = handle?.info, info.running,
                          let safety = info.executionSafety, safety.generation == info.generation else { return nil }
                    return .init(tabID: tab.id, generation: info.generation,
                                 controlEpoch: info.controlEpoch, tabTitle: tab.tabTitle)
                },
                currentTemplate: { try? registry.template(id: profileID) })
            guard let self else { return }
            let reply: TerminalToolResponse
            switch outcome {
            case .success(let value):
                reply = result(status: value.status, fields: value.fields)
            case .failure(let error):
                reply = result(error: error.rawValue)
            }
            try? FileManager.default.removeItem(at: requestFile)
            self.write(response: reply)
        }
        return nil
    }

    private func handleSecretCapture(_ request: TerminalToolRequest) -> TerminalToolResponse {
        func result(_ error: String) -> TerminalToolResponse {
            TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, message: nil, error: error)
        }
        guard workspace?.preferences?.toolBridgeWritesEnabled == true,
              let tabID = request.tab.flatMap(UUID.init),
              let tab = workspace?.sessionRegistry.sessions[tabID],
              let info = tab.runtimeInfo, info.running,
              let safety = info.executionSafety,
              let capture = request.captureRequest,
              let principal = principal(for: request), case .token(let record) = principal,
              principal.allows(tool: .secretCapture) else {
            return result("secret_capture_denied")
        }
        guard principal.allowsExecution(in: safety, generation: info.generation),
              let identity = try? principal.runtimeExecutionIdentity(connectionID: record.id,
                  transport: runtimeTransport(request), purpose: .secretCapture) else {
            return result("secret_capture_denied")
        }
        let coordinator = TerminalSecretCaptureCoordinator()
        let target = TerminalSecretUseCoordinator.Target(tabID: tabID, generation: info.generation,
            controlEpoch: info.controlEpoch, tabTitle: tab.tabTitle)
        let bound = TerminalSecretCaptureRequest(tabID: tabID, generation: info.generation,
            context: capture.context, namespace: capture.namespace, resourceName: capture.resourceName,
            dataKey: capture.dataKey, destinationName: capture.destinationName)
        switch coordinator.run(bound, identity: identity, principal: principal, target: target) {
        case .success(let reference):
            var response = TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, message: "stored", error: nil)
            response.secretReference = reference
            response.secretOperationStatus = "stored"
            return response
        case .failure(let error): return result(error.rawValue)
        }
    }

    private func auditSecretOperation(_ record: [String: String]) {
        do {
            let file = location.root.appendingPathComponent("secret-operations-audit.jsonl")
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { return }
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]))
            try handle.write(contentsOf: Data([0x0A]))
        } catch { NSLog("MuseTerm secret operation audit could not be saved") }
    }

    private func resolveExplicitTab(_ selector: String?, in workspace: TerminalWorkspace) -> TerminalSession? {
        guard let cleaned = selector?.trimmingCharacters(in: .whitespacesAndNewlines), !cleaned.isEmpty else {
            return nil
        }
        if let id = UUID(uuidString: cleaned) {
            return workspace.sessionRegistry.sessions[id] ?? (try? workspace.toolTab(matching: id.uuidString))
        }
        if let candidate = TabShortID.normalizedCandidate(cleaned) {
            let matches = workspace.sessionRegistry.sessions.values.filter { $0.shortID == candidate }
            if matches.count == 1 {
                return matches.first
            }
        }
        return nil
    }

    /// Runtime operations finish asynchronously. Publishing an OK response when
    /// an operation is merely queued would misrepresent ownership to CLI/MCP.
    private func handleRuntimeAgentRequest(_ request: TerminalToolRequest) -> Bool {
        let actions: [String: TerminalRuntimeAction] = ["bind_agent": .bindAgent,
            TerminalAgentToolService.mobileBindAction: .bindAgentIfUnbound,
            "report_agent_state": .reportAgent, "get_agent_state": .getAgentState]
        guard actions[request.action] != nil || request.action == "bind_native_agent",
              let workspace, let tab = resolveExplicitTab(request.tab, in: workspace),
              let handle = tab.controller.runtimeHandle else { return false }
        let id = tab.id
        guard scopedTargetAllowed(tab, request) else {
            write(response: TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: nil,
                error: TerminalToolError.accessDenied.localizedDescription))
            return true
        }
        let respond: (Result<TerminalRuntimeResponse, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            var response = TerminalToolResponse(id: request.id, ok: true, snapshotSequence: self.snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: nil, error: nil)
            switch result {
            case .success(let backend):
                if let info = backend.session {
                    if info.agent != nil || request.action != "get_agent_state" {
                        workspace.sessionRegistry.attention.markAgentAuthorityExternal(tabID: id)
                    }
                    tab.applyRuntimeInfo(info)
                    workspace.sessionRegistry.attention.adoptAgentItems(backend.attention ?? [], tabID: id, cursor: backend.eventHead)
                    if request.action == "get_agent_state" {
                        tab.controller.updateRuntimeForegroundPID(backend.foregroundPID)
                        if info.agent == nil {
                            tab.sampleAgentIfControllerExists(force: true)
                        }
                        response.agent = info.agent ?? tab.agentStatus
                    } else {
                        response.agent = info.agent
                    }
                }
                response.agentGrant = backend.agentGrant
                if backend.agentGrant != nil { response.agentReportRoot = handle.agentReportRoot.path }
            case .failure(let error):
                let code = (error as? TerminalAgentReportError)?.rawValue
                    ?? (error as? TerminalRuntimeConnectionError)?.diagnosticCode ?? "unavailable"
                response = TerminalToolResponse(id: request.id, ok: false, snapshotSequence: self.snapshotSequence,
                    action: request.action, tabID: tab.id.uuidString, message: nil, error: code)
            }
            self.write(response: response)
        }
        guard request.action != "bind_native_agent" else {
            // Native bootstrap tokens belong to the service's status-only
            // endpoint. They cannot mint grants through this UI endpoint.
            respond(.failure(TerminalAgentReportError.invalidCapability)); return true
        }
        if request.action != "get_agent_state", !workspace.sessionRegistry.agentMonitoringEnabled {
            respond(.failure(TerminalAgentReportError.unavailable)); return true
        }
        if request.action == "bind_agent" || request.action == TerminalAgentToolService.mobileBindAction {
            let allowed = requestAuthorized(request)
            TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
            guard allowed else { respond(.failure(TerminalAgentReportError.invalidCapability)); return true }
            guard request.agentKind != nil else { respond(.failure(TerminalAgentReportError.invalidState)); return true }
        }
        guard let action = actions[request.action] else { return true }
        handle.agentOperation(action, kind: request.agentKind, report: request.agentReport,
            commandID: request.agentKind.flatMap { tab.observedAgentCommandID(kind: $0) }, completion: respond)
        return true
    }

    private func writeRequestAuthorized(_ request: TerminalToolRequest, workspace: TerminalWorkspace) -> Bool {
        if request.clientID?.trimmingCharacters(in: .whitespacesAndNewlines) == TerminalToolAccess.mobileControlClientID {
            return MobileLANGatewayManager.shared.accessRequested
                && TerminalToolAccess.authorizes(clientID: request.clientID, token: request.authToken)
        }
        return workspace.preferences?.toolBridgeWritesEnabled == true
            && requestAuthorized(request)
    }

    private func populateControlMetadata(
        on reply: inout TerminalToolResponse,
        tab: TerminalSession,
        owner: String?,
        leaseID: UUID? = nil,
        failure: Error? = nil
    ) {
        reply.aiControlled = tab.aiLease != nil
        reply.aiLeaseID = tab.aiLease?.id.uuidString
        reply.aiLeaseExpiresAt = tab.aiLease?.expiresAt
        reply.aiLastLeaseReleaseReason = tab.lastAILeaseReleaseReason
        guard failure != nil || tab.aiLease == nil else { return }
        let diagnostics = tab.aiControlResumeDiagnostics(forOwner: owner, leaseID: leaseID)
        reply.releaseReason = diagnostics.releaseReason
        reply.previousOwnerMatches = diagnostics.previousOwnerMatches
        reply.humanIntervened = diagnostics.humanIntervened
        reply.canAutoReacquire = diagnostics.canAutoReacquire
        if let denied = failure.flatMap({ TerminalAIControlError.resumeDeniedReason(from: $0) })
            ?? (reply.action == "resume_tab_control" && !reply.ok ? diagnostics.deniedReason : nil) {
            reply.resumeDeniedReason = denied
            reply.canAutoReacquire = false
            if denied == "human_unlock" || denied == "human_input" {
                reply.humanIntervened = true
            } else if denied == "owner_mismatch" {
                reply.previousOwnerMatches = false
            }
        }
    }

    private func handleRuntimeControlRequest(_ request: TerminalToolRequest) -> Bool {
        let actions: [String: TerminalRuntimeAction] = ["takeover_tab": .acquireControl,
            "renew_tab_control": .renewControl, "resume_tab_control": .resumeControl, "release_tab": .releaseControl]
        guard let action = actions[request.action], let workspace,
              let tab = resolveExplicitTab(request.tab, in: workspace),
              tab.controller.runtimeHandle != nil else { return false }
        guard scopedTargetAllowed(tab, request) else {
            let denied = TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: nil,
                error: TerminalToolError.accessDenied.localizedDescription)
            write(response: denied); return true
        }
        let allowed = writeRequestAuthorized(request, workspace: workspace)
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        let (scopedOwnerValue, executionIdentity) = scopedOwner(request)
        let parsedLeaseID: UUID? = request.leaseID.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let respond: (Result<Void, Error>) -> Void = { [weak self] result in
            guard let self else { return }
            let failure: Error?
            if case .failure(let err) = result { failure = err } else { failure = nil }
            var reply = TerminalToolResponse(id: request.id, ok: failure == nil,
                snapshotSequence: self.snapshotSequence, action: request.action, tabID: tab.id.uuidString,
                message: failure == nil ? L10n.string("ai_control.updated") : nil,
                error: failure?.localizedDescription)
            self.populateControlMetadata(on: &reply, tab: tab, owner: scopedOwnerValue, leaseID: parsedLeaseID, failure: failure)
            self.write(response: reply)
            self.writeStateIfNeeded(force: true)
        }
        do {
            guard allowed else { throw TerminalToolError.accessDenied }
            recordMobileActivityIfApplicable(for: request)
            guard let owner = scopedOwnerValue, !owner.isEmpty, owner.count <= 80 else { throw TerminalAIControlError.retake }
            if let rawLeaseID = request.leaseID, !rawLeaseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, parsedLeaseID == nil {
                throw TerminalAIControlError.resumeDenied("lease_mismatch")
            }
            if action == .releaseControl, tab.aiLease != nil { try tab.authorizeAIInput(owner: owner) }
            tab.changeAIControl(action: action, owner: owner, leaseID: parsedLeaseID, executionIdentity: executionIdentity, completion: respond)
        } catch { respond(.failure(error)) }
        return true
    }

    private func handleRuntimeInputRequest(_ request: TerminalToolRequest) -> Bool {
        guard ["input", "send_text", "send_key", "send_mouse"].contains(request.action), let workspace,
              let tab = try? workspace.toolTab(matching: request.tab), tab.controller.runtimeHandle != nil else { return false }
        guard scopedTargetAllowed(tab, request) else {
            write(response: TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: nil,
                error: TerminalToolError.accessDenied.localizedDescription))
            return true
        }
        let (ownerValue, _) = scopedOwner(request)
        let allowed = writeRequestAuthorized(request, workspace: workspace)
        TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
        let submittedFlag: Bool? = (request.submit == true && request.key == nil && request.bytes == nil) ? true : nil
        let respondWithMeta: (Result<Void, Error>, Bool) -> Void = { [weak self] result, deduplicated in
            guard let self else { return }
            let failure: Error?
            if case .failure(let err) = result { failure = err } else { failure = nil }
            var reply = TerminalToolResponse(id: request.id, ok: failure == nil,
                snapshotSequence: self.snapshotSequence, action: request.action, tabID: tab.id.uuidString,
                message: failure == nil ? L10n.format("tools.response.input_sent", tab.tabTitle) : nil,
                error: failure?.localizedDescription)
            if failure == nil {
                if deduplicated { reply.deduplicated = true }
                if let submittedFlag { reply.submitted = submittedFlag }
            } else {
                self.populateControlMetadata(on: &reply, tab: tab, owner: ownerValue, failure: failure)
            }
            self.write(response: reply)
            self.writeStateIfNeeded(force: true)
        }
        let respond: (Result<Void, Error>) -> Void = { result in
            respondWithMeta(result, false)
        }
        guard allowed else { respond(.failure(TerminalToolError.accessDenied)); return true }
        recordMobileActivityIfApplicable(for: request)
        if request.controlID != nil, tab.aiLease != nil || tab.aiRequiresTakeover {
            guard TabShortID.matchesExplicitIdentifier(request.tab, tabID: tab.id) else {
                respond(.failure(TerminalAIControlError.explicitUUIDRequired))
                return true
            }
        }
        if request.action == "send_mouse" {
            do {
                try tab.authorizeAIControlInput(owner: ownerValue)
                let bytes = try mouseClickInputBytes(from: request, controller: tab.controller)
                tab.controller.sendToolMouseInput(bytes: bytes, owner: ownerValue, completion: respond)
            } catch { respond(.failure(error)) }
            return true
        }
        let normalizedIdempotencyKey: String?
        do {
            normalizedIdempotencyKey = try TerminalToolInputIdempotencyStore.normalizedKey(request.idempotencyKey)
        } catch {
            respond(.failure(error))
            return true
        }
        guard let bytes = TerminalToolInput.bytes(
            text: request.text,
            key: request.key,
            rawBytes: request.bytes,
            submit: request.submit == true
        ) else {
            respond(.failure(TerminalAIControlError.inputRejected)); return true
        }
        let inputTimeout: TimeInterval? = request.expiresAt.map { expiresAt in
            let remaining = expiresAt - Date().timeIntervalSince1970
            return min(TerminalRuntimeLimits.maximumAIInputTotalTimeout, max(1.0, remaining - 1.5))
        }
        let dedupKey = TerminalToolInputIdempotencyStore.Key(
            owner: ownerValue ?? request.clientID ?? "anonymous",
            tabID: tab.id.uuidString,
            key: normalizedIdempotencyKey ?? "req:\(request.id)"
        )
        let fingerprint = TerminalToolInputIdempotencyStore.Fingerprint(
            actionGroup: TerminalToolInputIdempotencyStore.actionGroup(for: request.action),
            bytes: bytes
        )
        switch inputIdempotency.begin(key: dedupKey, fingerprint: fingerprint, onSettled: respondWithMeta) {
        case .conflict:
            respond(.failure(TerminalAIControlError.idempotencyConflict))
        case .duplicateCompleted:
            respondWithMeta(.success(()), true)
        case .duplicateInFlight:
            break
        case .execute:
            tab.controller.sendToolInput(bytes: bytes, owner: ownerValue, inputTimeout: inputTimeout) { [weak self] result in
                self?.inputIdempotency.finish(key: dedupKey, result: result)
            }
        }
        return true
    }

    private func mouseClickInputBytes(
        from request: TerminalToolRequest,
        controller: TerminalHostController
    ) throws -> [UInt8] {
        guard let column = request.column, let row = request.row else {
            throw TerminalToolError.mousePositionOutOfBounds
        }
        guard let button = TerminalToolMouseButton(rawValue: request.button ?? "left") else {
            throw TerminalToolError.invalidMouseButton
        }
        return try controller.mouseClickInputBytes(
            button: button,
            column: column,
            row: row
        )
    }

    private func handleWaitRequest(_ request: TerminalToolRequest) throws -> TerminalToolResponse? {
        guard let registry = workspace?.sessionRegistry else {
            if request.action == "wait_session" { throw TerminalWaitError.invalidSpec }
            return nil
        }
        if request.action == "wait_session" {
            guard let spec = request.waitSpec, let owner = request.controlID else { throw TerminalWaitError.invalidSpec }
            try registry.waits.begin(id: request.id, owner: owner, spec: spec)
        } else if request.action == "cancel_wait" || request.action == "cancel_all_waits" {
            guard let owner = request.controlID else { throw TerminalWaitError.invalidSpec }
            if request.action == "cancel_all_waits" { registry.waits.cancelAll(owner: owner) }
            else if let id = request.waitID { _ = registry.waits.cancel(id: id, owner: owner) }
            else { throw TerminalWaitError.invalidSpec }
            return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, message: nil, error: nil)
        }
        return nil
    }

    private func flushWaitResponses() {
        guard let registry = workspace?.sessionRegistry else { return }
        for result in registry.waits.drainCompletions() {
            var response = TerminalToolResponse(id: result.waitID, ok: true, snapshotSequence: snapshotSequence,
                action: "wait_session", message: nil, error: nil)
            response.waitResult = result
            write(response: response)
        }
    }

    private func perform(request: TerminalToolRequest) -> TerminalToolResponse? {
        guard let workspace else {
            return TerminalToolResponse(
                id: request.id,
                ok: false,
                snapshotSequence: snapshotSequence,
                action: request.action,
                message: nil,
                error: L10n.string("tools.error.no_workspace")
            )
        }

        if TerminalAgentToolService.actions.contains(request.action) {
            return TerminalAgentToolService.perform(request, registry: workspace.sessionRegistry,
                snapshotSequence: snapshotSequence,
                paired: {
                    let allowed = requestAuthorized(request)
                    TerminalToolAccess.recordAuthorization(clientID: request.clientID,
                        action: request.action, allowed: allowed)
                    return allowed
                })
        }

        if request.action == TerminalProjectToolService.action {
            return TerminalProjectToolService.perform(request, workspace: workspace, snapshotSequence: snapshotSequence) {
                let allowed = workspace.preferences?.toolBridgeWritesEnabled == true
                    && requestAuthorized(request)
                TerminalToolAccess.recordAuthorization(clientID: request.clientID,
                    action: "project_layout.\(request.projectRequest?.operation.rawValue ?? "invalid")", allowed: allowed)
                return allowed
            }
        }

        if TerminalAttentionToolService.actions.contains(request.action) {
            return TerminalAttentionToolService.perform(request, registry: workspace.sessionRegistry,
                snapshotSequence: snapshotSequence,
                paired: {
                    let allowed = requestAuthorized(request)
                    TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
                    return allowed
                })
        }

        if request.action == "refresh_state" {
            let allowed = requestAuthorized(request)
            TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
            guard allowed else {
                return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, message: nil, error: L10n.string("tools.error.access_denied"))
            }
            workspace.sessionRegistry.refreshAgents()
            if workspace.sessionRegistry.agentMonitoringEnabled {
                for session in workspace.sessionRegistry.sessions.values { session.sampleAgentIfControllerExists() }
            }
            refreshStateSynchronously()
            return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, message: "refreshed", error: nil)
        }

        if request.action == "create_mobile_tab" {
            let allowed = request.clientID == TerminalToolAccess.mobileControlClientID
                && MobileLANGatewayManager.shared.accessRequested
                && TerminalToolAccess.authorizes(clientID: request.clientID, token: request.authToken)
            TerminalToolAccess.recordAuthorization(clientID: request.clientID, action: request.action, allowed: allowed)
            guard allowed, let selector = request.tab, let tabID = UUID(uuidString: selector),
                  request.directory == nil, request.profile == nil, request.text == nil,
                  request.key == nil, request.bytes == nil, request.steps == nil,
                  request.shortcut == nil else {
                return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, message: nil, error: L10n.string("tools.error.access_denied"))
            }
            let tab = workspace.newMobileTab(id: tabID)
            writeStateIfNeeded(force: true, synchronous: true)
            return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: nil, error: nil)
        }

        if Self.writeActions.contains(request.action) {
            let allowed = writeRequestAuthorized(request, workspace: workspace)
            TerminalToolAccess.recordAuthorization(
                clientID: request.clientID,
                action: request.action,
                allowed: allowed
            )
            guard allowed else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("tools.error.access_denied")
                )
            }
        }

        switch request.action {
        case PlaybookDraftTool.action:
            return playbookInbox.submit(request, snapshotSequence: snapshotSequence)
        case "preview":
            return TerminalPreviewToolService.perform(request, workspace: workspace, snapshotSequence: snapshotSequence)
        case "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab":
            let parsedLeaseID = request.leaseID.flatMap { UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let resolvedTab = resolveExplicitTab(request.tab, in: workspace)
            do {
                guard let owner = request.controlID, !owner.isEmpty, owner.count <= 80,
                      let tab = resolvedTab else {
                    throw TerminalAIControlError.retake
                }
                if let rawLeaseID = request.leaseID, !rawLeaseID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, parsedLeaseID == nil {
                    throw TerminalAIControlError.resumeDenied("lease_mismatch")
                }
                switch request.action {
                case "takeover_tab": try tab.takeAIControl(owner: owner)
                case "renew_tab_control": try tab.renewAIControl(owner: owner)
                case "resume_tab_control": try tab.resumeAIControl(owner: owner, leaseID: parsedLeaseID)
                default:
                    tab.expireAIControlIfNeeded()
                    if tab.aiLease != nil {
                        try tab.authorizeAIInput(owner: owner)
                        tab.releaseAIControl(reason: "released")
                    }
                }
                var reply = TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                    action: request.action, tabID: tab.id.uuidString,
                    message: L10n.string("ai_control.updated"), error: nil)
                populateControlMetadata(on: &reply, tab: tab, owner: owner, leaseID: parsedLeaseID)
                return reply
            } catch {
                var reply = TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, tabID: resolvedTab?.id.uuidString, message: nil,
                    error: error.localizedDescription)
                if let resolvedTab {
                    populateControlMetadata(on: &reply, tab: resolvedTab, owner: request.controlID, leaseID: parsedLeaseID, failure: error)
                }
                return reply
            }
        case "list_tabs":
            guard isScoped(request) else { return nil }
            let tabs = workspace.toolSnapshots(maxHistoryCharacters: 0).filter { snapshot in
                guard let tabID = UUID(uuidString: snapshot.id),
                      let tab = workspace.sessionRegistry.sessions[tabID] else { return false }
                return scopedTargetAllowed(tab, request)
            }
            var response = TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, message: L10n.format("tools.response.tabs_listed", tabs.count), error: nil)
            response.tabs = tabs
            return response
        case "read_screen", "read_commands":
            guard request.scopedTokenID != nil,
                  let tab = try? workspace.toolTab(matching: request.tab),
                  scopedTargetAllowed(tab, request) else {
                return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, message: nil,
                    error: TerminalToolError.accessDenied.localizedDescription)
            }
            let text: String
            switch request.action {
            case "read_screen":
                text = TerminalSecretBoundary.redact(tab.controller.toolVisibleScreenText())
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let handle = tab.controller.runtimeHandle, !handle.connected {
                    let code = handle.lastError?.diagnosticCode ?? "disconnected"
                    return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                        action: request.action, tabID: tab.id.uuidString, message: nil,
                        error: L10n.format("tools.error.screen_unavailable", code))
                }
            default:
                text = tab.commandBlocks.map(\.command).joined(separator: "\n")
            }
            return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: text, error: nil)
        case "read_history":
            let limit = boundedHistoryLimit(request.chars)
            if request.scopedTokenID != nil || isScoped(request) {
                guard request.scopedTokenID != nil,
                      let tab = try? workspace.toolTab(matching: request.tab),
                      scopedTargetAllowed(tab, request) else {
                    return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                        action: request.action, message: nil,
                        error: TerminalToolError.accessDenied.localizedDescription)
                }
                let text = request.chars != nil
                    ? tab.controller.redactedHistoryTail(maxCharacters: limit)
                    : TerminalSecretBoundary.redact(tab.controller.latestHistoryText())
                return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                    action: request.action, tabID: tab.id.uuidString, message: text, error: nil)
            }
            if isMobileControlClient(request.clientID) {
                let allowed = requestAuthorized(request)
                TerminalToolAccess.recordAuthorization(
                    clientID: request.clientID,
                    action: request.action,
                    allowed: allowed
                )
                guard allowed,
                      let tab = resolveExplicitTab(request.tab, in: workspace) else {
                    return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                        action: request.action, tabID: request.tab, message: nil,
                        error: TerminalToolError.accessDenied.localizedDescription)
                }
                recordMobileActivityIfApplicable(for: request)
                let text = tab.controller.redactedHistoryTail(maxCharacters: limit)
                return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                    action: request.action, tabID: tab.id.uuidString, message: text, error: nil)
            }
            let tab: TerminalSession
            do {
                tab = try workspace.toolTab(matching: request.tab)
            } catch {
                return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, tabID: request.tab, message: nil,
                    error: error.localizedDescription)
            }
            let text = tab.controller.redactedHistoryTail(maxCharacters: limit)
            return TerminalToolResponse(id: request.id, ok: true, snapshotSequence: snapshotSequence,
                action: request.action, tabID: tab.id.uuidString, message: text, error: nil)
        case "list_shortcuts":
            let toolWriteAllowed = !isScoped(request)
                && workspace.preferences?.toolBridgeWritesEnabled == true
                && requestAuthorized(request)
            let shortcuts = permittedShortcuts(for: request, workspace: workspace).map { shortcut in
                TerminalToolShortcutSummary(
                    shortcut: shortcut,
                    canPlay: toolWriteAllowed && MuseTermScriptingPolicy.canPlay(shortcut)
                )
            }
            return TerminalToolResponse(
                id: request.id,
                ok: true,
                snapshotSequence: snapshotSequence,
                action: request.action,
                shortcuts: shortcuts,
                message: L10n.format("tools.response.shortcuts_listed", shortcuts.count),
                error: nil
            )
        case "list_session_tunnels":
            let tunnels = workspace.tabs.compactMap { tab in
                tab.sessionTunnelStatus.map(TerminalToolSessionTunnelSnapshot.init(status:))
            }
            return TerminalToolResponse(
                id: request.id,
                ok: true,
                snapshotSequence: snapshotSequence,
                action: request.action,
                sessionTunnels: tunnels,
                message: L10n.format("tools.response.session_tunnels_listed", tunnels.count),
                error: nil
            )
        case "create_tab":
            workspace.newTab(startDirectory: request.directory)
            guard let tab = workspace.selectedTab else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("tools.error.no_workspace")
                )
            }
            return TerminalToolResponse(
                id: request.id,
                ok: true,
                snapshotSequence: snapshotSequence,
                action: request.action,
                tabID: tab.id.uuidString,
                message: L10n.format("tools.response.tab_created", tab.tabTitle),
                error: nil
            )
        case "open_ssh_profile":
            let name = request.profile?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("applescript.error.empty_input")
                )
            }
            let profiles = MuseTermScriptingRegistry.sshStore?.profiles ?? []
            guard let profile = profiles.first(where: { $0.displayName == name })
                ?? profiles.first(where: { $0.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame })
            else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.format("applescript.error.profile_not_found", name)
                )
            }
            workspace.openSSH(profile: profile)
            guard let tab = workspace.selectedTab else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("tools.error.no_workspace")
                )
            }
            return TerminalToolResponse(
                id: request.id,
                ok: true,
                snapshotSequence: snapshotSequence,
                action: request.action,
                tabID: tab.id.uuidString,
                message: L10n.format("tools.response.ssh_profile_opened", profile.displayName),
                error: nil
            )
        case "start_session_tunnel":
            let configuration = SessionTunnelConfiguration(
                name: request.tunnelName ?? "",
                targetHost: request.targetHost ?? "",
                targetPort: request.targetPort ?? 0,
                localPort: request.localPort ?? 0
            )
            let (ownerValue, _) = scopedOwner(request)
            let resolvedTab = try? workspace.toolTab(matching: request.tab)
            if let resolvedTab, !scopedTargetAllowed(resolvedTab, request) {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: resolvedTab.id.uuidString,
                    message: nil,
                    error: TerminalToolError.accessDenied.localizedDescription
                )
            }
            do {
                let validated = try configuration.validated()
                let tab = try workspace.startToolSessionTunnel(configuration: validated, in: request.tab, owner: ownerValue)
                let tunnel = tab.sessionTunnelStatus
                    .map(TerminalToolSessionTunnelSnapshot.init(status:))
                    ?? TerminalToolSessionTunnelSnapshot(status: .starting(configuration: validated))
                return TerminalToolResponse(
                    id: request.id,
                    ok: true,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: tab.id.uuidString,
                    sessionTunnel: tunnel,
                    message: L10n.format("tools.response.session_tunnel_started", tunnel.localEndpoint),
                    error: nil
                )
            } catch {
                var reply = TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: resolvedTab?.id.uuidString,
                    message: nil,
                    error: error.localizedDescription
                )
                if let resolvedTab {
                    reply.aiControlled = resolvedTab.aiLease != nil
                    reply.aiLeaseExpiresAt = resolvedTab.aiLease?.expiresAt
                    reply.aiLastLeaseReleaseReason = resolvedTab.lastAILeaseReleaseReason
                }
                return reply
            }
        case "stop_session_tunnel":
            let (ownerValue, _) = scopedOwner(request)
            do {
                let tab = try workspace.stopToolSessionTunnel(in: request.tab, owner: ownerValue)
                let tunnel = tab.sessionTunnelStatus.map(TerminalToolSessionTunnelSnapshot.init(status:))
                return TerminalToolResponse(
                    id: request.id,
                    ok: true,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: tab.id.uuidString,
                    sessionTunnel: tunnel,
                    message: L10n.string("tools.response.session_tunnel_stopping"),
                    error: nil
                )
            } catch {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: error.localizedDescription
                )
            }
        case "save_shortcut":
            return saveShortcut(request, workspace: workspace)
        case "play_shortcut":
            do {
                let tab = try workspace.toolTab(matching: request.tab)
                try tab.authorizeAIInput(owner: request.controlID)
                if tab.aiLease != nil { throw TerminalAIControlError.busy }
            } catch {
                return TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                    action: request.action, message: nil, error: error.localizedDescription)
            }
            let title = request.shortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !title.isEmpty else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("applescript.error.empty_input")
                )
            }
            let shortcut = workspace.shortcuts.first { $0.title == title }
                ?? workspace.shortcuts.first { $0.title.localizedCaseInsensitiveCompare(title) == .orderedSame }
            guard let shortcut else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.format("applescript.error.shortcut_not_found", title)
                )
            }
            let requestID = request.id
            let action = request.action
            if request.scopedTokenID != nil {
                return scopedShortcutPlayback(request, shortcut: shortcut, workspace: workspace,
                                              reply: TerminalShortcutAutomationReply())
            }
            let selector = request.tab
            let needsAuthentication = shortcut.requiresUserAuthentication
                && MuseTermScriptingPolicy.canPlay(shortcut)
            let reply = TerminalShortcutAutomationReply()
            workspace.playAutomationShortcut(shortcut, in: selector, wait: 45) { [weak self] result in
                guard let self else {
                    reply.finish(.failure(TerminalShortcutPlaybackError.authenticationCancelled))
                    return
                }
                switch result {
                case .success(let tab):
                    reply.finish(.success(TerminalToolResponse(
                        id: requestID,
                        ok: true,
                        snapshotSequence: self.snapshotSequence,
                        action: action,
                        tabID: tab.id.uuidString,
                        message: L10n.format("tools.response.shortcut_played", shortcut.title),
                        error: nil
                    )))
                case .failure(let error):
                    reply.finish(.failure(error))
                }
            }
            if needsAuthentication {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let settled = reply.await(seconds: 45)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        switch settled {
                        case .success(let response):
                            self.write(response: response)
                        case .failure(let error):
                            self.write(response: TerminalToolResponse(
                                id: requestID,
                                ok: false,
                                snapshotSequence: self.snapshotSequence,
                                action: action,
                                message: nil,
                                error: error.localizedDescription
                            ))
                        }
                    }
                }
                return TerminalToolResponse(
                    id: requestID,
                    ok: true,
                    snapshotSequence: snapshotSequence,
                    action: action,
                    message: L10n.format("tools.response.shortcut_authentication_required", shortcut.title),
                    error: nil
                )
            }
            switch reply.await(seconds: 45) {
            case .success(let response):
                return response
            case .failure(let error):
                return TerminalToolResponse(
                    id: requestID,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: action,
                    message: nil,
                    error: error.localizedDescription
                )
            }
        case "send_mouse":
            do {
                let tab = try workspace.toolTab(matching: request.tab)
                try tab.authorizeAIControlInput(owner: request.controlID)
                let bytes = try mouseClickInputBytes(from: request, controller: tab.controller)
                try tab.controller.sendToolMouseInput(bytes: bytes, owner: request.controlID)
                return TerminalToolResponse(
                    id: request.id,
                    ok: true,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: tab.id.uuidString,
                    message: L10n.format("tools.response.input_sent", tab.tabTitle),
                    error: nil
                )
            } catch {
                let resolvedTab = try? workspace.toolTab(matching: request.tab)
                var reply = TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: resolvedTab?.id.uuidString,
                    message: nil,
                    error: error.localizedDescription
                )
                if let resolvedTab {
                    populateControlMetadata(on: &reply, tab: resolvedTab, owner: request.controlID, failure: error)
                }
                return reply
            }
        case "input", "send_text", "send_key":
            let normalizedIdempotencyKey: String?
            do {
                normalizedIdempotencyKey = try TerminalToolInputIdempotencyStore.normalizedKey(request.idempotencyKey)
            } catch {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: error.localizedDescription
                )
            }
            guard let bytes = TerminalToolInput.bytes(
                text: request.text,
                key: request.key,
                rawBytes: request.bytes,
                submit: request.submit == true
            ) else {
                return TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    message: nil,
                    error: L10n.string("tools.error.empty_input")
                )
            }

            let submittedFlag: Bool? = (request.submit == true && request.key == nil && request.bytes == nil) ? true : nil
            do {
                let targetTab = try workspace.toolTab(matching: request.tab)
                if request.controlID != nil, targetTab.aiLease != nil || targetTab.aiRequiresTakeover {
                    guard TabShortID.matchesExplicitIdentifier(request.tab, tabID: targetTab.id) else {
                        throw TerminalAIControlError.explicitUUIDRequired
                    }
                }
                let dedupKey = TerminalToolInputIdempotencyStore.Key(
                    owner: request.controlID ?? request.clientID ?? "anonymous",
                    tabID: targetTab.id.uuidString,
                    key: normalizedIdempotencyKey ?? "req:\(request.id)"
                )
                let fingerprint = TerminalToolInputIdempotencyStore.Fingerprint(
                    actionGroup: TerminalToolInputIdempotencyStore.actionGroup(for: request.action),
                    bytes: bytes
                )
                switch inputIdempotency.begin(key: dedupKey, fingerprint: fingerprint, onSettled: { _, _ in }) {
                case .conflict:
                    throw TerminalAIControlError.idempotencyConflict
                case .duplicateCompleted, .duplicateInFlight:
                    var reply = TerminalToolResponse(
                        id: request.id,
                        ok: true,
                        snapshotSequence: snapshotSequence,
                        action: request.action,
                        tabID: targetTab.id.uuidString,
                        message: L10n.format("tools.response.input_sent", targetTab.tabTitle),
                        error: nil
                    )
                    reply.deduplicated = true
                    reply.submitted = submittedFlag
                    return reply
                case .execute:
                    do {
                        let tab = try workspace.sendToolInput(to: targetTab.id.uuidString, bytes: bytes, owner: request.controlID)
                        inputIdempotency.finish(key: dedupKey, result: .success(()))
                        var reply = TerminalToolResponse(
                            id: request.id,
                            ok: true,
                            snapshotSequence: snapshotSequence,
                            action: request.action,
                            tabID: tab.id.uuidString,
                            message: L10n.format("tools.response.input_sent", tab.tabTitle),
                            error: nil
                        )
                        reply.submitted = submittedFlag
                        return reply
                    } catch {
                        inputIdempotency.finish(key: dedupKey, result: .failure(error))
                        throw error
                    }
                }
            } catch {
                let resolvedTab = try? workspace.toolTab(matching: request.tab)
                var reply = TerminalToolResponse(
                    id: request.id,
                    ok: false,
                    snapshotSequence: snapshotSequence,
                    action: request.action,
                    tabID: resolvedTab?.id.uuidString,
                    message: nil,
                    error: error.localizedDescription
                )
                if let resolvedTab {
                    populateControlMetadata(on: &reply, tab: resolvedTab, owner: request.controlID, failure: error)
                }
                return reply
            }
        default:
            return TerminalToolResponse(
                id: request.id,
                ok: false,
                snapshotSequence: snapshotSequence,
                action: request.action,
                message: nil,
                error: L10n.format("tools.error.unknown_action", request.action)
            )
        }
    }

    /// Scoped playback: runtime is the authority for contexts, the App pins the
    /// target and recording version, and every queued step re-resolves the token.
    private func scopedShortcutPlayback(_ request: TerminalToolRequest, shortcut: TerminalShortcut,
                                        workspace: TerminalWorkspace,
                                        reply: TerminalShortcutAutomationReply) -> TerminalToolResponse {
        func denied() -> TerminalToolResponse {
            TerminalToolResponse(id: request.id, ok: false, snapshotSequence: snapshotSequence,
                action: request.action, message: nil, error: TerminalToolError.accessDenied.localizedDescription)
        }
        guard workspace.preferences?.toolBridgeWritesEnabled == true,
              let tab = try? workspace.toolTab(matching: request.tab),
              let handle = tab.controller.runtimeHandle,
              let info = handle.info, handle.connected, info.running,
              let safety = info.executionSafety,
              let identity = principal(for: request), case .token = identity,
              identity.allows(recording: shortcut.id, access: .play),
              identity.allowsExecution(in: safety, generation: info.generation) else {
            return denied()
        }
        let pinnedGeneration = info.generation, pinnedEpoch = info.controlEpoch
        let pinnedVersion = shortcut.updatedAt
        let labels = shortcut.assignedSafetyContexts
        let requestID = request.id, action = request.action, title = shortcut.title
        guard case .token(let identityRecord) = identity else { return denied() }
        let pinnedExecutionIdentity: TerminalRuntimeExecutionIdentity
        do {
            guard let runtime = try identity.runtimeExecutionIdentity(connectionID: identityRecord.id, recording: shortcut) else {
                return denied()
            }
            pinnedExecutionIdentity = runtime
        } catch { return denied() }
        func stillAuthorized() -> Bool {
            guard let fresh = principal(for: request), case .token = fresh,
                  fresh.allows(recording: shortcut.id, access: .play),
                  let current = handle.info, current.generation == pinnedGeneration,
                  current.controlEpoch == pinnedEpoch, shortcut.updatedAt == pinnedVersion,
                  (try? shortcut.executionFingerprint()) == pinnedExecutionIdentity.recordingDigest,
                  let currentSafety = current.executionSafety else { return false }
            return fresh.allowsExecution(in: currentSafety, generation: current.generation)
        }
        func start() {
            workspace.playAutomationShortcut(shortcut, in: tab.id.uuidString, wait: 45, validateStep: {
                guard stillAuthorized() else { throw TerminalExecutionSafetyError.denied }
            }, executionIdentity: pinnedExecutionIdentity) { [weak self] result in
                guard let self else { reply.finish(.failure(.authenticationCancelled)); return }
                switch result {
                case .success(let played):
                    reply.finish(.success(TerminalToolResponse(id: requestID, ok: true,
                        snapshotSequence: self.snapshotSequence, action: action, tabID: played.id.uuidString,
                        message: L10n.format("tools.response.shortcut_played", title), error: nil)))
                case .failure(let error): reply.finish(.failure(error))
                }
            }
        }
        if labels.isEmpty {
            start()
        } else {
            handle.assignExecutionContexts(labels) { result in
                guard case .success = result, stillAuthorized() else {
                    reply.finish(.failure(.notPlayable)); return
                }
                start()
            }
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let settled = reply.await(seconds: 60)
            DispatchQueue.main.async {
                guard let self else { return }
                switch settled {
                case .success(let response): self.write(response: response)
                case .failure(let error):
                    self.write(response: TerminalToolResponse(id: requestID, ok: false,
                        snapshotSequence: self.snapshotSequence, action: action, message: nil,
                        error: error.localizedDescription))
                }
            }
        }
        return TerminalToolResponse(id: requestID, ok: true, snapshotSequence: snapshotSequence,
            action: action, message: L10n.format("tools.response.shortcut_authentication_required", title),
            error: nil)
    }

    private func saveShortcut(_ request: TerminalToolRequest, workspace: TerminalWorkspace) -> TerminalToolResponse {
        func rejected(_ error: Error) -> TerminalToolResponse {
            TerminalToolResponse(
                id: request.id,
                ok: false,
                snapshotSequence: snapshotSequence,
                action: request.action,
                message: nil,
                error: error.localizedDescription
            )
        }

        let title = request.shortcut?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let targetTitle = request.replace?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var target: TerminalShortcut?
        if !targetTitle.isEmpty {
            let matches = workspace.shortcuts.filter {
                $0.title == targetTitle || $0.title.localizedCaseInsensitiveCompare(targetTitle) == .orderedSame
            }
            guard let match = matches.first else {
                return rejected(TerminalShortcutDraftError.targetNotFound(targetTitle))
            }
            guard matches.count == 1 else {
                return rejected(TerminalShortcutDraftError.ambiguousTarget(targetTitle))
            }
            target = match
        }

        let otherTitles = workspace.shortcuts
            .filter { $0.id != target?.id }
            .map(\.title)
        let shortcut: TerminalShortcut
        do {
            shortcut = try TerminalShortcutDraft.make(
                title: title,
                steps: request.steps ?? [],
                replacing: target,
                existingTitles: otherTitles,
                requiresUserAuthentication: request.requiresUserAuthentication,
                allowsAutomationPlayback: request.allowsAutomationPlayback
            )
        } catch {
            return rejected(error)
        }

        guard workspace.upsertShortcut(shortcut) else {
            return rejected(MuseTermSecretError.storage(.unavailable))
        }
        let saved = workspace.shortcuts.first { $0.id == shortcut.id } ?? shortcut
        return TerminalToolResponse(
            id: request.id,
            ok: true,
            snapshotSequence: snapshotSequence,
            action: request.action,
            shortcuts: [TerminalToolShortcutSummary(shortcut: saved, canPlay: MuseTermScriptingPolicy.canPlay(saved))],
            message: L10n.format("tools.response.shortcut_saved", saved.title),
            error: nil
        )
    }

    private func write(response: TerminalToolResponse) {
        do {
            let data = try TerminalSecretBoundary.redactJSON(encoder.encode(response), prettyPrinted: true)
            let url = location.responseDirectory.appendingPathComponent("\(response.id).json")
            try TerminalToolPrivateWriter.write(data, to: url)
        } catch {
            NSLog("MuseTerm tool bridge failed to write response: \(error.localizedDescription)")
        }
    }

    private static let writeActions: Set<String> = [
        "preview",
        "takeover_tab", "renew_tab_control", "resume_tab_control", "release_tab",
        "create_tab",
        "open_ssh_profile",
        "play_shortcut",
        "save_shortcut",
        PlaybookDraftTool.action,
        "input",
        "send_text",
        "send_key",
        "send_mouse",
        "start_session_tunnel",
        "stop_session_tunnel"
    ]
}

struct TerminalToolStateWriteThrottle {
    let minimumInterval: TimeInterval

    private var lastWrittenSignature: Int?
    private var lastWriteDate: Date?

    init(minimumInterval: TimeInterval) {
        self.minimumInterval = minimumInterval
    }

    mutating func shouldWrite(
        signature: Int,
        force: Bool,
        now: Date,
        minimumIntervalOverride: TimeInterval? = nil
    ) -> Bool {
        guard force || signature != lastWrittenSignature else { return false }

        let interval = minimumIntervalOverride ?? minimumInterval
        if !force,
           let lastWriteDate,
           now.timeIntervalSince(lastWriteDate) < interval {
            return false
        }

        lastWrittenSignature = signature
        lastWriteDate = now
        return true
    }
}

struct TerminalToolRealtimeActivityWindow {
    let activeDuration: TimeInterval
    private(set) var lastActivityDate: Date?

    init(activeDuration: TimeInterval = 60) {
        self.activeDuration = activeDuration
    }

    mutating func recordActivity(at now: Date) {
        lastActivityDate = now
    }

    mutating func reset() {
        lastActivityDate = nil
    }

    func isActive(at now: Date) -> Bool {
        guard let lastActivityDate else { return false }
        let elapsed = now.timeIntervalSince(lastActivityDate)
        return elapsed >= 0 && elapsed < activeDuration
    }
}

enum TerminalToolError: LocalizedError {
    case plaintextSecret
    case accessDenied
    case tabNotFound(String)
    case processUnavailable
    case sessionTunnelActive
    case sessionTunnelNotActive
    case invalidMouseButton
    case mousePositionOutOfBounds
    case mouseCoordinateNotRepresentable
    case mousePixelCoordinatesUnavailable
    case mouseReportingUnavailable

    var errorDescription: String? {
        switch self {
        case .plaintextSecret: return TerminalSecretBoundary.rejectionCode
        case .accessDenied: return L10n.string("tools.error.access_denied")
        case .tabNotFound(let selector):
            return L10n.format("tools.error.tab_not_found", selector)
        case .processUnavailable:
            return L10n.string("tools.error.process_unavailable")
        case .sessionTunnelActive:
            return L10n.string("tools.error.session_tunnel_active")
        case .sessionTunnelNotActive:
            return L10n.string("tools.error.session_tunnel_not_active")
        case .invalidMouseButton:
            return L10n.string("tools.error.invalid_mouse_button")
        case .mousePositionOutOfBounds:
            return L10n.string("tools.error.mouse_position_out_of_bounds")
        case .mouseCoordinateNotRepresentable:
            return L10n.string("tools.error.mouse_coordinate_not_representable")
        case .mousePixelCoordinatesUnavailable:
            return L10n.string("tools.error.mouse_pixel_coordinates_unavailable")
        case .mouseReportingUnavailable:
            return L10n.string("tools.error.mouse_reporting_unavailable")
        }
    }
}
