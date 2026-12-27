import Foundation

public typealias AgentEventHandler = @Sendable (AgentEvent) async -> Void

public struct AgentLoopConfiguration: Equatable, Sendable {
    public var maxSteps: Int
    public var customInstructions: String
    public var reasoningEffort: String?
    public var maxOutputTokens: Int
    public var context: ContextWindow.Configuration
    public var safetyPolicy: SafetyPolicy

    public init(
        maxSteps: Int = 40,
        customInstructions: String = "",
        reasoningEffort: String? = nil,
        maxOutputTokens: Int = 4096,
        context: ContextWindow.Configuration = ContextWindow.Configuration(),
        safetyPolicy: SafetyPolicy = SafetyPolicy()
    ) {
        self.maxSteps = max(1, maxSteps)
        self.customInstructions = customInstructions
        self.reasoningEffort = reasoningEffort
        self.maxOutputTokens = max(256, maxOutputTokens)
        self.context = context
        self.safetyPolicy = safetyPolicy
    }

    public init(settings: AppSettings) {
        self.init(
            maxSteps: settings.maxAgentSteps,
            customInstructions: settings.customInstructions,
            reasoningEffort: nil,
            maxOutputTokens: 4096,
            context: ContextWindow.Configuration(
                maxUnits: max(2, settings.maxHistoryUnits),
                maxImages: max(0, settings.maxImagesInContext),
                maxCharacters: 140_000
            )
        )
    }
}

/// The see → think → act loop. Provider-agnostic: every step resolves the currently selected model, streams a
/// completion, executes requested tools on the Mac, then feeds screenshots/attachments back into the context.
public final class AgentLoop: @unchecked Sendable {
    public let registry: ProviderRegistry
    public var configuration: AgentLoopConfiguration

    public init(registry: ProviderRegistry, configuration: AgentLoopConfiguration = AgentLoopConfiguration()) {
        self.registry = registry
        self.configuration = configuration
    }

    /// Runs a task. `modelResolver` is called before every model request, so changing the active provider or model
    /// (including from the floating bar) takes effect on the very next step.
    public func run(
        instruction: String,
        modelResolver: @escaping @Sendable () async throws -> ResolvedModel,
        executor: any AgentToolExecutor,
        confirmationHandler: ConfirmationHandler? = nil,
        onEvent: @escaping AgentEventHandler
    ) async -> AgentRunResult {
        let task = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty else {
            let message = "Type or say something for Glidepath to do."
            await onEvent(.failed(message: message))
            return AgentRunResult(status: .failed(message), finalText: "", steps: 0)
        }

        var messages = GlidepathPrompt.systemMessages(customInstructions: configuration.customInstructions)
        var totalUsage = TokenUsage()
        var steps = 0
        var failureBreaker = ToolFailureBreaker()
        await onEvent(.runStarted(instruction: task))

        var initialContext: TurnContext?
        do {
            initialContext = try await executor.captureInitialContext()
        } catch is CancellationError {
            await onEvent(.cancelled)
            return AgentRunResult(status: .cancelled, steps: 0, messages: messages)
        } catch {
            initialContext = TurnContext(text: "Screen capture unavailable before starting: \(error.localizedDescription)", images: [])
        }

        let initialImages = initialContext?.images ?? []
        let initialContextText = GlidepathPrompt.contextText(images: initialImages, extraText: initialContext?.text, header: "Current screen")
        var initialUserText = task
        if !initialContextText.isEmpty {
            initialUserText += "\n\n" + initialContextText
        }
        if let initialContext, initialContext.images.isEmpty, let extra = initialContext.text, !extra.isEmpty {
            // Already included above when images is empty; nothing more to add.
            _ = extra
        }
        messages.append(.user(initialUserText, images: initialImages))

        func cancelledResult() async -> AgentRunResult {
            await onEvent(.cancelled)
            return AgentRunResult(status: .cancelled, steps: steps, usage: totalUsage, messages: messages)
        }

        for step in 1...configuration.maxSteps {
            if Task.isCancelled { return await cancelledResult() }
            steps = step

            let resolved: ResolvedModel
            do {
                resolved = try await modelResolver()
            } catch is CancellationError {
                return await cancelledResult()
            } catch {
                let message = error.localizedDescription
                await onEvent(.failed(message: message))
                return AgentRunResult(status: .failed(message), steps: step - 1, usage: totalUsage, messages: messages)
            }

            let model = resolved.model.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !model.isEmpty else {
                let message = "No model is selected for \(resolved.provider.name). Open Providers and choose a model."
                await onEvent(.failed(message: message))
                return AgentRunResult(status: .failed(message), steps: step - 1, usage: totalUsage, messages: messages)
            }

            await onEvent(.stepStarted(step: step, providerName: resolved.provider.name, model: model))

            let trimmed = ContextWindow.trim(messages, configuration: configuration.context)
            let request = ChatRequest(
                model: model,
                messages: trimmed,
                tools: AgentToolCatalog.tools,
                maxTokens: configuration.maxOutputTokens,
                reasoningEffort: configuration.reasoningEffort,
                toolChoice: "auto",
                parallelToolCalls: false
            )

            let accumulatorBox = StreamAccumulatorBox()
            do {
                let stream = try await registry.streamChat(request, config: resolved.provider, apiKey: resolved.apiKey)
                for try await event in stream {
                    try Task.checkCancellation()
                    accumulatorBox.apply(event)
                    if case .textDelta(let delta) = event, !delta.isEmpty {
                        await onEvent(.assistantTextDelta(delta))
                    }
                }
            } catch is CancellationError {
                return await cancelledResult()
            } catch {
                if Task.isCancelled { return await cancelledResult() }
                let message = error.localizedDescription
                await onEvent(.failed(message: message))
                return AgentRunResult(status: .failed(message), steps: step, usage: totalUsage, messages: messages)
            }
            if Task.isCancelled { return await cancelledResult() }

            let accumulator = accumulatorBox.value
            if let usage = accumulator.usage {
                totalUsage = totalUsage + usage
            }
            let assistantText = accumulator.text
            let toolCalls = accumulator.toolCalls
            if !assistantText.isEmpty || !toolCalls.isEmpty {
                messages.append(.assistant(text: assistantText, toolCalls: toolCalls))
            }
            await onEvent(.assistantMessage(text: assistantText, toolCalls: toolCalls))

            guard !toolCalls.isEmpty else {
                let trimmedFinal = assistantText.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalText = trimmedFinal.isEmpty ? "Done." : trimmedFinal
                await onEvent(.completed(text: finalText))
                return AgentRunResult(status: .completed, finalText: finalText, steps: step, usage: totalUsage, messages: messages)
            }

            var producedImages: [ImageAttachment] = []
            var includeScreenshot = false
            var batchSawScreenChange = false

            for call in toolCalls {
                if Task.isCancelled { return await cancelledResult() }

                // A screen-changing call makes every later call in this batch unsafe: those calls were written
                // against a screenshot that no longer describes the screen. Skip them and force a fresh screenshot.
                if batchSawScreenChange {
                    let skipped = ToolExecutionResult(
                        toolCallID: call.id,
                        output: "Not executed: an earlier tool call in this batch changed the screen. A fresh screenshot is attached below; inspect it before continuing with the next action.",
                        isError: true
                    )
                    await onEvent(.toolExecutionFinished(call: call, result: skipped))
                    messages.append(.tool(callID: call.id, name: call.name, output: skipped.output, isError: true))
                    continue
                }

                // Break loops where the model keeps retrying the exact same failing call.
                if let blocked = failureBreaker.shouldBlock(call) {
                    if blocked.shouldAbort {
                        let message = "Stopped: the same \(call.name) action kept failing and repeating it was not working. Last error: \(blocked.message)"
                        await onEvent(.failed(message: message))
                        return AgentRunResult(status: .failed(message), finalText: "", steps: step, usage: totalUsage, messages: messages)
                    }
                    let refused = ToolExecutionResult(
                        toolCallID: call.id,
                        output: "Not executed: this exact \(call.name) call has already failed \(blocked.failureCount) times. Last error: \(blocked.message) Do not retry it unchanged — use the fresh screenshot attached below to choose a different approach (different coordinates, scroll, keyboard, focus the right app again, or ask the user).",
                        isError: true,
                        screenChanged: true
                    )
                    await onEvent(.toolExecutionFinished(call: call, result: refused))
                    messages.append(.tool(callID: call.id, name: call.name, output: refused.output, isError: true))
                    includeScreenshot = true
                    batchSawScreenChange = true
                    continue
                }

                let outcome: ToolCallOutcome
                do {
                    outcome = try await handleToolCall(
                        call,
                        executor: executor,
                        confirmationHandler: confirmationHandler,
                        onEvent: onEvent
                    )
                } catch is CancellationError {
                    return await cancelledResult()
                } catch {
                    outcome = .result(ToolExecutionResult(
                        toolCallID: call.id,
                        output: "Tool failed: \(error.localizedDescription)",
                        isError: true
                    ))
                }

                switch outcome {
                case .stop:
                    return await cancelledResult()
                case .result(let result):
                    failureBreaker.record(result, for: call)
                    messages.append(.tool(callID: call.id, name: call.name, output: result.output, isError: result.isError))
                    producedImages.append(contentsOf: result.images)
                    if result.screenChanged {
                        includeScreenshot = true
                        batchSawScreenChange = true
                    }
                }
            }

            if Task.isCancelled { return await cancelledResult() }

            var context: TurnContext?
            do {
                context = try await executor.captureContext(includeScreenshot: includeScreenshot, forceScreenshot: false)
            } catch is CancellationError {
                return await cancelledResult()
            } catch {
                context = TurnContext(text: "Screen capture failed after the action: \(error.localizedDescription)", images: [])
            }
            if includeScreenshot, context == nil {
                context = TurnContext(text: "No screenshot was returned after the action.", images: [])
            }

            let images = producedImages + (context?.images ?? [])
            let extraText = context?.text
            if context != nil || !images.isEmpty {
                var contextMessageText = GlidepathPrompt.contextText(images: images, extraText: extraText, header: "Screenshot after actions")
                if contextMessageText.isEmpty, let extraText, !extraText.isEmpty { contextMessageText = extraText }
                if contextMessageText.isEmpty, includeScreenshot { contextMessageText = "Screenshot after actions." }
                let attached = TurnContext(text: contextMessageText.isEmpty ? nil : contextMessageText, images: images)
                await onEvent(.contextAttached(attached))
                if !images.isEmpty || !contextMessageText.isEmpty {
                    messages.append(.user(contextMessageText, images: images))
                }
            }

            if step == configuration.maxSteps {
                let message = "Stopped after \(configuration.maxSteps) steps without finishing. You can ask Glidepath to continue."
                await onEvent(.failed(message: message))
                return AgentRunResult(status: .maxStepsReached, finalText: assistantText, steps: step, usage: totalUsage, messages: messages)
            }
        }

        let message = "Stopped after \(configuration.maxSteps) steps without finishing."
        await onEvent(.failed(message: message))
        return AgentRunResult(status: .maxStepsReached, finalText: "", steps: steps, usage: totalUsage, messages: messages)
    }

    /// Convenience overload for a fixed provider/model/key. The main app uses the modelResolver variant.
    public func run(
        instruction: String,
        provider: ProviderConfig,
        model: String,
        apiKey: String?,
        executor: any AgentToolExecutor,
        confirmationHandler: ConfirmationHandler? = nil,
        onEvent: @escaping AgentEventHandler
    ) async -> AgentRunResult {
        let resolved = ResolvedModel(provider: provider, model: model, apiKey: apiKey)
        return await run(
            instruction: instruction,
            modelResolver: { resolved },
            executor: executor,
            confirmationHandler: confirmationHandler,
            onEvent: onEvent
        )
    }

    // MARK: - Tool handling

    private enum ToolCallOutcome {
        case result(ToolExecutionResult)
        case stop
    }

    private func handleToolCall(
        _ call: ToolCall,
        executor: any AgentToolExecutor,
        confirmationHandler: ConfirmationHandler?,
        onEvent: @escaping AgentEventHandler
    ) async throws -> ToolCallOutcome {
        let rawArguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedArguments: JSONValue
        if rawArguments.isEmpty {
            parsedArguments = .object([:])
        } else {
            do {
                parsedArguments = try JSONValue.parse(rawArguments)
            } catch {
                let failure = ToolExecutionResult(
                    toolCallID: call.id,
                    output: "Invalid arguments for \(call.name): arguments must be a JSON object. Received: \(rawArguments.prefix(300))",
                    isError: true
                )
                await onEvent(.toolExecutionFinished(call: call, result: failure))
                return .result(failure)
            }
        }
        guard case .object(let args) = parsedArguments else {
            let failure = ToolExecutionResult(
                toolCallID: call.id,
                output: "Invalid arguments for \(call.name): arguments must be a JSON object.",
                isError: true
            )
            await onEvent(.toolExecutionFinished(call: call, result: failure))
            return .result(failure)
        }
        guard AgentToolCatalog.tool(named: call.name) != nil else {
            let failure = ToolExecutionResult(
                toolCallID: call.id,
                output: "Unknown tool \"\(call.name)\". Use only the provided tools.",
                isError: true
            )
            await onEvent(.toolExecutionFinished(call: call, result: failure))
            return .result(failure)
        }

        // Tools that need explicit user approval before they run.
        var safetyRequest: ConfirmationRequest?
        if call.name == AgentToolName.requestConfirmation {
            let action = args["action"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let details = args["details"]?.stringValue
            guard !action.isEmpty else {
                let failure = ToolExecutionResult(
                    toolCallID: call.id,
                    output: "request_confirmation requires a non-empty \"action\" string.",
                    isError: true
                )
                await onEvent(.toolExecutionFinished(call: call, result: failure))
                return .result(failure)
            }
            safetyRequest = ConfirmationRequest(
                toolCallID: call.id,
                toolName: call.name,
                summary: action,
                details: details,
                reason: "The model is asking for your approval before taking this action."
            )
        } else {
            switch configuration.safetyPolicy.assess(call) {
            case .allow:
                break
            case .requireConfirmation(let summary, let reason):
                safetyRequest = ConfirmationRequest(
                    toolCallID: call.id,
                    toolName: call.name,
                    summary: summary,
                    details: "Tool: \(call.name) \(rawArguments.prefix(400))",
                    reason: reason
                )
            }
        }

        if let request = safetyRequest {
            await onEvent(.confirmationRequested(request))
            let decision: ConfirmationDecision
            if let confirmationHandler {
                decision = await confirmationHandler(request)
            } else {
                decision = .deny(reason: "No confirmation handler is attached.")
            }
            if Task.isCancelled { throw CancellationError() }
            await onEvent(.confirmationResolved(id: request.id, decision: decision))
            switch decision {
            case .stop:
                return .stop
            case .deny(let reason):
                let text: String
                if call.name == AgentToolName.requestConfirmation {
                    text = "User declined: \(reason.isEmpty ? "No reason given." : reason). Do not perform \"\(request.summary)\". Acknowledge briefly and offer an alternative or finish."
                } else {
                    text = "Action was not performed because the user declined: \(reason.isEmpty ? "No reason given." : reason)."
                }
                return .result(ToolExecutionResult(toolCallID: call.id, output: text, isError: true))
            case .approve:
                if call.name == AgentToolName.requestConfirmation {
                    return .result(ToolExecutionResult(
                        toolCallID: call.id,
                        output: "User approved \"\(request.summary)\". Proceed with the action now.",
                        isError: false
                    ))
                }
            }
        }

        await onEvent(.toolExecutionStarted(call))
        do {
            let result = try await executor.execute(call)
            await onEvent(.toolExecutionFinished(call: call, result: result))
            return .result(result)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let failure = ToolExecutionResult(
                toolCallID: call.id,
                output: "\(call.name) failed: \(error.localizedDescription)",
                isError: true
            )
            await onEvent(.toolExecutionFinished(call: call, result: failure))
            return .result(failure)
        }
    }
}

/// Tracks repeated identical failing tool calls so a confused model cannot loop forever on the same action.
/// Failures accumulate per normalized call; a successful screen-changing call clears the slate so legitimate
/// retries after real progress are allowed. Once a call has failed twice, further identical attempts are not
/// executed; after two blocked retries the run stops with an explanation instead of spinning.
struct ToolFailureBreaker: Equatable {
    static let failureThreshold = 2
    static let blockedRetryLimit = 2

    private var failures: [String: Int] = [:]
    private var blockedRetries: [String: Int] = [:]
    private var lastMessages: [String: String] = [:]

    struct BlockDecision: Equatable {
        var failureCount: Int
        var message: String
        var shouldAbort: Bool
    }

    static func fingerprint(for call: ToolCall) -> String {
        let normalizedArguments: String
        if let parsed = try? JSONValue.parse(call.arguments) {
            normalizedArguments = parsed.jsonString()
        } else {
            normalizedArguments = call.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return call.name + "|" + normalizedArguments
    }

    mutating func shouldBlock(_ call: ToolCall) -> BlockDecision? {
        let key = Self.fingerprint(for: call)
        let failureCount = failures[key] ?? 0
        guard failureCount >= Self.failureThreshold else { return nil }
        let blocked = (blockedRetries[key] ?? 0) + 1
        blockedRetries[key] = blocked
        let last = lastMessages[key] ?? "the previous attempts failed"
        return BlockDecision(failureCount: failureCount, message: last, shouldAbort: blocked >= Self.blockedRetryLimit)
    }

    mutating func record(_ result: ToolExecutionResult, for call: ToolCall) {
        let key = Self.fingerprint(for: call)
        if result.isError {
            failures[key, default: 0] += 1
            let cleaned = result.output
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clipped = cleaned.count > 240 ? String(cleaned.prefix(240)) + "…" : cleaned
            lastMessages[key] = clipped.isEmpty ? "the action failed" : clipped
        } else if result.screenChanged {
            failures.removeAll()
            blockedRetries.removeAll()
            lastMessages.removeAll()
        }
    }
}

/// A tiny lock-protected box so the streaming closure can accumulate events without capturing a mutable var by reference.
private final class StreamAccumulatorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = StreamAccumulator()

    var value: StreamAccumulator {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }

    /// Mutates the accumulator in place under the lock. Reading `value` into a temporary and writing it back
    /// would copy the accumulated String buffer on every streamed delta, making long replies quadratic.
    func apply(_ event: ModelStreamEvent) {
        lock.lock()
        storage.apply(event)
        lock.unlock()
    }
}
