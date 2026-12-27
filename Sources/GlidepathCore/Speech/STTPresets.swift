import Foundation

public enum STTProviderKind: String, Codable, Sendable {
    case appleOnDevice
    case deepgram
    case google
    case elevenLabs
    case assemblyAI
    case openAIRealtime
    case groq
    case customOpenAICompatible
}

public enum STTProviderID {
    public static let apple = "apple"
    public static let deepgram = "deepgram"
    public static let google = "google"
    public static let elevenLabs = "elevenlabs"
    public static let assemblyAI = "assemblyai"
    public static let openAI = "openai"
    public static let groq = "groq"
    public static let custom = "custom-stt"
}

public struct STTPreset: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var kind: STTProviderKind
    public var defaultModel: String
    public var alternativeModels: [String]
    public var requiresAPIKey: Bool
    public var sampleRate: Int
    public var supportsKeyterms: Bool
    public var isStreaming: Bool
    public var usesLocalEndpointing: Bool
    public var notes: String
    public var consoleURL: String?
    public var defaultBaseURL: String?

    public init(
        id: String,
        name: String,
        kind: STTProviderKind,
        defaultModel: String,
        alternativeModels: [String] = [],
        requiresAPIKey: Bool = true,
        sampleRate: Int = 16000,
        supportsKeyterms: Bool = false,
        isStreaming: Bool = true,
        usesLocalEndpointing: Bool = false,
        notes: String,
        consoleURL: String? = nil,
        defaultBaseURL: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.defaultModel = defaultModel
        self.alternativeModels = alternativeModels
        self.requiresAPIKey = requiresAPIKey
        self.sampleRate = sampleRate
        self.supportsKeyterms = supportsKeyterms
        self.isStreaming = isStreaming
        self.usesLocalEndpointing = usesLocalEndpointing
        self.notes = notes
        self.consoleURL = consoleURL
        self.defaultBaseURL = defaultBaseURL
    }

    public var modelOptions: [String] {
        var result = [defaultModel]
        for model in alternativeModels where !result.contains(model) { result.append(model) }
        return result
    }
}

public enum STTPresetCatalog {
    public static let presets: [STTPreset] = [
        STTPreset(
            id: STTProviderID.apple,
            name: "Apple Speech (on-device)",
            kind: .appleOnDevice,
            defaultModel: "On-device",
            requiresAPIKey: false,
            sampleRate: 16000,
            supportsKeyterms: false,
            isStreaming: true,
            usesLocalEndpointing: true,
            notes: "Free, private, on-device transcription using macOS 26 SpeechAnalyzer. No API key and no audio leaves the Mac."
        ),
        STTPreset(
            id: STTProviderID.deepgram,
            name: "Deepgram Flux",
            kind: .deepgram,
            defaultModel: "flux-general-en",
            alternativeModels: ["flux-general-multi", "nova-3"],
            requiresAPIKey: true,
            sampleRate: 16000,
            supportsKeyterms: true,
            isStreaming: true,
            usesLocalEndpointing: false,
            notes: "Ultra-low-latency streaming with built-in end-of-turn detection. Use flux-general-multi for non-English speech or nova-3 for the v1 streaming API.",
            consoleURL: "https://console.deepgram.com",
            defaultBaseURL: "https://api.deepgram.com"
        ),
        STTPreset(
            id: STTProviderID.google,
            name: "Google Gemini Transcribe Live",
            kind: .google,
            defaultModel: "gemini-transcribe-live-1",
            alternativeModels: ["gemini-3.5-transcribe-live"],
            requiresAPIKey: true,
            sampleRate: 16000,
            supportsKeyterms: true,
            isStreaming: true,
            usesLocalEndpointing: false,
            notes: "Streaming transcription over the Gemini Live API with server-side turn detection and up to 1,000 custom vocabulary terms. The free tier has a very large token allowance for personal dictation, but Google may use free-tier audio to improve its products. Sessions are capped at 10 minutes; continuous voice reconnects automatically when a session ends.",
            consoleURL: "https://aistudio.google.com/apikey",
            defaultBaseURL: "https://generativelanguage.googleapis.com"
        ),
        STTPreset(
            id: STTProviderID.elevenLabs,
            name: "ElevenLabs Scribe (speech-to-text only)",
            kind: .elevenLabs,
            defaultModel: "scribe_v3_live",
            alternativeModels: ["scribe_v2_realtime"],
            requiresAPIKey: true,
            sampleRate: 16000,
            supportsKeyterms: true,
            isStreaming: true,
            usesLocalEndpointing: false,
            notes: "Scribe v3 Live is used only for speech recognition. Glidepath never requests text-to-speech or spoken audio.",
            consoleURL: "https://elevenlabs.io/app/settings/api-keys",
            defaultBaseURL: "https://api.elevenlabs.io"
        ),
        STTPreset(
            id: STTProviderID.assemblyAI,
            name: "AssemblyAI Realtime",
            kind: .assemblyAI,
            defaultModel: "assemblyai-stt-3-7-realtime-agent",
            alternativeModels: ["assemblyai-stt-3-7-realtime", "universal-3-6-pro"],
            requiresAPIKey: true,
            sampleRate: 16000,
            supportsKeyterms: true,
            isStreaming: true,
            usesLocalEndpointing: false,
            notes: "Streaming speech-to-text with turn detection and keyterm prompting.",
            consoleURL: "https://www.assemblyai.com/app/api-keys",
            defaultBaseURL: "https://streaming.assemblyai.com"
        ),
        STTPreset(
            id: STTProviderID.openAI,
            name: "OpenAI Realtime Transcription",
            kind: .openAIRealtime,
            defaultModel: "gpt-live-transcribe",
            alternativeModels: ["gpt-transcribe"],
            requiresAPIKey: true,
            sampleRate: 24000,
            supportsKeyterms: false,
            isStreaming: true,
            usesLocalEndpointing: true,
            notes: "gpt-live-transcribe streams partial transcriptions; Glidepath's local VAD decides when you've finished speaking.",
            consoleURL: "https://platform.openai.com/api-keys",
            defaultBaseURL: "https://api.openai.com"
        ),
        STTPreset(
            id: STTProviderID.groq,
            name: "Groq Whisper",
            kind: .groq,
            defaultModel: "whisper-large-v3-turbo",
            alternativeModels: ["whisper-large-v3"],
            requiresAPIKey: true,
            sampleRate: 16000,
            supportsKeyterms: false,
            isStreaming: false,
            usesLocalEndpointing: true,
            notes: "Very fast Whisper. Audio is uploaded in short VAD-delimited chunks, so transcription arrives at pauses rather than word-by-word.",
            consoleURL: "https://console.groq.com/keys",
            defaultBaseURL: "https://api.groq.com/openai/v1"
        ),
        STTPreset(
            id: STTProviderID.custom,
            name: "Custom OpenAI-compatible transcription",
            kind: .customOpenAICompatible,
            defaultModel: "",
            requiresAPIKey: false,
            sampleRate: 16000,
            supportsKeyterms: false,
            isStreaming: false,
            usesLocalEndpointing: true,
            notes: "Any endpoint implementing POST /audio/transcriptions (multipart form with model, file, language). Base URL normally ends in /v1.",
            defaultBaseURL: ""
        ),
    ]

    public static func preset(for id: String) -> STTPreset {
        presets.first { $0.id == id } ?? presets[0]
    }
}

public struct STTConfig: Codable, Equatable, Sendable {
    public var providerID: String
    /// Empty means use the preset's default model.
    public var model: String
    /// BCP-47-ish language hint, e.g. "en". Empty means auto/provider default.
    public var language: String
    /// Optional custom HTTP(S) base URL for streaming providers, or full base URL for batch endpoints.
    public var endpointOverride: String
    public var keyterms: [String]
    /// Start the agent from a stable partial transcript before the provider finalizes the turn.
    public var eagerStart: Bool
    /// Local VAD silence before committing an utterance for providers without server-side turn detection.
    public var vadSilenceMs: Int
    /// How long a partial transcript must stay unchanged before an eager start is allowed.
    public var eagerStableMs: Int
    /// Hands-free continuous voice: keep listening across turns, auto-rearm when idle, and let speech while
    /// Glidepath is working interrupt/redirect the task.
    public var continuousVoice: Bool

    public init(
        providerID: String = STTProviderID.apple,
        model: String = "",
        language: String = "en",
        endpointOverride: String = "",
        keyterms: [String] = [],
        eagerStart: Bool = true,
        vadSilenceMs: Int = 650,
        eagerStableMs: Int = 450,
        continuousVoice: Bool = true
    ) {
        self.providerID = providerID
        self.model = model
        self.language = language
        self.endpointOverride = endpointOverride
        self.keyterms = keyterms
        self.eagerStart = eagerStart
        self.vadSilenceMs = vadSilenceMs
        self.eagerStableMs = eagerStableMs
        self.continuousVoice = continuousVoice
    }

    public static let `default` = STTConfig()

    private enum CodingKeys: String, CodingKey {
        case providerID, model, language, endpointOverride, keyterms, eagerStart, vadSilenceMs, eagerStableMs
        case continuousVoice
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providerID = try c.decodeIfPresent(String.self, forKey: .providerID) ?? STTProviderID.apple
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "en"
        endpointOverride = try c.decodeIfPresent(String.self, forKey: .endpointOverride) ?? ""
        keyterms = try c.decodeIfPresent([String].self, forKey: .keyterms) ?? []
        eagerStart = try c.decodeIfPresent(Bool.self, forKey: .eagerStart) ?? true
        vadSilenceMs = try c.decodeIfPresent(Int.self, forKey: .vadSilenceMs) ?? 650
        eagerStableMs = try c.decodeIfPresent(Int.self, forKey: .eagerStableMs) ?? 450
        continuousVoice = try c.decodeIfPresent(Bool.self, forKey: .continuousVoice) ?? true
    }

    public var preset: STTPreset { STTPresetCatalog.preset(for: providerID) }

    public var effectiveModel: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? preset.defaultModel : trimmed
    }

    public var effectiveBaseURL: String {
        let trimmed = endpointOverride.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return preset.defaultBaseURL ?? ""
    }
}
