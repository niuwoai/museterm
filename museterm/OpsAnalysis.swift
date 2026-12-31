import Combine
import Foundation

struct OpsAdvice: Decodable, Identifiable, Equatable {
    let id: String
    let hypothesis: String
    let check: String
}

struct OpsAnalysisRequest {
    static let limit = 8
    let evidence: [OpsFinding]
    let prompt: String

    init(_ comparison: OpsComparison) {
        let issues = comparison.issues
        let priority = issues.filter { $0.change == .newIssue } +
            issues.filter { $0.change != .newIssue && $0.current?.status.needsReview == true } +
            issues.filter { $0.current?.verified == false }
        evidence = Array(priority.prefix(Self.limit))
        // This allowlist is also the exact user message presented for review.
        prompt = evidence.map { item in
            [item.id, item.measure.title, item.prior?.label ?? "—", item.current?.label ?? "—", item.trend]
                .joined(separator: " | ")
        }.joined(separator: "\n")
    }

    func analyze(with client: AIExplainClient) async throws -> [OpsAdvice] {
        guard !evidence.isEmpty else { throw AIExplainError.emptyResponse }
        let response = try await client.stream(systemPrompt: L10n.string("ops.ai.system"),
                                               userPrompt: prompt, output: .operations) { _ in }
        try Task.checkCancellation()
        return try parse(response)
    }

    func parse(_ response: String) throws -> [OpsAdvice] {
        let items = try JSONDecoder().decode([OpsAdvice].self, from: Data(response.utf8))
        guard !items.isEmpty, items.count == evidence.count,
              Set(items.map(\.id)) == Set(evidence.map(\.id)) else { throw AIExplainError.invalidResponse }
        return try items.map { item in
            OpsAdvice(id: item.id, hypothesis: try clean(item.hypothesis), check: try clean(item.check))
        }
    }

    private func clean(_ raw: String) throws -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 500, text.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw AIExplainError.invalidResponse
        }
        return TerminalSecretBoundary.redact(text)
    }
}

@MainActor
final class OpsAnalysis: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var error: String?
    @Published private(set) var advice: [OpsAdvice] = []
    @Published var approved = false
    private var task: Task<Void, Never>?

    func start(_ request: OpsAnalysisRequest, preferences: TerminalPreferences?) {
        guard !running, !request.evidence.isEmpty else { return }
        guard let preferences else { error = L10n.string("ops.ai.settings"); return }
        let client: AIExplainClient
        do {
            // Pin the visible provider and model. No automatic discovery or fallback.
            var configuration = try AIExplainClient.Configuration(preferences: preferences)
            if configuration.provider == .magpie && configuration.apiKey.isEmpty {
                configuration = .init(provider: .magpie, providerName: configuration.providerName,
                    model: configuration.model, baseURL: configuration.baseURL, apiKey: AIProviderKind.magpieLocalGatewayAPIKey)
            }
            client = AIExplainClient(configuration: configuration)
        } catch {
            self.error = L10n.string("ops.ai.settings")
            return
        }
        run { try await request.analyze(with: client) }
    }

    func run(_ operation: @escaping () async throws -> [OpsAdvice]) {
        cancel()
        error = nil
        approved = false
        advice = []
        running = true
        task = Task { [weak self] in
            do {
                let items = try await operation()
                guard !Task.isCancelled else { return }
                self?.advice = items
            } catch {
                guard !Task.isCancelled else { return }
                // Never display provider response bodies or request URLs.
                self?.error = L10n.string("ops.ai.failed")
            }
            self?.running = false
            self?.task = nil
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        running = false
    }
}
