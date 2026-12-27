import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ModelCatalogService: Sendable {
    private let http: HTTPClient

    public init(http: HTTPClient = URLSessionHTTPClient()) {
        self.http = http
    }

    public func fetchModels(config: ProviderConfig, apiKey: String?) async throws -> [ModelInfo] {
        guard config.supportsModelFetch else { return [] }
        guard let url = config.modelsURL else {
            throw ProviderError.invalidURL(config.baseURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch config.api {
        case .openAIChatCompletions, .openAIResponses:
            if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        case .anthropicMessages:
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            request.setValue(AnthropicProvider.apiVersion, forHTTPHeaderField: "anthropic-version")
        }
        for (header, value) in config.customHeaders where !header.isEmpty {
            request.setValue(value, forHTTPHeaderField: header)
        }
        let response = try await http.send(request)
        guard response.isSuccess else {
            throw HTTPError.status(code: response.statusCode, body: response.bodyText)
        }
        return try Self.parseModels(data: response.body)
    }

    public static func parseModels(data: Data) throws -> [ModelInfo] {
        let root: JSONValue
        do {
            root = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw ProviderError.provider(message: "The provider returned an unreadable model list.")
        }
        var rawItems: [JSONValue] = []
        if let array = root.arrayValue {
            rawItems = array
        } else if let array = root["data"]?.arrayValue {
            rawItems = array
        } else if let array = root["models"]?.arrayValue {
            rawItems = array
        }
        var models: [ModelInfo] = []
        var seen = Set<String>()
        for item in rawItems {
            guard let id = item["id"]?.stringValue ?? item["name"]?.stringValue ?? item["model"]?.stringValue, !id.isEmpty else { continue }
            guard seen.insert(id).inserted else { continue }
            let displayName = item["display_name"]?.stringValue ?? item["name"]?.stringValue ?? id
            let description = item["description"]?.stringValue
            let ownedBy = item["owned_by"]?.stringValue ?? (id.contains("/") ? String(id.split(separator: "/").first ?? "") : nil)

            var modalities: [String] = []
            if let values = item["architecture"]?["input_modalities"]?.arrayValue {
                modalities = values.compactMap(\.stringValue)
            } else if let values = item["input_modalities"]?.arrayValue {
                modalities = values.compactMap(\.stringValue)
            } else if let modality = item["architecture"]?["modality"]?.stringValue {
                let inputPart = modality.split(separator: "->").first.map(String.init) ?? modality
                modalities = inputPart.split(separator: "+").map { String($0) }
            }

            let supportedParameters = item["supported_parameters"]?.arrayValue?.compactMap(\.stringValue)
            var supportsVision: Bool?
            if !modalities.isEmpty {
                supportsVision = modalities.contains("image")
            } else if let explicit = item["supports_vision"]?.boolValue ?? item["vision"]?.boolValue {
                supportsVision = explicit
            }
            var supportsTools: Bool?
            if let supportedParameters {
                supportsTools = supportedParameters.contains("tools") || supportedParameters.contains("tool_choice") || supportedParameters.contains("function_calling")
            } else if let explicit = item["supports_tools"]?.boolValue ?? item["tool_calling"]?.boolValue {
                supportsTools = explicit
            }
            let supportsStreaming = item["supports_streaming"]?.boolValue ?? item["streaming"]?.boolValue

            var contextLength: Int?
            if let value = item["context_length"]?.intValue ?? item["context_window"]?.intValue ?? item["max_context_length"]?.intValue {
                contextLength = value
            } else if let value = item["top_provider"]?["context_length"]?.intValue {
                contextLength = value
            } else if let text = item["context_length"]?.stringValue {
                contextLength = Int(text)
            }

            models.append(ModelInfo(
                id: id,
                name: displayName,
                contextLength: contextLength,
                supportsVision: supportsVision,
                supportsTools: supportsTools,
                supportsStreaming: supportsStreaming,
                inputModalities: modalities,
                description: description,
                ownedBy: ownedBy
            ))
        }
        // Known computer-use capable models first, then unknown capability, then known-incompatible models.
        return models.sorted { lhs, rhs in
            let lRank = lhs.isConfirmedComputerUseCapable ? 0 : (lhs.isKnownIncompatible ? 2 : 1)
            let rRank = rhs.isConfirmedComputerUseCapable ? 0 : (rhs.isKnownIncompatible ? 2 : 1)
            if lRank != rRank { return lRank < rRank }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    /// Applies a freshly fetched catalog to a provider config. Keeps user-added custom model IDs and picks a sensible default.
    public static func applying(models fetched: [ModelInfo], to config: ProviderConfig) -> ProviderConfig {
        var updated = config
        let fetchedIDs = fetched.map(\.id)
        var merged: [String] = []
        for id in fetchedIDs where !merged.contains(id) { merged.append(id) }
        // Keep manual IDs that aren't in the catalog (e.g. a private fine-tune); put them after fetched models.
        for id in config.models where !id.isEmpty && !merged.contains(id) { merged.append(id) }
        updated.models = merged
        // Only auto-pick when the current default is empty or no longer exists in the fresh catalog. Existing
        // catalog models stay selected; manual IDs stay in the list above and can be chosen explicitly.
        if let preferred = preferredDefaultModel(from: fetched, currentDefault: updated.defaultModel, fetchedIDs: fetchedIDs) {
            updated.defaultModel = preferred
        }
        return updated
    }

    /// Picks a default model from a fresh catalog while respecting a still-available current selection.
    /// Prefers a known vision+tools model, skipping router meta-models such as `kilo-auto/*` when possible.
    public static func preferredDefaultModel(from fetched: [ModelInfo], currentDefault: String, fetchedIDs: [String]) -> String? {
        guard !fetched.isEmpty else { return nil }
        if !currentDefault.isEmpty, fetchedIDs.contains(currentDefault) { return nil }
        return fetched.first { model in
            model.isConfirmedComputerUseCapable && !model.id.lowercased().contains("auto")
        }?.id ?? fetched.first { $0.isConfirmedComputerUseCapable }?.id ?? fetched.first?.id
    }
}
