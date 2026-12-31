import AppKit
import Combine
import Foundation

@MainActor
final class OpsAutomation: ObservableObject {
    typealias TransportFactory = @MainActor (SSHConnectionProfile, [OpsMetric], String, @escaping () -> Bool) throws -> OpsTransport
    static let shared: OpsAutomation = {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil ||
            Bundle.main.bundleIdentifier?.hasPrefix("im.some.museterm.goaltests") == true {
            return OpsAutomation(file: nil, history: OpsHistory(file: nil), profiles: { [] })
        }
        #endif
        return OpsAutomation(file: MuseTermLegacyCompatibility.directory("Ops").appendingPathComponent("automation-v1.json"),
                             history: .shared, profiles: { SSHConnectionStore().profiles }, needsLease: true)
    }()
    static let grace: TimeInterval = 300
    static let noticeLimit = 50
    @Published private(set) var state = OpsAutomationState()
    @Published private(set) var error: String?
    @Published private(set) var waiting = false
    private var pendingEntries = [OpsSnapshot]()
    private var pendingWork: Task<Void, Never>?
    var sendAlert: (OpsRoute, UUID, OpsNotice?) async throws -> Void = OpsExternal.send
    lazy var subscription = OpsSubscription.shared
    let run: OperationsRun
    private let file: URL?
    var reportRoot: URL? { file?.deletingLastPathComponent().appendingPathComponent("Reports") }
    private let profiles: () -> [SSHConnectionProfile]
    private let factory: TransportFactory
    private var ticker: Task<Void, Never>?
    private var cancelRequested = false
    var rules: () -> String = { "" }
    var deliver: (OpsNotice) -> Void = { _ in }
    var unread: Int { state.notices.filter { !$0.read }.count }

    init(file: URL?, history: OpsHistory, profiles: @escaping () -> [SSHConnectionProfile],
         needsLease: Bool = false, factory: @escaping TransportFactory = { profile, metrics, rules, approved in
             try OpsScheduledTransport(profile: profile, metrics: metrics, rules: rules, stillApproved: approved)
         }) {
        self.file = file
        self.profiles = profiles
        self.factory = factory
        run = OperationsRun(history: history)
        if needsLease { acquire() } else { load() }
        history.onCapture = { [weak self] entry in self?.finished(entry) }
    }

    private func acquire() {
        do {
            waiting = try !OpsBackground.claim()
            guard !waiting else { return }
            load()
            pendingEntries.forEach(finished)
            pendingEntries.removeAll()
        } catch {
            waiting = false
            self.error = L10n.string("ops.automation.readError")
        }
    }

    private func load() {
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do {
                let data = try JSONDecoder().decode(OpsAutomationState.self, from: Data(contentsOf: file))
                guard data.valid else { throw OpsFailure.invalid }
                state = data
            } catch { self.error = L10n.string("ops.automation.readError") }
        }
    }

    func start(preferences: TerminalPreferences) {
        guard ticker == nil, error == nil else { return }
        rules = { [weak preferences] in preferences?.customDangerousCommandRules ?? "" }
        deliver = { [weak preferences] notice in
            guard preferences?.notificationsEnabled == true else { return }
            TerminalNotificationCoordinator.shared.postOpsNotice(notice)
        }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if self?.waiting == true { self?.acquire() }
                if self?.waiting == false { self?.subscription.tick() }
                self?.poll(at: Date())
                do { try await Task.sleep(for: .seconds(self?.waiting == true ? 1 : 20)) } catch { return }
            }
        }
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        run.cancel()
    }

    @discardableResult
    func persist(_ next: OpsAutomationState) -> Bool {
        guard !waiting, error == nil, next.valid else { return false }
        do {
            if let file {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                    withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(next).write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
            state = next
            return true
        } catch {
            self.error = L10n.string("ops.automation.writeError")
            run.cancel()
            return false
        }
    }

    func saveCustomer(_ draft: OpsCustomer) throws {
        var customer = draft
        customer.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        customer.route = state.customer(draft.id)?.route
        customer.brand = state.customer(draft.id)?.brand
        let others = state.customers.filter { $0.id != customer.id }
        guard !customer.name.isEmpty, customer.name.count <= 80,
              !others.contains(where: { $0.name.localizedCaseInsensitiveCompare(customer.name) == .orderedSame ||
                  !$0.members.isDisjoint(with: customer.members) }),
              customer.members.isSubset(of: Set(profiles().map(\.id))) else { throw OpsFailure.invalid }
        var next = state
        if let old = state.customer(customer.id), old.members != customer.members {
            next.incidents?.remove(customer: customer.id)
            for index in next.schedules.indices where next.schedules[index].customerID == customer.id {
                guard next.schedules[index].id != next.inFlight else { throw OpsFailure.busy }
                next.schedules[index].pause()
                next.schedules[index].lastStatus = .changed
            }
        }
        next.customers = (others + [customer]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        guard persist(next) else { throw OpsFailure.invalid }
    }

    func deleteCustomer(_ id: UUID) {
        guard !state.schedules.contains(where: { $0.customerID == id }) else { return }
        var next = state
        next.customers.removeAll { $0.id == id }
        next.incidents?.remove(customer: id)
        let route = state.customer(id)?.route
        if persist(next) { route?.remove(for: id) }
    }

    func saveSchedule(_ draft: OpsSchedule, confirmed: [SSHConnectionProfile],
                      productionApproved: Bool, now: Date = Date()) throws {
        guard draft.id != state.inFlight else { throw OpsFailure.busy }
        guard let customer = state.customer(draft.customerID), draft.validTime else { throw OpsFailure.invalid }
        try state.authorize(draft, plan: subscription.plan)
        let current = customer.profiles(in: profiles())
        guard Set(confirmed.map(\.id)) == customer.members,
              draft.signature(confirmed) == draft.signature(current) else { throw OpsFailure.changed }
        _ = try draft.plan(customer: customer, profiles: current, rules: rules())
        var schedule = draft
        if state.schedules.first(where: { $0.id == draft.id })?.customerID != draft.customerID {
            schedule.reportFailed = nil
            schedule.lastStatus = nil
            schedule.lastRun = nil
        }
        if !schedule.selection.templates.contains(.certificate) { schedule.selection.certificatePath = "" }
        if draft.enabled {
            guard productionApproved || !current.contains(where: { $0.environment == .production }) else {
                throw OpsFailure.rejected
            }
            schedule.approval = schedule.signature(current)
            schedule.nextRun = schedule.next(after: now)
        } else { schedule.pause() }
        var next = state
        if let previous = next.schedules.first(where: { $0.id == schedule.id }),
           previous.customerID != schedule.customerID || previous.selection != schedule.selection {
            next.incidents?.remove(schedule: schedule.id)
        }
        next.schedules.removeAll { $0.id == schedule.id }
        next.schedules.append(schedule)
        guard persist(next) else { throw OpsFailure.invalid }
    }

    func pause(_ id: UUID) {
        guard let index = state.schedules.firstIndex(where: { $0.id == id }) else { return }
        var next = state
        next.schedules[index].pause()
        if id == state.inFlight { cancelRequested = true; run.cancel() }
        persist(next)
    }

    func deleteSchedule(_ id: UUID) {
        guard state.inFlight != id else { return }
        var next = state
        next.schedules.removeAll { $0.id == id }
        next.incidents?.remove(schedule: id)
        persist(next)
    }

    func setSystemNotices(_ enabled: Bool) {
        var next = state
        next.notify = enabled
        persist(next)
    }

    func markRead(clear: Bool = false) {
        var next = state
        if clear { next.notices.removeAll() }
        else { for i in next.notices.indices { next.notices[i].read = true } }
        persist(next)
    }

    // Claim a slot durably before opening any connection. A restart cannot
    // repeat an in-flight slot. An overdue calendar gap generates one notice.
    func poll(at date: Date) {
        guard !waiting, error == nil, !run.running else { return }
        if let interrupted = state.inFlight {
            recordStopped(interrupted, status: .interrupted, at: date)
            return
        }
        let due = state.schedules.filter { $0.enabled && ($0.nextRun ?? .distantFuture) <= date }
            .sorted { ($0.nextRun ?? .distantFuture) < ($1.nextRun ?? .distantFuture) }
        for schedule in due {
            guard error == nil, !run.running, let slot = schedule.nextRun else { return }
            if date.timeIntervalSince(slot) > Self.grace {
                recordStopped(schedule.id, status: .missed, at: date)
                continue
            }
            do { try launch(schedule, at: date) }
            catch { recordStopped(schedule.id, status: .changed, at: date) }
        }
    }

    private func launch(_ schedule: OpsSchedule, at date: Date) throws {
        guard let customer = state.customer(schedule.customerID),
              let index = state.schedules.firstIndex(where: { $0.id == schedule.id }) else { throw OpsFailure.changed }
        let targets = customer.profiles(in: profiles())
        guard schedule.signature(targets) == schedule.approval else { throw OpsFailure.changed }
        let approvedRules = rules()
        let plan = try schedule.plan(customer: customer, profiles: targets, rules: approvedRules)
        var next = state
        next.inFlight = schedule.id
        next.schedules[index].nextRun = schedule.next(after: date)
        next.schedules[index].lastRun = date
        guard persist(next) else { throw OpsFailure.changed }
        cancelRequested = false
        let metrics = schedule.selection.metrics
        run.start(plan, timeout: .seconds(schedule.timeout)) { [weak self] target in
            guard let self, let profile = target.profile else { throw OpsFailure.changed }
            return try self.factory(profile, metrics, approvedRules) { [weak self] in
                guard let self, self.state.inFlight == schedule.id, !self.cancelRequested,
                      self.error == nil, self.rules() == approvedRules else { return false }
                return schedule.approval == schedule.signature(customer.profiles(in: self.profiles()))
            }
        }
    }

    private func recordStopped(_ id: UUID, status: OpsScheduleStatus, at date: Date) {
        var next = state
        next.inFlight = nil
        if let index = next.schedules.firstIndex(where: { $0.id == id }) {
            next.schedules[index].lastStatus = status
            next.schedules[index].lastRun = date
            if status == .changed { next.schedules[index].pause() }
            if status == .missed { next.schedules[index].nextRun = next.schedules[index].next(after: date) }
        }
        let customerID = state.schedules.first { $0.id == id }?.customerID
        let notice = OpsNotice(date: date, status: status, scheduleID: id, snapshotID: nil, customerID: customerID)
        var book = next.incidents ?? OpsIncidentBook()
        let notify = book.observe(OpsIncident(notice))
        next.incidents = book
        if notify { publish(notice, updating: next) } else { persist(next) }
    }

    private func finished(_ entry: OpsSnapshot) {
        if waiting { pendingEntries.append(entry); return }
        var next = state
        let notice = OpsNotice.issue(in: entry)
        if let id = entry.scheduleID, next.inFlight == id,
           let index = next.schedules.firstIndex(where: { $0.id == id }) {
            next.inFlight = nil
            next.schedules[index].lastStatus = cancelRequested ? .cancelled : notice?.status ?? .passed
            if entry.hosts.contains(where: { $0.status == .stopped(.changed) }) {
                next.schedules[index].pause()
                next.schedules[index].lastStatus = .changed
            }
            // The worker releases its running flag when this callback returns.
            // Allow another due schedule to start without waiting for a timer tick.
            Task { @MainActor [weak self] in
                guard let self, self.ticker != nil else { return }
                self.poll(at: Date())
            }
            if cancelRequested { persist(next); return }
            if let client = state.customer(entry.customerID), client.brand?.archive == true,
               client.id == next.schedules[index].customerID {
                archiveReport(entry, for: client, scheduleID: id)
            }
        }
        var book = next.incidents ?? OpsIncidentBook()
        let transition = book.evaluate(entry)
        next.incidents = book
        if let transition { publish(transition, updating: next) }
        else { persist(next) }
    }

    private func publish(_ issue: OpsNotice, updating state: OpsAutomationState) {
        var notice = issue
        guard notice.snapshotID == nil || !state.notices.contains(where: { $0.snapshotID == notice.snapshotID }) else { return }
        var next = state
        let customer = state.customer(notice.customerID)
        if let route = customer?.route { notice.dispatch = OpsDispatch(route: route) }
        next.notices = Array(([notice] + next.notices).prefix(Self.noticeLimit))
        guard persist(next) else { return }
        if next.notify { deliver(notice) }
        if let client = customer, let route = client.route { dispatch(notice, route: route, client: client.id) }
    }

    func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = pendingWork
        pendingWork = Task {
            await previous?.value
            await work()
        }
    }

    func drain() async { await pendingWork?.value }
}
