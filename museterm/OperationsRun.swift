import Combine
import Foundation

struct OpsTarget: Identifiable {
    let id: UUID
    let title: String
    let environment: TerminalEnvironmentKind
    let profile: SSHConnectionProfile?
    let generation: UUID?
    let identity: OpsIdentity?
    let inputRevision: UUID?

    init(profile: SSHConnectionProfile) {
        id = profile.id
        let endpoint = "\(profile.target):\(profile.port)"
        title = profile.displayName == profile.target ? endpoint : "\(profile.displayName) · \(endpoint)"
        environment = profile.environment
        self.profile = profile
        generation = nil
        identity = nil
        inputRevision = nil
    }

    init(tab: TerminalSession) {
        id = tab.id
        identity = tab.playbookChannel.identity
        inputRevision = tab.playbookChannel.inputRevision
        title = identity.map { "\(tab.tabTitle) · \($0.user)@\($0.host)" } ?? tab.tabTitle
        environment = tab.environment
        profile = nil
        generation = tab.processRunID
    }
}

struct OpsStep: Identifiable {
    let id = UUID()
    let name: String
    let command: String
    let delay: Int
    let metric: OpsMetric?

    func makeCommand() -> OpsCommand { OpsCommand(text: command, metric: metric) }
}

struct OpsPlan: Identifiable {
    let id = UUID()
    let title: String
    let targets: [OpsTarget]
    let steps: [OpsStep]
    let health: Bool
    var customerID: UUID?
    var scheduleID: UUID?

    init(playbook: TerminalAutomationPlaybook, profiles: [SSHConnectionProfile], selected: TerminalSession?) throws {
        let resolved = playbook.resolvingTargets(in: profiles)
        try resolved.validate(availableProfileIDs: Set(profiles.map(\.id)))
        title = resolved.title
        health = false
        targets = try resolved.targets.map { target in
            switch target {
            case .selectedTab:
                guard let selected else { throw OpsFailure.notReady }
                return OpsTarget(tab: selected)
            case .sshProfile(let id):
                guard let profile = profiles.first(where: { $0.id == id }) else { throw OpsFailure.changed }
                return OpsTarget(profile: profile)
            case .sshProfileName(let name): throw TerminalAutomationPlaybookError.missingTarget(name)
            }
        }
        steps = try resolved.withDefaultStepNames().steps.enumerated().map { index, step in
            let text = resolved.renderedCommand(step.command)
            guard !TerminalSecretBoundary.rejectsInput(Array(text.utf8)) else { throw OpsFailure.invalid }
            let item = OpsStep(name: step.name, command: text, delay: index == 0 ? 0 : step.delayMilliseconds, metric: nil)
            _ = try item.makeCommand().wire()
            return item
        }
    }

    var rules: [String] {
        let selected = Set(steps.compactMap { $0.metric?.template })
        return OpsTemplate.allCases.filter(selected.contains).map { $0.hint }
    }

    init(healthProfiles: [SSHConnectionProfile], selection: OpsHealthSelection = .init()) {
        title = L10n.string("ops.health")
        health = true
        var seen = Set<UUID>()
        targets = healthProfiles.filter { seen.insert($0.id).inserted }.map { OpsTarget(profile: $0) }
        steps = selection.metrics.map { OpsStep(name: $0.title, command: $0.command, delay: 0, metric: $0) }
    }
}

nonisolated enum OpsStatus: Equatable, Codable, Sendable {
    case queued, running, passed, review, skipped, incomplete, noRunningContainers
    case unavailable(OpsProbeIssue)
    case failed(Int32)
    case stopped(OpsFailure)

    var needsReview: Bool { self == .review || self == .noRunningContainers }

    var label: String {
        switch self {
        case .incomplete: return L10n.string("ops.incomplete")
        case .unavailable(let reason): return reason.label
        case .noRunningContainers: return L10n.string("ops.docker.empty")
        case .queued: return L10n.string("ops.queued")
        case .running: return L10n.string("ops.running")
        case .passed: return L10n.string("ops.passed")
        case .review: return L10n.string("ops.review")
        case .skipped: return L10n.string("ops.skipped")
        case .failed(let code): return L10n.format("ops.exit", code)
        case .stopped(let failure): return failure.localizedDescription
        }
    }
}

struct OpsStepResult: Equatable {
    static let threshold = 90
    var status: OpsStatus = .queued
    var reading: Int?
    private var formattedReading: String?

    init() {}

    init(receipt: OpsReceipt, metric: OpsMetric?) {
        guard receipt.code == 0 else {
            status = metric?.failure(receipt.code) ?? .failed(receipt.code)
            return
        }
        guard let metric else { status = .passed; return }
        guard let value = receipt.reading else { status = .stopped(.unverified); return }
        status = metric.status(for: value)
        guard status == .passed || status.needsReview else { return }
        reading = value
        formattedReading = metric.display(value)
    }

    var label: String { formattedReading.map { "\($0) · \(status.label)" } ?? status.label }
}

struct OpsRow: Identifiable {
    let target: OpsTarget
    var id: UUID { target.id }
    var results: [OpsStepResult]
    var status: OpsStatus = .queued

    mutating func finish() {
        if results.contains(where: { $0.status != .passed && !$0.status.needsReview }) {
            status = .incomplete
        } else {
            status = results.contains { $0.status.needsReview } ? .review : .passed
        }
    }

    mutating func stop(_ reason: OpsStatus, at index: Int) {
        status = reason
        results[index].status = reason
        for next in results.indices where results[next].status == .queued { results[next].status = .skipped }
    }
}

@MainActor
protocol OpsTransport: AnyObject {
    func prepare(timeout: Duration) async throws
    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt
    func release()
}

@MainActor
final class OperationsRun: ObservableObject {
    static let concurrentTargets = 4
    @Published private(set) var rows: [OpsRow] = []
    @Published private(set) var plan: OpsPlan?
    @Published private(set) var running = false
    private(set) var startedAt = Date()
    private var jobs: [Task<Void, Never>] = []
    private var remaining = 0
    let history: OpsHistory
    private(set) var lastSnapshotID: UUID?

    init(history: OpsHistory = .shared) {
        self.history = history
    }

    var summary: String {
        let complete = rows.filter { $0.status == .passed || $0.status == .review }.count
        let review = rows.filter { $0.results.contains { $0.status.needsReview } }.count
        return L10n.format("ops.summary", complete, rows.count, review)
    }

    func start(_ plan: OpsPlan, workspace: TerminalWorkspace, store: SSHConnectionStore, seconds: Int) {
        let rules = workspace.preferences?.customDangerousCommandRules ?? ""
        start(plan, timeout: .seconds(seconds)) { [weak workspace, weak store] target in
            guard let workspace, let store else { throw OpsFailure.changed }
            return try TabOpsTransport(target: target, health: plan.health, workspace: workspace,
                                       store: store, approvedRules: rules)
        }
    }

    func start(_ plan: OpsPlan, timeout: Duration, connect: @escaping (OpsTarget) throws -> OpsTransport) {
        guard !running, !plan.targets.isEmpty, !plan.steps.isEmpty else { return }
        ProductUsage.shared.record(plan.health ? .check : .playbook)
        self.plan = plan
        lastSnapshotID = nil
        startedAt = Date()
        rows = plan.targets.map { OpsRow(target: $0, results: Array(repeating: .init(), count: plan.steps.count)) }
        running = true
        remaining = min(rows.count, Self.concurrentTargets)
        var next = 0
        jobs = (0..<remaining).map { _ in
            Task { @MainActor in
                while next < self.rows.count {
                    let index = next
                    next += 1
                    await self.execute(index, steps: plan.steps, timeout: timeout, connect: connect)
                }
                self.remaining -= 1
                if self.remaining == 0 {
                    if let snapshot = OpsSnapshot.capture(plan, rows: self.rows, startedAt: self.startedAt) {
                        self.lastSnapshotID = snapshot.id
                        self.history.append(snapshot)
                    }
                    self.running = false
                    self.jobs.removeAll()
                }
            }
        }
    }

    func cancel() { jobs.forEach { $0.cancel() } }

    private func execute(_ index: Int, steps: [OpsStep], timeout: Duration, connect: (OpsTarget) throws -> OpsTransport) async {
        var current = 0
        do {
            try Task.checkCancellation()
            rows[index].status = .running
            let transport = try connect(rows[index].target)
            defer { transport.release() }
            try await transport.prepare(timeout: timeout)
            for (offset, step) in steps.enumerated() {
                current = offset
                if step.delay > 0 { try await Task.sleep(for: .milliseconds(step.delay)) }
                try Task.checkCancellation()
                rows[index].results[offset].status = .running
                let receipt = try await transport.perform(step.makeCommand(), timeout: timeout)
                try Task.checkCancellation()
                let result = OpsStepResult(receipt: receipt, metric: step.metric)
                rows[index].results[offset] = result
                // Only an acknowledged, non-zero exit from an independent optional
                // probe may continue. Playbooks and uncertain receipts still stop.
                if let metric = step.metric, metric.template != .resources, receipt.code != 0 { continue }
                guard result.status == .passed || result.status.needsReview else {
                    rows[index].stop(result.status, at: offset)
                    return
                }
            }
            rows[index].finish()
        } catch {
            let reason = Task.isCancelled ? OpsFailure.cancelled : error as? OpsFailure ?? .unverified
            rows[index].stop(.stopped(reason), at: current)
        }
    }

    // Leave hostnames, profile names, user commands and shell output out of the export.
    var report: String {
        guard let plan, plan.health else { return "" }
        var lines = ["# \(plan.title)", ISO8601DateFormatter().string(from: startedAt), summary,
                     ""] + plan.rules.map { "- " + $0 }
        for (index, row) in rows.enumerated() {
            lines.append("\n## \(L10n.format("ops.server", index + 1)) · \(row.status.label)")
            for (step, result) in zip(plan.steps, row.results) { lines.append("- \(step.name) · \(result.label)") }
        }
        return lines.joined(separator: "\n")
    }
}
