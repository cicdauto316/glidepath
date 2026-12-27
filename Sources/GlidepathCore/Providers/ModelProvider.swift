import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ChatRequest: Sendable {
    public var model: String
    public var messages: [ChatMessage]
    public var tools: [ToolDefinition]
    public var temperature: Double?
    public var maxTokens: Int?
    public var reasoningEffort: String?
    public var toolChoice: String?
    public var parallelToolCalls: Bool?

    public init(
        model: String,
        messages: [ChatMessage],
        tools: [ToolDefinition] = [],
        temperature: Double? = nil,
        maxTokens: Int? = nil,
        reasoningEffort: String? = nil,
        toolChoice: String? = nil,
        parallelToolCalls: Bool? = nil
    ) {
        self.model = model
        self.messages = messages
        self.tools = tools
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.reasoningEffort = reasoningEffort
        self.toolChoice = toolChoice
        self.parallelToolCalls = parallelToolCalls
    }
}

public protocol ModelProvider: Sendable {
    func streamChat(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) async throws -> AsyncThrowingStream<ModelStreamEvent, Error>
}

public enum ProviderError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey(provider: String)
    case invalidURL(String)
    case unsupportedProtocol(String)
    case encodingFailed(String)
    case emptyResponse
    case provider(message: String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider): return "\(provider) needs an API key. Add one in Providers."
        case .invalidURL(let value): return "Invalid provider URL: \(value)"
        case .unsupportedProtocol(let value): return "Unsupported provider protocol: \(value)"
        case .encodingFailed(let detail): return "Could not encode the request: \(detail)"
        case .emptyResponse: return "The model returned an empty response."
        case .provider(let message): return message
        }
    }
}

public struct RetryPolicy: Sendable {
    public var maxRetries: Int
    public var baseDelayMs: Int

    public init(maxRetries: Int = 2, baseDelayMs: Int = 400) {
        self.maxRetries = maxRetries
        self.baseDelayMs = baseDelayMs
    }

    public static let `default` = RetryPolicy()
    public static let none = RetryPolicy(maxRetries: 0, baseDelayMs: 0)
}

/// Shared plumbing for provider adapters.
public struct ProviderSupport {
    /// Opens an SSE stream, retrying transient connection failures before any data has been received.
    public static func openSSEWithRetry(
        http: HTTPClient,
        request: URLRequest,
        retryPolicy: RetryPolicy
    ) async throws -> AsyncThrowingStream<SSEEvent, Error> {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await http.openSSE(request)
            } catch let error as HTTPError {
                if Task.isCancelled { throw CancellationError() }
                let retryable: Bool
                switch error {
                case .cancelled: retryable = false
                case .transport: retryable = true
                case .status(let code, _): retryable = code == 408 || code == 409 || code == 425 || code == 429 || (500...599).contains(code)
                default: retryable = false
                }
                guard retryable, attempt < retryPolicy.maxRetries else { throw error }
                attempt += 1
                let delay = retryPolicy.baseDelayMs * (1 << (attempt - 1))
                try await Task.sleep(nanoseconds: UInt64(max(0, delay)) * 1_000_000)
            } catch let error as URLError {
                guard error.code != .cancelled, attempt < retryPolicy.maxRetries else { throw HTTPError.transport(error.localizedDescription) }
                attempt += 1
                let delay = retryPolicy.baseDelayMs * (1 << (attempt - 1))
                try await Task.sleep(nanoseconds: UInt64(max(0, delay)) * 1_000_000)
            }
        }
    }

    public static func makeJSONRequest(
        url: URL,
        method: String = "POST",
        headers: [String: String],
        body: JSONValue
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 300
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        do {
            request.httpBody = try body.encodedJSONData()
        } catch {
            throw ProviderError.encodingFailed(error.localizedDescription)
        }
        return request
    }

    public static func augmentedRequest(_ request: URLRequest, config: ProviderConfig) -> URLRequest {
        let result = request
        // Config headers were already merged by the caller; kept as a hook for future per-provider tweaks.
        _ = config
        return result
    }

    public static func sseError(from event: SSEEvent) -> String? {
        guard let value = try? JSONValue.parse(event.data) else { return nil }
        return sseErrorMessage(in: value)
    }

    /// Extracts an error message from an already-parsed SSE payload, so stream adapters decode each event
    /// only once instead of parsing it again for error detection.
    public static func sseErrorMessage(in value: JSONValue) -> String? {
        guard let error = value["error"] else { return nil }
        if let message = error["message"]?.stringValue { return message }
        if let message = error.stringValue { return message }
        return error.jsonString()
    }
}

public extension JSONEncoder {
    static var glidepath: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }
}

public extension JSONDecoder {
    static var glidepath: JSONDecoder { JSONDecoder() }
}

/// Routes each provider protocol to its adapter.
public final class ProviderRegistry: @unchecked Sendable {
    private let http: HTTPClient
    private let retryPolicy: RetryPolicy
    private let providers: [ProviderProtocol: any ModelProvider]

    public init(http: HTTPClient = URLSessionHTTPClient(), retryPolicy: RetryPolicy = .default) {
        self.http = http
        self.retryPolicy = retryPolicy
        let chat = OpenAICompatibleProvider(http: http, retryPolicy: retryPolicy)
        let responses = OpenAIResponsesProvider(http: http, retryPolicy: retryPolicy)
        let anthropic = AnthropicProvider(http: http, retryPolicy: retryPolicy)
        self.providers = [
            .openAIChatCompletions: chat,
            .openAIResponses: responses,
            .anthropicMessages: anthropic,
        ]
    }

    public func provider(for api: ProviderProtocol) throws -> any ModelProvider {
        guard let provider = providers[api] else {
            throw ProviderError.unsupportedProtocol(api.rawValue)
        }
        return provider
    }

    public func streamChat(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) async throws -> AsyncThrowingStream<ModelStreamEvent, Error> {
        if config.requiresAPIKey {
            let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if key.isEmpty { throw ProviderError.missingAPIKey(provider: config.name) }
        }
        let provider = try provider(for: config.api)
        return try await provider.streamChat(request, config: config, apiKey: apiKey)
    }
}
