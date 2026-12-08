import SwiftUI

struct TerminalAgentBadge: View {
    struct Presentation: Equatable {
        let status: TerminalAgentSnapshot

        private var contextTitle: String? {
            let title = status.context?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            return title?.isEmpty == false ? title : nil
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.status.instanceID == rhs.status.instanceID &&
            lhs.status.kind == rhs.status.kind &&
            lhs.status.activity == rhs.status.activity &&
            lhs.status.source == rhs.status.source &&
            lhs.status.confidence == rhs.status.confidence &&
            lhs.status.reason == rhs.status.reason &&
            lhs.contextTitle == rhs.contextTitle
        }
    }

    let status: TerminalAgentSnapshot
    var compact = false

    var body: some View {
        TerminalAgentBrandMark(identifier: status.kind.rawValue, size: compact ? 13 : 15)
            .saturation(status.activity == .exited ? 0 : 1)
            .opacity(status.activity == .exited ? 0.45 : 1)
            .overlay(alignment: .topTrailing) {
                if let symbol = Self.statusSymbol(for: status.activity) {
                    Image(systemName: symbol)
                        .font(.system(size: status.activity == .exited ? 4 : 5, weight: .bold))
                        .foregroundStyle(color)
                        .frame(width: 8, height: 8)
                        .background(.background, in: Circle())
                        .offset(x: 3, y: -2)
                        .accessibilityHidden(true)
                }
        }
        .padding(.trailing, 3)
        .help(detail)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(detail)
        .accessibilityIdentifier("agent-state-\(status.instanceID)")
    }

    private var detail: String {
        let identity = L10n.format("agent.identity.detail", TerminalAgentSurface.cli.label, status.detail)
        guard let title = status.context?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return identity
        }
        return "\(identity)\n\(title)"
    }

    /// A status glyph is only shown for a confirmed activity. Unknown means
    /// "not reported", not a question the UI can answer; show the brand alone.
    nonisolated static func statusSymbol(for activity: TerminalAgentActivity) -> String? {
        switch activity {
        case .unknown: return nil
        case .working: return "circle.fill"
        case .idle: return "circle"
        case .blocked: return "exclamationmark"
        case .exited: return "stop.fill"
        }
    }

    private var color: Color {
        switch status.activity {
        case .working: return .blue
        case .blocked: return .orange
        default: return .secondary
        }
    }
}
