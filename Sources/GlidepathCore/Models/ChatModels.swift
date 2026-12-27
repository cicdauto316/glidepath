import Foundation

public enum Role: String, Codable, Sendable {
    case system
    case user
    case assistant
    case tool
}

public enum ImageSource: String, Codable, Sendable {
    case screen
    case webcam
    case user
    case other
}

/// An image kept in memory for the duration of a task. The core never writes these to disk.
public struct ImageAttachment: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var mimeType: String
    public var data: Data
    public var width: Int?
    public var height: Int?
    public var source: ImageSource
    public var label: String?

    public init(
        id: UUID = UUID(),
        mimeType: String = "image/jpeg",
        data: Data,
        width: Int? = nil,
        height: Int? = nil,
        source: ImageSource = .screen,
        label: String? = nil
    ) {
        self.id = id
        self.mimeType = mimeType
        self.data = data
        self.width = width
        self.height = height
        self.source = source
        self.label = label
    }

    public var base64: String { data.base64EncodedString() }
    public var dataURL: String { "data:\(mimeType);base64,\(base64)" }

    public var approximatePixelSizeText: String? {
        guard let width, let height else { return nil }
        return "\(width)x\(height)"
    }
}

public enum ContentPart: Codable, Equatable, Sendable {
    case text(String)
    case image(ImageAttachment)

    private enum CodingKeys: String, CodingKey { case type, text, image }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "text":
            self = .text(try container.decode(String.self, forKey: .text))
        case "image":
            self = .image(try container.decode(ImageAttachment.self, forKey: .image))
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: container, debugDescription: "Unknown content part type: \(type)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .text(let text):
            try container.encode("text", forKey: .type)
            try container.encode(text, forKey: .text)
        case .image(let image):
            try container.encode("image", forKey: .type)
            try container.encode(image, forKey: .image)
        }
    }

    public var textValue: String? {
        if case .text(let text) = self { return text }
        return nil
    }

    public var imageValue: ImageAttachment? {
        if case .image(let image) = self { return image }
        return nil
    }
}

public struct ToolCall: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var arguments: String

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }

    public var argumentObject: [String: JSONValue]? {
        guard let value = try? JSONValue.parse(arguments), case .object(let dict) = value else { return nil }
        return dict
    }

    public var argumentValue: JSONValue {
        (try? JSONValue.parse(arguments)) ?? .object([:])
    }

    public func decodeArguments<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        guard let data = arguments.data(using: .utf8) else {
            throw ToolArgumentError.invalidUTF8
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}

public enum ToolArgumentError: Error, LocalizedError {
    case invalidUTF8
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .invalidUTF8: return "Tool arguments are not valid UTF-8."
        case .invalidJSON(let detail): return "Tool arguments are not valid JSON: \(detail)"
        }
    }
}

public struct ToolDefinition: Codable, Equatable, Sendable {
    public var name: String
    public var description: String
    public var parameters: JSONValue

    public init(name: String, description: String, parameters: JSONValue) {
        self.name = name
        self.description = description
        self.parameters = parameters
    }
}

public struct ChatMessage: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var role: Role
    public var content: [ContentPart]
    public var toolCalls: [ToolCall]
    public var toolCallID: String?
    public var name: String?
    public var isError: Bool?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        role: Role,
        content: [ContentPart] = [],
        toolCalls: [ToolCall] = [],
        toolCallID: String? = nil,
        name: String? = nil,
        isError: Bool? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.name = name
        self.isError = isError
        self.createdAt = createdAt
    }

    public static func system(_ text: String) -> ChatMessage {
        ChatMessage(role: .system, content: [.text(text)])
    }

    public static func user(_ text: String, images: [ImageAttachment] = []) -> ChatMessage {
        var parts: [ContentPart] = []
        if !text.isEmpty { parts.append(.text(text)) }
        parts.append(contentsOf: images.map { .image($0) })
        return ChatMessage(role: .user, content: parts)
    }

    public static func assistant(text: String, toolCalls: [ToolCall] = []) -> ChatMessage {
        var parts: [ContentPart] = []
        if !text.isEmpty { parts.append(.text(text)) }
        return ChatMessage(role: .assistant, content: parts, toolCalls: toolCalls)
    }

    public static func tool(callID: String, name: String, output: String, isError: Bool = false) -> ChatMessage {
        ChatMessage(
            role: .tool,
            content: [.text(output)],
            toolCallID: callID,
            name: name,
            isError: isError ? true : nil
        )
    }

    public var text: String {
        content.compactMap(\.textValue).joined(separator: "\n")
    }

    public var images: [ImageAttachment] {
        content.compactMap(\.imageValue)
    }

    public var hasImages: Bool { !images.isEmpty }

    public var isEmptyForProvider: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty && toolCalls.isEmpty && role != .tool
    }
}

public struct TokenUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var totalTokens: Int?

    public init(inputTokens: Int? = nil, outputTokens: Int? = nil, totalTokens: Int? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.totalTokens = totalTokens
    }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        func add(_ a: Int?, _ b: Int?) -> Int? {
            switch (a, b) {
            case (nil, nil): return nil
            case (let x?, nil): return x
            case (nil, let y?): return y
            case (let x?, let y?): return x + y
            }
        }
        return TokenUsage(
            inputTokens: add(lhs.inputTokens, rhs.inputTokens),
            outputTokens: add(lhs.outputTokens, rhs.outputTokens),
            totalTokens: add(lhs.totalTokens, rhs.totalTokens)
        )
    }
}

public struct ToolCallDelta: Equatable, Sendable {
    public var index: Int
    public var id: String?
    public var name: String?
    public var argumentsDelta: String

    public init(index: Int, id: String? = nil, name: String? = nil, argumentsDelta: String = "") {
        self.index = index
        self.id = id
        self.name = name
        self.argumentsDelta = argumentsDelta
    }
}

public enum ModelStreamEvent: Equatable, Sendable {
    case textDelta(String)
    case toolCallDelta(ToolCallDelta)
    case usage(TokenUsage)
    case finished(finishReason: String?)
}

/// Accumulates streamed deltas into a complete assistant message.
public struct StreamAccumulator: Sendable {
    private struct PartialCall {
        var id: String = ""
        var name: String = ""
        var arguments: String = ""
    }

    public private(set) var text: String = ""
    private var partialCalls: [Int: PartialCall] = [:]
    public private(set) var finishReason: String?
    public private(set) var usage: TokenUsage?

    public init() {}

    public mutating func apply(_ event: ModelStreamEvent) {
        switch event {
        case .textDelta(let delta):
            text += delta
        case .toolCallDelta(let delta):
            var partial = partialCalls[delta.index] ?? PartialCall()
            if let id = delta.id, !id.isEmpty, partial.id.isEmpty {
                partial.id = id
            }
            if let name = delta.name, !name.isEmpty, partial.name.isEmpty {
                partial.name = name
            }
            partial.arguments += delta.argumentsDelta
            partialCalls[delta.index] = partial
        case .usage(let usage):
            self.usage = (self.usage ?? TokenUsage()) + usage
        case .finished(let finishReason):
            if let finishReason { self.finishReason = finishReason }
        }
    }

    public var toolCalls: [ToolCall] {
        partialCalls.keys.sorted().compactMap { index in
            let partial = partialCalls[index]!
            guard !partial.name.isEmpty else { return nil }
            let id = partial.id.isEmpty ? "call_\(index)" : partial.id
            return ToolCall(id: id, name: partial.name, arguments: partial.arguments)
        }
    }

    public var hasToolCalls: Bool { !toolCalls.isEmpty }

    public var assistantMessage: ChatMessage {
        ChatMessage.assistant(text: text, toolCalls: toolCalls)
    }
}
