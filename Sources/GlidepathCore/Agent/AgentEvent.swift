import Foundation

public struct ConfirmationRequest: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var toolCallID: String
    public var toolName: String
    public var summary: String
    public var details: String?
    /// Why confirmation is required (e.g. "The model asked for approval" or "System-level keyboard shortcut").
    public var reason: String

    public init(
        id: UUID = UUID(),
        toolCallID: String,
        toolName: String,
        summary: String,
        details: String? = nil,
        reason: String
    ) {
        self.id = id
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.summary = summary
        self.details = details
        self.reason = reason
    }
}

public enum ConfirmationDecision: Equatable, Sendable {
    case approve
    case deny(reason: String)
    case stop
}

public typealias ConfirmationHandler = @Sendable (ConfirmationRequest) async -> ConfirmationDecision

public struct ResolvedModel: Equatable, Sendable {
    public var provider: ProviderConfig
    public var model: String
    public var apiKey: String?

    public init(provider: ProviderConfig, model: String, apiKey: String?) {
        self.provider = provider
        self.model = model
        self.apiKey = apiKey
    }
}

public enum AgentRunStatus: Equatable, Sendable {
    case completed
    case cancelled
    case failed(String)
    case maxStepsReached
}

public struct AgentRunResult: Equatable, Sendable {
    public var status: AgentRunStatus
    public var finalText: String
    public var steps: Int
    public var usage: TokenUsage
    public var messages: [ChatMessage]

    public init(status: AgentRunStatus, finalText: String = "", steps: Int = 0, usage: TokenUsage = TokenUsage(), messages: [ChatMessage] = []) {
        self.status = status
        self.finalText = finalText
        self.steps = steps
        self.usage = usage
        self.messages = messages
    }
}

public enum AgentEvent: Equatable, Sendable {
    case runStarted(instruction: String)
    case stepStarted(step: Int, providerName: String, model: String)
    case assistantTextDelta(String)
    case assistantMessage(text: String, toolCalls: [ToolCall])
    case toolExecutionStarted(ToolCall)
    case toolExecutionFinished(call: ToolCall, result: ToolExecutionResult)
    case confirmationRequested(ConfirmationRequest)
    case confirmationResolved(id: UUID, decision: ConfirmationDecision)
    case contextAttached(TurnContext)
    case completed(text: String)
    case cancelled
    case failed(message: String)
}
