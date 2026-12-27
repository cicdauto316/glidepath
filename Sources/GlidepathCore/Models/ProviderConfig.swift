import Foundation

public enum ProviderProtocol: String, Codable, CaseIterable, Sendable {
    case openAIChatCompletions
    case openAIResponses
    case anthropicMessages

    public var displayName: String {
        switch self {
        case .openAIChatCompletions: return "OpenAI Chat Completions"
        case .openAIResponses: return "OpenAI Responses"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }

    /// Path appended to the provider's base URL (which normally ends in `/v1` for OpenAI-style APIs).
    public var defaultChatPath: String {
        switch self {
        case .openAIChatCompletions: return "chat/completions"
        case .openAIResponses: return "responses"
        case .anthropicMessages: return "v1/messages"
        }
    }

    public var defaultModelsPath: String {
        switch self {
        case .openAIChatCompletions, .openAIResponses: return "models"
        case .anthropicMessages: return "v1/models"
        }
    }
}

/// A configured model endpoint. API keys are intentionally NOT part of this value; they live in the Keychain.
public struct ProviderConfig: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var api: ProviderProtocol
    public var baseURL: String
    /// Optional exact URL for chat requests (e.g. a non-standard endpoint). When nil, baseURL + defaultChatPath is used.
    public var endpointOverride: String?
    public var defaultModel: String
    public var models: [String]
    public var isBuiltIn: Bool
    public var requiresAPIKey: Bool
    public var supportsModelFetch: Bool
    public var customHeaders: [String: String]
    public var extraBody: [String: JSONValue]
    public var notes: String?

    public init(
        id: String,
        name: String,
        api: ProviderProtocol,
        baseURL: String,
        endpointOverride: String? = nil,
        defaultModel: String = "",
        models: [String] = [],
        isBuiltIn: Bool = false,
        requiresAPIKey: Bool = true,
        supportsModelFetch: Bool = true,
        customHeaders: [String: String] = [:],
        extraBody: [String: JSONValue] = [:],
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.api = api
        self.baseURL = baseURL
        self.endpointOverride = endpointOverride
        self.defaultModel = defaultModel
        self.models = models
        self.isBuiltIn = isBuiltIn
        self.requiresAPIKey = requiresAPIKey
        self.supportsModelFetch = supportsModelFetch
        self.customHeaders = customHeaders
        self.extraBody = extraBody
        self.notes = notes
    }

    public var chatURL: URL? {
        if let endpointOverride, !endpointOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(string: endpointOverride.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?
            .appendingGlidepathPath(api.defaultChatPath)
    }

    public var modelsURL: URL? {
        URL(string: baseURL.trimmingCharacters(in: .whitespacesAndNewlines))?
            .appendingGlidepathPath(api.defaultModelsPath)
    }
}

public struct ProviderPreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var api: ProviderProtocol
    public var baseURL: String
    public var requiresAPIKey: Bool
    public var supportsModelFetch: Bool
    public var suggestedModels: [String]
    public var notes: String
    public var consoleURL: String?
    public var isLocal: Bool

    public init(
        id: String,
        name: String,
        api: ProviderProtocol,
        baseURL: String,
        requiresAPIKey: Bool = true,
        supportsModelFetch: Bool = true,
        suggestedModels: [String] = [],
        notes: String,
        consoleURL: String? = nil,
        isLocal: Bool = false
    ) {
        self.id = id
        self.name = name
        self.api = api
        self.baseURL = baseURL
        self.requiresAPIKey = requiresAPIKey
        self.supportsModelFetch = supportsModelFetch
        self.suggestedModels = suggestedModels
        self.notes = notes
        self.consoleURL = consoleURL
        self.isLocal = isLocal
    }

    public func makeConfig() -> ProviderConfig {
        ProviderConfig(
            id: id,
            name: name,
            api: api,
            baseURL: baseURL,
            defaultModel: suggestedModels.first ?? "",
            models: suggestedModels,
            isBuiltIn: true,
            requiresAPIKey: requiresAPIKey,
            supportsModelFetch: supportsModelFetch,
            notes: notes
        )
    }
}

public enum ProviderPresetCatalog {
    /// Kilo Gateway is the inference API behind Kilo Code. The base URL is the documented OpenAI-compatible endpoint.
    public static let kiloID = "kilo"
    public static let customID = "custom"

    public static let presets: [ProviderPreset] = [
        ProviderPreset(
            id: kiloID,
            name: "Kilo Gateway",
            api: .openAIChatCompletions,
            baseURL: "https://ai-gateway.kilo.ai/api/v1",
            notes: "Kilo Code's AI Gateway: one key for hundreds of models. Create a Kilo API key (kilo_pat_...) in your Kilo profile, then Refresh Models to pick a vision + tools capable model.",
            consoleURL: "https://app.kilo.ai/profile"
        ),
        ProviderPreset(
            id: "openai",
            name: "OpenAI",
            api: .openAIResponses,
            baseURL: "https://api.openai.com/v1",
            notes: "Official OpenAI API. Use a platform API key; ChatGPT subscriptions are not API keys.",
            consoleURL: "https://platform.openai.com/api-keys"
        ),
        ProviderPreset(
            id: "anthropic",
            name: "Anthropic",
            api: .anthropicMessages,
            baseURL: "https://api.anthropic.com",
            notes: "Official Anthropic Messages API.",
            consoleURL: "https://console.anthropic.com/settings/keys"
        ),
        ProviderPreset(
            id: "gemini",
            name: "Google Gemini",
            api: .openAIChatCompletions,
            baseURL: "https://generativelanguage.googleapis.com/v1beta/openai",
            notes: "Google AI Studio's OpenAI-compatible Gemini endpoint.",
            consoleURL: "https://aistudio.google.com/apikey"
        ),
        ProviderPreset(
            id: "openrouter",
            name: "OpenRouter",
            api: .openAIChatCompletions,
            baseURL: "https://openrouter.ai/api/v1",
            notes: "Hundreds of models behind one OpenAI-compatible API.",
            consoleURL: "https://openrouter.ai/keys"
        ),
        ProviderPreset(
            id: "groq",
            name: "Groq",
            api: .openAIChatCompletions,
            baseURL: "https://api.groq.com/openai/v1",
            notes: "Very fast inference for supported open models.",
            consoleURL: "https://console.groq.com/keys"
        ),
        ProviderPreset(
            id: "xai",
            name: "xAI",
            api: .openAIResponses,
            baseURL: "https://api.x.ai/v1",
            notes: "xAI's API via the Responses protocol.",
            consoleURL: "https://console.x.ai"
        ),
        ProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            api: .openAIChatCompletions,
            baseURL: "https://api.deepseek.com/v1",
            notes: "DeepSeek's OpenAI-compatible API.",
            consoleURL: "https://platform.deepseek.com/api_keys"
        ),
        ProviderPreset(
            id: "ollama",
            name: "Ollama (local)",
            api: .openAIChatCompletions,
            baseURL: "http://localhost:11434/v1",
            requiresAPIKey: false,
            notes: "Local models served by Ollama. No API key is required.",
            isLocal: true
        ),
        ProviderPreset(
            id: "lmstudio",
            name: "LM Studio (local)",
            api: .openAIChatCompletions,
            baseURL: "http://localhost:1234/v1",
            requiresAPIKey: false,
            notes: "Local models served by LM Studio's OpenAI-compatible server. No API key is required.",
            isLocal: true
        ),
    ]

    public static func preset(for id: String) -> ProviderPreset? {
        presets.first { $0.id == id }
    }

    public static func makeDefaultConfigs() -> [ProviderConfig] {
        presets.map { $0.makeConfig() }
    }

    public static func makeCustomConfig() -> ProviderConfig {
        ProviderConfig(
            id: "custom-\(UUID().uuidString.prefix(8).lowercased())",
            name: "Custom provider",
            api: .openAIChatCompletions,
            baseURL: "https://api.example.com/v1",
            isBuiltIn: false,
            requiresAPIKey: true,
            supportsModelFetch: true,
            notes: "Any OpenAI-compatible, OpenAI Responses, or Anthropic Messages endpoint."
        )
    }
}

public struct ModelInfo: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var contextLength: Int?
    public var supportsVision: Bool?
    public var supportsTools: Bool?
    public var supportsStreaming: Bool?
    public var inputModalities: [String]
    public var description: String?
    public var ownedBy: String?

    public init(
        id: String,
        name: String? = nil,
        contextLength: Int? = nil,
        supportsVision: Bool? = nil,
        supportsTools: Bool? = nil,
        supportsStreaming: Bool? = nil,
        inputModalities: [String] = [],
        description: String? = nil,
        ownedBy: String? = nil
    ) {
        self.id = id
        self.name = name ?? id
        self.contextLength = contextLength
        self.supportsVision = supportsVision
        self.supportsTools = supportsTools
        self.supportsStreaming = supportsStreaming
        self.inputModalities = inputModalities
        self.description = description
        self.ownedBy = ownedBy
    }

    public var displayName: String { name.isEmpty ? id : name }

    /// True when the model is known to be a poor fit for computer use.
    public var isKnownIncompatible: Bool {
        if supportsVision == false { return true }
        if supportsTools == false { return true }
        return false
    }

    public var isConfirmedComputerUseCapable: Bool {
        supportsVision == true && supportsTools == true
    }

    public var contextLengthLabel: String? {
        guard let contextLength, contextLength > 0 else { return nil }
        if contextLength >= 1_000_000 { return String(format: "%.1fM ctx", Double(contextLength) / 1_000_000) }
        if contextLength >= 1_000 { return "\(contextLength / 1_000)K ctx" }
        return "\(contextLength) ctx"
    }
}

public extension URL {
    /// Appends a relative path to a base URL without dropping any base path. If the base path already ends
    /// with the full relative path (an endpoint override) it is returned unchanged; if it ends with the
    /// relative path's first segment (for example `/v1` + `v1/messages`) that version segment is not duplicated.
    func appendingGlidepathPath(_ path: String) -> URL {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed.isEmpty { return self }
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: false) else { return self }
        let merged = URL.mergingPathComponents(basePath: components.path, targetPath: trimmed)
        guard merged != components.path else { return self }
        components.path = merged
        return components.url ?? self
    }

    /// Joins a base path and a target path while avoiding duplicated version prefixes and full-path suffixes.
    static func mergingPathComponents(basePath: String, targetPath: String) -> String {
        let baseParts = basePath.split(separator: "/").map(String.init)
        let targetParts = targetPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .map(String.init)
        guard !targetParts.isEmpty else {
            return baseParts.isEmpty ? "/" : "/" + baseParts.joined(separator: "/")
        }
        let lowerBase = baseParts.map { $0.lowercased() }
        let lowerTarget = targetParts.map { $0.lowercased() }
        if lowerBase.count >= lowerTarget.count, Array(lowerBase.suffix(lowerTarget.count)) == lowerTarget {
            return "/" + baseParts.joined(separator: "/")
        }
        var merged = baseParts
        if lowerBase.last == lowerTarget.first {
            merged.append(contentsOf: targetParts.dropFirst())
        } else {
            merged.append(contentsOf: targetParts)
        }
        return "/" + merged.joined(separator: "/")
    }
}
