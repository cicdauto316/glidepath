import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GlidepathCore

final class ProviderTests: XCTestCase {
    // MARK: - SSE parser

    func testSSEParserHandlesCommentsMultilineDataAndCRLF() {
        var parser = SSEParser()
        XCTAssertEqual(parser.feed(line: ": keepalive"), [])
        XCTAssertEqual(parser.feed(line: "event: message"), [])
        XCTAssertEqual(parser.feed(line: "id: 42"), [])
        XCTAssertEqual(parser.feed(line: "data: line one"), [])
        XCTAssertEqual(parser.feed(line: "data: line two"), [])
        let events = parser.feed(line: "")
        XCTAssertEqual(events, [SSEEvent(event: "message", data: "line one\nline two", id: "42")])

        XCTAssertEqual(parser.feed(line: "data: no-trailing-blank"), [])
        XCTAssertEqual(parser.finish(), [SSEEvent(event: nil, data: "no-trailing-blank", id: nil)])

        var crlf = SSEParser()
        _ = crlf.feed(line: "data: windows\r")
        XCTAssertEqual(crlf.feed(line: "\r"), [SSEEvent(data: "windows")])
    }

    func testAppendingProviderPathKeepsBasePath() {
        let base = URL(string: "https://ai-gateway.kilo.ai/api/v1")!
        XCTAssertEqual(base.appendingGlidepathPath("chat/completions").absoluteString, "https://ai-gateway.kilo.ai/api/v1/chat/completions")
        XCTAssertEqual(base.appendingGlidepathPath("/chat/completions").absoluteString, "https://ai-gateway.kilo.ai/api/v1/chat/completions")
    }

    // MARK: - OpenAI-compatible

    func testOpenAICompatibleRequestEncodingAndHeaders() throws {
        let config = ProviderConfig(
            id: "kilo",
            name: "Kilo Gateway",
            api: .openAIChatCompletions,
            baseURL: "https://ai-gateway.kilo.ai/api/v1",
            defaultModel: "example/model",
            isBuiltIn: true,
            customHeaders: ["X-Custom": "yes"],
            extraBody: ["top_p": 0.9]
        )
        let provider = OpenAICompatibleProvider(http: MockHTTPClient())
        let image = sampleImage(width: 800, height: 600)
        let messages: [ChatMessage] = [
            .system("You are a test."),
            .user("Look here", images: [image]),
            .assistant(text: "Checking", toolCalls: [ToolCall(id: "call_1", name: "click", arguments: #"{"x":1,"y":2}"#)]),
            .tool(callID: "call_1", name: "click", output: "clicked"),
        ]
        let request = ChatRequest(
            model: "example/model",
            messages: messages,
            tools: [ToolDefinition(name: "click", description: "Click", parameters: JSONSchema.object(properties: ["x": JSONSchema.integer()], required: ["x"]))],
            temperature: 0.2,
            maxTokens: 1024,
            toolChoice: "auto",
            parallelToolCalls: false
        )
        let urlRequest = try provider.makeRequest(request, config: config, apiKey: "secret-key")

        XCTAssertEqual(urlRequest.url?.absoluteString, "https://ai-gateway.kilo.ai/api/v1/chat/completions")
        XCTAssertEqual(urlRequest.httpMethod, "POST")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Authorization"), "Bearer secret-key")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "X-Custom"), "yes")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Accept"), "text/event-stream")

        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(urlRequest.httpBody))
        XCTAssertEqual(body["model"]?.stringValue, "example/model")
        XCTAssertEqual(body["stream"]?.boolValue, true)
        XCTAssertEqual(body["temperature"]?.doubleValue, 0.2)
        XCTAssertEqual(body["max_tokens"]?.intValue, 1024)
        XCTAssertEqual(body["tool_choice"]?.stringValue, "auto")
        XCTAssertEqual(body["parallel_tool_calls"]?.boolValue, false)
        XCTAssertEqual(body["top_p"]?.doubleValue, 0.9)
        XCTAssertEqual(body["tools"]?[0]?["function"]?["name"]?.stringValue, "click")

        let encoded = try XCTUnwrap(body["messages"]?.arrayValue)
        XCTAssertEqual(encoded.count, 4)
        XCTAssertEqual(encoded[0]["role"]?.stringValue, "system")
        XCTAssertEqual(encoded[1]["content"]?[1]?["type"]?.stringValue, "image_url")
        XCTAssertTrue(encoded[1]["content"]?[1]?["image_url"]?["url"]?.stringValue?.hasPrefix("data:image/jpeg;base64,") ?? false)
        XCTAssertEqual(encoded[2]["tool_calls"]?[0]?["function"]?["name"]?.stringValue, "click")
        XCTAssertEqual(encoded[2]["tool_calls"]?[0]?["function"]?["arguments"]?.stringValue, #"{"x":1,"y":2}"#)
        XCTAssertEqual(encoded[3]["role"]?.stringValue, "tool")
        XCTAssertEqual(encoded[3]["tool_call_id"]?.stringValue, "call_1")
        XCTAssertEqual(encoded[3]["content"]?.stringValue, "clicked")
    }

    func testOpenAICompatibleStreamsTextToolCallsAndUsage() async throws {
        let chunk1 = TestSSE.chatChunk(["role": "assistant", "content": "Hel"])
        let chunk2 = TestSSE.chatChunk(["content": "lo"])
        let chunk3 = TestSSE.chatChunk([
            "tool_calls": [.object([
                "index": 0,
                "id": "call_abc",
                "type": "function",
                "function": ["name": "click", "arguments": "{\"x\":"],
            ])],
        ])
        let chunk4 = TestSSE.chatChunk([
            "tool_calls": [.object([
                "index": 0,
                "function": ["arguments": "100,\"y\":200}"],
            ])],
        ])
        let chunk5 = TestSSE.chatChunk([:], finishReason: "tool_calls")
        let usageChunk = JSONValue.object([
            "choices": [],
            "usage": ["prompt_tokens": 50, "completion_tokens": 12, "total_tokens": 62],
        ]).jsonString()

        let http = MockHTTPClient(sse: { _ in
            makeOpenAIStream(from: [chunk1, chunk2, chunk3, chunk4, chunk5, usageChunk])
        })
        let provider = OpenAICompatibleProvider(http: http)
        let config = ProviderConfig(id: "kilo", name: "Kilo", api: .openAIChatCompletions, baseURL: "https://example.test/v1")
        let stream = try await provider.streamChat(
            ChatRequest(model: "vision-model", messages: [.user("Do it")]),
            config: config,
            apiKey: "k"
        )
        let events = try await collectEvents(stream)
        let accumulator = StreamAccumulator()
        // StreamAccumulator is a value type; fold events manually through a local copy.
        var mutable = accumulator
        for event in events { mutable.apply(event) }

        XCTAssertEqual(mutable.text, "Hello")
        XCTAssertEqual(mutable.toolCalls, [ToolCall(id: "call_abc", name: "click", arguments: #"{"x":100,"y":200}"#)])
        XCTAssertEqual(mutable.finishReason, "tool_calls")
        XCTAssertEqual(mutable.usage, TokenUsage(inputTokens: 50, outputTokens: 12, totalTokens: 62))

        let sentBody = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(http.requests.first?.httpBody))
        XCTAssertEqual(sentBody["stream"]?.boolValue, true)
        XCTAssertEqual(sentBody["messages"]?[0]?["content"]?.stringValue, "Do it")
    }

    func testProviderRegistryRejectsMissingKeyAndSurfacesHTTPStatus() async throws {
        let http = MockHTTPClient(sse: { _ in throw HTTPError.status(code: 401, body: "{\"error\":{\"message\":\"bad key\"}}") })
        let registry = ProviderRegistry(http: http, retryPolicy: .none)
        let config = ProviderConfig(id: "kilo", name: "Kilo Gateway", api: .openAIChatCompletions, baseURL: "https://example.test/v1", requiresAPIKey: true)

        do {
            _ = try await registry.streamChat(ChatRequest(model: "m", messages: [.user("hi")]), config: config, apiKey: "   ")
            XCTFail("Expected missing key error")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .missingAPIKey(provider: "Kilo Gateway"))
        }
        XCTAssertTrue(http.requests.isEmpty)

        do {
            _ = try await registry.streamChat(ChatRequest(model: "m", messages: [.user("hi")]), config: config, apiKey: "key")
            XCTFail("Expected HTTP status error")
        } catch let error as HTTPError {
            XCTAssertEqual(error.statusCode, 401)
        }
    }

    func testRetryOnTransientOpenFailure() async throws {
        let attempts = LockedBox(0)
        let http = MockHTTPClient(sse: { _ in
            let count = attempts.mutate { value -> Int in
                value += 1
                return value
            }
            if count < 3 { throw HTTPError.status(code: 503, body: "busy") }
            return makeOpenAIStream(from: [TestSSE.chatChunk(["content": "ok"])])
        })
        let registry = ProviderRegistry(http: http, retryPolicy: RetryPolicy(maxRetries: 2, baseDelayMs: 1))
        let config = ProviderConfig(id: "custom", name: "Custom", api: .openAIChatCompletions, baseURL: "https://example.test/v1", requiresAPIKey: false)
        let stream = try await registry.streamChat(ChatRequest(model: "m", messages: [.user("hi")]), config: config, apiKey: nil)
        let events = try await collectEvents(stream)
        XCTAssertEqual(attempts.value, 3)
        var accumulator = StreamAccumulator()
        for event in events { accumulator.apply(event) }
        XCTAssertEqual(accumulator.text, "ok")
    }

    // MARK: - Anthropic

    func testAnthropicRequestEncoding() throws {
        let config = ProviderConfig(id: "anthropic", name: "Anthropic", api: .anthropicMessages, baseURL: "https://api.anthropic.com")
        let provider = AnthropicProvider(http: MockHTTPClient())
        let image = sampleImage()
        let request = ChatRequest(
            model: "claude-test",
            messages: [
                .system("System one"),
                .user("Look", images: [image]),
                .assistant(text: "Clicking", toolCalls: [ToolCall(id: "toolu_1", name: "click", arguments: #"{"x":10,"y":20}"#)]),
                .tool(callID: "toolu_1", name: "click", output: "done", isError: true),
                .user("Next screen", images: [image]),
            ],
            tools: [ToolDefinition(name: "click", description: "Click", parameters: JSONSchema.object(properties: ["x": JSONSchema.integer()]))],
            maxTokens: 2048,
            toolChoice: "auto",
            parallelToolCalls: false
        )
        let urlRequest = try provider.makeRequest(request, config: config, apiKey: "ant-key")
        XCTAssertEqual(urlRequest.url?.absoluteString, "https://api.anthropic.com/v1/messages")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "x-api-key"), "ant-key")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "anthropic-version"), AnthropicProvider.apiVersion)
        XCTAssertNil(urlRequest.value(forHTTPHeaderField: "Authorization"))

        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(urlRequest.httpBody))
        XCTAssertEqual(body["system"]?.stringValue, "System one")
        XCTAssertEqual(body["max_tokens"]?.intValue, 2048)
        XCTAssertEqual(body["stream"]?.boolValue, true)
        XCTAssertEqual(body["tools"]?[0]?["input_schema"]?["type"]?.stringValue, "object")
        XCTAssertEqual(body["tool_choice"]?["type"]?.stringValue, "auto")
        XCTAssertEqual(body["tool_choice"]?["disable_parallel_tool_use"]?.boolValue, true)

        let messages = try XCTUnwrap(body["messages"]?.arrayValue)
        XCTAssertEqual(messages.count, 3, "User image message, assistant tool call, then merged user tool_result + next image")
        XCTAssertEqual(messages[0]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[0]["content"]?[1]?["type"]?.stringValue, "image")
        XCTAssertEqual(messages[0]["content"]?[1]?["source"]?["type"]?.stringValue, "base64")
        XCTAssertEqual(messages[1]["role"]?.stringValue, "assistant")
        XCTAssertEqual(messages[1]["content"]?[1]?["type"]?.stringValue, "tool_use")
        XCTAssertEqual(messages[1]["content"]?[1]?["input"]?["x"]?.intValue, 10)
        XCTAssertEqual(messages[2]["role"]?.stringValue, "user")
        XCTAssertEqual(messages[2]["content"]?[0]?["type"]?.stringValue, "tool_result")
        XCTAssertEqual(messages[2]["content"]?[0]?["tool_use_id"]?.stringValue, "toolu_1")
        XCTAssertEqual(messages[2]["content"]?[0]?["is_error"]?.boolValue, true)
        XCTAssertEqual(messages[2]["content"]?[1]?["type"]?.stringValue, "text")
    }

    func testAnthropicStreamsTextAndToolUse() async throws {
        let http = MockHTTPClient(sse: { _ in
            [
                SSEEvent(event: "message_start", data: #"{"type":"message_start","message":{"usage":{"input_tokens":21,"output_tokens":1}}}"#),
                SSEEvent(event: "content_block_start", data: #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#),
                SSEEvent(event: "content_block_delta", data: #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"On it."}}"#),
                SSEEvent(event: "content_block_stop", data: #"{"type":"content_block_stop","index":0}"#),
                SSEEvent(event: "content_block_start", data: #"{"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_9","name":"click"}}"#),
                SSEEvent(event: "content_block_delta", data: #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"x\":5,"}}"#),
                SSEEvent(event: "content_block_delta", data: #"{"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"y\":6}"}}"#),
                SSEEvent(event: "message_delta", data: #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":17}}"#),
                SSEEvent(event: "message_stop", data: #"{"type":"message_stop"}"#),
            ]
        })
        let provider = AnthropicProvider(http: http)
        let config = ProviderConfig(id: "anthropic", name: "Anthropic", api: .anthropicMessages, baseURL: "https://api.anthropic.com")
        let stream = try await provider.streamChat(ChatRequest(model: "claude-test", messages: [.user("Click")]), config: config, apiKey: "k")
        let events = try await collectEvents(stream)
        var accumulator = StreamAccumulator()
        for event in events { accumulator.apply(event) }
        XCTAssertEqual(accumulator.text, "On it.")
        XCTAssertEqual(accumulator.toolCalls, [ToolCall(id: "toolu_9", name: "click", arguments: #"{"x":5,"y":6}"#)])
        XCTAssertEqual(accumulator.usage, TokenUsage(inputTokens: 21, outputTokens: 17))
        XCTAssertEqual(accumulator.finishReason, "tool_use")
    }

    func testAnthropicPrependsUserWhenMessagesStartWithAssistant() {
        let encoded = AnthropicProvider.encodeMessages([.assistant(text: "orphan", toolCalls: [])])
        XCTAssertEqual(encoded.first?["role"]?.stringValue, "user")
        XCTAssertEqual(encoded.count, 2)
    }

    // MARK: - OpenAI Responses

    func testOpenAIResponsesRequestEncoding() throws {
        let config = ProviderConfig(id: "openai", name: "OpenAI", api: .openAIResponses, baseURL: "https://api.openai.com/v1")
        let provider = OpenAIResponsesProvider(http: MockHTTPClient())
        let image = sampleImage()
        let request = ChatRequest(
            model: "gpt-test",
            messages: [
                .system("Be helpful"),
                .user("Open", images: [image]),
                .assistant(text: "", toolCalls: [ToolCall(id: "call_1", name: "press_key", arguments: #"{"key":"return"}"#)]),
                .tool(callID: "call_1", name: "press_key", output: "pressed"),
            ],
            tools: [ToolDefinition(name: "press_key", description: "Press", parameters: JSONSchema.object(properties: ["key": JSONSchema.string()]))],
            maxTokens: 512,
            reasoningEffort: "low",
            parallelToolCalls: false
        )
        let urlRequest = try provider.makeRequest(request, config: config, apiKey: "oa-key")
        XCTAssertEqual(urlRequest.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(urlRequest.value(forHTTPHeaderField: "Authorization"), "Bearer oa-key")
        let body = try JSONDecoder().decode(JSONValue.self, from: XCTUnwrap(urlRequest.httpBody))
        XCTAssertEqual(body["instructions"]?.stringValue, "Be helpful")
        XCTAssertEqual(body["max_output_tokens"]?.intValue, 512)
        XCTAssertEqual(body["reasoning"]?["effort"]?.stringValue, "low")
        XCTAssertEqual(body["tools"]?[0]?["name"]?.stringValue, "press_key")
        XCTAssertEqual(body["parallel_tool_calls"]?.boolValue, false)
        let input = try XCTUnwrap(body["input"]?.arrayValue)
        XCTAssertEqual(input[0]["content"]?[1]?["type"]?.stringValue, "input_image")
        XCTAssertEqual(input[0]["content"]?[1]?["image_url"]?.stringValue?.hasPrefix("data:image/jpeg;base64,"), true)
        XCTAssertEqual(input[1]["type"]?.stringValue, "function_call")
        XCTAssertEqual(input[1]["call_id"]?.stringValue, "call_1")
        XCTAssertEqual(input[2]["type"]?.stringValue, "function_call_output")
        XCTAssertEqual(input[2]["output"]?.stringValue, "pressed")
    }

    func testOpenAIResponsesStreamsTextFunctionCallAndUsage() async throws {
        let http = MockHTTPClient(sse: { _ in
            [
                TestSSE.data(["type": "response.output_text.delta", "delta": "Sure"]),
                TestSSE.data(["type": "response.output_text.delta", "delta": ", clicking."]),
                TestSSE.data([
                    "type": "response.output_item.added",
                    "output_index": 1,
                    "item": ["type": "function_call", "call_id": "call_r1", "name": "click", "arguments": ""],
                ]),
                TestSSE.data(["type": "response.function_call_arguments.delta", "output_index": 1, "delta": "{\"x\":3,"]),
                TestSSE.data(["type": "response.function_call_arguments.delta", "output_index": 1, "delta": "\"y\":4}"]),
                TestSSE.data([
                    "type": "response.completed",
                    "response": ["usage": ["input_tokens": 33, "output_tokens": 14, "total_tokens": 47]],
                ]),
            ]
        })
        let provider = OpenAIResponsesProvider(http: http)
        let config = ProviderConfig(id: "openai", name: "OpenAI", api: .openAIResponses, baseURL: "https://api.openai.com/v1")
        let stream = try await provider.streamChat(ChatRequest(model: "gpt-test", messages: [.user("Click")]), config: config, apiKey: "k")
        let events = try await collectEvents(stream)
        var accumulator = StreamAccumulator()
        for event in events { accumulator.apply(event) }
        XCTAssertEqual(accumulator.text, "Sure, clicking.")
        XCTAssertEqual(accumulator.toolCalls, [ToolCall(id: "call_r1", name: "click", arguments: #"{"x":3,"y":4}"#)])
        XCTAssertEqual(accumulator.usage, TokenUsage(inputTokens: 33, outputTokens: 14, totalTokens: 47))
        XCTAssertEqual(accumulator.finishReason, "completed")
    }

    func testOpenAIResponsesSurfacesErrorEvent() async throws {
        let http = MockHTTPClient(sse: { _ in
            [TestSSE.data(["type": "error", "error": ["message": "model not found"]])]
        })
        let provider = OpenAIResponsesProvider(http: http)
        let config = ProviderConfig(id: "openai", name: "OpenAI", api: .openAIResponses, baseURL: "https://api.openai.com/v1")
        let stream = try await provider.streamChat(ChatRequest(model: "nope", messages: [.user("Hi")]), config: config, apiKey: "k")
        do {
            _ = try await collectEvents(stream)
            XCTFail("Expected provider error")
        } catch let error as ProviderError {
            XCTAssertEqual(error, .provider(message: "model not found"))
        }
    }

    // MARK: - Model catalog

    func testModelCatalogParsesCapabilitiesAndSortsComputerUseModelsFirst() throws {
        let json = """
        {
          "data": [
            {"id": "text/only-model", "context_length": 8192, "architecture": {"input_modalities": ["text"]}, "supported_parameters": ["tools"]},
            {"id": "unknown/model", "name": "Unknown Model"},
            {"id": "acme/vision-tools", "name": "Vision Tools", "context_length": 200000, "architecture": {"input_modalities": ["text", "image"]}, "supported_parameters": ["tools", "temperature"]},
            {"id": "kilo-auto/frontier", "architecture": {"input_modalities": ["text", "image"]}, "supported_parameters": ["tools"]},
            {"id": "no-tools/model", "architecture": {"modality": "text+image->text"}}
          ]
        }
        """
        let models = try ModelCatalogService.parseModels(data: Data(json.utf8))
        XCTAssertEqual(models.count, 5)
        let confirmed = models.filter(\.isConfirmedComputerUseCapable).map(\.id)
        XCTAssertEqual(Set(confirmed), ["acme/vision-tools", "kilo-auto/frontier"])
        XCTAssertEqual(models.suffix(3).compactMap(\.id), ["no-tools/model", "unknown/model", "text/only-model"],
                       "Known-incompatible models go last; unknown-capability models sit in the middle")
        XCTAssertEqual(models.last?.id, "text/only-model")
        let vision = try XCTUnwrap(models.first { $0.id == "acme/vision-tools" })
        XCTAssertEqual(vision.name, "Vision Tools")
        XCTAssertEqual(vision.contextLength, 200_000)
        XCTAssertEqual(vision.contextLengthLabel, "200K ctx")
        XCTAssertEqual(vision.ownedBy, "acme")
        let unknown = try XCTUnwrap(models.first { $0.id == "unknown/model" })
        XCTAssertNil(unknown.supportsVision)
        XCTAssertNil(unknown.supportsTools)
        XCTAssertTrue(models.firstIndex { $0.id == "acme/vision-tools" }! < models.firstIndex { $0.id == "unknown/model" }!)
        XCTAssertTrue(models.firstIndex { $0.id == "no-tools/model" }! < models.firstIndex { $0.id == "text/only-model" }!)
        XCTAssertTrue(models.firstIndex { $0.id == "unknown/model" }! < models.firstIndex { $0.id == "text/only-model" }!)
    }

    func testApplyingFetchedModelsKeepsManualModelsAndChoosesVisionToolsDefault() {
        let config = ProviderConfig(id: "kilo", name: "Kilo", api: .openAIChatCompletions, baseURL: "https://example.test/v1", defaultModel: "old/removed", models: ["old/removed", "manual/fine-tune"])
        let fetched = [
            ModelInfo(id: "kilo-auto/frontier", supportsVision: true, supportsTools: true),
            ModelInfo(id: "acme/vision-tools", supportsVision: true, supportsTools: true),
            ModelInfo(id: "text/only", supportsVision: false, supportsTools: true),
        ]
        let updated = ModelCatalogService.applying(models: fetched, to: config)
        XCTAssertEqual(Array(updated.models.prefix(3)), ["kilo-auto/frontier", "acme/vision-tools", "text/only"])
        XCTAssertTrue(updated.models.contains("manual/fine-tune"))
        XCTAssertEqual(updated.defaultModel, "acme/vision-tools", "Skips router meta-model when a concrete options exists")
    }

    func testFetchModelsUsesProtocolSpecificAuthAndEndpoint() async throws {
        let body = Data(#"{"data":[{"id":"m1","supported_parameters":["tools"],"architecture":{"input_modalities":["text","image"]}}]}"#.utf8)
        let http = MockHTTPClient(send: { _ in HTTPResponse(statusCode: 200, body: body) })
        let service = ModelCatalogService(http: http)
        let openAI = ProviderConfig(id: "kilo", name: "Kilo", api: .openAIChatCompletions, baseURL: "https://ai-gateway.kilo.ai/api/v1")
        let models = try await service.fetchModels(config: openAI, apiKey: "kilo-key")
        XCTAssertEqual(models.map(\.id), ["m1"])
        XCTAssertEqual(http.requests.last?.url?.absoluteString, "https://ai-gateway.kilo.ai/api/v1/models")
        XCTAssertEqual(http.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer kilo-key")

        let anthropic = ProviderConfig(id: "anthropic", name: "Anthropic", api: .anthropicMessages, baseURL: "https://api.anthropic.com")
        _ = try await service.fetchModels(config: anthropic, apiKey: "ant-key")
        XCTAssertEqual(http.requests.last?.url?.absoluteString, "https://api.anthropic.com/v1/models")
        XCTAssertEqual(http.requests.last?.value(forHTTPHeaderField: "x-api-key"), "ant-key")
        XCTAssertEqual(http.requests.last?.value(forHTTPHeaderField: "anthropic-version"), AnthropicProvider.apiVersion)

        let local = ProviderConfig(id: "ollama", name: "Ollama", api: .openAIChatCompletions, baseURL: "http://localhost:11434/v1", requiresAPIKey: false)
        _ = try await service.fetchModels(config: local, apiKey: nil)
        XCTAssertNil(http.requests.last?.value(forHTTPHeaderField: "Authorization"))
    }
}
