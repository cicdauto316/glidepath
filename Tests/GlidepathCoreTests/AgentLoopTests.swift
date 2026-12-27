import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GlidepathCore

private struct CaptureRecord: Equatable, Sendable {
    var includeScreenshot: Bool
    var forceScreenshot: Bool
}

private final class MockExecutor: AgentToolExecutor, @unchecked Sendable {
    typealias ExecuteHandler = @Sendable (ToolCall) async throws -> ToolExecutionResult
    typealias ContextHandler = @Sendable (Bool, Bool) -> TurnContext?

    private let initial: TurnContext?
    private let initialError: Error?
    private let executeHandler: ExecuteHandler
    private let contextHandler: ContextHandler
    private let executedBox = LockedBox<[ToolCall]>([])
    private let captureBox = LockedBox<[CaptureRecord]>([])
    private let initialCaptureCountBox = LockedBox(0)
    private let startedBox = LockedBox(false)

    init(
        initial: TurnContext? = TurnContext(text: nil, images: []),
        initialError: Error? = nil,
        contextHandler: @escaping ContextHandler = { include, _ in
            include ? TurnContext(images: [sampleImage(colorByte: 42)]) : nil
        },
        executeHandler: @escaping ExecuteHandler = { call in
            let interactive = call.name != AgentToolName.listApps && call.name != AgentToolName.readUI && call.name != AgentToolName.takePhoto && call.name != AgentToolName.clearAnnotations
            return ToolExecutionResult(toolCallID: call.id, output: "\(call.name) ok", screenChanged: interactive)
        }
    ) {
        self.initial = initial
        self.initialError = initialError
        self.contextHandler = contextHandler
        self.executeHandler = executeHandler
    }

    var executed: [ToolCall] { executedBox.value }
    var captureRecords: [CaptureRecord] { captureBox.value }
    var initialCaptureCount: Int { initialCaptureCountBox.value }
    var didStartExecuting: Bool { startedBox.value }

    func execute(_ call: ToolCall) async throws -> ToolExecutionResult {
        startedBox.value = true
        executedBox.mutate { $0.append(call) }
        return try await executeHandler(call)
    }

    func captureInitialContext() async throws -> TurnContext? {
        initialCaptureCountBox.mutate { $0 += 1 }
        if let initialError { throw initialError }
        return initial
    }

    func captureContext(includeScreenshot: Bool, forceScreenshot: Bool) async throws -> TurnContext? {
        captureBox.mutate { $0.append(CaptureRecord(includeScreenshot: includeScreenshot, forceScreenshot: forceScreenshot)) }
        return contextHandler(includeScreenshot, forceScreenshot)
    }
}

final class AgentLoopTests: XCTestCase {
    private func scriptedHTTP(_ scripts: [[SSEEvent]]) -> MockHTTPClient {
        let responses = LockedBox(scripts)
        let cursor = LockedBox(0)
        return MockHTTPClient(sse: { _ in
            let index = cursor.mutate { value -> Int in
                let current = value
                value += 1
                return current
            }
            guard index < responses.value.count else {
                throw HTTPError.transport("Unexpected extra model request #\(index + 1)")
            }
            return responses.value[index]
        })
    }

    private func responseEvents(textDeltas: [String] = [], toolCalls: [(id: String, name: String, arguments: String)] = [], finishReason: String? = nil, usage: (Int, Int)? = (10, 5)) -> [SSEEvent] {
        var events: [SSEEvent] = []
        if !textDeltas.isEmpty {
            let first = textDeltas[0]
            events.append(SSEEvent(data: TestSSE.chatChunk(["role": .string("assistant"), "content": .string(first)])))
            for delta in textDeltas.dropFirst() {
                events.append(SSEEvent(data: TestSSE.chatChunk(["content": .string(delta)])))
            }
        }
        for (position, call) in toolCalls.enumerated() {
            let toolCall: JSONValue = [
                "index": .number(Double(position)),
                "id": .string(call.id),
                "type": "function",
                "function": ["name": .string(call.name), "arguments": .string(call.arguments)],
            ]
            events.append(SSEEvent(data: TestSSE.chatChunk(["tool_calls": .array([toolCall])])))
        }
        let reason = finishReason ?? (toolCalls.isEmpty ? "stop" : "tool_calls")
        let finalDelta: [String: JSONValue] = toolCalls.isEmpty && textDeltas.isEmpty ? ["role": "assistant", "content": ""] : [:]
        events.append(SSEEvent(data: TestSSE.chatChunk(finalDelta, finishReason: reason)))
        if let usage {
            let usageObject: JSONValue = [
                "choices": [],
                "usage": [
                    "prompt_tokens": .number(Double(usage.0)),
                    "completion_tokens": .number(Double(usage.1)),
                    "total_tokens": .number(Double(usage.0 + usage.1)),
                ],
            ]
            events.append(SSEEvent(data: usageObject.jsonString()))
        }
        events.append(SSEEvent(data: "[DONE]"))
        return events
    }

    private let provider = ProviderConfig(
        id: "test",
        name: "Test Provider",
        api: .openAIChatCompletions,
        baseURL: "https://mock.example/v1",
        defaultModel: "vision-model",
        models: ["vision-model", "other-model"],
        requiresAPIKey: false
    )

    private func requestBodies(_ http: MockHTTPClient) -> [JSONValue] {
        http.requests.compactMap { request in
            guard let body = request.httpBody else { return nil }
            return try? JSONDecoder().decode(JSONValue.self, from: body)
        }
    }

    private func messages(in body: JSONValue) -> [JSONValue] {
        body["messages"]?.arrayValue ?? []
    }

    func testAgentLoopCapturesScreenRunsToolAndFeedsBackNewScreenshot() async throws {
        let http = scriptedHTTP([
            responseEvents(textDeltas: ["Opening ", "Settings."], toolCalls: [("call_1", AgentToolName.click, #"{"x":640,"y":400}"#)]),
            responseEvents(textDeltas: ["Done: ", "the button was clicked."]),
        ])
        let registry = ProviderRegistry(http: http, retryPolicy: .none)
        let loop = AgentLoop(registry: registry, configuration: AgentLoopConfiguration(maxSteps: 5))
        let initialImage = sampleImage(colorByte: 1, width: 1280, height: 800)
        let executor = MockExecutor(
            initial: TurnContext(text: nil, images: [initialImage]),
            contextHandler: { include, _ in include ? TurnContext(text: nil, images: [sampleImage(colorByte: 2, width: 1280, height: 800)]) : nil }
        )
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Click the blue button",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )

        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.finalText, "Done: the button was clicked.")
        XCTAssertEqual(result.steps, 2)
        XCTAssertEqual(result.usage, TokenUsage(inputTokens: 20, outputTokens: 10, totalTokens: 30))
        XCTAssertEqual(executor.executed.map(\.name), [AgentToolName.click])
        XCTAssertEqual(executor.executed.first?.arguments, #"{"x":640,"y":400}"#)
        XCTAssertEqual(executor.initialCaptureCount, 1)
        XCTAssertEqual(executor.captureRecords, [CaptureRecord(includeScreenshot: true, forceScreenshot: false)])

        let bodies = requestBodies(http)
        XCTAssertEqual(bodies.count, 2)
        XCTAssertEqual(bodies[0]["model"]?.stringValue, "vision-model")
        XCTAssertEqual(bodies[0]["stream"]?.boolValue, true)
        XCTAssertEqual(bodies[0]["tool_choice"]?.stringValue, "auto")
        XCTAssertEqual(bodies[0]["parallel_tool_calls"]?.boolValue, false)
        let tools = try XCTUnwrap(bodies[0]["tools"]?.arrayValue)
        let toolNames = tools.compactMap { $0["function"]?["name"]?.stringValue }
        XCTAssertTrue(toolNames.contains(AgentToolName.takeScreenshot))
        XCTAssertTrue(toolNames.contains(AgentToolName.click))
        XCTAssertTrue(toolNames.contains(AgentToolName.takePhoto))
        XCTAssertTrue(toolNames.contains(AgentToolName.annotate))
        XCTAssertTrue(toolNames.contains(AgentToolName.requestConfirmation))

        let firstMessages = messages(in: bodies[0])
        XCTAssertEqual(firstMessages.first?["role"]?.stringValue, "system")
        let firstUser = try XCTUnwrap(firstMessages.last)
        XCTAssertEqual(firstUser["role"]?.stringValue, "user")
        let userText = firstUser["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined(separator: "\n") ?? firstUser["content"]?.stringValue ?? ""
        XCTAssertTrue(userText.hasPrefix("Click the blue button"))
        XCTAssertTrue(userText.contains("Current screen: 1280x800 pixels"))
        XCTAssertEqual(firstUser["content"]?[1]?["type"]?.stringValue, "image_url")

        // Second request carries the assistant tool call, the tool result, and a fresh screenshot in a user message.
        let secondMessages = messages(in: bodies[1])
        let assistant = try XCTUnwrap(secondMessages.first { $0["role"]?.stringValue == "assistant" && $0["tool_calls"] != nil })
        XCTAssertEqual(assistant["content"]?.stringValue, "Opening Settings.")
        XCTAssertEqual(assistant["tool_calls"]?[0]?["id"]?.stringValue, "call_1")
        let toolMessage = try XCTUnwrap(secondMessages.first { $0["role"]?.stringValue == "tool" })
        XCTAssertEqual(toolMessage["tool_call_id"]?.stringValue, "call_1")
        XCTAssertEqual(toolMessage["content"]?.stringValue, "click ok")
        let last = try XCTUnwrap(secondMessages.last)
        XCTAssertEqual(last["role"]?.stringValue, "user")
        let lastText = last["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined(separator: "\n") ?? ""
        XCTAssertTrue(lastText.contains("Screenshot after actions"))
        XCTAssertTrue(lastText.contains("1280x800"))
        let lastImageURL = try XCTUnwrap(last["content"]?[1]?["image_url"]?["url"]?.stringValue)
        XCTAssertTrue(lastImageURL.hasPrefix("data:image/jpeg;base64,"))
        XCTAssertTrue(lastImageURL.contains(Data([0xFF, 0xD8, 2, 0xFF, 0xD9]).base64EncodedString()), "Second request should carry the fresh screenshot, not the initial one")

        let recorded = events.value
        if case .runStarted(let instruction)? = recorded.first { XCTAssertEqual(instruction, "Click the blue button") } else { XCTFail("Missing runStarted event") }
        XCTAssertTrue(recorded.contains { if case .stepStarted(let step, let name, let model) = $0 { return step == 1 && name == "Test Provider" && model == "vision-model" } else { return false } })
        XCTAssertEqual(recorded.filter { if case .assistantTextDelta = $0 { return true } else { return false } }.count, 4)
        XCTAssertTrue(recorded.contains { if case .toolExecutionStarted(let call) = $0 { return call.id == "call_1" } else { return false } })
        XCTAssertTrue(recorded.contains { if case .toolExecutionFinished(let call, let result) = $0 { return call.id == "call_1" && !result.isError } else { return false } })
        XCTAssertTrue(recorded.contains { if case .contextAttached(let context) = $0 { return context.images.count == 1 && context.text?.contains("Screenshot after actions") == true } else { return false } })
        XCTAssertTrue(recorded.contains(.stepStarted(step: 2, providerName: "Test Provider", model: "vision-model")))
        XCTAssertEqual(recorded.last, .completed(text: "Done: the button was clicked."))
        XCTAssertEqual(result.messages.filter { $0.role == .tool }.count, 1)
        XCTAssertEqual(result.messages.last?.role, .assistant)
    }

    func testModelResolverRunsEveryStepSoSwitchTakesEffectMidTask() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_1", AgentToolName.click, #"{"x":10,"y":20}"#)]),
            responseEvents(toolCalls: [("call_2", AgentToolName.pressKey, #"{"key":"return"}"#)]),
            responseEvents(textDeltas: ["Finished."]),
        ])
        let registry = ProviderRegistry(http: http, retryPolicy: .none)
        let loop = AgentLoop(registry: registry, configuration: AgentLoopConfiguration(maxSteps: 5))
        let executor = MockExecutor()
        let calls = LockedBox(0)
        let secondProvider = ProviderConfig(id: "second", name: "Second Provider", api: .openAIChatCompletions, baseURL: "https://second.example/v1", defaultModel: "other-model", models: ["other-model"], requiresAPIKey: false)

        let result = await loop.run(
            instruction: "Do two steps",
            modelResolver: {
                let index = calls.mutate { value -> Int in
                    value += 1
                    return value
                }
                if index == 1 {
                    return ResolvedModel(provider: self.provider, model: "vision-model", apiKey: nil)
                }
                return ResolvedModel(provider: secondProvider, model: "other-model", apiKey: nil)
            },
            executor: executor,
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(calls.value, 3, "Resolver runs before every model request")
        let bodies = requestBodies(http)
        XCTAssertEqual(bodies.count, 3)
        XCTAssertEqual(bodies.map { $0["model"]?.stringValue }, ["vision-model", "other-model", "other-model"])
        XCTAssertEqual(http.requests[0].url?.host, "mock.example")
        XCTAssertEqual(http.requests[1].url?.host, "second.example")
        XCTAssertEqual(http.requests[2].url?.host, "second.example")
        XCTAssertEqual(bodies[2]["messages"]?.arrayValue?.last?["role"]?.stringValue, "user")
    }

    func testRequestConfirmationDeniedSkipsExecutionAndTellsModel() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_confirm", AgentToolName.requestConfirmation, #"{"action":"Send the email to Bob","details":"Subject: Hi"}"#)]),
            responseEvents(textDeltas: ["Okay, I did not send it."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor()
        let events = LockedBox<[AgentEvent]>([])
        let handlerCalls = LockedBox(0)
        let result = await loop.run(
            instruction: "Email Bob",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            confirmationHandler: { request in
                handlerCalls.mutate { $0 += 1 }
                XCTAssertEqual(request.summary, "Send the email to Bob")
                XCTAssertEqual(request.details, "Subject: Hi")
                XCTAssertEqual(request.toolName, AgentToolName.requestConfirmation)
                return .deny(reason: "Not yet")
            },
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.finalText, "Okay, I did not send it.")
        XCTAssertEqual(handlerCalls.value, 1)
        XCTAssertTrue(executor.executed.isEmpty, "request_confirmation is intercepted in the core and must not reach the Mac executor")
        XCTAssertTrue(events.value.contains { if case .confirmationRequested(let request) = $0 { return request.summary == "Send the email to Bob" } else { return false } })
        XCTAssertTrue(events.value.contains { if case .confirmationResolved(_, let decision) = $0 { return decision == .deny(reason: "Not yet") } else { return false } })
        let toolMessage = try XCTUnwrap(messages(in: requestBodies(http)[1]).first { $0["role"]?.stringValue == "tool" })
        let content = try XCTUnwrap(toolMessage["content"]?.stringValue)
        XCTAssertTrue(content.contains("User declined: Not yet"))
        XCTAssertTrue(content.contains("Do not perform"))
        // No fresh screenshot should be requested when nothing changed on screen.
        XCTAssertEqual(executor.captureRecords, [CaptureRecord(includeScreenshot: false, forceScreenshot: false)])
    }

    func testRequestConfirmationApprovedReturnsApprovalToModel() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_confirm", AgentToolName.requestConfirmation, #"{"action":"Delete old.txt"}"#)]),
            responseEvents(toolCalls: [("call_delete", AgentToolName.pressKey, #"{"key":"delete","modifiers":["cmd"]}"#)]),
            responseEvents(textDeltas: ["Moved to Trash."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 5))
        let executor = MockExecutor()
        let decisions = LockedBox<[ConfirmationRequest]>([])
        let result = await loop.run(
            instruction: "Delete old.txt",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            confirmationHandler: { request in
                decisions.mutate { $0.append(request) }
                return .approve
            },
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.finalText, "Moved to Trash.")
        XCTAssertEqual(decisions.value.count, 1)
        XCTAssertEqual(executor.executed.map(\.id), ["call_delete"])
        let bodies = requestBodies(http)
        let approvalToolMessage = try XCTUnwrap(messages(in: bodies[1]).first { $0["role"]?.stringValue == "tool" })
        XCTAssertTrue(approvalToolMessage["content"]?.stringValue?.contains("User approved \"Delete old.txt\"") ?? false)
        let secondToolMessage = try XCTUnwrap(messages(in: bodies[2]).first { $0["role"]?.stringValue == "tool" && $0["tool_call_id"]?.stringValue == "call_delete" })
        XCTAssertEqual(secondToolMessage["content"]?.stringValue, "press_key ok")
    }

    func testRequestConfirmationStopCancelsRun() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_confirm", AgentToolName.requestConfirmation, #"{"action":"Buy the item"}"#)]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor()
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Buy it",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            confirmationHandler: { _ in .stop },
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .cancelled)
        XCTAssertTrue(executor.executed.isEmpty)
        XCTAssertEqual(http.requests.count, 1)
        XCTAssertEqual(events.value.last, .cancelled)
    }

    func testSafetyPolicyRequiresConfirmationForDisruptiveShortcut() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_quit", AgentToolName.pressKey, #"{"key":"q","modifiers":["cmd"]}"#)]),
            responseEvents(textDeltas: ["Quit the app."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor()
        let requests = LockedBox<[ConfirmationRequest]>([])
        let result = await loop.run(
            instruction: "Quit the app",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            confirmationHandler: { request in
                requests.mutate { $0.append(request) }
                return .approve
            },
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(requests.value.count, 1)
        XCTAssertEqual(requests.value.first?.reason, "Could discard unsaved work")
        XCTAssertEqual(requests.value.first?.summary, "Quit the active app with ⌘Q")
        XCTAssertEqual(executor.executed.map(\.id), ["call_quit"], "Approved disruptive shortcut is executed")
        XCTAssertEqual(executor.captureRecords.first?.includeScreenshot, true, "Keyboard action changed screen state")
    }

    func testTakePhotoAttachesWebcamImageWithoutExtraScreenshot() async throws {
        let photo = sampleImage(colorByte: 99, source: .webcam, width: 640, height: 480)
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_photo", AgentToolName.takePhoto, #"{"reason":"User asked what is on their desk"}"#)]),
            responseEvents(textDeltas: ["I see a red mug."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor(
            initial: TurnContext(images: [sampleImage(colorByte: 1)]),
            contextHandler: { _, _ in nil },
            executeHandler: { call in
                XCTAssertEqual(call.name, AgentToolName.takePhoto)
                return ToolExecutionResult(toolCallID: call.id, output: "Photo taken and attached.", images: [photo], screenChanged: false)
            }
        )
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Take a photo of my desk and tell me what you see",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(executor.captureRecords, [CaptureRecord(includeScreenshot: false, forceScreenshot: false)], "take_photo must not trigger a screenshot")
        let secondMessages = messages(in: requestBodies(http)[1])
        let last = try XCTUnwrap(secondMessages.last)
        XCTAssertEqual(last["role"]?.stringValue, "user")
        let text = last["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined(separator: "\n") ?? ""
        XCTAssertTrue(text.contains("webcam photo requested by the user"))
        let url = try XCTUnwrap(last["content"]?[1]?["image_url"]?["url"]?.stringValue)
        XCTAssertTrue(url.contains(photo.base64))
        XCTAssertTrue(events.value.contains { if case .contextAttached(let context) = $0 { return context.images.first?.source == .webcam && context.images.count == 1 } else { return false } })
    }

    func testInvalidArgumentsAndUnknownToolBecomeErrorToolResults() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [
                ("call_unknown", "launch_missiles", "{}"),
                ("call_bad_json", AgentToolName.click, "{not json"),
            ]),
            responseEvents(textDeltas: ["I could not do that."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor()
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Do something odd",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertTrue(executor.executed.isEmpty)
        let toolMessages = messages(in: requestBodies(http)[1]).filter { $0["role"]?.stringValue == "tool" }
        XCTAssertEqual(toolMessages.count, 2)
        XCTAssertTrue(toolMessages[0]["content"]?.stringValue?.contains("Unknown tool \"launch_missiles\"") ?? false)
        XCTAssertTrue(toolMessages[1]["content"]?.stringValue?.contains("must be a JSON object") ?? false)
        let failures = events.value.filter { if case .toolExecutionFinished(_, let result) = $0 { return result.isError } else { return false } }
        XCTAssertEqual(failures.count, 2)
    }

    func testMaxStepsReached() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_1", AgentToolName.click, #"{"x":1,"y":1}"#)]),
            responseEvents(toolCalls: [("call_2", AgentToolName.click, #"{"x":2,"y":2}"#)]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 2))
        let executor = MockExecutor()
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Keep clicking",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .maxStepsReached)
        XCTAssertEqual(result.steps, 2)
        XCTAssertEqual(executor.executed.count, 2)
        XCTAssertEqual(events.value.last, .failed(message: "Stopped after 2 steps without finishing. You can ask Glidepath to continue."))
    }

    func testCancellationDuringToolExecution() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_slow", AgentToolName.wait, #"{"milliseconds":5000}"#)]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor(executeHandler: { call in
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return ToolExecutionResult(toolCallID: call.id, output: "waited", screenChanged: true)
        })
        let events = LockedBox<[AgentEvent]>([])
        let task = Task {
            await loop.run(
                instruction: "Wait a while",
                provider: self.provider,
                model: "vision-model",
                apiKey: nil,
                executor: executor,
                onEvent: { event in events.mutate { $0.append(event) } }
            )
        }
        let started = await eventually { executor.didStartExecuting }
        XCTAssertTrue(started)
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result.status, .cancelled)
        XCTAssertEqual(events.value.last, .cancelled)
    }

    func testInitialCaptureFailureIsReportedToModelAndRunContinues() async throws {
        let http = scriptedHTTP([responseEvents(textDeltas: ["I will do my best without a screenshot."])])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 2))
        let executor = MockExecutor(initialError: HTTPError.transport("screen recording denied"))
        let result = await loop.run(
            instruction: "Help me",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        let firstUser = try XCTUnwrap(messages(in: requestBodies(http)[0]).last)
        let text = firstUser["content"]?.stringValue ?? ""
        XCTAssertTrue(text.contains("Screen capture unavailable before starting: Network error: screen recording denied"))
        XCTAssertNil(firstUser["content"]?.arrayValue, "No image parts when capture failed")
    }

    func testEmptyInstructionAndMissingModelFailFast() async throws {
        let http = scriptedHTTP([])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 2))
        let executor = MockExecutor()
        let empty = await loop.run(instruction: "   ", provider: provider, model: "vision-model", apiKey: nil, executor: executor, onEvent: { _ in })
        if case .failed(let message) = empty.status {
            XCTAssertTrue(message.contains("Type or say something"))
        } else {
            XCTFail("Expected failure for empty instruction")
        }
        XCTAssertEqual(http.requests.count, 0)

        let noModel = ProviderConfig(id: "x", name: "No Model", api: .openAIChatCompletions, baseURL: "https://mock.example/v1", defaultModel: "", models: [], requiresAPIKey: false)
        let missing = await loop.run(instruction: "Do something", provider: noModel, model: "", apiKey: nil, executor: executor, onEvent: { _ in })
        XCTAssertEqual(missing.status, .failed("No model is selected for No Model. Open Providers and choose a model."))
        XCTAssertEqual(missing.steps, 0)
        XCTAssertEqual(http.requests.count, 0)
    }

    // MARK: - Resilience: batching and repeated failures

    func testRemainingCallsInBatchAreSkippedAfterScreenChangingAction() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [
                ("call_click", AgentToolName.click, #"{"x":100,"y":120}"#),
                ("call_type", AgentToolName.typeText, #"{"text":"hello"}"#),
                ("call_ui", AgentToolName.readUI, "{}"),
            ]),
            responseEvents(textDeltas: ["Done."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor()
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Click and type",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(executor.executed.map(\.id), ["call_click"], "Only calls before the first screen-changing action run")
        XCTAssertEqual(executor.captureRecords, [CaptureRecord(includeScreenshot: true, forceScreenshot: false)])

        let bodies = requestBodies(http)
        XCTAssertEqual(bodies.count, 2)
        let toolMessages = messages(in: bodies[1]).filter { $0["role"]?.stringValue == "tool" }
        XCTAssertEqual(toolMessages.compactMap { $0["tool_call_id"]?.stringValue }, ["call_click", "call_type", "call_ui"])
        XCTAssertTrue(toolMessages[0]["content"]?.stringValue?.contains("click ok") ?? false)
        XCTAssertTrue(toolMessages[1]["content"]?.stringValue?.contains("Not executed") ?? false)
        XCTAssertTrue(toolMessages[1]["content"]?.stringValue?.contains("changed the screen") ?? false)
        XCTAssertTrue(toolMessages[2]["content"]?.stringValue?.contains("Not executed") ?? false)
        let last = try XCTUnwrap(messages(in: bodies[1]).last)
        XCTAssertEqual(last["role"]?.stringValue, "user")
        let freshText = last["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined(separator: "\n") ?? ""
        XCTAssertTrue(freshText.contains("Screenshot after actions"))

        let skippedEvents = events.value.filter { event in
            if case .toolExecutionFinished(let call, let result) = event {
                return call.id != "call_click" && result.isError && result.output.contains("Not executed")
            }
            return false
        }
        XCTAssertEqual(skippedEvents.count, 2)
        XCTAssertEqual(result.messages.filter { $0.role == .tool }.count, 3)
    }

    func testReadOnlyCallsCanBatchBeforeAScreenChangingAction() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [
                ("call_shot", AgentToolName.takeScreenshot, "{}"),
                ("call_ui", AgentToolName.readUI, "{}"),
                ("call_click", AgentToolName.click, #"{"x":5,"y":6}"#),
                ("call_scroll", AgentToolName.scroll, #"{"direction":"down"}"#),
            ]),
            responseEvents(textDeltas: ["Done."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 4))
        let executor = MockExecutor(executeHandler: { call in
            let changesScreen = call.name == AgentToolName.click || call.name == AgentToolName.scroll
            return ToolExecutionResult(toolCallID: call.id, output: "\(call.name) ok", screenChanged: changesScreen)
        })
        let result = await loop.run(
            instruction: "Look then act",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(executor.executed.map(\.id), ["call_shot", "call_ui", "call_click"])
        let toolMessages = messages(in: requestBodies(http)[1]).filter { $0["role"]?.stringValue == "tool" }
        XCTAssertTrue(toolMessages[3]["content"]?.stringValue?.contains("Not executed") ?? false)
        XCTAssertEqual(executor.captureRecords.first, CaptureRecord(includeScreenshot: true, forceScreenshot: false))
    }

    func testIdenticalFailingCallIsBlockedAndRepeatedBlockedRetriesStopRun() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("call_1", AgentToolName.click, #"{"x":640,"y":400}"#)]),
            // Same call with different key order and spacing: normalized fingerprints must match.
            responseEvents(toolCalls: [("call_2", AgentToolName.click, #"{"y": 400, "x": 640}"#)]),
            responseEvents(toolCalls: [("call_3", AgentToolName.click, #"{"x":640,"y":400}"#)]),
            responseEvents(toolCalls: [("call_4", AgentToolName.click, #"{"x":640,"y":400}"#)]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 8))
        let executor = MockExecutor(executeHandler: { call in
            ToolExecutionResult(
                toolCallID: call.id,
                output: "click failed: the frontmost app changed from Safari to Finder since the screenshot. A fresh screenshot is attached.",
                isError: true,
                screenChanged: true
            )
        })
        let events = LockedBox<[AgentEvent]>([])
        let result = await loop.run(
            instruction: "Click it",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { event in events.mutate { $0.append(event) } }
        )

        if case .failed(let message) = result.status {
            XCTAssertTrue(message.contains("kept failing"), message)
            XCTAssertTrue(message.contains("click"), message)
            XCTAssertTrue(message.contains("frontmost app changed"), message)
        } else {
            XCTFail("Expected the run to stop after repeated identical failures, got \(result.status)")
        }
        XCTAssertEqual(executor.executed.map(\.id), ["call_1", "call_2"], "The third and later identical calls must not execute")

        let bodies = requestBodies(http)
        XCTAssertEqual(bodies.count, 4, "Steps 1-3 execute/block and capture; step 4 aborts before another model request")
        // Step 4's request carries the result of the blocked third attempt.
        let fourthStepTools = messages(in: bodies[3]).filter { $0["role"]?.stringValue == "tool" }
        let blockedMessage = try XCTUnwrap(fourthStepTools.last?["content"]?.stringValue)
        XCTAssertTrue(blockedMessage.contains("already failed 2 times"), blockedMessage)
        XCTAssertTrue(blockedMessage.contains("Do not retry it unchanged"), blockedMessage)
        XCTAssertTrue(blockedMessage.contains("fresh screenshot"), blockedMessage)
        XCTAssertEqual(executor.captureRecords.count, 3, "Guard failures and blocked retries attach fresh screenshots")
        XCTAssertEqual(result.messages.filter { $0.role == .tool }.count, 3)
        XCTAssertTrue(events.value.contains { if case .failed(let message) = $0 { return message.contains("kept failing") } else { return false } })
    }

    func testSuccessfulScreenChangingActionResetsFailureBreaker() async throws {
        let http = scriptedHTTP([
            responseEvents(toolCalls: [("a1", AgentToolName.click, #"{"x":1,"y":1}"#)]),
            responseEvents(toolCalls: [("b1", AgentToolName.pressKey, #"{"key":"escape"}"#)]),
            responseEvents(toolCalls: [("a2", AgentToolName.click, #"{"x":1,"y":1}"#)]),
            responseEvents(toolCalls: [("a3", AgentToolName.click, #"{"x":1,"y":1}"#)]),
            responseEvents(toolCalls: [("a4", AgentToolName.click, #"{"x":1,"y":1}"#)]),
            responseEvents(textDeltas: ["Trying another approach."]),
        ])
        let loop = AgentLoop(registry: ProviderRegistry(http: http, retryPolicy: .none), configuration: AgentLoopConfiguration(maxSteps: 8))
        let executor = MockExecutor(executeHandler: { call in
            if call.name == AgentToolName.click {
                return ToolExecutionResult(toolCallID: call.id, output: "click failed: target mismatch", isError: true, screenChanged: true)
            }
            return ToolExecutionResult(toolCallID: call.id, output: "Pressed escape.", screenChanged: true)
        })
        let result = await loop.run(
            instruction: "Try clicking",
            provider: provider,
            model: "vision-model",
            apiKey: nil,
            executor: executor,
            onEvent: { _ in }
        )
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.finalText, "Trying another approach.")
        XCTAssertEqual(result.steps, 6)
        XCTAssertEqual(executor.executed.map(\.id), ["a1", "b1", "a2", "a3"], "The success of b1 clears the click failure streak; a4 is then blocked")
        // The final request (step 6) carries the result of the blocked a4 attempt from step 5.
        let lastToolMessages = messages(in: requestBodies(http)[5]).filter { $0["role"]?.stringValue == "tool" }
        let blocked = try XCTUnwrap(lastToolMessages.last?["content"]?.stringValue)
        XCTAssertTrue(blocked.contains("Not executed"), blocked)
        XCTAssertTrue(blocked.contains("already failed 2 times"), blocked)
    }
}
