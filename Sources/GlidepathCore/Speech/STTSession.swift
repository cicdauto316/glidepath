import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum STTEvent: Equatable, Sendable {
    /// The provider acknowledged the session and is ready for audio.
    case ready
    /// A revisable partial transcript for the current utterance.
    case partial(String)
    /// A finalized transcript for one utterance/turn.
    case final(String)
    /// A non-fatal provider notice that the UI may show without ending the session.
    case notice(String)
}

public enum STTError: Error, LocalizedError, Equatable, Sendable {
    case unsupportedProvider(String)
    case missingAPIKey(String)
    case invalidEndpoint(String)
    case notConnected
    case closed
    case invalidResponse(String)
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedProvider(let id): return "This speech provider uses a different transport: \(id)"
        case .missingAPIKey(let provider): return "\(provider) needs an API key. Add one in Speech settings."
        case .invalidEndpoint(let value): return "Invalid speech endpoint: \(value)"
        case .notConnected: return "The speech session is not connected."
        case .closed: return "The speech session was closed."
        case .invalidResponse(let detail): return "Unexpected speech service response: \(detail)"
        case .server(let detail): return detail
        }
    }
}

/// A live, input-only speech recognition session. It never produces synthesized speech.
public protocol STTSession: AnyObject, Sendable {
    var events: AsyncThrowingStream<STTEvent, Error> { get }
    func connect() async throws
    func sendAudio(_ pcm16: Data) async throws
    /// Ask the provider to finalize the current utterance. No-op for providers with server-side endpointing.
    func commit() async throws
    func close() async
}

public enum WebSocketPayload: Equatable, Sendable {
    case text(String)
    case binary(Data)
}

public protocol WebSocketConnector: Sendable {
    func connect(_ request: URLRequest) async throws -> any WebSocketConnection
}

public struct URLSessionWebSocketConnector: WebSocketConnector {
    public let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func connect(_ request: URLRequest) async throws -> any WebSocketConnection {
        URLSessionWebSocketConnection(request: request, session: session)
    }
}

/// Describes one provider's WebSocket protocol in terms the transport engine can drive.
public struct STTWebSocketAdapter: Sendable {
    public var providerID: String
    public var sampleRate: Int
    /// Hold outgoing audio until the provider sends its ready/setup-complete event (required by some protocols).
    public var waitsForReadyBeforeAudio: Bool
    public var makeRequest: @Sendable (STTConfig, String?, Int) throws -> URLRequest
    public var openingMessages: @Sendable (STTConfig, Int) -> [WebSocketPayload]
    public var encodeAudio: @Sendable (Data, Int) -> WebSocketPayload
    public var encodeCommit: @Sendable (STTConfig, Int) -> WebSocketPayload?
    public var parseMessage: @Sendable (String) throws -> [STTEvent]

    public init(
        providerID: String,
        sampleRate: Int,
        waitsForReadyBeforeAudio: Bool = false,
        makeRequest: @escaping @Sendable (STTConfig, String?, Int) throws -> URLRequest,
        openingMessages: @escaping @Sendable (STTConfig, Int) -> [WebSocketPayload] = { _, _ in [] },
        encodeAudio: @escaping @Sendable (Data, Int) -> WebSocketPayload,
        encodeCommit: @escaping @Sendable (STTConfig, Int) -> WebSocketPayload? = { _, _ in nil },
        parseMessage: @escaping @Sendable (String) throws -> [STTEvent]
    ) {
        self.providerID = providerID
        self.sampleRate = sampleRate
        self.waitsForReadyBeforeAudio = waitsForReadyBeforeAudio
        self.makeRequest = makeRequest
        self.openingMessages = openingMessages
        self.encodeAudio = encodeAudio
        self.encodeCommit = encodeCommit
        self.parseMessage = parseMessage
    }

    public func makeRequest(config: STTConfig, apiKey: String?) throws -> URLRequest {
        try makeRequest(config, apiKey, sampleRate)
    }
}

/// Transport engine shared by the streaming speech adapters.
public final class WebSocketSTTSession: STTSession, @unchecked Sendable {
    public let events: AsyncThrowingStream<STTEvent, Error>

    private let adapter: STTWebSocketAdapter
    private let config: STTConfig
    private let apiKey: String?
    private let connector: any WebSocketConnector
    private let waitsForReadyBeforeAudio: Bool
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<STTEvent, Error>.Continuation
    private var connection: (any WebSocketConnection)?
    private var receiveTask: Task<Void, Never>?
    private var closed = false
    private var finished = false
    private var isReady = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    public init(adapter: STTWebSocketAdapter, config: STTConfig, apiKey: String?, connector: any WebSocketConnector) {
        self.adapter = adapter
        self.config = config
        self.apiKey = apiKey
        self.connector = connector
        self.waitsForReadyBeforeAudio = adapter.waitsForReadyBeforeAudio
        var continuationRef: AsyncThrowingStream<STTEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { continuation in
            continuationRef = continuation
        }
        self.continuation = continuationRef
        continuationRef.onTermination = { @Sendable [weak self] _ in
            Task { await self?.close() }
        }
    }

    public func connect() async throws {
        try Task.checkCancellation()
        let request = try adapter.makeRequest(config: config, apiKey: apiKey)
        let newConnection = try await connector.connect(request)

        switch installConnection(newConnection) {
        case .closed:
            newConnection.cancel()
            throw STTError.closed
        case .alreadyConnected:
            newConnection.cancel()
            return
        case .installed:
            break
        }

        for message in adapter.openingMessages(config, adapter.sampleRate) {
            do {
                try await send(payload: message, over: newConnection)
            } catch {
                finish(throwing: error)
                throw error
            }
        }
    }

    public func sendAudio(_ pcm16: Data) async throws {
        guard !pcm16.isEmpty else { return }
        if waitsForReadyBeforeAudio { await waitUntilReady() }
        let active = try activeConnection()
        let payload = adapter.encodeAudio(pcm16, adapter.sampleRate)
        do {
            try await send(payload: payload, over: active)
        } catch {
            finish(throwing: error)
            throw error
        }
    }

    public func commit() async throws {
        guard let payload = adapter.encodeCommit(config, adapter.sampleRate) else { return }
        let active = try activeConnection()
        do {
            try await send(payload: payload, over: active)
        } catch {
            finish(throwing: error)
            throw error
        }
    }

    public func close() async {
        let task = markClosedAndTakeReceiveTask()
        task?.cancel()
        finish(throwing: nil, forceCancel: true)
    }

    // MARK: - Internals

    private enum InstallResult {
        case installed
        case alreadyConnected
        case closed
    }

    /// Synchronous so NSLock is never called directly from an async context.
    private func installConnection(_ newConnection: any WebSocketConnection) -> InstallResult {
        lock.lock()
        defer { lock.unlock() }
        if closed { return .closed }
        if connection != nil { return .alreadyConnected }
        connection = newConnection
        let adapter = self.adapter
        receiveTask = Task { [weak self] in
            guard let self else { return }
            await self.receiveLoop(connection: newConnection, adapter: adapter)
        }
        return .installed
    }

    private func markClosedAndTakeReceiveTask() -> Task<Void, Never>? {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        let task = receiveTask
        receiveTask = nil
        return task
    }

    private func activeConnection() throws -> any WebSocketConnection {
        lock.lock()
        defer { lock.unlock() }
        if closed { throw STTError.closed }
        guard let connection else { throw STTError.notConnected }
        return connection
    }

    private func send(payload: WebSocketPayload, over connection: any WebSocketConnection) async throws {
        switch payload {
        case .text(let text): try await connection.send(text: text)
        case .binary(let data): try await connection.send(data: data)
        }
    }

    private func isClosed() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return closed
    }

    private func waitUntilReady() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if isReady || finished || closed {
                lock.unlock()
                continuation.resume()
            } else {
                readyWaiters.append(continuation)
                lock.unlock()
            }
        }
    }

    private func yield(_ event: STTEvent) {
        var readyContinuations: [CheckedContinuation<Void, Never>] = []
        lock.lock()
        let shouldYield = !finished && !closed
        if case .ready = event, !isReady {
            isReady = true
            readyContinuations = readyWaiters
            readyWaiters.removeAll()
        }
        let continuation = self.continuation
        lock.unlock()
        for waiter in readyContinuations { waiter.resume() }
        guard shouldYield else { return }
        continuation.yield(event)
    }

    private func finish(throwing error: Error?, forceCancel: Bool = false) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let connection = self.connection
        if forceCancel || error != nil {
            self.connection = nil
            receiveTask?.cancel()
            receiveTask = nil
        }
        let waiters = readyWaiters
        readyWaiters.removeAll()
        let continuation = self.continuation
        lock.unlock()
        for waiter in waiters { waiter.resume() }
        if let error {
            continuation.finish(throwing: error)
            connection?.cancel()
        } else {
            continuation.finish()
            if forceCancel { connection?.cancel() }
        }
    }

    private func receiveLoop(connection: any WebSocketConnection, adapter: STTWebSocketAdapter) async {
        do {
            while true {
                let message = try await connection.receive()
                if isClosed() { return }
                switch message {
                case .closed:
                    finish(throwing: nil)
                    return
                case .text(let text):
                    let parsed = try adapter.parseMessage(text)
                    for event in parsed { yield(event) }
                case .data(let data):
                    guard let text = String(data: data, encoding: .utf8) else {
                        throw STTError.invalidResponse("Binary message from speech service")
                    }
                    let parsed = try adapter.parseMessage(text)
                    for event in parsed { yield(event) }
                }
            }
        } catch is CancellationError {
            if !isClosed() { finish(throwing: nil) }
        } catch {
            if isClosed() { return }
            finish(throwing: error)
        }
    }
}

public enum STTSessionFactory {
    /// Builds a streaming speech session. Apple on-device recognition and batch (Whisper/HTTP) providers are
    /// handled by their own implementations because they do not use a WebSocket.
    public static func makeStreamingSession(
        config: STTConfig,
        apiKey: String?,
        connector: any WebSocketConnector = URLSessionWebSocketConnector()
    ) throws -> any STTSession {
        let preset = STTPresetCatalog.preset(for: config.providerID)
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if preset.requiresAPIKey && key.isEmpty {
            throw STTError.missingAPIKey(preset.name)
        }
        guard let adapter = STTAdapterFactory.adapter(for: preset.kind) else {
            throw STTError.unsupportedProvider(preset.id)
        }
        return WebSocketSTTSession(adapter: adapter, config: config, apiKey: key.isEmpty ? nil : key, connector: connector)
    }
}

/// Builds provider-specific WebSocket adapters. Exposed publicly so request/response behavior can be tested
/// without live network access.
public enum STTAdapterFactory {
    public static func adapter(for kind: STTProviderKind) -> STTWebSocketAdapter? {
        switch kind {
        case .deepgram: return deepgramAdapter()
        case .google: return googleAdapter()
        case .elevenLabs: return elevenLabsAdapter()
        case .assemblyAI: return assemblyAIAdapter()
        case .openAIRealtime: return openAIAdapter()
        case .appleOnDevice, .groq, .customOpenAICompatible: return nil
        }
    }

    // MARK: Deepgram

    public static func deepgramAdapter() -> STTWebSocketAdapter {
        STTWebSocketAdapter(
            providerID: STTProviderID.deepgram,
            sampleRate: 16000,
            makeRequest: { config, apiKey, sampleRate in
                let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let base = config.effectiveBaseURL.isEmpty ? "https://api.deepgram.com" : config.effectiveBaseURL
                let model = config.effectiveModel
                let flux = model.lowercased().hasPrefix("flux")
                let targetPath = flux ? "v2/listen" : "v1/listen"
                var query: [URLQueryItem] = [
                    URLQueryItem(name: "model", value: model),
                    URLQueryItem(name: "encoding", value: "linear16"),
                    URLQueryItem(name: "sample_rate", value: String(sampleRate)),
                ]
                if flux {
                    query.append(URLQueryItem(name: "eot_threshold", value: "0.7"))
                    for term in config.keyterms where !term.isEmpty {
                        query.append(URLQueryItem(name: "keyterm", value: term))
                    }
                } else {
                    query.append(URLQueryItem(name: "channels", value: "1"))
                    query.append(URLQueryItem(name: "interim_results", value: "true"))
                    query.append(URLQueryItem(name: "smart_format", value: "true"))
                    query.append(URLQueryItem(name: "punctuate", value: "true"))
                    for term in config.keyterms where !term.isEmpty {
                        query.append(URLQueryItem(name: "keyterm", value: term))
                    }
                }
                var headers: [String: String] = [:]
                if !key.isEmpty { headers["Authorization"] = "Token \(key)" }
                return try STTWebSocketURL.make(base: base, path: targetPath, queryItems: query, headers: headers)
            },
            encodeAudio: { data, _ in .binary(data) },
            encodeCommit: { config, _ in
                if config.effectiveModel.lowercased().hasPrefix("flux") {
                    return .text("{\"type\":\"ForceEndTurn\"}")
                }
                return .text("{\"type\":\"Finalize\"}")
            },
            parseMessage: { text in
                try parseDeepgramMessage(text)
            }
        )
    }

    public static func parseDeepgramMessage(_ text: String) throws -> [STTEvent] {
        guard let value = try? JSONValue.parse(text) else {
            throw STTError.invalidResponse("Deepgram returned non-JSON data")
        }
        let type = value["type"]?.stringValue ?? ""
        if type == "Error" || (type.isEmpty && value["error"] != nil) {
            let message = value["description"]?.stringValue ?? value["message"]?.stringValue ?? value["error"]?.stringValue ?? "Deepgram error"
            throw STTError.server(message)
        }
        if type == "Connected" { return [.ready] }
        if type == "TurnInfo" {
            let event = value["event"]?.stringValue ?? ""
            let transcript = value["transcript"]?.stringValue ?? ""
            switch event {
            case "EndOfTurn":
                return transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [.final(transcript)]
            case "StartOfTurn", "Update", "EagerEndOfTurn", "TurnResumed":
                return transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? [] : [.partial(transcript)]
            default:
                return []
            }
        }
        if type == "Results" {
            let transcript = value["channel"]?["alternatives"]?[0]?["transcript"]?.stringValue ?? ""
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
            if value["is_final"]?.boolValue == true {
                return [.final(transcript)]
            }
            return [.partial(transcript)]
        }
        return []
    }

    // MARK: Google Gemini Transcribe Live

    public static func googleAdapter() -> STTWebSocketAdapter {
        STTWebSocketAdapter(
            providerID: STTProviderID.google,
            sampleRate: 16000,
            waitsForReadyBeforeAudio: true,
            makeRequest: { config, apiKey, _ in
                let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let base = config.effectiveBaseURL.isEmpty ? "https://generativelanguage.googleapis.com" : config.effectiveBaseURL
                var query: [URLQueryItem] = []
                if !key.isEmpty { query.append(URLQueryItem(name: "key", value: key)) }
                return try STTWebSocketURL.make(
                    base: base,
                    path: "ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent",
                    queryItems: query,
                    headers: [:]
                )
            },
            openingMessages: { config, _ in
                let model = config.effectiveModel
                let resource = model.hasPrefix("models/") ? model : "models/\(model)"
                var transcription: [String: JSONValue] = [
                    "languageCodes": .array(googleLanguageCodes(config.language)),
                ]
                let vocabulary = googleVocabulary(config.keyterms)
                if !vocabulary.isEmpty {
                    transcription["customVocabulary"] = .array(vocabulary.map { .string($0) })
                }
                let message: JSONValue = [
                    "setup": [
                        "model": .string(resource),
                        "generationConfig": ["responseModalities": ["TEXT"]],
                        "inputAudioTranscription": .object(transcription),
                    ],
                ]
                return [.text(message.jsonString())]
            },
            encodeAudio: { data, sampleRate in
                let message: JSONValue = [
                    "realtimeInput": [
                        "audio": [
                            "data": .string(data.base64EncodedString()),
                            "mimeType": .string("audio/pcm;rate=\(sampleRate)"),
                        ],
                    ],
                ]
                return .text(message.jsonString())
            },
            // Google calls this "Hybrid VAD": the client signals end-of-stream so the server finalizes immediately.
            encodeCommit: { _, _ in .text("{\"realtimeInput\":{\"audioStreamEnd\":true}}") },
            parseMessage: { text in
                try parseGoogleMessage(text)
            }
        )
    }

    public static func parseGoogleMessage(_ text: String) throws -> [STTEvent] {
        guard let value = try? JSONValue.parse(text) else {
            throw STTError.invalidResponse("Google returned non-JSON data")
        }
        if let error = value["error"], !error.isNull {
            let message = error["message"]?.stringValue ?? error.stringValue ?? value["message"]?.stringValue ?? "Google speech error"
            throw STTError.server(message)
        }
        if let setupComplete = value["setupComplete"], !setupComplete.isNull {
            return [.ready]
        }
        if let goAway = value["goAway"], !goAway.isNull {
            let timeLeft = goAway["timeLeft"]?.stringValue ?? ""
            return timeLeft.isEmpty ? [] : [.notice("Google speech session ends in \(timeLeft).")]
        }
        guard let content = value["serverContent"], !content.isNull else { return [] }
        // In VERBATIM mode inputTranscription is the finalized text for this utterance; prefer it if both arrive together.
        if let final = content["inputTranscription"]?["text"]?.stringValue {
            let cleaned = final.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return [.final(cleaned)] }
        }
        if let interim = content["interimInputTranscription"]?["text"]?.stringValue {
            let cleaned = interim.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { return [.partial(cleaned)] }
        }
        return []
    }

    /// Google accepts BCP-47 codes from its 88-language list; map the settings default "en" to "en-US" and leave
    /// other explicit codes untouched. Empty / auto means server-side language detection.
    private static func googleLanguageCodes(_ raw: String) -> [JSONValue] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "auto" { return [] }
        if trimmed.lowercased() == "en" { return [.string("en-US")] }
        return [.string(trimmed)]
    }

    private static func googleVocabulary(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for term in raw {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard seen.insert(trimmed.lowercased()).inserted else { continue }
            result.append(trimmed)
            if result.count == 1000 { break }
        }
        return result
    }

    // MARK: ElevenLabs (speech-to-text only)

    public static func elevenLabsAdapter() -> STTWebSocketAdapter {
        STTWebSocketAdapter(
            providerID: STTProviderID.elevenLabs,
            sampleRate: 16000,
            makeRequest: { config, apiKey, sampleRate in
                let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let base = config.effectiveBaseURL.isEmpty ? "https://api.elevenlabs.io" : config.effectiveBaseURL
                let model = config.effectiveModel
                var query: [URLQueryItem] = [
                    URLQueryItem(name: "model_id", value: model),
                    URLQueryItem(name: "audio_format", value: "pcm_\(sampleRate)"),
                    // VAD segmentation gives natural end-of-turn commits at pauses for both scribe_v2_realtime and
                    // scribe_v3_live, without depending on model-specific turn prediction.
                    URLQueryItem(name: "commit_strategy", value: "vad"),
                    URLQueryItem(name: "vad_silence_threshold_secs", value: String(format: "%.2f", Double(config.vadSilenceMs) / 1000.0)),
                ]
                let language = config.language.trimmingCharacters(in: .whitespacesAndNewlines)
                if !language.isEmpty && language.lowercased() != "auto" {
                    query.append(URLQueryItem(name: "language_code", value: language))
                }
                for term in config.keyterms where !term.isEmpty {
                    query.append(URLQueryItem(name: "keyterms", value: term))
                }
                var headers: [String: String] = [:]
                if !key.isEmpty { headers["xi-api-key"] = key }
                return try STTWebSocketURL.make(base: base, path: "v1/speech-to-text/realtime", queryItems: query, headers: headers)
            },
            encodeAudio: { data, sampleRate in
                let message: JSONValue = [
                    "message_type": "input_audio_chunk",
                    "audio_base_64": .string(data.base64EncodedString()),
                    "commit": false,
                    "sample_rate": .number(Double(sampleRate)),
                ]
                return .text(message.jsonString())
            },
            parseMessage: { text in
                try parseElevenLabsMessage(text)
            }
        )
    }

    public static func parseElevenLabsMessage(_ text: String) throws -> [STTEvent] {
        guard let value = try? JSONValue.parse(text) else {
            throw STTError.invalidResponse("ElevenLabs returned non-JSON data")
        }
        // Current API uses message_type; older payloads used type. Accept both.
        let type = value["message_type"]?.stringValue ?? value["type"]?.stringValue ?? ""
        switch type {
        case "session_started", "session_resumed":
            return [.ready]
        case "partial_transcript", "eager_end_of_turn", "turn_resumed":
            let transcript = value["text"]?.stringValue ?? ""
            if transcript.isEmpty { return [] }
            return [.partial(transcript)]
        case "committed_transcript", "committed_transcript_with_timestamps", "diarized_transcript":
            let transcript = value["text"]?.stringValue ?? ""
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
            return [.final(transcript)]
        case "error", "auth_error", "quota_exceeded", "unaccepted_terms", "invalid_request", "rate_limited",
             "commit_throttled", "queue_overflow", "resource_exhausted", "session_time_limit_exceeded",
             "input_error", "chunk_size_exceeded", "insufficient_audio_activity", "transcriber_error":
            let message = value["error"]?.stringValue ?? value["message"]?.stringValue ?? "ElevenLabs speech error"
            throw STTError.server(message)
        case "warning", "keyterms_updated", "keyterms_update_rejected":
            let message = value["warning"]?.stringValue ?? value["detail"]?.stringValue ?? value["reason"]?.stringValue ?? ""
            return message.isEmpty ? [] : [.notice(message)]
        default:
            return []
        }
    }

    // MARK: AssemblyAI

    public static func assemblyAIAdapter() -> STTWebSocketAdapter {
        STTWebSocketAdapter(
            providerID: STTProviderID.assemblyAI,
            sampleRate: 16000,
            makeRequest: { config, apiKey, sampleRate in
                let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let base = config.effectiveBaseURL.isEmpty ? "https://streaming.assemblyai.com" : config.effectiveBaseURL
                var query: [URLQueryItem] = [
                    URLQueryItem(name: "speech_model", value: config.effectiveModel),
                    URLQueryItem(name: "sample_rate", value: String(sampleRate)),
                    URLQueryItem(name: "encoding", value: "pcm_s16le"),
                    URLQueryItem(name: "mode", value: "min_latency"),
                    URLQueryItem(name: "include_partial_turns", value: "true"),
                ]
                let language = config.language.trimmingCharacters(in: .whitespacesAndNewlines)
                if !language.isEmpty && language.lowercased() != "auto" {
                    query.append(URLQueryItem(name: "language_codes", value: "[\"\(language)\"]"))
                }
                if !config.keyterms.isEmpty {
                    let terms = JSONValue.array(config.keyterms.filter { !$0.isEmpty }.map { .string($0) })
                    query.append(URLQueryItem(name: "keyterms_prompt", value: terms.jsonString()))
                }
                var headers: [String: String] = [:]
                if !key.isEmpty { headers["Authorization"] = key }
                return try STTWebSocketURL.make(base: base, path: "v3/ws", queryItems: query, headers: headers)
            },
            encodeAudio: { data, _ in .binary(data) },
            encodeCommit: { _, _ in .text("{\"type\":\"ForceEndpoint\"}") },
            parseMessage: { text in
                try parseAssemblyAIMessage(text)
            }
        )
    }

    public static func parseAssemblyAIMessage(_ text: String) throws -> [STTEvent] {
        guard let value = try? JSONValue.parse(text) else {
            throw STTError.invalidResponse("AssemblyAI returned non-JSON data")
        }
        let type = value["type"]?.stringValue ?? ""
        switch type {
        case "Begin":
            return [.ready]
        case "Turn":
            let transcript = value["transcript"]?.stringValue ?? ""
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
            if value["end_of_turn"]?.boolValue == true {
                return [.final(transcript)]
            }
            return [.partial(transcript)]
        case "Error":
            let message = value["error"]?.stringValue ?? value["message"]?.stringValue ?? "AssemblyAI streaming error"
            throw STTError.server(message)
        case "Warning":
            if let warning = value["warning"]?.stringValue { return [.notice(warning)] }
            return []
        default:
            return []
        }
    }

    // MARK: OpenAI Realtime transcription

    public static func openAIAdapter() -> STTWebSocketAdapter {
        let state = OpenAITranscriptState()
        return STTWebSocketAdapter(
            providerID: STTProviderID.openAI,
            sampleRate: 24000,
            makeRequest: { config, apiKey, _ in
                let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let base = config.effectiveBaseURL.isEmpty ? "https://api.openai.com" : config.effectiveBaseURL
                var headers: [String: String] = [:]
                if !key.isEmpty { headers["Authorization"] = "Bearer \(key)" }
                return try STTWebSocketURL.make(
                    base: base,
                    path: "v1/realtime",
                    queryItems: [URLQueryItem(name: "intent", value: "transcription")],
                    headers: headers
                )
            },
            openingMessages: { config, sampleRate in
                let message: JSONValue = [
                    "type": "session.update",
                    "session": [
                        "type": "transcription",
                        "audio": [
                            "input": [
                                "format": ["type": "audio/pcm", "rate": .number(Double(sampleRate))],
                                "transcription": ["model": .string(config.effectiveModel)],
                                "turn_detection": .null,
                            ],
                        ],
                    ],
                ]
                return [.text(message.jsonString())]
            },
            encodeAudio: { data, _ in
                let message: JSONValue = [
                    "type": "input_audio_buffer.append",
                    "audio": .string(data.base64EncodedString()),
                ]
                return .text(message.jsonString())
            },
            encodeCommit: { _, _ in .text("{\"type\":\"input_audio_buffer.commit\"}") },
            parseMessage: { text in
                try parseOpenAIMessage(text, state: state)
            }
        )
    }

    public static func parseOpenAIMessage(_ text: String, state: OpenAITranscriptState = OpenAITranscriptState()) throws -> [STTEvent] {
        guard let value = try? JSONValue.parse(text) else {
            throw STTError.invalidResponse("OpenAI returned non-JSON data")
        }
        let type = value["type"]?.stringValue ?? ""
        switch type {
        case "session.created", "session.updated", "transcription_session.created", "transcription_session.updated":
            return [.ready]
        case "conversation.item.input_audio_transcription.delta":
            let itemID = value["item_id"]?.stringValue ?? "default"
            let delta = value["delta"]?.stringValue ?? value["text"]?.stringValue ?? ""
            guard !delta.isEmpty else { return [] }
            let accumulated = state.append(itemID: itemID, delta: delta)
            return [.partial(accumulated)]
        case "conversation.item.input_audio_transcription.completed":
            let itemID = value["item_id"]?.stringValue ?? "default"
            let transcript = value["transcript"]?.stringValue ?? state.current(itemID: itemID)
            state.complete(itemID: itemID)
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return [] }
            return [.final(transcript)]
        case "conversation.item.input_audio_transcription.failed":
            state.complete(itemID: value["item_id"]?.stringValue ?? "default")
            let message = value["error"]?["message"]?.stringValue ?? value["error"]?.stringValue ?? "Transcription failed for a segment of audio."
            return [.notice(message)]
        case "error":
            let message = value["error"]?["message"]?.stringValue ?? value["message"]?.stringValue ?? "OpenAI Realtime error"
            throw STTError.server(message)
        default:
            return []
        }
    }
}

/// Accumulates OpenAI's incremental transcription deltas per item.
public final class OpenAITranscriptState: @unchecked Sendable {
    private let lock = NSLock()
    private var itemID: String?
    private var buffer = ""

    public init() {}

    public func append(itemID: String, delta: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        if self.itemID != itemID {
            self.itemID = itemID
            buffer = ""
        }
        buffer += delta
        return buffer
    }

    public func current(itemID: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        return self.itemID == itemID ? buffer : ""
    }

    public func complete(itemID: String) {
        lock.lock()
        defer { lock.unlock() }
        if self.itemID == itemID || self.itemID == nil {
            self.itemID = nil
            buffer = ""
        }
    }
}

/// URL construction helpers for WebSocket speech services.
public enum STTWebSocketURL {
    public static func make(base: String, path: String, queryItems: [URLQueryItem], headers: [String: String]) throws -> URLRequest {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw STTError.invalidEndpoint(base) }
        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else if trimmed.hasPrefix("localhost") || trimmed.hasPrefix("127.0.0.1") || trimmed.hasPrefix("[::1]") {
            withScheme = "ws://" + trimmed
        } else {
            withScheme = "wss://" + trimmed
        }
        guard var components = URLComponents(string: withScheme), let rawScheme = components.scheme?.lowercased() else {
            throw STTError.invalidEndpoint(base)
        }
        switch rawScheme {
        case "https", "wss": components.scheme = "wss"
        case "http", "ws": components.scheme = "ws"
        default: throw STTError.invalidEndpoint(base)
        }
        components.path = URL.mergingPathComponents(basePath: components.path, targetPath: path)
        let existing = components.queryItems ?? []
        let existingNames = Set(queryItems.map(\.name))
        let mergedQuery = existing.filter { !existingNames.contains($0.name) } + queryItems
        // Assigning an empty array leaves a trailing "?"; use nil when there are no query items.
        components.queryItems = mergedQuery.isEmpty ? nil : mergedQuery
        guard let url = components.url else { throw STTError.invalidEndpoint(base) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 86_400
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    static func joinedPath(base: String, target: String) -> String {
        URL.mergingPathComponents(basePath: base, targetPath: target)
    }
}
