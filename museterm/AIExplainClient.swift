import Foundation

struct AIExplainClient {
    struct Configuration {
        let provider: AIProviderKind
        let providerName: String
        let model: String
        let baseURL: String
        let apiKey: String

        init(provider: AIProviderKind, providerName: String, model: String, baseURL: String, apiKey: String) {
            self.provider = provider
            self.providerName = providerName
            self.model = model
            self.baseURL = baseURL
            self.apiKey = apiKey
        }

        /// 输入条里临时选的 Provider 和模型。设置里的选择不变，只影响这一次请求。
        static func resolving(preferences: TerminalPreferences, choice: AICommandModelChoice) async throws -> Configuration {
            let model = choice.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else { throw AIExplainError.missingModel }
            if choice.provider == preferences.aiProvider {
                let resolved = try await resolving(preferences: preferences)
                if choice.provider == resolved.provider {
                    guard model != resolved.model else { return resolved }
                    return Configuration(
                        provider: resolved.provider,
                        providerName: resolved.providerName,
                        model: model,
                        baseURL: resolved.baseURL,
                        apiKey: resolved.apiKey
                    )
                }
            }

            let savedKey = preferences.loadAIAPIKey(for: choice.provider)
            let apiKey = savedKey.isEmpty && choice.provider == .magpie ? magpieApplicationKey : savedKey
            if !choice.provider.isLocalProvider, apiKey.isEmpty {
                throw AIExplainError.missingAPIKey(choice.provider.name)
            }
            return Configuration(
                provider: choice.provider,
                providerName: choice.provider.name,
                model: model,
                baseURL: choice.provider.defaultBaseURL,
                apiKey: apiKey
            )
        }

        static func resolving(preferences: TerminalPreferences) async throws -> Configuration {
            let savedAPIKey = preferences.loadAIAPIKey()
            let apiKey = savedAPIKey.isEmpty ? magpieApplicationKey : savedAPIKey
            if preferences.aiProvider == .magpie {
                let model = preferences.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
                if !model.isEmpty {
                    let configuration = try Configuration(preferences: preferences)
                    guard configuration.apiKey.isEmpty else { return configuration }
                    return Configuration(
                        provider: .magpie,
                        providerName: configuration.providerName,
                        model: configuration.model,
                        baseURL: configuration.baseURL,
                        apiKey: magpieApplicationKey
                    )
                }
                let models = try await AIModelDiscovery(
                    provider: .magpie,
                    baseURL: preferences.aiBaseURL,
                    apiKey: apiKey
                ).fetch()
                guard let model = models.first else { throw AIExplainError.missingModel }
                return Configuration(
                    provider: .magpie,
                    providerName: AIProviderKind.magpie.name,
                    model: model,
                    baseURL: preferences.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                    apiKey: apiKey
                )
            }

            guard !preferences.hasExplicitAIConfiguration,
                  let discovered = await MagpieLocalGateway.discover() else {
                return try Configuration(preferences: preferences)
            }
            return Configuration(
                provider: .magpie,
                providerName: AIProviderKind.magpie.name,
                model: discovered.model,
                baseURL: discovered.baseURL,
                apiKey: magpieApplicationKey
            )
        }

        private static let magpieApplicationKey = AIProviderKind.magpieLocalGatewayAPIKey

        init(preferences: TerminalPreferences) throws {
            provider = preferences.aiProvider
            providerName = preferences.aiDisplayProviderName
            model = preferences.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
            baseURL = preferences.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            apiKey = preferences.loadAIAPIKey()

            guard !model.isEmpty else {
                throw AIExplainError.missingModel
            }
            guard !baseURL.isEmpty else {
                throw AIExplainError.missingBaseURL
            }
            if !provider.isLocalProvider, apiKey.isEmpty {
                throw AIExplainError.missingAPIKey(providerName)
            }
        }
    }

    let configuration: Configuration
    var session: URLSession = .shared

    func explain(
        contextText: String,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        try await stream(
            systemPrompt: L10n.string("ai_explain.system_prompt"),
            userPrompt: prompt(for: contextText),
            onChunk: onChunk
        )
    }

    enum Output {
        case text, playbook
        var anthropicMaxTokens: Int { self == .playbook ? 4096 : 1000 }
    }

    func stream(
        systemPrompt: String,
        userPrompt: String,
        output: Output = .text,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let systemPrompt = TerminalSecretBoundary.redact(systemPrompt)
        let userPrompt = TerminalSecretBoundary.redact(userPrompt)
        switch configuration.provider {
        case .anthropic:
            return try await anthropicStream(
                systemPrompt: systemPrompt,
                prompt: userPrompt,
                output: output,
                onChunk: onChunk
            )
        case .google:
            return try await googleStream(
                systemPrompt: systemPrompt,
                prompt: userPrompt,
                output: output,
                onChunk: onChunk
            )
        case .azureOpenAI:
            return try await openAICompatibleStream(
                systemPrompt: systemPrompt,
                prompt: userPrompt,
                output: output,
                azure: true,
                onChunk: onChunk
            )
        case .openAI, .openRouter, .someIM, .ollama, .llamaServer, .magpie, .custom:
            return try await openAICompatibleStream(
                systemPrompt: systemPrompt,
                prompt: userPrompt,
                output: output,
                azure: false,
                onChunk: onChunk
            )
        }
    }

    private func prompt(for contextText: String) -> String {
        [
            L10n.string("ai_explain.prompt_header"),
            "",
            contextText
        ].joined(separator: "\n")
    }

    private func openAICompatibleStream(
        systemPrompt: String,
        prompt: String,
        output: Output,
        azure: Bool,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        var request = URLRequest(url: try chatCompletionsURL(azure: azure))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if azure {
            request.setValue(configuration.apiKey, forHTTPHeaderField: "api-key")
        } else if !configuration.apiKey.isEmpty {
            request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try jsonData([
            "model": configuration.model,
            "temperature": 0.2,
            "stream": true,
            "messages": [
                [
                    "role": "system",
                    "content": systemPrompt
                ],
                [
                    "role": "user",
                    "content": prompt
                ]
            ]
        ])

        return try await streamSSE(request, output: output, onChunk: onChunk) { data in
            let chunk = try JSONDecoder().decode(OpenAIChatStreamChunk.self, from: data)
            return chunk.choices
                .compactMap { $0.delta?.content }
                .joined()
        }
    }

    private func anthropicStream(
        systemPrompt: String,
        prompt: String,
        output: Output,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        var request = URLRequest(url: try endpoint(path: "/v1/messages"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(configuration.apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try jsonData([
            "model": configuration.model,
            "max_tokens": output.anthropicMaxTokens,
            "temperature": 0.2,
            "stream": true,
            "system": systemPrompt,
            "messages": [
                [
                    "role": "user",
                    "content": prompt
                ]
            ]
        ])

        return try await streamSSE(request, output: output, onChunk: onChunk) { data in
            let event = try JSONDecoder().decode(AnthropicStreamEvent.self, from: data)
            return event.delta?.text
        }
    }

    private func googleStream(
        systemPrompt: String,
        prompt: String,
        output: Output,
        onChunk: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let encodedModel = configuration.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? configuration.model
        var components = URLComponents(
            url: try endpoint(path: "/models/\(encodedModel):streamGenerateContent"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "key", value: configuration.apiKey),
            URLQueryItem(name: "alt", value: "sse")
        ]
        guard let url = components?.url else {
            throw AIExplainError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try jsonData([
            "contents": [
                [
                    "role": "user",
                    "parts": [
                        [
                            "text": "\(systemPrompt)\n\n\(prompt)"
                        ]
                    ]
                ]
            ],
            "generationConfig": [
                "temperature": 0.2
            ]
        ])

        return try await streamSSE(request, output: output, onChunk: onChunk) { data in
            let response = try JSONDecoder().decode(GeminiGenerateResponse.self, from: data)
            return response.candidates
                .flatMap { $0.content.parts }
                .compactMap(\.text)
                .joined()
        }
    }

    // Check provider metadata before decoding text. A final event may have no content at all.
    static func checkPlaybookEvent(_ data: Data) throws {
        guard let event = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              event["error"] == nil || event["error"] is NSNull else { throw AIExplainError.invalidResponse }
        let choices = event["choices"] as? [[String: Any]]
        let candidates = event["candidates"] as? [[String: Any]]
        let delta = event["delta"] as? [String: Any]
        let reason = choices?.first?["finish_reason"] as? String
            ?? candidates?.first?["finishReason"] as? String
            ?? delta?["stop_reason"] as? String
        switch reason?.lowercased() {
        case "length", "max_tokens", "model_context_window_exceeded": throw PlaybookDraftError.incomplete
        case "content_filter", "safety", "refusal", "recitation": throw AIExplainError.invalidResponse
        default: break
        }
    }

    private func streamSSE(
        _ request: URLRequest,
        output: Output,
        onChunk: @escaping @MainActor (String) -> Void,
        decodeDataLine: (Data) throws -> String?
    ) async throws -> String {
        let (bytes, response) = try await session.bytes(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIExplainError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            var body = ""
            for try await line in bytes.lines {
                body += line
                if body.count >= 500 {
                    break
                }
            }
            throw AIExplainError.requestFailed(httpResponse.statusCode, body)
        }

        var result = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("data:") else { continue }

            let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !payload.isEmpty, payload != "[DONE]" else {
                if payload == "[DONE]" {
                    break
                }
                continue
            }
            guard let data = payload.data(using: .utf8) else { continue }

            if output == .playbook { try Self.checkPlaybookEvent(data) }
            let chunk = try decodeDataLine(data) ?? ""
            guard !chunk.isEmpty else { continue }
            if output == .playbook, result.utf8.count + chunk.utf8.count > PlaybookDraft.maxBytes {
                throw PlaybookDraftError.incomplete
            }
            result += chunk
            await MainActor.run {
                onChunk(chunk)
            }
        }

        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIExplainError.emptyResponse
        }
        return result
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIExplainError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AIExplainError.requestFailed(httpResponse.statusCode, apiErrorMessage(from: data))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AIExplainError.decodeFailed
        }
    }

    private func chatCompletionsURL(azure: Bool) throws -> URL {
        let url = try endpoint(path: "/chat/completions")
        guard azure else { return url }

        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let existingItems = components?.queryItems ?? []
        if !existingItems.contains(where: { $0.name == "api-version" }) {
            components?.queryItems = existingItems + [
                URLQueryItem(name: "api-version", value: "2024-02-15-preview")
            ]
        }
        guard let finalURL = components?.url else {
            throw AIExplainError.invalidURL
        }
        return finalURL
    }

    private func endpoint(path: String) throws -> URL {
        let trimmedBase = configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw AIExplainError.missingBaseURL
        }
        guard var components = URLComponents(string: trimmedBase) else {
            throw AIExplainError.invalidURL
        }
        let lowerBase = components.path.lowercased()
        let lowerPath = path.lowercased()
        if !lowerBase.hasSuffix(lowerPath) {
            components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path
            if !components.path.hasPrefix("/") {
                components.path = "/" + components.path
            }
        }
        guard let url = components.url else {
            throw AIExplainError.invalidURL
        }
        return url
    }

    private func jsonData(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    private func apiErrorMessage(from data: Data) -> String {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let message = error["message"] as? String
        else {
            return ""
        }
        return String(message.prefix(500))
    }
}

private struct MagpieLocalGateway {
    private struct Hello: Decodable {
        let name: String
    }

    private static let baseURL = "http://127.0.0.1:3425/v1"

    static func discover() async -> (baseURL: String, model: String)? {
        guard let helloURL = URL(string: "http://127.0.0.1:3425/api/hello") else { return nil }
        var request = URLRequest(url: helloURL)
        request.timeoutInterval = 0.8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              let hello = try? JSONDecoder().decode(Hello.self, from: data),
              hello.name.lowercased() == "magpie" else { return nil }

        do {
            let models = try await AIModelDiscovery(
                provider: .magpie,
                baseURL: baseURL,
                apiKey: AIProviderKind.magpieLocalGatewayAPIKey
            ).fetch()
            guard let model = models.first else { return nil }
            return (baseURL, model)
        } catch {
            return nil
        }
    }
}

struct AIModelDiscovery {
    let provider: AIProviderKind
    let baseURL: String
    let apiKey: String

    func fetch() async throws -> [String] {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBaseURL.isEmpty else {
            throw AIExplainError.missingBaseURL
        }
        if !provider.isLocalProvider, apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw AIExplainError.missingAPIKey(provider.name)
        }

        switch provider {
        case .google:
            return try await googleModels()
        case .anthropic:
            return try await anthropicModels()
        case .azureOpenAI:
            return []
        case .openAI, .openRouter, .someIM, .ollama, .llamaServer, .magpie, .custom:
            do {
                return try await openAICompatibleModels()
            } catch {
                guard provider == .ollama else { throw error }
                return try await ollamaNativeModels()
            }
        }
    }

    private func openAICompatibleModels() async throws -> [String] {
        var request = URLRequest(url: try endpoint(path: "/models"))
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let response: OpenAIModelsResponse = try await send(request)
        return uniqueSorted(response.data.map(\.id))
    }

    private func anthropicModels() async throws -> [String] {
        var request = URLRequest(url: try endpoint(path: "/v1/models"))
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let response: OpenAIModelsResponse = try await send(request)
        return uniqueSorted(response.data.map(\.id))
    }

    private func googleModels() async throws -> [String] {
        var components = URLComponents(
            url: try endpoint(path: "/models"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = components?.url else {
            throw AIExplainError.invalidURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        let response: GoogleModelsResponse = try await send(request)
        return uniqueSorted(
            response.models
                .filter { model in
                    let methods = model.supportedGenerationMethods ?? []
                    return methods.isEmpty || methods.contains("generateContent") || methods.contains("streamGenerateContent")
                }
                .map { model in
                    model.name.replacingOccurrences(of: "models/", with: "")
                }
        )
    }

    private func ollamaNativeModels() async throws -> [String] {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let nativeBase = trimmedBase.hasSuffix("/v1")
            ? String(trimmedBase.dropLast(3))
            : trimmedBase
        let discovery = AIModelDiscovery(provider: provider, baseURL: nativeBase, apiKey: apiKey)
        var request = URLRequest(url: try discovery.endpoint(path: "/api/tags"))
        request.httpMethod = "GET"
        let response: OllamaTagsResponse = try await send(request)
        return uniqueSorted(response.models.map(\.name))
    }

    private func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIExplainError.invalidResponse
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw AIExplainError.requestFailed(httpResponse.statusCode, apiErrorMessage(from: data))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AIExplainError.decodeFailed
        }
    }

    private func endpoint(path: String) throws -> URL {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else {
            throw AIExplainError.missingBaseURL
        }
        guard var components = URLComponents(string: trimmedBase) else {
            throw AIExplainError.invalidURL
        }
        let lowerBase = components.path.lowercased()
        let lowerPath = path.lowercased()
        if !lowerBase.hasSuffix(lowerPath) {
            components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path
            if !components.path.hasPrefix("/") {
                components.path = "/" + components.path
            }
        }
        guard let url = components.url else {
            throw AIExplainError.invalidURL
        }
        return url
    }

    private func uniqueSorted(_ values: [String]) -> [String] {
        Array(Set(values.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
    }

    private func apiErrorMessage(from data: Data) -> String {
        guard
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let error = object["error"] as? [String: Any],
            let message = error["message"] as? String
        else {
            return ""
        }
        return String(message.prefix(500))
    }
}

enum AIExplainError: LocalizedError {
    case missingModel
    case missingBaseURL
    case missingAPIKey(String)
    case invalidURL
    case invalidResponse
    case requestFailed(Int, String)
    case emptyResponse
    case decodeFailed

    var errorDescription: String? {
        switch self {
        case .missingModel:
            return L10n.string("ai_explain.error.missing_model")
        case .missingBaseURL:
            return L10n.string("ai_explain.error.missing_base_url")
        case .missingAPIKey(let providerName):
            return L10n.format("ai_explain.error.missing_api_key", providerName)
        case .invalidURL:
            return L10n.string("ai_explain.error.invalid_url")
        case .invalidResponse:
            return L10n.string("ai_explain.error.invalid_response")
        case .requestFailed(let statusCode, let message):
            let base = message.isEmpty
                ? L10n.format("ai_explain.error.request_failed", statusCode)
                : L10n.format("ai_explain.error.request_failed_with_message", statusCode, message)
            guard let hint = Self.hint(forStatusCode: statusCode) else { return base }
            return "\(base)\n\(hint)"
        case .emptyResponse:
            return L10n.string("ai_explain.error.empty_response")
        case .decodeFailed:
            return L10n.string("ai_explain.error.decode_failed")
        }
    }

    // 常见状态码补一句可操作的排查提示，用户不必自己解读原始 HTTP 错误。
    private static func hint(forStatusCode statusCode: Int) -> String? {
        switch statusCode {
        case 401, 403:
            return L10n.string("ai_explain.error.hint.auth")
        case 404:
            return L10n.string("ai_explain.error.hint.not_found")
        case 429:
            return L10n.string("ai_explain.error.hint.rate_limited")
        case 500...599:
            return L10n.string("ai_explain.error.hint.server")
        default:
            return nil
        }
    }
}

private struct OpenAIChatResponse: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String
        }

        let message: Message
    }

    let choices: [Choice]
}

private struct OpenAIChatStreamChunk: Decodable {
    struct Choice: Decodable {
        struct Delta: Decodable {
            let content: String?
        }

        let delta: Delta?
    }

    let choices: [Choice]
}

private struct OpenAIModelsResponse: Decodable {
    struct Model: Decodable {
        let id: String
    }

    let data: [Model]
}

private struct GoogleModelsResponse: Decodable {
    struct Model: Decodable {
        let name: String
        let supportedGenerationMethods: [String]?
    }

    let models: [Model]
}

private struct OllamaTagsResponse: Decodable {
    struct Model: Decodable {
        let name: String
    }

    let models: [Model]
}

private struct AnthropicMessageResponse: Decodable {
    struct ContentBlock: Decodable {
        let text: String?
    }

    let content: [ContentBlock]
}

private struct AnthropicStreamEvent: Decodable {
    struct Delta: Decodable {
        let text: String?
    }

    let delta: Delta?
}

private struct GeminiGenerateResponse: Decodable {
    struct Candidate: Decodable {
        struct Content: Decodable {
            struct Part: Decodable {
                let text: String?
            }

            let parts: [Part]
        }

        let content: Content
    }

    let candidates: [Candidate]
}
