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

/// Caches the base64 / data-URL forms of one image across requests. Copies of an `ImageAttachment` share
/// this box. A mutated copy replaces its reference with a fresh box, so unchanged copies keep their cache.
private final class ImageEncodingCache: @unchecked Sendable {
    private let lock = NSLock()
    private var base64Value: String?
    private var dataURLValue: String?

    func base64(for data: Data) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let base64Value { return base64Value }
        let encoded = data.base64EncodedString()
        base64Value = encoded
        dataURLValue = nil
        return encoded
    }

    func dataURL(for data: Data, mimeType: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if let dataURLValue { return dataURLValue }
        let encoded: String
        if let base64Value {
            encoded = base64Value
        } else {
            encoded = data.base64EncodedString()
            base64Value = encoded
        }
        let url = "data:\(mimeType);base64,\(encoded)"
        dataURLValue = url
        return url
    }
}

/// An image kept in memory for the duration of a task. The core never writes these to disk.
public struct ImageAttachment: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var mimeType: String {
        didSet { encodingCache = ImageEncodingCache() }
    }
    public var data: Data {
        didSet { encodingCache = ImageEncodingCache() }
    }
    public var width: Int?
    public var height: Int?
    public var source: ImageSource
    public var label: String?
    private var encodingCache = ImageEncodingCache()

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

    private enum CodingKeys: String, CodingKey {
        case id, mimeType, data, width, height, source, label
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.mimeType = try container.decode(String.self, forKey: .mimeType)
        self.data = try container.decode(Data.self, forKey: .data)
        self.width = try container.decodeIfPresent(Int.self, forKey: .width)
        self.height = try container.decodeIfPresent(Int.self, forKey: .height)
        self.source = try container.decode(ImageSource.self, forKey: .source)
        self.label = try container.decodeIfPresent(String.self, forKey: .label)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(mimeType, forKey: .mimeType)
        try container.encode(data, forKey: .data)
        try container.encodeIfPresent(width, forKey: .width)
        try container.encodeIfPresent(height, forKey: .height)
        try container.encode(source, forKey: .source)
        try container.encodeIfPresent(label, forKey: .label)
    }

    public static func == (lhs: ImageAttachment, rhs: ImageAttachment) -> Bool {
        lhs.id == rhs.id && lhs.mimeType == rhs.mimeType && lhs.data == rhs.data
            && lhs.width == rhs.width && lhs.height == rhs.height && lhs.source == rhs.source && lhs.label == rhs.label
    }

    public var base64: String { encodingCache.base64(for: data) }
    public var dataURL: String { encodingCache.dataURL(for: data, mimeType: mimeType) }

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

    /// Collects the text and image parts in a single pass. Provider encoders run for every message on every
    /// step, so this avoids recomputing `text` and `images` several times per message.
    var textAndImages: (text: String, images: [ImageAttachment]) {
        var texts: [String] = []
        var images: [ImageAttachment] = []
        for part in content {
            switch part {
            case .text(let value): texts.append(value)
            case .image(let image): images.append(image)
            }
        }
        let text: String
        switch texts.count {
        case 0: text = ""
        case 1: text = texts[0]
        default: text = texts.joined(separator: "\n")
        }
        return (text, images)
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

        mutating func apply(_ delta: ToolCallDelta) {
            if let value = delta.id, !value.isEmpty, id.isEmpty { id = value }
            if let value = delta.name, !value.isEmpty, name.isEmpty { name = value }
            if !delta.argumentsDelta.isEmpty { arguments += delta.argumentsDelta }
        }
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
            // In-place dictionary mutation: avoids copying the partial call in and out for every fragment.
            partialCalls[delta.index, default: PartialCall()].apply(delta)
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

    public var hasToolCalls: Bool { partialCalls.values.contains { !$0.name.isEmpty } }

    public var assistantMessage: ChatMessage {
        ChatMessage.assistant(text: text, toolCalls: toolCalls)
    }
}
