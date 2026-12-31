import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import museterm

@MainActor
private final class OpsArchiveTransport: OpsTransport {
    var results: [OpsReceipt]
    init(_ values: [Int]) { results = values.map { .init(code: 0, reading: $0) } }
    func prepare(timeout: Duration) async throws {}
    func perform(_ command: OpsCommand, timeout: Duration) async throws -> OpsReceipt {
        guard !results.isEmpty else { throw OpsFailure.disconnected }
        return results.removeFirst()
    }
    func release() {}
}

@MainActor
final class OpsHistoryTests: XCTestCase {
    private let a = SSHConnectionProfile(name: "customer-alpha", host: "one.example", user: "private-user")
    private let b = SSHConnectionProfile(name: "customer-beta", host: "two.example")
    private var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ops-history-\(a.id)")
    }

    private func cleanup() {
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        do { try FileManager.default.removeItem(at: root) } catch { XCTFail("Cleanup failed") }
    }

    private func snapshot(_ targets: [SSHConnectionProfile], _ readings: [[Int]], offset: TimeInterval = 0,
                          selection: OpsHealthSelection = .init()) throws -> OpsSnapshot {
        let plan = OpsPlan(healthProfiles: targets, selection: selection)
        let rows = zip(plan.targets, readings).map { target, values in
            let results = zip(plan.steps, values).map { step, value in
                OpsStepResult(receipt: .init(code: value < 0 ? 1 : 0, reading: value < 0 ? nil : value), metric: step.metric)
            }
            var row = OpsRow(target: target, results: results)
            row.finish()
            return row
        }
        let start = Date(timeIntervalSince1970: 1_800_000_000 + offset)
        let snapshot = try XCTUnwrap(OpsSnapshot.capture(plan, rows: rows, startedAt: start))
        return OpsSnapshot(id: snapshot.id, startedAt: start, finishedAt: start.addingTimeInterval(1), hosts: snapshot.hosts)
    }

    private func execute(_ plan: OpsPlan, history: OpsHistory, values: [Int]) async throws {
        let run = OperationsRun(history: history)
        run.start(plan, timeout: .seconds(1)) { _ in OpsArchiveTransport(values) }
        let deadline = ContinuousClock.now + .seconds(3)
        while run.running {
            if ContinuousClock.now >= deadline { throw OpsFailure.timeout }
            try await Task.sleep(for: .milliseconds(10))
        }
        await history.flush()
    }

    func testRunArchivesPartialCheckButNeverPlaybookOrSensitiveData() async throws {
        defer { cleanup() }
        let file = root.appendingPathComponent("history.json")
        let history = OpsHistory(file: file)
        let choice = OpsHealthSelection(templates: [.nginx, .certificate], certificatePath: "/etc/customer-alpha.pem")
        try await execute(OpsPlan(healthProfiles: [a], selection: choice), history: history, values: [3])
        let playbook = TerminalAutomationPlaybook(title: "local-playbook", targets: [.sshProfile(a.id)],
                                                  steps: [.init(command: "printf private-command")])
        try await execute(OpsPlan(playbook: playbook, profiles: [a], selected: nil), history: history, values: [1])
        XCTAssertNil(history.error)
        let reopened = OpsHistory(file: file)
        await reopened.flush()
        XCTAssertEqual(reopened.entries.count, 1)
        let host = try XCTUnwrap(reopened.entries.first?.hosts.first)
        XCTAssertEqual(host.samples.map(\.status), [.passed, .stopped(.disconnected)])
        XCTAssertEqual(host.currentTitle([a]), a.displayName)
        let json = try String(contentsOf: file, encoding: .utf8)
        for secret in [a.host, a.name, a.user, choice.certificatePath, "private-command", "openssl", "local-playbook"] {
            XCTAssertFalse(json.contains(secret))
        }
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
        reopened.delete(try XCTUnwrap(reopened.entries.first?.id))
        await reopened.flush()
        let afterDeletion = OpsHistory(file: file)
        await afterDeletion.flush()
        XCTAssertTrue(afterDeletion.entries.isEmpty)
        XCTAssertNil(afterDeletion.error)
    }

    func testSerializedRetentionKeepsLatestChecks() async throws {
        defer { cleanup() }
        let file = root.appendingPathComponent("checks.json")
        let history = OpsHistory(file: file)
        for index in 0...OpsHistory.limit {
            history.append(try snapshot([a], [[index, 1, 2]], offset: Double(index) * 5))
        }
        await history.flush()
        let reopened = OpsHistory(file: file)
        await reopened.flush()
        XCTAssertEqual(reopened.entries.count, OpsHistory.limit)
        XCTAssertEqual(reopened.entries.first?.hosts.first?.samples.first?.value, 100)
        XCTAssertEqual(reopened.entries.last?.hosts.first?.samples.first?.value, 1)
    }

    func testCorruptHistoryNeverOverwritten() async throws {
        defer { cleanup() }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("history.json")
        try Data("broken".utf8).write(to: file)
        let history = OpsHistory(file: file)
        history.append(try snapshot([a], [[1, 2, 3]]))
        await history.flush()
        XCTAssertNotNil(history.error)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: file), Data("broken".utf8))
    }

    func testDiffMatchesReorderedTargetsAndDoesNotTreatMissingAsRecovery() throws {
        let before = try snapshot([a, b], [[89, 95, 99], [15, 10, 30]])
        let after = try snapshot([b, a], [[16, 10, 31], [91, 50, -1]], offset: 10)
        let comparison = OpsComparison(after, baseline: before)
        XCTAssertEqual(comparison.hosts[0].findings.map(\.change), [.changed, .same, .changed])
        let second = comparison.hosts[1].findings
        XCTAssertEqual(second.map(\.change), [.newIssue, .recovered, .missing])
        XCTAssertEqual(second[0].delta, L10n.format("ops.delta.points", "+2"))
        XCTAssertNil(second[2].delta)
        XCTAssertEqual(comparison.issues.count, 2)
        XCTAssertNil(OpsComparison(before, baseline: after).baseline)
        let one = OpsComparison(after, baseline: before, including: [b.id])
        XCTAssertEqual(one.hosts.count, 1)
        XCTAssertTrue(one.issues.isEmpty)
        XCTAssertTrue(OpsAnalysisRequest(one).evidence.isEmpty)
    }

    func testRenamesAreComparableButChangedEndpointsAndCertificatesAreNot() throws {
        var renamed = a
        renamed.name = "renamed"
        var moved = a
        moved.port += 1
        let prior = try snapshot([a], [[1, 2, 3]])
        let same = try snapshot([renamed], [[4, 5, 6]], offset: 20)
        let changed = try snapshot([moved], [[4, 5, 6]], offset: 20)
        XCTAssertEqual(OpsComparison.candidates(for: same, in: [prior]), [prior])
        XCTAssertTrue(OpsComparison.candidates(for: changed, in: [prior]).isEmpty)
        XCTAssertNil(prior.hosts.first?.currentTitle([moved]))
        let first = OpsHealthSelection(templates: [.certificate], certificatePath: "/etc/first.pem")
        let other = OpsHealthSelection(templates: [.certificate], certificatePath: "/etc/other.pem")
        let cert = try snapshot([a], [[5]], selection: first)
        let replacement = try snapshot([a], [[90]], offset: 40, selection: other)
        XCTAssertTrue(OpsComparison.candidates(for: replacement, in: [cert]).isEmpty)
        XCTAssertEqual(OpsComparison(replacement, baseline: cert).findings.first?.change, .first)
    }

    func testUnselectedTemplateIsOmittedAndNoLongerMeasuredHostIsCounted() throws {
        let prior = try snapshot([a, b], [[0, 1], [1, 2]], selection: .init(templates: [.docker, .nginx]))
        let current = try snapshot([a], [[1]], offset: 5, selection: .init(templates: [.nginx]))
        let diff = OpsComparison(current, baseline: prior)
        XCTAssertEqual(diff.findings.map(\.change), [.same, .omitted])
        XCTAssertEqual(diff.omittedHosts, 1)
    }

    func testAIUsesOnlySelectedEvidenceAndRejectsFabricatedOrDuplicateIDs() async throws {
        let current = try snapshot([a, b], [[93, 20, 1], [99, 10, 10]])
        let comparison = OpsComparison(current, baseline: nil, including: [a.id])
        let request = OpsAnalysisRequest(comparison)
        XCTAssertEqual(request.evidence.map(\.id), ["H1-M1"])
        for secret in [a.name, a.host, a.user, b.name, "99%", a.id.uuidString, current.id.uuidString] {
            XCTAssertFalse(request.prompt.contains(secret))
        }
        let item = #"{"id":"H1-M1","hypothesis":"Possible growth","check":"Check logs"}"#
        XCTAssertThrowsError(try request.parse("[\(item),\(item)]"))
        XCTAssertThrowsError(try request.parse("[\(item)]".replacingOccurrences(of: "H1", with: "H2")))
        XCTAssertThrowsError(try request.parse("[]"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpsModelFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = AIExplainClient(configuration: .init(provider: .openAI, providerName: "Test",
            model: "fixture", baseURL: "https://ops.invalid/v1", apiKey: ""), session: session)
        let advice = try await request.analyze(with: client)
        XCTAssertEqual(advice, try request.parse("[\(item)]"))
    }

    func testCancelledAnalysisCannotReplaceLaterAdvice() async throws {
        let analysis = OpsAnalysis()
        var pending: CheckedContinuation<[OpsAdvice], Never>?
        analysis.run { await withCheckedContinuation { pending = $0 } }
        for _ in 0..<200 where pending == nil { await Task.yield() }
        let callback = try XCTUnwrap(pending)
        let next = OpsAdvice(id: "new", hypothesis: "test", check: "check")
        analysis.run { [next] }
        callback.resume(returning: [])
        for _ in 0..<200 where analysis.running { await Task.yield() }
        XCTAssertEqual(analysis.advice, [next])
        XCTAssertFalse(analysis.approved)
    }

    func testPrintableDeliveryEscapesMarkupAndRequiresApprovalForAdvice() async throws {
        let current = try snapshot([a, b], [[94, 10, 20], [99, 0, 0]])
        let diff = OpsComparison(current, baseline: nil, including: [a.id])
        let advice = OpsAdvice(id: "H1-M1", hypothesis: "Model hypothesis", check: "Review growth")
        var draft = OpsDeliveryDetails(customer: "ACME <script>", author: "Team", notes: "<img src=x>",
                                       aliases: [a.id: "Web & API", b.id: "OTHER CLIENT"])
        let html = OpsDelivery(comparison: diff, details: draft, advice: [advice]).html
        XCTAssertTrue(html.contains("Web &amp; API"))
        XCTAssertTrue(html.contains("94%"))
        for secret in ["99%", "OTHER CLIENT", "<script>", "<img ", a.name, a.host, a.id.uuidString, advice.hypothesis] {
            XCTAssertFalse(html.contains(secret))
        }
        draft.includeAdvice = true
        let reviewed = OpsDelivery(comparison: diff, details: draft, advice: [advice]).html
        XCTAssertTrue(reviewed.contains(advice.hypothesis))
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 760, height: 960))
        let ready = expectation(description: "report loaded")
        let observer = OpsPreviewFixture { ready.fulfill() }
        view.navigationDelegate = observer
        view.loadHTMLString(reviewed, baseURL: nil)
        await fulfillment(of: [ready], timeout: 10)
        let pdf = try await view.pdf()
        XCTAssertTrue(pdf.starts(with: Data("%PDF".utf8)))
        XCTAssertGreaterThan(pdf.count, 1000)
    }

    func testSampleDeliveryUsesRealRendererAndReorderedFixtures() throws {
        let selection = OpsHealthSelection(templates: [.resources, .docker, .nginx, .certificate],
                                          certificatePath: "/etc/sample.pem")
        let before = try snapshot([b, a], [[23, 16, 94, 0, 2, 73], [84, 12, 46, 0, 2, 52]],
                                  offset: -2_600_000, selection: selection)
        let after = try snapshot([a, b], [[93, 12, 44, 0, 2, 45], [24, 16, 70, -1, 2, 66]],
                                 offset: -1_995_200, selection: selection)
        let diff = OpsComparison(after, baseline: before)
        let details = OpsDeliveryDetails(customer: L10n.string("ops.sample.customer"), author: L10n.string("ops.sample.author"),
            notes: L10n.string("ops.sample.notes"), aliases: [a.id: L10n.string("ops.sample.app"), b.id: L10n.string("ops.sample.worker")])
        let html = OpsDelivery(comparison: diff, details: details, advice: []).html
        XCTAssertTrue(html.contains(L10n.string("ops.change.recovered")))
        XCTAssertTrue(html.contains(L10n.string("ops.change.newIssue")))
        XCTAssertTrue(html.contains(L10n.string("ops.change.missing")))
        XCTAssertFalse(html.contains(selection.certificatePath))
        XCTAssertFalse(html.contains("ops."))
        let attachment = XCTAttachment(data: Data(html.utf8), uniformTypeIdentifier: "public.html")
        attachment.name = "MuseTerm-Delivery-Sample.html"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testNoRunningContainersAndUnverifiedDoNotBecomeZeroOrRecovery() throws {
        let sample = OpsSample(id: .docker, scope: nil, value: nil, status: .noRunningContainers)
        let missing = OpsSample(id: .docker, scope: nil, value: nil, status: .unavailable(.docker))
        let finding = OpsFinding(id: "H1-M1", measure: .docker, current: missing, prior: sample)
        XCTAssertEqual(finding.change, .missing)
        XCTAssertNil(finding.delta)
        XCTAssertTrue(finding.actionable)
    }

    func testHistorySheetMountsWithoutOpeningSSH() async throws {
        let history = OpsHistory(file: nil)
        history.append(try snapshot([a], [[90, 2, 3]]))
        await history.flush()
        let suite = "archive-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SSHConnectionStore(defaults: defaults)
        let workspace = TerminalWorkspace(automaticallyStartProcesses: false, profileStore: nil, deferInitialTab: true)
        let sheet = OpsHistorySheet(history: history, workspace: workspace, store: store, initial: nil)
        let view = NSHostingView(rootView: sheet)
        XCTAssertGreaterThan(view.fittingSize.width, 0)
        XCTAssertTrue(workspace.tabs.isEmpty)
    }
}

@MainActor
private final class OpsPreviewFixture: NSObject, WKNavigationDelegate {
    let callback: () -> Void
    init(_ callback: @escaping () -> Void) { self.callback = callback }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { callback() }
}

private final class OpsModelFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            let response = try XCTUnwrap(HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200,
                httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"]))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let content = #"[{"id":"H1-M1","hypothesis":"Possible growth","check":"Check logs"}]"#
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": content]]]])
            client?.urlProtocol(self, didLoad: Data("data: ".utf8) + data + Data("\n\ndata: [DONE]\n\n".utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
