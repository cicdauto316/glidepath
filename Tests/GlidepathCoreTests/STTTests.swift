import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GlidepathCore

final class STTTests: XCTestCase {
    private func queryItems(_ request: URLRequest) -> [String: String] {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [:] }
        var result: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if result[item.name] == nil { result[item.name] = item.value ?? "" }
        }
        return result
    }

    private func allQueryValues(_ request: URLRequest, name: String) -> [String] {
        guard let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        return (components.queryItems ?? []).filter { $0.name == name }.map { $0.value ?? "" }
    }

    func testPresetsCoverAllRequestedSpeechProvidersAndNoTTS() {
        let ids = STTPresetCatalog.presets.map(\.id)
        XCTAssertEqual(ids, ["apple", "deepgram", "google", "elevenlabs", "assemblyai", "openai", "groq", "custom-stt"])
        let eleven = STTPresetCatalog.preset(for: STTProviderID.elevenLabs)
        XCTAssertEqual(eleven.kind, .elevenLabs)
        XCTAssertEqual(eleven.defaultModel, "scribe_v3_live")
        XCTAssertTrue(eleven.notes.lowercased().contains("never requests text-to-speech"))
        XCTAssertEqual(STTPresetCatalog.preset(for: STTProviderID.deepgram).defaultModel, "flux-general-en")
        let google = STTPresetCatalog.preset(for: STTProviderID.google)
        XCTAssertEqual(google.kind, .google)
        XCTAssertEqual(google.defaultModel, "gemini-transcribe-live-1")
        XCTAssertTrue(google.requiresAPIKey)
        XCTAssertTrue(google.supportsKeyterms)
        XCTAssertTrue(google.isStreaming)
        XCTAssertFalse(google.usesLocalEndpointing)
        XCTAssertEqual(STTPresetCatalog.preset(for: STTProviderID.assemblyAI).defaultModel, "assemblyai-stt-3-7-realtime-agent")
        XCTAssertEqual(STTPresetCatalog.preset(for: STTProviderID.openAI).defaultModel, "gpt-live-transcribe")
        XCTAssertEqual(STTPresetCatalog.preset(for: STTProviderID.groq).isStreaming, false)
        XCTAssertFalse(STTPresetCatalog.preset(for: STTProviderID.apple).requiresAPIKey)
    }

    func testDeepgramFluxRequestAndParsing() throws {
        let config = STTConfig(providerID: STTProviderID.deepgram, model: "flux-general-en", language: "en", keyterms: ["Glidepath"])
        let adapter = STTAdapterFactory.deepgramAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "dg-key")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "api.deepgram.com")
        XCTAssertEqual(url.path, "/v2/listen")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Token dg-key")
        let query = queryItems(request)
        XCTAssertEqual(query["model"], "flux-general-en")
        XCTAssertEqual(query["encoding"], "linear16")
        XCTAssertEqual(query["sample_rate"], "16000")
        XCTAssertEqual(query["eot_threshold"], "0.7")
        XCTAssertEqual(allQueryValues(request, name: "keyterm"), ["Glidepath"])

        let events = try adapter.parseMessage(#"{"type":"Connected"}"#)
        XCTAssertEqual(events, [.ready])
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"TurnInfo","event":"Update","transcript":"open the"}"#),
            [.partial("open the")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"TurnInfo","event":"EagerEndOfTurn","transcript":"open the settings"}"#),
            [.partial("open the settings")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Open the settings."}"#),
            [.final("Open the settings.")]
        )
        XCTAssertEqual(try adapter.parseMessage(#"{"type":"TurnInfo","event":"Update","transcript":""}"#), [])
        XCTAssertEqual(
            adapter.encodeCommit(config, 16000),
            .text(#"{"type":"ForceEndTurn"}"#)
        )
        XCTAssertThrowsError(try adapter.parseMessage(#"{"type":"Error","description":"bad key"}"#)) { error in
            XCTAssertEqual(error as? STTError, .server("bad key"))
        }

        let override = STTConfig(providerID: STTProviderID.deepgram, model: "flux-general-multi", endpointOverride: "https://api.deepgram.com/v2/listen")
        let overrideURL = try XCTUnwrap(adapter.makeRequest(config: override, apiKey: "k").url)
        XCTAssertEqual(overrideURL.path, "/v2/listen", "Full endpoint override is not duplicated")
        XCTAssertEqual(overrideURL.scheme, "wss")
    }

    func testDeepgramNovaRequestParsingAndCommit() throws {
        let config = STTConfig(providerID: STTProviderID.deepgram, model: "nova-3", language: "en")
        let adapter = STTAdapterFactory.deepgramAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "k")
        XCTAssertEqual(request.url?.path, "/v1/listen")
        let query = queryItems(request)
        XCTAssertEqual(query["model"], "nova-3")
        XCTAssertEqual(query["interim_results"], "true")
        XCTAssertEqual(query["smart_format"], "true")
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"Results","is_final":false,"channel":{"alternatives":[{"transcript":"hello wor"}]}}"#),
            [.partial("hello wor")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"Results","is_final":true,"channel":{"alternatives":[{"transcript":"Hello world."}]}}"#),
            [.final("Hello world.")]
        )
        XCTAssertEqual(try adapter.parseMessage(#"{"type":"Metadata","request_id":"x"}"#), [])
        XCTAssertEqual(adapter.encodeCommit(config, 16000), .text(#"{"type":"Finalize"}"#))
    }

    func testGoogleGeminiRequestSetupAudioAndParsing() throws {
        let config = STTConfig(providerID: STTProviderID.google, model: "gemini-transcribe-live-1", language: "en", keyterms: ["Glidepath", "Kilo", "glidepath", "  "])
        let adapter = STTAdapterFactory.googleAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "gem-key")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(url.path, "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        XCTAssertEqual(queryItems(request)["key"], "gem-key")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))

        let opening = adapter.openingMessages(config, 16000)
        XCTAssertEqual(opening.count, 1)
        guard case .text(let openingJSON) = opening[0] else { return XCTFail("Expected text opening message") }
        let setup = try JSONValue.parse(openingJSON)["setup"]
        XCTAssertEqual(setup?["model"]?.stringValue, "models/gemini-transcribe-live-1")
        XCTAssertEqual(setup?["generationConfig"]?["responseModalities"]?.arrayValue, ["TEXT"])
        XCTAssertEqual(setup?["inputAudioTranscription"]?["languageCodes"]?.arrayValue, ["en-US"])
        XCTAssertEqual(setup?["inputAudioTranscription"]?["customVocabulary"]?.arrayValue, ["Glidepath", "Kilo"])

        let autoConfig = STTConfig(providerID: STTProviderID.google, model: "models/gemini-3.5-transcribe-live", language: "auto")
        let autoOpening = adapter.openingMessages(autoConfig, 16000)
        guard case .text(let autoJSON) = autoOpening[0] else { return XCTFail("Expected text opening message") }
        let autoSetup = try JSONValue.parse(autoJSON)["setup"]
        XCTAssertEqual(autoSetup?["model"]?.stringValue, "models/gemini-3.5-transcribe-live", "models/ prefix is not doubled")
        XCTAssertEqual(autoSetup?["inputAudioTranscription"]?["languageCodes"]?.arrayValue, [])
        XCTAssertNil(autoSetup?["inputAudioTranscription"]?["customVocabulary"])

        let fullEndpoint = STTConfig(providerID: STTProviderID.google, endpointOverride: "https://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        let fullURL = try XCTUnwrap(adapter.makeRequest(config: fullEndpoint, apiKey: "k").url)
        XCTAssertEqual(fullURL.path, "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent", "Full endpoint override is not duplicated")
        XCTAssertEqual(queryItems(try adapter.makeRequest(config: fullEndpoint, apiKey: "k"))["key"], "k")

        guard case .text(let audioJSON) = adapter.encodeAudio(Data([1, 2, 3, 4]), 16000) else { return XCTFail("Expected text audio payload") }
        let audio = try JSONValue.parse(audioJSON)
        XCTAssertEqual(audio["realtimeInput"]?["audio"]?["data"]?.stringValue, Data([1, 2, 3, 4]).base64EncodedString())
        XCTAssertEqual(audio["realtimeInput"]?["audio"]?["mimeType"]?.stringValue, "audio/pcm;rate=16000")
        XCTAssertEqual(adapter.encodeCommit(config, 16000), .text(#"{"realtimeInput":{"audioStreamEnd":true}}"#))

        XCTAssertEqual(try adapter.parseMessage(#"{"setupComplete":{}}"#), [.ready])
        XCTAssertEqual(
            try adapter.parseMessage(#"{"serverContent":{"interimInputTranscription":{"text":"open set"}}}"#),
            [.partial("open set")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"serverContent":{"inputTranscription":{"text":"Open settings.","languageCode":"en"}},"usageMetadata":{"totalTokenCount":42}}"#),
            [.final("Open settings.")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"serverContent":{"interimInputTranscription":{"text":"Open"},"inputTranscription":{"text":"Open settings."}}}"#),
            [.final("Open settings.")],
            "Final wins when interim and final arrive together"
        )
        XCTAssertEqual(try adapter.parseMessage(#"{"serverContent":{"interimInputTranscription":{"text":"  "}}}"#), [])
        XCTAssertEqual(try adapter.parseMessage(#"{"serverContent":{"turnComplete":true},"usageMetadata":{"totalTokenCount":10}}"#), [])
        XCTAssertEqual(try adapter.parseMessage(#"{"goAway":{"timeLeft":"10s"}}"#), [.notice("Google speech session ends in 10s.")])
        XCTAssertThrowsError(try adapter.parseMessage(#"{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT"}}"#)) { error in
            XCTAssertEqual(error as? STTError, .server("API key not valid."))
        }
        XCTAssertThrowsError(try adapter.parseMessage("not json")) { error in
            XCTAssertEqual(error as? STTError, .invalidResponse("Google returned non-JSON data"))
        }
    }

    func testElevenLabsRequestEncodingAndParsing() throws {
        let config = STTConfig(providerID: STTProviderID.elevenLabs, model: "scribe_v3_live", language: "en", keyterms: ["Glidepath", "Kilo"])
        let adapter = STTAdapterFactory.elevenLabsAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "el-key")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "api.elevenlabs.io")
        XCTAssertEqual(url.path, "/v1/speech-to-text/realtime")
        XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "el-key")
        let query = queryItems(request)
        XCTAssertEqual(query["model_id"], "scribe_v3_live")
        XCTAssertEqual(query["audio_format"], "pcm_16000")
        XCTAssertEqual(query["commit_strategy"], "vad")
        XCTAssertEqual(query["language_code"], "en")
        XCTAssertEqual(Set(allQueryValues(request, name: "keyterms")), ["Glidepath", "Kilo"])
        XCTAssertFalse(url.absoluteString.contains("text-to-speech"))
        XCTAssertNil(adapter.encodeCommit(config, 16000), "ElevenLabs VAD mode commits server-side")

        let payload = adapter.encodeAudio(Data([1, 2, 3, 4]), 16000)
        guard case .text(let json) = payload else { return XCTFail("Expected JSON text payload") }
        let body = try JSONValue.parse(json)
        XCTAssertEqual(body["message_type"]?.stringValue, "input_audio_chunk")
        XCTAssertEqual(body["audio_base_64"]?.stringValue, Data([1, 2, 3, 4]).base64EncodedString())
        XCTAssertEqual(body["commit"]?.boolValue, false)
        XCTAssertEqual(body["sample_rate"]?.intValue, 16000)

        XCTAssertEqual(try adapter.parseMessage(#"{"message_type":"session_started","session_id":"s"}"#), [.ready])
        XCTAssertEqual(try adapter.parseMessage(#"{"message_type":"partial_transcript","text":"open set"}"#), [.partial("open set")])
        XCTAssertEqual(try adapter.parseMessage(#"{"message_type":"committed_transcript","text":"Open settings."}"#), [.final("Open settings.")])
        XCTAssertEqual(try adapter.parseMessage(#"{"message_type":"committed_transcript_with_timestamps","text":"Next.","words":[]}"#), [.final("Next.")])
        XCTAssertEqual(try adapter.parseMessage(#"{"message_type":"warning","warning":"careful"}"#), [.notice("careful")])
        XCTAssertThrowsError(try adapter.parseMessage(#"{"message_type":"auth_error","error":"invalid key"}"#)) { error in
            XCTAssertEqual(error as? STTError, .server("invalid key"))
        }
    }

    func testAssemblyAIRequestParsingAndCommit() throws {
        let config = STTConfig(providerID: STTProviderID.assemblyAI, model: "assemblyai-stt-3-7-realtime-agent", language: "en", keyterms: ["Glidepath"])
        let adapter = STTAdapterFactory.assemblyAIAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "aai-key")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "streaming.assemblyai.com")
        XCTAssertEqual(url.path, "/v3/ws")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "aai-key")
        let query = queryItems(request)
        XCTAssertEqual(query["speech_model"], "assemblyai-stt-3-7-realtime-agent")
        XCTAssertEqual(query["sample_rate"], "16000")
        XCTAssertEqual(query["encoding"], "pcm_s16le")
        XCTAssertEqual(query["mode"], "min_latency")
        XCTAssertEqual(query["language_codes"], "[\"en\"]")
        XCTAssertEqual(query["keyterms_prompt"], "[\"Glidepath\"]")
        XCTAssertEqual(adapter.encodeCommit(config, 16000), .text(#"{"type":"ForceEndpoint"}"#))
        XCTAssertEqual(adapter.encodeAudio(Data([9, 8]), 16000), .binary(Data([9, 8])))

        XCTAssertEqual(try adapter.parseMessage(#"{"type":"Begin","id":"abc"}"#), [.ready])
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"Turn","turn_order":0,"turn_is_formatted":false,"end_of_turn":false,"transcript":"click"}"#),
            [.partial("click")]
        )
        XCTAssertEqual(
            try adapter.parseMessage(#"{"type":"Turn","turn_order":0,"turn_is_formatted":true,"end_of_turn":true,"transcript":"Click save."}"#),
            [.final("Click save.")]
        )
        XCTAssertEqual(try adapter.parseMessage(#"{"type":"Turn","end_of_turn":true,"transcript":"  "}"#), [])
        XCTAssertEqual(try adapter.parseMessage(#"{"type":"Heartbeat"}"#), [])
        XCTAssertThrowsError(try adapter.parseMessage(#"{"type":"Error","error":"bad model"}"#)) { error in
            XCTAssertEqual(error as? STTError, .server("bad model"))
        }
    }

    func testOpenAIRealtimeRequestSessionUpdateAndParsing() throws {
        let config = STTConfig(providerID: STTProviderID.openAI, model: "gpt-live-transcribe", language: "en")
        let adapter = STTAdapterFactory.openAIAdapter()
        let request = try adapter.makeRequest(config: config, apiKey: "oa-key")
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.scheme, "wss")
        XCTAssertEqual(url.host, "api.openai.com")
        XCTAssertEqual(url.path, "/v1/realtime")
        XCTAssertEqual(queryItems(request)["intent"], "transcription")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer oa-key")
        XCTAssertNil(queryItems(request)["model"], "Model belongs in session.update, not the URL")

        let opening = adapter.openingMessages(config, 24000)
        XCTAssertEqual(opening.count, 1)
        guard case .text(let openingJSON) = opening[0] else { return XCTFail("Expected text opening message") }
        let openingBody = try JSONValue.parse(openingJSON)
        XCTAssertEqual(openingBody["type"]?.stringValue, "session.update")
        XCTAssertEqual(openingBody["session"]?["type"]?.stringValue, "transcription")
        XCTAssertEqual(openingBody["session"]?["audio"]?["input"]?["transcription"]?["model"]?.stringValue, "gpt-live-transcribe")
        XCTAssertEqual(openingBody["session"]?["audio"]?["input"]?["format"]?["type"]?.stringValue, "audio/pcm")
        XCTAssertEqual(openingBody["session"]?["audio"]?["input"]?["format"]?["rate"]?.intValue, 24000)
        XCTAssertTrue(openingBody["session"]?["audio"]?["input"]?["turn_detection"]?.isNull ?? false)

        guard case .text(let appendJSON) = adapter.encodeAudio(Data([5, 6, 7]), 24000) else { return XCTFail("Expected text payload") }
        let append = try JSONValue.parse(appendJSON)
        XCTAssertEqual(append["type"]?.stringValue, "input_audio_buffer.append")
        XCTAssertEqual(append["audio"]?.stringValue, Data([5, 6, 7]).base64EncodedString())
        XCTAssertEqual(adapter.encodeCommit(config, 24000), .text(#"{"type":"input_audio_buffer.commit"}"#))

        let state = OpenAITranscriptState()
        XCTAssertEqual(try STTAdapterFactory.parseOpenAIMessage(#"{"type":"session.created"}"#, state: state), [.ready])
        XCTAssertEqual(
            try STTAdapterFactory.parseOpenAIMessage(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":"Hello"}"#, state: state),
            [.partial("Hello")]
        )
        XCTAssertEqual(
            try STTAdapterFactory.parseOpenAIMessage(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_1","delta":" world"}"#, state: state),
            [.partial("Hello world")]
        )
        XCTAssertEqual(
            try STTAdapterFactory.parseOpenAIMessage(#"{"type":"conversation.item.input_audio_transcription.completed","item_id":"item_1","transcript":"Hello, world."}"#, state: state),
            [.final("Hello, world.")]
        )
        // A new item starts a fresh partial buffer.
        XCTAssertEqual(
            try STTAdapterFactory.parseOpenAIMessage(#"{"type":"conversation.item.input_audio_transcription.delta","item_id":"item_2","delta":"Next"}"#, state: state),
            [.partial("Next")]
        )
        XCTAssertEqual(
            try STTAdapterFactory.parseOpenAIMessage(#"{"type":"conversation.item.input_audio_transcription.failed","item_id":"item_2","error":{"message":"no speech"}}"#, state: state),
            [.notice("no speech")]
        )
        XCTAssertThrowsError(try STTAdapterFactory.parseOpenAIMessage(#"{"type":"error","error":{"message":"invalid session"}}"#, state: state)) { error in
            XCTAssertEqual(error as? STTError, .server("invalid session"))
        }

        let override = STTConfig(providerID: STTProviderID.openAI, model: "gpt-live-transcribe", endpointOverride: "https://api.openai.com/v1")
        let overrideURL = try XCTUnwrap(adapter.makeRequest(config: override, apiKey: "k").url)
        XCTAssertEqual(overrideURL.path, "/v1/realtime", "A /v1 base override must not produce /v1/v1/realtime")
    }

    func testWebSocketSessionRoundTripWithDeepgram() async throws {
        let connection = MockWebSocketConnection()
        let connector = MockWebSocketConnector(connection: connection)
        let config = STTConfig(providerID: STTProviderID.deepgram, model: "flux-general-en")
        let session = try STTSessionFactory.makeStreamingSession(config: config, apiKey: "dg-key", connector: connector)

        let collected = LockedBox<[STTEvent]>([])
        let consumer = Task {
            do {
                for try await event in session.events {
                    collected.mutate { $0.append(event) }
                }
            } catch {
                collected.mutate { $0.append(.notice("error: \(error.localizedDescription)")) }
            }
        }

        try await session.connect()
        XCTAssertEqual(connector.requests.count, 1)
        XCTAssertEqual(connector.requests.first?.url?.host, "api.deepgram.com")

        connection.enqueue(text: #"{"type":"Connected"}"#)
        try await session.sendAudio(Data([1, 2, 3, 4]))
        connection.enqueue(text: #"{"type":"TurnInfo","event":"Update","transcript":"hello"}"#)
        try await session.commit()
        connection.enqueue(text: #"{"type":"TurnInfo","event":"EndOfTurn","transcript":"Hello."}"#)

        let receivedAll = await eventually { collected.value.count >= 3 }
        XCTAssertTrue(receivedAll, "Expected ready, partial and final events; got \(collected.value)")
        XCTAssertEqual(collected.value.prefix(3).map { $0 }, [.ready, .partial("hello"), .final("Hello.")])
        XCTAssertEqual(connection.sentData, [Data([1, 2, 3, 4])])
        XCTAssertEqual(connection.sentTexts.last, #"{"type":"ForceEndTurn"}"#)

        await session.close()
        await consumer.value
        XCTAssertTrue(connection.isCancelled)
    }

    func testGoogleSessionSendsSetupAndAudioThenReceivesTranscripts() async throws {
        let connection = MockWebSocketConnection()
        let connector = MockWebSocketConnector(connection: connection)
        let config = STTConfig(providerID: STTProviderID.google, model: "gemini-transcribe-live-1", language: "en-US")
        let session = try STTSessionFactory.makeStreamingSession(config: config, apiKey: "gem-key", connector: connector)
        let collected = LockedBox<[STTEvent]>([])
        let consumer = Task {
            for try await event in session.events { collected.mutate { $0.append(event) } }
        }

        try await session.connect()
        XCTAssertEqual(connector.requests.count, 1)
        let requestURL = try XCTUnwrap(connector.requests.first?.url)
        XCTAssertEqual(requestURL.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(queryItems(connector.requests[0])["key"], "gem-key")
        XCTAssertEqual(connection.sentTexts.count, 1)
        let setup = try JSONValue.parse(connection.sentTexts[0])["setup"]
        XCTAssertEqual(setup?["model"]?.stringValue, "models/gemini-transcribe-live-1")

        let audioSend = Task { try await session.sendAudio(Data([1, 2, 3, 4])) }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(connection.sentTexts.count, 1, "Google audio must wait for setupComplete")
        connection.enqueue(text: #"{"setupComplete":{}}"#)
        try await audioSend.value
        connection.enqueue(text: #"{"serverContent":{"interimInputTranscription":{"text":"hello"}}}"#)
        connection.enqueue(text: #"{"serverContent":{"inputTranscription":{"text":"Hello."}}}"#)
        try await session.commit()

        let receivedAll = await eventually { collected.value.count >= 3 }
        XCTAssertTrue(receivedAll, "Expected ready, partial and final events; got \(collected.value)")
        XCTAssertEqual(Array(collected.value.prefix(3)), [.ready, .partial("hello"), .final("Hello.")])
        let audioMessage = try JSONValue.parse(try XCTUnwrap(connection.sentTexts.last(where: { $0.contains("realtimeInput") && $0.contains("audio") && !$0.contains("audioStreamEnd") })))
        XCTAssertEqual(audioMessage["realtimeInput"]?["audio"]?["data"]?.stringValue, Data([1, 2, 3, 4]).base64EncodedString())
        XCTAssertEqual(connection.sentTexts.last, #"{"realtimeInput":{"audioStreamEnd":true}}"#)

        await session.close()
        try await consumer.value
        XCTAssertTrue(connection.isCancelled)
    }

    func testOpenAISessionSendsSessionUpdateAudioAndCommit() async throws {
        let connection = MockWebSocketConnection()
        let connector = MockWebSocketConnector(connection: connection)
        let config = STTConfig(providerID: STTProviderID.openAI, model: "gpt-live-transcribe")
        let session = try STTSessionFactory.makeStreamingSession(config: config, apiKey: "oa-key", connector: connector)
        let collected = LockedBox<[STTEvent]>([])
        let consumer = Task {
            for try await event in session.events { collected.mutate { $0.append(event) } }
        }

        try await session.connect()
        XCTAssertEqual(connection.sentTexts.count, 1)
        XCTAssertEqual(try JSONValue.parse(connection.sentTexts[0])["type"]?.stringValue, "session.update")
        connection.enqueue(text: #"{"type":"transcription_session.created"}"#)
        try await session.sendAudio(Data([1, 2]))
        try await session.commit()
        connection.enqueue(text: #"{"type":"conversation.item.input_audio_transcription.delta","item_id":"i1","delta":"Hi"}"#)
        connection.enqueue(text: #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"i1","transcript":"Hi."}"#)

        let gotEvents = await eventually { collected.value.count >= 3 }
        XCTAssertTrue(gotEvents)
        XCTAssertEqual(Array(collected.value.prefix(3)), [.ready, .partial("Hi"), .final("Hi.")])
        XCTAssertEqual(connection.sentTexts.count, 3)
        XCTAssertEqual(try JSONValue.parse(connection.sentTexts[1])["type"]?.stringValue, "input_audio_buffer.append")
        XCTAssertEqual(try JSONValue.parse(connection.sentTexts[2])["type"]?.stringValue, "input_audio_buffer.commit")
        await session.close()
        try await consumer.value
    }

    func testSessionFactoryValidatesKeysAndTransports() throws {
        let connector = MockWebSocketConnector()
        XCTAssertThrowsError(try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.deepgram), apiKey: "  ", connector: connector)) { error in
            XCTAssertEqual(error as? STTError, .missingAPIKey("Deepgram Flux"))
        }
        XCTAssertThrowsError(try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.apple), apiKey: nil, connector: connector)) { error in
            XCTAssertEqual(error as? STTError, .unsupportedProvider("apple"))
        }
        XCTAssertThrowsError(try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.groq), apiKey: "gsk", connector: connector)) { error in
            XCTAssertEqual(error as? STTError, .unsupportedProvider("groq"))
        }
        let session = try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.assemblyAI), apiKey: "key", connector: connector)
        XCTAssertTrue(session is WebSocketSTTSession)
        XCTAssertThrowsError(try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.google), apiKey: nil, connector: connector)) { error in
            XCTAssertEqual(error as? STTError, .missingAPIKey("Google Gemini Transcribe Live"))
        }
        let google = try STTSessionFactory.makeStreamingSession(config: STTConfig(providerID: STTProviderID.google), apiKey: "key", connector: connector)
        XCTAssertTrue(google is WebSocketSTTSession)
    }

    func testWebSocketURLHelperHandlesSchemesPathsAndExistingQueries() throws {
        XCTAssertEqual(try STTWebSocketURL.make(base: "localhost:8080", path: "v1/realtime", queryItems: [], headers: [:]).url?.absoluteString, "ws://localhost:8080/v1/realtime")
        let request = try STTWebSocketURL.make(
            base: "https://proxy.example/prefix",
            path: "v1/realtime",
            queryItems: [URLQueryItem(name: "intent", value: "transcription")],
            headers: ["X-Test": "1"]
        )
        XCTAssertEqual(request.url?.absoluteString, "wss://proxy.example/prefix/v1/realtime?intent=transcription")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertThrowsError(try STTWebSocketURL.make(base: "ftp://example.com", path: "x", queryItems: [], headers: [:]))
        XCTAssertThrowsError(try STTWebSocketURL.make(base: "  ", path: "x", queryItems: [], headers: [:]))
    }

    // MARK: - Batch transcription / audio helpers

    func testPCM16WAVHeaderAndLevels() {
        let pcm = Data([0x00, 0x00, 0xFF, 0x7F, 0x00, 0x80, 0x00, 0x00]) // 0, max, min, 0
        let wav = PCM16Audio.makeWAV(pcm16: pcm, sampleRate: 16000, channels: 1)
        XCTAssertEqual(wav.count, 44 + pcm.count)
        XCTAssertEqual(String(decoding: wav[0..<4], as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: wav[12..<16], as: UTF8.self), "fmt ")
        XCTAssertEqual(String(decoding: wav[36..<40], as: UTF8.self), "data")
        func u32(_ offset: Int) -> UInt32 {
            UInt32(wav[offset]) | UInt32(wav[offset + 1]) << 8 | UInt32(wav[offset + 2]) << 16 | UInt32(wav[offset + 3]) << 24
        }
        func u16(_ offset: Int) -> UInt16 { UInt16(wav[offset]) | UInt16(wav[offset + 1]) << 8 }
        XCTAssertEqual(u32(4), UInt32(36 + pcm.count))
        XCTAssertEqual(u16(20), 1, "PCM format")
        XCTAssertEqual(u16(22), 1, "mono")
        XCTAssertEqual(u32(24), 16000)
        XCTAssertEqual(u32(28), 32000, "byte rate")
        XCTAssertEqual(u16(32), 2, "block align")
        XCTAssertEqual(u16(34), 16, "bits per sample")
        XCTAssertEqual(u32(40), UInt32(pcm.count))

        XCTAssertEqual(PCM16Audio.rms(Data([0, 0, 0, 0])), 0, accuracy: 0.0001)
        XCTAssertEqual(PCM16Audio.peak(pcm), 1.0, accuracy: 0.0001)
        XCTAssertEqual(PCM16Audio.rms(pcm), sqrt(0.5), accuracy: 0.01)
        XCTAssertEqual(PCM16Audio.durationMilliseconds(byteCount: 32000, sampleRate: 16000), 1000)
        XCTAssertEqual(PCM16Audio.durationMilliseconds(byteCount: 16000, sampleRate: 16000), 500)

        let floats: [Float] = [0.5, 0.5, -0.5, -0.5] // two interleaved stereo frames, both channels equal
        let converted = floats.withUnsafeBufferPointer { buffer in
            PCM16Audio.pcm16(fromInterleavedFloat32: buffer.baseAddress!, frameCount: 2, channels: 2)
        }
        XCTAssertEqual(converted.count, 4)
        let first = Int16(bitPattern: UInt16(converted[0]) | UInt16(converted[1]) << 8)
        XCTAssertEqual(first, 16384)
    }

    func testBatchTranscriptionRequestAndResponse() async throws {
        let http = MockHTTPClient(send: { request in
            let bodyText = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            XCTAssertTrue(bodyText.contains("name=\"model\"\r\n\r\nwhisper-large-v3-turbo"))
            XCTAssertTrue(bodyText.contains("filename=\"utterance.wav\""))
            XCTAssertTrue(bodyText.contains("RIFF"))
            return HTTPResponse(statusCode: 200, body: Data(#"{"text":"  hello from whisper  "}"#.utf8))
        })
        let service = BatchTranscriptionService(http: http)
        let config = STTConfig(providerID: STTProviderID.groq, model: "", language: "en")
        var pcm = Data()
        for index in 0..<1600 {
            let sample: Int16 = index % 2 == 0 ? 1000 : -1000
            pcm.append(UInt8(truncatingIfNeeded: sample))
            pcm.append(UInt8(truncatingIfNeeded: sample >> 8))
        }
        let text = try await service.transcribe(pcm16: pcm, sampleRate: 16000, config: config, apiKey: "gsk-key")
        XCTAssertEqual(text, "hello from whisper")
        let request = try XCTUnwrap(http.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://api.groq.com/openai/v1/audio/transcriptions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer gsk-key")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=") ?? false)
    }

    func testBatchCustomEndpointNoKeyAndErrorHandling() throws {
        let config = STTConfig(providerID: STTProviderID.custom, model: "my-whisper", language: "auto", endpointOverride: "http://localhost:9000/v1/audio/transcriptions")
        let request = try BatchTranscriptionService.makeRequest(pcm16: Data([0, 0]), sampleRate: 16000, config: config, apiKey: nil)
        XCTAssertEqual(request.url?.absoluteString, "http://localhost:9000/v1/audio/transcriptions", "Existing endpoint path is not duplicated")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let bodyText = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(bodyText.contains("name=\"model\"\r\n\r\nmy-whisper"))
        XCTAssertFalse(bodyText.contains("name=\"language\""))

        let baseConfig = STTConfig(providerID: STTProviderID.custom, model: "my-whisper", endpointOverride: "http://localhost:9000/v1")
        let baseRequest = try BatchTranscriptionService.makeRequest(pcm16: Data([0, 0]), sampleRate: 16000, config: baseConfig, apiKey: nil)
        XCTAssertEqual(baseRequest.url?.absoluteString, "http://localhost:9000/v1/audio/transcriptions")

        XCTAssertEqual(try BatchTranscriptionService.parseResponse(Data(#"{"text":"plain"}"#.utf8)), "plain")
        XCTAssertEqual(try BatchTranscriptionService.parseResponse(Data("plain text".utf8)), "plain text")
        XCTAssertThrowsError(try BatchTranscriptionService.parseResponse(Data(#"{"error":{"message":"bad audio"}}"#.utf8))) { error in
            XCTAssertEqual(error as? STTError, .server("bad audio"))
        }
        XCTAssertThrowsError(try BatchTranscriptionService.makeRequest(pcm16: Data(), sampleRate: 16000, config: STTConfig(providerID: STTProviderID.groq, model: "whisper-large-v3-turbo"), apiKey: "")) { error in
            XCTAssertEqual(error as? STTError, .missingAPIKey("Groq Whisper"))
        }
        XCTAssertThrowsError(try BatchTranscriptionService.makeRequest(pcm16: Data(), sampleRate: 16000, config: STTConfig(providerID: STTProviderID.custom, model: "m"), apiKey: nil))
    }
}
