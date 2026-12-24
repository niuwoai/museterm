import Combine
import Foundation

/// The row observes only the values it displays. Output, command history, and
/// runtime metadata continue to publish on TerminalSession for their consumers.
final class TerminalSidebarRowState: ObservableObject {
    struct Labels: Equatable {
        let title: String
        let subtitle: String?
    }

    struct Value: Equatable {
        var labels: Labels
        var shellName: String?
        var agent: TerminalAgentBadge.Presentation?
        var agentSessionTitle: String? = nil
        var contextTags: [String] = []
        var isRunning: Bool
        var hasUnreadAttention: Bool
        var hasActiveTunnel: Bool
        var isAIControlled: Bool
        var canManuallyReconnectSSH: Bool = false
    }

    let id: UUID
    var shortID: String { TabShortID.encode(id) }
    let environment: TerminalEnvironmentKind
    @Published private(set) var value: Value

    init(id: UUID, environment: TerminalEnvironmentKind, value: Value) {
        self.id = id
        self.environment = environment
        self.value = value
    }

    func update<Field: Equatable>(_ keyPath: WritableKeyPath<Value, Field>, to newValue: Field) {
        guard value[keyPath: keyPath] != newValue else { return }
        value[keyPath: keyPath] = newValue
    }

    func update(_ mutate: (inout Value) -> Void) {
        var next = value
        mutate(&next)
        guard next != value else { return }
        value = next
    }
}
