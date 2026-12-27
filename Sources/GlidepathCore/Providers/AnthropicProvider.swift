import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Native adapter for Anthropic's Messages API (streaming, tool use and vision).
public final class AnthropicProvider: ModelProvider, @unchecked Sendable {
    public static let apiVersion = "2023-06-01"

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
                        if let error = ProviderSupport.sseError(from: event) {
                            throw ProviderError.provider(message: error)
                        }
                        guard let value = try? JSONValue.parse(event.data) else { continue }
                        if let error = value["error"] {
                            let message = error["message"]?.stringValue ?? error.stringValue ?? error.jsonString()
                            throw ProviderError.provider(message: message)
                        }
                        let parsed = Self.parseEvent(value)
                        for streamEvent in parsed {
                            continuation.yield(streamEvent)
                            if case .finished = streamEvent {
                                continuation.finish()
                                return
                            }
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
        case "message_start":
            var events: [ModelStreamEvent] = []
            if let usage = value["message"]?["usage"] {
                // Anthropic's `message_delta.usage.output_tokens` is cumulative for the whole message, so only
                // take the (already final) input token count here; adding both would double-count output tokens.
                let input = usage["input_tokens"]?.intValue
                if input != nil {
                    events.append(.usage(TokenUsage(inputTokens: input)))
                }
            }
            return events
        case "content_block_start":
            let index = value["index"]?.intValue ?? 0
            guard let block = value["content_block"] else { return [] }
            if block["type"]?.stringValue == "tool_use" {
                let id = block["id"]?.stringValue
                let name = block["name"]?.stringValue
                return [.toolCallDelta(ToolCallDelta(index: index, id: id, name: name, argumentsDelta: ""))]
            }
            if block["type"]?.stringValue == "text", let text = block["text"]?.stringValue, !text.isEmpty {
                return [.textDelta(text)]
            }
            return []
        case "content_block_delta":
            let index = value["index"]?.intValue ?? 0
            guard let delta = value["delta"] else { return [] }
            switch delta["type"]?.stringValue {
            case "text_delta":
                if let text = delta["text"]?.stringValue, !text.isEmpty { return [.textDelta(text)] }
            case "input_json_delta":
                if let partial = delta["partial_json"]?.stringValue, !partial.isEmpty {
                    return [.toolCallDelta(ToolCallDelta(index: index, argumentsDelta: partial))]
                }
            default:
                break
            }
            return []
        case "message_delta":
            var events: [ModelStreamEvent] = []
            if let usage = value["usage"], let output = usage["output_tokens"]?.intValue {
                events.append(.usage(TokenUsage(outputTokens: output)))
            }
            if let stopReason = value["delta"]?["stop_reason"]?.stringValue {
                events.append(.finished(finishReason: stopReason))
            }
            return events
        case "message_stop":
            return [.finished(finishReason: nil)]
        case "error":
            return []
        default:
            return []
        }
    }

    public func makeRequest(_ request: ChatRequest, config: ProviderConfig, apiKey: String?) throws -> URLRequest {
        guard let url = config.chatURL else {
            throw ProviderError.invalidURL(config.baseURL)
        }
        var headers: [String: String] = [
            "Accept": "text/event-stream",
            "anthropic-version": Self.apiVersion,
        ]
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !key.isEmpty { headers["x-api-key"] = key }
        for (header, value) in config.customHeaders where !header.isEmpty {
            headers[header] = value
        }

        var body: [String: JSONValue] = [
            "model": .string(request.model),
            "max_tokens": .number(Double(request.maxTokens ?? 4096)),
            "stream": true,
            "messages": .array(Self.encodeMessages(request.messages)),
        ]
        let system = request.messages.filter { $0.role == .system }.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !system.isEmpty { body["system"] = .string(system) }
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                [
                    "name": .string(tool.name),
                    "description": .string(tool.description),
                    "input_schema": tool.parameters,
                ]
            })
            switch request.toolChoice {
            case "auto": body["tool_choice"] = ["type": "auto"]
            case "required", "any": body["tool_choice"] = ["type": "any"]
            case "none": body["tool_choice"] = ["type": "none"]
            default: break
            }
            if let parallel = request.parallelToolCalls, parallel == false {
                body["tool_choice"] = ["type": "auto", "disable_parallel_tool_use": true]
            }
        }
        if let temperature = request.temperature {
            body["temperature"] = .number(temperature)
        }
        for (extraKey, extraValue) in config.extraBody {
            body[extraKey] = extraValue
        }
        return try ProviderSupport.makeJSONRequest(url: url, headers: headers, body: .object(body))
    }

    public static func encodeMessages(_ messages: [ChatMessage]) -> [JSONValue] {
        var encoded: [(role: String, blocks: [JSONValue])] = []

        func append(role: String, blocks: [JSONValue]) {
            guard !blocks.isEmpty else { return }
            if let lastIndex = encoded.indices.last, encoded[lastIndex].role == role {
                encoded[lastIndex].blocks.append(contentsOf: blocks)
            } else {
                encoded.append((role, blocks))
            }
        }

        for message in messages where message.role != .system {
            switch message.role {
            case .system:
                continue
            case .user:
                var blocks: [JSONValue] = []
                let text = message.text
                if !text.isEmpty {
                    blocks.append(["type": "text", "text": .string(text)])
                }
                for image in message.images {
                    blocks.append([
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": .string(image.mimeType),
                            "data": .string(image.base64),
                        ],
                    ])
                }
                append(role: "user", blocks: blocks)
            case .assistant:
                var blocks: [JSONValue] = []
                if !message.text.isEmpty {
                    blocks.append(["type": "text", "text": .string(message.text)])
                }
                for call in message.toolCalls {
                    let input: JSONValue
                    if let parsed = try? JSONValue.parse(call.arguments), case .object = parsed {
                        input = parsed
                    } else {
                        input = .object([:])
                    }
                    blocks.append([
                        "type": "tool_use",
                        "id": .string(call.id),
                        "name": .string(call.name),
                        "input": input,
                    ])
                }
                append(role: "assistant", blocks: blocks)
            case .tool:
                guard let callID = message.toolCallID, !callID.isEmpty else { continue }
                var block: [String: JSONValue] = [
                    "type": "tool_result",
                    "tool_use_id": .string(callID),
                    "content": .string(message.text),
                ]
                if message.isError == true { block["is_error"] = true }
                append(role: "user", blocks: [.object(block)])
            }
        }

        // Anthropic requires the first message to use the user role. If trimming ever removed it, synthesize one.
        if encoded.first?.role != "user" {
            encoded.insert(("user", [["type": "text", "text": "(continue)"]]), at: 0)
        }

        return encoded.map { entry in
            [
                "role": .string(entry.role),
                "content": .array(entry.blocks),
            ]
        }
    }
}
