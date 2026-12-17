import Combine
import Foundation

nonisolated enum TerminalAttentionKind: String, Codable {
    case approval, question, blocked, completed, failed
    case bell, commandCompleted, commandFailed, processExited
    var requiresAnswer: Bool { self == .approval || self == .question || self == .blocked }
}

nonisolated struct TerminalAttentionItem: Codable, Equatable, Identifiable {
    let id: UUID
    let tabID: UUID
    let instanceID: UUID?
    let runID: UUID?
    let kind: TerminalAttentionKind
    let createdAt: Date
    let createdSequence: UInt64
    let source: TerminalAgentSource?
    let confidence: TerminalAgentConfidence?
    var terminal: TerminalAttentionTerminalContext? = nil
    var context: TerminalAgentReportedContext? = nil
    var version: Int = 1
    var readAt: Date? = nil
    var resolvedAt: Date? = nil
    var isStale = false
    var isAgent: Bool { instanceID != nil }
}

nonisolated enum TerminalAttentionMutationError: String, Error { case notFound, staleVersion, unavailable }

/// Read state never determines whether an Agent still needs an answer. No terminal text is stored.
final class TerminalAttentionStore: ObservableObject {
    @Published private(set) var items: [TerminalAttentionItem] = []
    private let events: TerminalSessionEventStore
    private var observation: UUID?
    private var previous: [UUID: TerminalAgentSnapshot] = [:]
    let capacity = 256
    var onUnreadChanged: ((UUID, Bool) -> Void)?
    private var terminalDeduplication = TerminalAttentionDeduplication()
    private var externalAgentTabs: Set<UUID> = []
    private var externalTerminalTabs: Set<UUID> = []
    private var externalCursors: [UUID: TerminalEventCursor] = [:]
    var externalAcknowledgement: [UUID: (UUID, Int) -> Bool] = [:]

    func markAgentAuthorityExternal(tabID: UUID) { externalAgentTabs.insert(tabID) }
    func markTerminalAuthorityExternal(tabID: UUID) { externalTerminalTabs.insert(tabID) }
    func markRuntimeAuthorityExternal(tabID: UUID) {
        externalAgentTabs.insert(tabID)
        externalTerminalTabs.insert(tabID)
    }

    func adoptAgentItems(_ values: [TerminalAttentionItem], tabID: UUID, cursor: TerminalEventCursor? = nil,
                         includeAgent: Bool = true) {
        if let cursor {
            if let previous = externalCursors[tabID], previous.appEpoch == cursor.appEpoch, previous.sequence > cursor.sequence { return }
            externalCursors[tabID] = cursor
        }
        let adoptAgents = includeAgent || externalAgentTabs.contains(tabID) || values.contains { $0.tabID == tabID && $0.isAgent }
        if adoptAgents { externalAgentTabs.insert(tabID) }
        let includeTerminal = externalTerminalTabs.contains(tabID)
        guard adoptAgents || includeTerminal else { return }
        let matchesAuthority: (TerminalAttentionItem) -> Bool = { item in
            item.tabID == tabID && ((adoptAgents && item.isAgent) || (includeTerminal && !item.isAgent))
        }
        let old = items.filter(matchesAuthority)
        let next = values.filter { matchesAuthority($0) && $0.resolvedAt == nil }
        guard old != next else { return }
        items.removeAll(where: matchesAuthority)
        items.append(contentsOf: next)
        for var removed in old where !next.contains(where: { $0.id == removed.id }) {
            removed.resolvedAt = Date(); removed.version += 1
            emit(.attentionResolved, removed)
        }
        for item in next {
            if let previous = old.first(where: { $0.id == item.id }) {
                if previous != item { emit(.attentionUpdated, item) }
            } else { emit(.attentionCreated, item) }
        }
    }

    func hasUnread(tabID: UUID) -> Bool {
        items.contains { $0.tabID == tabID && $0.resolvedAt == nil && $0.readAt == nil }
    }

    init(events: TerminalSessionEventStore) {
        self.events = events
        observation = events.observe { [weak self] in self?.consume($0) }
    }

    deinit { if let observation { events.removeObserver(observation) } }

    var activeItems: [TerminalAttentionItem] {
        items.filter { $0.resolvedAt == nil }.sorted {
            if $0.kind.requiresAnswer != $1.kind.requiresAnswer { return $0.kind.requiresAnswer }
            if ($0.readAt == nil) != ($1.readAt == nil) { return $0.readAt == nil }
            return $0.createdSequence < $1.createdSequence
        }
    }

    var unreadItems: [TerminalAttentionItem] {
        activeItems.filter { $0.readAt == nil }
    }

    func dismiss(id: UUID, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id && $0.resolvedAt == nil }) else { return }
        let item = items[index]
        if item.readAt == nil,
           (item.isAgent && externalAgentTabs.contains(item.tabID))
            || (!item.isAgent && externalTerminalTabs.contains(item.tabID)) {
            _ = externalAcknowledgement[item.tabID]?(item.id, item.version)
        }
        resolve(index, now: now)
    }

    func dismissClosedTabs(liveTabIDs: Set<UUID>, now: Date = Date()) {
        let staleTabIDs = Set(items.filter { $0.resolvedAt == nil && !liveTabIDs.contains($0.tabID) }.map(\.tabID))
        guard !staleTabIDs.isEmpty else { return }
        for tabID in staleTabIDs {
            externalAgentTabs.remove(tabID)
            externalTerminalTabs.remove(tabID)
            externalCursors[tabID] = nil
            externalAcknowledgement[tabID] = nil
            previous[tabID] = nil
            terminalDeduplication.remove(tabID: tabID)
        }
        for index in items.indices where items[index].resolvedAt == nil && staleTabIDs.contains(items[index].tabID) {
            resolve(index, now: now)
        }
    }

    func markRead(id: UUID, version: Int, now: Date = Date()) throws {
        guard let index = items.firstIndex(where: { $0.id == id && $0.resolvedAt == nil }) else {
            throw TerminalAttentionMutationError.notFound
        }
        guard items[index].version == version else { throw TerminalAttentionMutationError.staleVersion }
        guard items[index].readAt == nil else { return }
        if (items[index].isAgent && externalAgentTabs.contains(items[index].tabID))
            || (!items[index].isAgent && externalTerminalTabs.contains(items[index].tabID)) {
            guard externalAcknowledgement[items[index].tabID]?(id, version) == true else {
                throw TerminalAttentionMutationError.unavailable
            }
            return
        }
        items[index].readAt = now
        items[index].version += 1
        if !items[index].kind.requiresAnswer { items[index].resolvedAt = now }
        emit(items[index].resolvedAt == nil ? .attentionUpdated : .attentionResolved, items[index])
    }

    func markViewed(tabID: UUID, now: Date = Date()) {
        for item in activeItems where item.tabID == tabID {
            try? markRead(id: item.id, version: item.version, now: now)
        }
    }

    func clear(now: Date = Date()) {
        for index in items.indices where items[index].resolvedAt == nil { resolve(index, now: now) }
        previous.removeAll()
    }

    func clearAgents(now: Date = Date()) {
        for index in items.indices where items[index].isAgent && items[index].resolvedAt == nil {
            resolve(index, now: now)
        }
        previous.removeAll()
    }

    private func consume(_ event: TerminalSessionEvent) {
        if event.kind == .closed {
            externalAgentTabs.remove(event.tabID)
            externalTerminalTabs.remove(event.tabID)
            externalCursors[event.tabID] = nil
            externalAcknowledgement[event.tabID] = nil
            for index in items.indices where items[index].tabID == event.tabID && items[index].resolvedAt == nil {
                resolve(index, now: event.occurredAt)
            }
            previous[event.tabID] = nil
            terminalDeduplication.remove(tabID: event.tabID)
            return
        }
        guard event.kind == .agentChanged else { return }
        guard !externalAgentTabs.contains(event.tabID) else { return }
        guard let state = event.agent else {
            for index in items.indices where items[index].tabID == event.tabID && items[index].isAgent && items[index].resolvedAt == nil {
                resolve(index, now: event.occurredAt)
            }
            previous[event.tabID] = nil
            return
        }
        let old = previous[event.tabID]
        previous[event.tabID] = state
        updateExisting(tabID: event.tabID, state: state, now: event.occurredAt)
        if state.activity == .blocked {
            let kind: TerminalAttentionKind = state.blockReason == .approval ? .approval : state.blockReason == .question ? .question : .blocked
            createIfNeeded(tabID: event.tabID, state: state, kind: kind, now: event.occurredAt)
        } else if state.source == .integration, state.reason == .reported,
                  state.activity == .idle || state.activity == .exited,
                  old?.lastResult != state.lastResult || old?.instanceID != state.instanceID || old?.context != state.context {
            if state.lastResult == .completed || state.lastResult == .failed {
                createIfNeeded(tabID: event.tabID, state: state,
                    kind: state.lastResult == .completed ? .completed : .failed, now: event.occurredAt)
            }
        }
    }

    private func updateExisting(tabID: UUID, state: TerminalAgentSnapshot, now: Date) {
        for index in items.indices where items[index].tabID == tabID && items[index].isAgent && items[index].resolvedAt == nil {
            let item = items[index]
            let sameRun = item.instanceID == state.instanceID && item.runID == state.runID
            let sameBlock = item.kind == .approval ? state.blockReason == .approval : item.kind == .question ? state.blockReason == .question : state.blockReason == .other
            if !sameRun || item.context != state.context || (!item.kind.requiresAnswer && state.activity == .working)
                || (item.kind.requiresAnswer && state.activity != .unknown && (state.activity != .blocked || !sameBlock)) {
                resolve(index, now: now)
            } else if item.kind.requiresAnswer, item.isStale != (state.activity == .unknown) {
                items[index].isStale = state.activity == .unknown
                items[index].version += 1
                emit(.attentionUpdated, items[index])
            }
        }
    }

    private func createIfNeeded(tabID: UUID, state: TerminalAgentSnapshot, kind: TerminalAttentionKind, now: Date) {
        guard !items.contains(where: { $0.tabID == tabID && $0.instanceID == state.instanceID && $0.runID == state.runID && $0.kind == kind && $0.resolvedAt == nil }) else { return }
        // Prefer discarding resolved history, then read summaries. Active questions are never dropped.
        makeRoom()
        guard items.count < capacity || kind.requiresAnswer else { return }
        let item = TerminalAttentionItem(id: UUID(), tabID: tabID, instanceID: state.instanceID,
            runID: state.runID, kind: kind, createdAt: now, createdSequence: events.sequence + 1,
            source: state.source, confidence: state.confidence, context: state.context)
        items.append(item)
        emit(.attentionCreated, item)
    }

    private func resolve(_ index: Int, now: Date) {
        items[index].resolvedAt = now
        items[index].version += 1
        emit(.attentionResolved, items[index])
    }

    private func emit(_ kind: TerminalSessionEventKind, _ item: TerminalAttentionItem) {
        onUnreadChanged?(item.tabID, hasUnread(tabID: item.tabID))
        events.publish(tabID: item.tabID, kind: kind, attention: item)
    }

    private func makeRoom() {
        guard items.count >= capacity,
              let index = items.firstIndex(where: { $0.resolvedAt != nil || !$0.kind.requiresAnswer }) else { return }
        let tabID = items.remove(at: index).tabID
        onUnreadChanged?(tabID, hasUnread(tabID: tabID))
    }

    // Mutations stay in this file so the unread projection and event journal cannot diverge.
    func recordTerminal(_ context: TerminalAttentionTerminalContext, tabID: UUID, now: Date = Date()) -> TerminalAttentionItem? {
        if context.kind != .bell, terminalDeduplication.contains(tabID: tabID, context: context) { return nil }
        if context.kind == .bell, let index = items.firstIndex(where: {
            $0.tabID == tabID && $0.resolvedAt == nil && $0.terminal?.kind == .bell && $0.terminal?.eventID == context.eventID
        }) {
            items[index].terminal?.occurrences += context.occurrences
            items[index].version += 1
            emit(.attentionUpdated, items[index])
            return items[index]
        }
        makeRoom()
        guard items.count < capacity else { return nil }
        if context.kind != .bell { _ = terminalDeduplication.insert(tabID: tabID, context: context) }
        let item = TerminalAttentionItem(id: UUID(), tabID: tabID, instanceID: nil, runID: nil,
            kind: context.attentionKind, createdAt: now, createdSequence: events.sequence + 1,
            source: nil, confidence: nil, terminal: context)
        items.append(item)
        emit(.attentionCreated, item)
        return item
    }
}
