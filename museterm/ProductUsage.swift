import AppKit
import Combine
import Foundation

nonisolated enum UsageSource: String, Codable, CaseIterable {
    case unknown, website, homebrew, github
}

nonisolated enum UsageFeature: String, Codable {
    case firstOpen = "first_open"
    case existing, upgrade, active, local, ssh, transfer, claude, codex, mcp, playbook, check, report, trial, checkout, license

    var isInstallation: Bool { self == .firstOpen || self == .existing }
}

nonisolated struct UsageDay: Codable, Equatable {
    let day: String
    let version: String
    let name: UsageFeature
    let channel: UsageSource

    static func utc(_ date: Date) -> String {
        String(date.ISO8601Format().prefix(10))
    }
}

nonisolated struct UsageRequest: Encodable {
    let install_id: UUID
    let events: [UsageDay]?

    struct Response: Decodable {
        let code: Int
        let data: Flags
        struct Flags: Decodable { let stored: Bool; let deleted: Bool }
    }

    func accepted(status: Int, body: Data) -> Bool {
        guard status == 200, let ack = try? JSONDecoder().decode(Response.self, from: body),
              ack.code == 0 else { return false }
        return events == nil ? ack.data.deleted && !ack.data.stored : ack.data.stored && !ack.data.deleted
    }

    func send() async throws -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config, delegate: UsageRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let root = URL(string: "https://og.niuwoai.com/api/v1/public/telemetry/museterm")!
        var request = URLRequest(url: root.appendingPathComponent(events == nil ? "forget" : "events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(self)
        let (body, response) = try await session.data(for: request)
        return accepted(status: (response as? HTTPURLResponse)?.statusCode ?? 0, body: body)
    }
}

private nonisolated final class UsageRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

nonisolated struct UsageLedger: Codable {
    var decided = false
    // The v1 key "enabled" always means explicit permission for detailed events.
    var enabled = false
    var deleting = false
    private var installationEnabled: Bool?
    private(set) var initialFresh: Bool?
    var id: UUID?
    var source = UsageSource.unknown
    var version = ""
    var pending = [UsageDay]()
    private var day = ""
    private var seen = Set<UsageFeature>()

    // A missing field in a decided v1 ledger must preserve the user's choice.
    var sharesInstallation: Bool { !deleting && (installationEnabled ?? (!decided || enabled)) }
    var needsNotice: Bool { !decided && sharesInstallation && id == nil }

    mutating func prepareNotice(fresh: Bool) {
        guard needsNotice, initialFresh == nil else { return }
        initialFresh = fresh
    }

    mutating func enableInstallation(now: Date, release: String) {
        guard !deleting else { return }
        let first = !decided && initialFresh == true
        initialFresh = nil
        decided = true
        installationEnabled = true
        guard id == nil else { return }
        id = UUID()
        version = release
        pending.append(UsageDay(day: UsageDay.utc(now), version: release,
                                name: first ? .firstOpen : .existing, channel: source))
    }

    mutating func enroll(fresh: Bool, channel: UsageSource, now: Date, release: String) {
        guard !deleting, !enabled else { return }
        prepareNotice(fresh: fresh)
        if source == .unknown { source = channel }
        enableInstallation(now: now, release: release)
        enabled = true
        version = release
        record(.active, now: now, release: release)
    }

    mutating func stopDetails() {
        enabled = false
        installationEnabled = true
        pending.removeAll { !$0.name.isInstallation }
    }

    mutating func stop(erase: Bool) {
        enabled = false
        installationEnabled = false
        initialFresh = nil
        decided = true
        pending = []
        if erase && id != nil { deleting = true }
    }

    mutating func prune(_ now: Date) {
        let earliest = UsageDay.utc(now.addingTimeInterval(-7 * 86400))
        let latest = UsageDay.utc(now)
        pending.removeAll { $0.day < earliest || $0.day > latest }
    }

    @discardableResult
    mutating func record(_ feature: UsageFeature, now: Date, release: String) -> Bool {
        guard enabled, id != nil, !deleting, !feature.isInstallation else { return false }
        let today = UsageDay.utc(now)
        if today != day {
            day = today
            seen.removeAll()
            prune(now)
        }
        guard seen.insert(feature).inserted else { return false }
        pending.append(UsageDay(day: day, version: release, name: feature, channel: source))
        return true
    }

    mutating func resume(now: Date, release: String) {
        guard enabled else { return }
        if version != release {
            if release.compare(version, options: .numeric) == .orderedDescending {
                record(.upgrade, now: now, release: release)
            }
            version = release
        }
        record(.active, now: now, release: release)
    }

    var next: UsageRequest? {
        guard let id else { return nil }
        if deleting { return UsageRequest(install_id: id, events: nil) }
        guard sharesInstallation else { return nil }
        let allowed = enabled ? pending : pending.filter { $0.name.isInstallation }
        guard !allowed.isEmpty else { return nil }
        return UsageRequest(install_id: id, events: Array(allowed.prefix(64)))
    }

    mutating func confirm(_ request: UsageRequest) {
        guard request.install_id == id else { return }
        if let events = request.events {
            pending.removeAll { events.contains($0) }
        } else if deleting {
            self = UsageLedger()
            decided = true
        }
    }
}

// Only the interactive app calls start(). Tests and the unattended helper cannot opt in or transmit.
@MainActor
final class ProductUsage: ObservableObject {
    static let shared = ProductUsage()
    private let key = "privacy.productUsage.v1"
    @Published private(set) var ledger = UsageLedger()
    @Published private(set) var retrying = false
    @Published private(set) var erased = false
    @Published private(set) var started = false
    private var fresh = false
    private var worker: Task<Void, Never>?
    private var delay = 30

    func inspectBeforeLaunch() {
        guard let bundle = Bundle.main.bundleIdentifier else { return }
        let domain = UserDefaults.standard.persistentDomain(forName: bundle) ?? [:]
        fresh = !domain.keys.contains { $0.hasPrefix("terminal.") || $0.hasPrefix("NSWindow Frame ") ||
            $0 == "plugin.guide.hasShownFirstLaunchModal.v1" || $0 == "diagnostics.performanceInstallID" ||
            $0 == "SUHasLaunchedBefore" || $0 == key }
    }

    func start() {
        guard !started, ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil,
              !CommandLine.arguments.contains(where: { $0.hasPrefix("-ui-testing-") }) else { return }
        if let data = UserDefaults.standard.data(forKey: key) {
            guard let saved = try? JSONDecoder().decode(UsageLedger.self, from: data) else { return }
            ledger = saved
        }
        ledger.prepareNotice(fresh: fresh)
        started = true
        ledger.resume(now: Date(), release: AppVersion.value)
        persistAndSend()
    }

    func finishNotice() {
        guard started, ledger.needsNotice else { return }
        setInstallation(true)
    }

    func setInstallation(_ on: Bool) {
        guard started, !ledger.deleting else { return }
        guard on else { stop(); return }
        erased = false
        ledger.enableInstallation(now: Date(), release: AppVersion.value)
        persistAndSend()
    }

    func prompt() {
        guard started, !ledger.deleting, !ledger.enabled else { return }
        let alert = NSAlert()
        alert.messageText = L10n.string("usage.title")
        alert.informativeText = L10n.string("usage.help")
        alert.addButton(withTitle: L10n.string("usage.skip"))
        alert.addButton(withTitle: L10n.string("usage.allow"))
        let picker = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 290, height: 26))
        picker.addItems(withTitles: UsageSource.allCases.map { L10n.string("usage.source." + $0.rawValue) })
        if ledger.source == .unknown { alert.accessoryView = picker }
        if alert.runModal() == .alertSecondButtonReturn {
            erased = false
            ledger.enroll(fresh: fresh, channel: UsageSource.allCases[picker.indexOfSelectedItem],
                          now: Date(), release: AppVersion.value)
            persistAndSend()
        }
    }

    private func cancelWorker() {
        worker?.cancel()
        worker = nil
        retrying = false
        delay = 30
    }

    func stopDetails() {
        guard started, ledger.enabled else { return }
        cancelWorker()
        ledger.stopDetails()
        persistAndSend()
    }

    func stop(erase: Bool = false) {
        guard started else { return }
        cancelWorker()
        ledger.stop(erase: erase)
        persistAndSend()
    }

    func record(_ name: UsageFeature) {
        guard started, ledger.enabled else { return }
        // Avoid publishing changes on every keystroke/command, especially from agent state updates.
        var next = ledger
        guard next.record(name, now: Date(), release: AppVersion.value) else { return }
        ledger = next
        persistAndSend()
    }

    private func persistAndSend() {
        ledger.prune(Date())
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        UserDefaults.standard.set(data, forKey: key)
        guard worker == nil, let request = ledger.next else { return }
        let wait = retrying ? delay : (ledger.deleting ? 0 : 2)
        worker = Task {
            let success: Bool
            do {
                try await Task.sleep(for: .seconds(wait))
                if let first = request.events?.first, first.day < UsageDay.utc(Date().addingTimeInterval(-7 * 86400)) {
                    worker = nil
                    persistAndSend()
                    return
                }
                success = try await request.send()
            } catch {
                success = false
            }
            guard !Task.isCancelled else { return }
            worker = nil
            retrying = !success
            if success {
                ledger.confirm(request)
                erased = request.events == nil
                delay = 30
            } else {
                delay = min(delay * 2, 3600)
            }
            persistAndSend()
        }
    }
}
