import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Adapter for OpenAI's Responses API (also usable for custom OpenAI-compatible Responses endpoints).
public final class OpenAIResponsesProvider: ModelProvider, @unchecked Sendable {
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
                        guard let value = try? JSONValue.parse(event.data) else { continue }
                        let type = value["type"]?.stringValue ?? event.event ?? ""
                        if type == "error" || type == "response.failed" {
                            let message = value["error"]?["message"]?.stringValue
                                ?? value["message"]?.stringValue
                                ?? value["response"]?["error"]?["message"]?.stringValue
                                ?? value.jsonString()
                            throw ProviderError.provider(message: message)
                        }
                        if type == "response.completed" || type == "response.incomplete" {
                            for streamEvent in Self.parseEvent(value) { continuation.yield(streamEvent) }
                            continuation.finish()
                            return
                        }
                        for streamEvent in Self.parseEvent(value) {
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

    public static func parseEvent(_ value: JSONValue) -> [ModelStreamEvent] {
        guard let type = value["type"]?.stringValue else { return [] }
        switch type {
        case "response.output_text.delta":
            if let delta = value["delta"]?.stringValue, !delta.isEmpty {
                return [.textDelta(delta)]
            }
            return []
        case "response.output_item.added":
            guard let item = value["item"], item["type"]?.stringValue == "function_call" else { return [] }
            let index = value["output_index"]?.intValue ?? 0
            let callID = item["call_id"]?.stringValue ?? item["id"]?.stringValue
            let name = item["name"]?.stringValue
            let arguments = item["arguments"]?.stringValue ?? ""
            return [.toolCallDelta(ToolCallDelta(index: index, id: callID, name: name, argumentsDelta: arguments))]
        case "response.function_call_arguments.delta":
            let index = value["output_index"]?.intValue ?? 0
            let delta = value["delta"]?.stringValue ?? ""
            if delta.isEmpty { return [] }
            return [.toolCallDelta(ToolCallDelta(index: index, argumentsDelta: delta))]
        case "response.completed", "response.incomplete":
            var events: [ModelStreamEvent] = []
            if let usage = value["response"]?["usage"] {
                let input = usage["input_tokens"]?.intValue
                let output = usage["output_tokens"]?.intValue
                let total = usage["total_tokens"]?.intValue
                events.append(.usage(TokenUsage(inputTokens: input, outputTokens: output, totalTokens: total)))
            }
            let reason = value["response"]?["incomplete_details"]?["reason"]?.stringValue
            events.append(.finished(finishReason: reason ?? (type == "response.incomplete" ? "incomplete" : "completed")))
            return events
        default:
            return []
        }
    }

    public func makeRequest(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) throws -> URLRequest {
        guard let url = config.chatURL else {
            throw ProviderError.invalidURL(config.baseURL)
        }
        var headers: [String: String] = ["Accept": "text/event-stream"]
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !key.isEmpty { headers["Authorization"] = "Bearer \(key)" }
        for (header, value) in config.customHeaders where !header.isEmpty {
            headers[header] = value
        }

        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "input": .array(Self.encodeInput(request.messages)),
            "stream": true,
        ]
        let instructions = request.messages.filter { $0.role == .system }.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !instructions.isEmpty { body["instructions"] = .string(instructions) }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "type": "function",
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "parameters": tool.parameters,
                ]
            })
            if let choice = request.toolChoice { body["tool_choice"] = .string(choice) }
        }
        if let parallel = request.parallelToolCalls { body["parallel_tool_calls"] = .bool(parallel) }
        if let temperature = request.temperature { body["temperature"] = .number(temperature) }
        if let maxTokens = request.maxTokens { body["max_output_tokens"] = .number(Double(maxTokens)) }
        if let effort = request.reasoningEffort, !effort.isEmpty {
            body["reasoning"] = ["effort": .string(effort)]
        }
        for (extraKey, extraValue) in config.extraBody {
            body[extraKey] = extraValue
        }
        return try ProviderSupport.makeJSONRequest(url: url, headers: headers, body: .object(body))
    }

    public static func encodeInput(_ messages: [ChatMessage]) -> [JSONValue] {
        var items: [JSONValue] = []
        for message in messages {
            switch message.role {
            case .system:
                continue
            case .user:
                let (text, images) = message.textAndImages
                if images.isEmpty && message.toolCalls.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                if images.isEmpty {
                    items.append(["role": "user", "content": .string(text)])
                } else {
                    var content: [JSONValue] = []
                    if !text.isEmpty {
                        content.append(["type": "input_text", "text": .string(text)])
                    }
                    for image in images {
                        content.append([
                            "type": "input_image",
                            "image_url": .string(image.dataURL),
                        ])
                    }
                    items.append(["role": "user", "content": .array(content)])
                }
            case .assistant:
                let text = message.text
                if !text.isEmpty {
                    items.append(["role": "assistant", "content": .string(text)])
                }
                for call in message.toolCalls {
                    items.append([
                        "type": "function_call",
                        "call_id": .string(call.id),
                        "name": .string(call.name),
                        "arguments": .string(call.arguments),
                    ])
                }
            case .tool:
                guard let callID = message.toolCallID, !callID.isEmpty else { continue }
                items.append([
                    "type": "function_call_output",
                    "call_id": .string(callID),
                    "output": .string(message.text),
                ])
            }
        }
        return items
    }
}
