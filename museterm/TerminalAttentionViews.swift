import AppKit
import SwiftUI

struct TerminalAttentionEntry: View {
    @ObservedObject var store: TerminalAttentionStore
    @ObservedObject var workspace: TerminalWorkspace
    let compact: Bool
    @State private var isPresented = false

    private var liveItems: [TerminalAttentionItem] {
        store.activeItems.filter { workspace.sessionRegistry.sessions[$0.tabID] != nil }
    }

    private var unreadCount: Int {
        liveItems.filter { $0.readAt == nil }.count
    }

    private func pruneOrphanedItems() {
        store.dismissClosedTabs(liveTabIDs: Set(workspace.sessionRegistry.sessions.keys))
    }

    var body: some View {
        Button {
            pruneOrphanedItems()
            isPresented.toggle()
        } label: {
            Label(L10n.format("attention.entry", unreadCount), systemImage: "tray.full")
                .labelStyle(AttentionEntryStyle(compact: compact))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agent-attention-entry")
        .accessibilityLabel(L10n.format("attention.entry", unreadCount))
        .onChange(of: store.items.count) { _ in
            pruneOrphanedItems()
        }
        .popover(isPresented: $isPresented) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L10n.string("attention.title")).font(.headline)
                    Spacer()
                    if !liveItems.isEmpty {
                        Button(L10n.string("attention.clear_all")) {
                            store.clear()
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("attention-clear-all")
                    }
                }
                if liveItems.isEmpty { Text(L10n.string("attention.empty")).foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(liveItems) { item in
                            HStack(alignment: .top, spacing: 6) {
                                Button {
                                    if workspace.focusAttention(tabID: item.tabID, itemID: item.id, version: item.version) {
                                        isPresented = false
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(L10n.string("attention.kind.\(item.kind.rawValue)"))
                                            .font(.subheadline.weight(item.readAt == nil ? .bold : .regular))
                                        Text(workspace.sessionRegistry.sessions[item.tabID]?.tabTitle ?? L10n.string("attention.closed"))
                                            .font(.caption).lineLimit(1)
                                        Text(item.createdAt, style: .relative).font(.caption2)
                                        if let count = item.terminal?.occurrences, count > 1 {
                                            Text(L10n.format("attention.occurrences", count)).font(.caption2)
                                        }
                                        if item.isStale { Text(L10n.string("attention.stale")).font(.caption2) }
                                        if item.readAt != nil && item.kind.requiresAnswer { Text(L10n.string("attention.read_pending")).font(.caption2) }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("attention-item-\(item.id)")

                                Button {
                                    store.dismiss(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(4)
                                }
                                .buttonStyle(.plain)
                                .help(L10n.string("attention.dismiss"))
                                .accessibilityLabel(L10n.string("attention.dismiss"))
                                .accessibilityIdentifier("attention-dismiss-\(item.id)")
                            }
                            .padding(8)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .frame(height: min(380, CGFloat(max(1, liveItems.count)) * 132))
            }.padding(16).frame(width: 320)
        }
    }
}

private struct AttentionEntryStyle: LabelStyle {
    let compact: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack { configuration.icon; if !compact { configuration.title } }
    }
}

extension TerminalWorkspace {
    @discardableResult
    func focusAttention(tabID: UUID, itemID: UUID? = nil, version: Int? = nil) -> Bool {
        guard let session = sessionRegistry.sessions[tabID] else {
            sessionRegistry.attention.dismissClosedTabs(liveTabIDs: Set(sessionRegistry.sessions.keys))
            return false
        }
        if let itemID, let version {
            // A notification for an older version must not acknowledge a newer question.
            try? sessionRegistry.attention.markRead(id: itemID, version: version)
        } else { sessionRegistry.attention.markViewed(tabID: tabID) }
        if !DetachedTerminalPanelManager.shared.focus(tabID) {
            suppressAttentionAutoRead = itemID != nil
            defer { suppressAttentionAutoRead = false }
            selectedID = tabID
            session.controller.container.window?.makeKeyAndOrderFront(nil)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        return true
    }
}
