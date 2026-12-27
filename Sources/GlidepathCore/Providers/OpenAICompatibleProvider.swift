import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Adapter for OpenAI-compatible Chat Completions APIs: Kilo Gateway, OpenRouter, Groq, DeepSeek, Ollama,
/// LM Studio, Google's OpenAI-compatible Gemini endpoint and most custom providers.
public final class OpenAICompatibleProvider: ModelProvider, @unchecked Sendable {
    private let http: HTTPClient
    private let retryPolicy: RetryPolicy

    public init(http: HTTPClient, retryPolicy: RetryPolicy = .default) {
        self.http = http
        self.retryPolicy = retryPolicy
    }

    public func streamChat(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) async throws -> AsyncThrowingStream<ModelStreamEvent, Error> {
        let urlRequest = try makeRequest(request, config: config, apiKey: apiKey)
        let sse = try await ProviderSupport.openSSEWithRetry(http: http, request: urlRequest, retryPolicy: retryPolicy)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in sse {
                        if Task.isCancelled { break }
                        if event.data.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
                            continuation.finish()
                            return
                        }
                        if let error = ProviderSupport.sseError(from: event) {
                            throw ProviderError.provider(message: error)
                        }
                        guard let value = try? JSONValue.parse(event.data) else { continue }
                        if let error = value["error"], !error.isNull {
                            let message = error["message"]?.stringValue ?? error.stringValue ?? error.jsonString()
                            throw ProviderError.provider(message: message)
                        }
                        for streamEvent in Self.parseChunk(value) {
                            continuation.yield(streamEvent)
                        }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    if Task.isCancelled {
                        continuation.finish()
                    } else {
                        continuation.finish(throwing: error)
                    }
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    public static func parseChunk(_ value: JSONValue) -> [ModelStreamEvent] {
        var events: [ModelStreamEvent] = []
        if let usageValue = value["usage"], !usageValue.isNull {
            let input = usageValue["prompt_tokens"]?.intValue ?? usageValue["input_tokens"]?.intValue
            let output = usageValue["completion_tokens"]?.intValue ?? usageValue["output_tokens"]?.intValue
            let total = usageValue["total_tokens"]?.intValue
            if input != nil || output != nil || total != nil {
                events.append(.usage(TokenUsage(inputTokens: input, outputTokens: output, totalTokens: total)))
            }
        }
        guard let choices = value["choices"]?.arrayValue, let first = choices.first else {
            return events
        }
        let delta = first["delta"]
        let message = first["message"]

        if let delta {
            if let content = delta["content"] {
                if let text = content.stringValue, !text.isEmpty {
                    events.append(.textDelta(text))
                } else if let parts = content.arrayValue {
                    for part in parts {
                        if let text = part["text"]?.stringValue, !text.isEmpty {
                            events.append(.textDelta(text))
                        }
                    }
                }
            }
            if let toolCalls = delta["tool_calls"]?.arrayValue {
                for (position, call) in toolCalls.enumerated() {
                    let index = call["index"]?.intValue ?? position
                    let function = call["function"]
                    let name = function?["name"]?.stringValue
                    let arguments = function?["arguments"]?.stringValue ?? ""
                    let id = call["id"]?.stringValue
                    if (name?.isEmpty ?? true) && arguments.isEmpty && (id?.isEmpty ?? true) { continue }
                    events.append(.toolCallDelta(ToolCallDelta(index: index, id: id, name: name, argumentsDelta: arguments)))
                }
            }
        } else if let message, first["finish_reason"] != nil || first["delta"] == nil {
            // Some gateways send a non-streaming message object inside the stream. Handle it defensively.
            if let text = message["content"]?.stringValue, !text.isEmpty {
                events.append(.textDelta(text))
            }
            if let toolCalls = message["tool_calls"]?.arrayValue {
                for (position, call) in toolCalls.enumerated() {
                    let function = call["function"]
                    let id = call["id"]?.stringValue
                    let name = function?["name"]?.stringValue
                    let arguments = function?["arguments"]?.stringValue ?? "{}"
                    events.append(.toolCallDelta(ToolCallDelta(index: position, id: id, name: name, argumentsDelta: arguments)))
                }
            }
        }

        if let finishReason = first["finish_reason"]?.stringValue, !finishReason.isEmpty {
            events.append(.finished(finishReason: finishReason))
        }
        return events
    }

    public func makeRequest(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) throws -> URLRequest {
        guard let url = config.chatURL else {
            throw ProviderError.invalidURL(config.baseURL)
        }
        var headers: [String: String] = [
            "Accept": "text/event-stream",
        ]
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !key.isEmpty {
            headers["Authorization"] = "Bearer \(key)"
        }
        for (header, value) in config.customHeaders where !header.isEmpty {
            headers[header] = value
        }

        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "messages": .array(Self.encodeMessages(request.messages)),
            "stream": true,
        ]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "type": "function",
                    "function": [
                        "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": tool.parameters,
                    ],
                ]
            })
            if let toolChoice = request.toolChoice { body["tool_choice"] = .string(toolChoice) }
        }
        if let parallel = request.parallelToolCalls { body["parallel_tool_calls"] = .bool(parallel) }
        if let temperature = request.temperature { body["temperature"] = .number(temperature) }
        if let maxTokens = request.maxTokens { body["max_tokens"] = .number(Double(maxTokens)) }
        if let reasoningEffort = request.reasoningEffort, !reasoningEffort.isEmpty {
            body["reasoning_effort"] = .string(reasoningEffort)
        }
        for (key, value) in config.extraBody {
            body[key] = value
        }
        return try ProviderSupport.makeJSONRequest(url: url, headers: headers, body: .object(body))
    }

    public static func encodeMessages(_ messages: [ChatMessage]) -> [JSONValue] {
        var result: [JSONValue] = []
        for message in messages {
            switch message.role {
            case .system:
                let text = message.text
                if text.isEmpty { continue }
                result.append(["role": "system", "content": .string(text)])
            case .user:
                if message.isEmptyForProvider { continue }
                if message.images.isEmpty {
                    result.append(["role": "user", "content": .string(message.text)])
                } else {
                    var parts: [JSONValue] = []
                    let text = message.text
                    if !text.isEmpty {
                        parts.append(["type": "text", "text": .string(text)])
                    }
                    for image in message.images {
                        parts.append([
                            "type": "image_url",
                            "image_url": ["url": .string(image.dataURL)],
                        ])
                    }
                    result.append(["role": "user", "content": .array(parts)])
                }
            case .assistant:
                var entry: [String: JSONValue] = ["role": "assistant"]
                if message.toolCalls.isEmpty {
                    guard !message.text.isEmpty else { continue }
                    entry["content"] = .string(message.text)
                } else {
                    entry["content"] = message.text.isEmpty ? .null : .string(message.text)
                    entry["tool_calls"] = .array(message.toolCalls.map { call in
                        [
                            "id": .string(call.id),
                            "type": "function",
                            "function": [
                                "name": .string(call.name),
                                "arguments": .string(call.arguments),
                            ],
                        ]
                    })
                }
                result.append(.object(entry))
            case .tool:
                guard let callID = message.toolCallID, !callID.isEmpty else { continue }
                result.append([
                    "role": "tool",
                    "tool_call_id": .string(callID),
                    "content": .string(message.text),
                ])
            }
        }
        return result
    }
}
