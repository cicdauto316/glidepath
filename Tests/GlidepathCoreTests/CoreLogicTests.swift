import XCTest
@testable import GlidepathCore

final class CoreLogicTests: XCTestCase {
    // MARK: - Settings

    func testSettingsStoreRoundTripAndModelChanges() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("glidepath-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SettingsStore(fileURL: directory.appendingPathComponent("settings.json"))

        var settings = AppSettings.default
        var kilo = try XCTUnwrap(settings.providers.first { $0.id == ProviderPresetCatalog.kiloID })
        kilo.models = ["vendor/model-a", "vendor/model-b"]
        kilo.defaultModel = "vendor/model-a"
        if let index = settings.providers.firstIndex(where: { $0.id == kilo.id }) {
            settings.providers[index] = kilo
        }
        settings.setSelectedModel("vendor/model-b", for: kilo.id)
        settings.selectedProviderID = "openai"
        settings.actionSpeed = .balanced
        settings.stt.providerID = STTProviderID.deepgram
        settings.stt.model = "flux-general-multi"
        settings.stt.keyterms = ["Glidepath", "Kilo"]
        settings.camera.keepWarm = true
        settings.customInstructions = "Keep replies short."
        settings.stt.eagerStart = false

        try store.save(settings)
        let loaded = store.load()
        // Built-ins were already present, so nothing is duplicated.
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.selectedProvider?.id, "openai")
        XCTAssertEqual(loaded.selectedModels[kilo.id], "vendor/model-b")
        XCTAssertEqual(loaded.selectedModel(for: kilo), "vendor/model-b")
        XCTAssertEqual(loaded.stt.effectiveModel, "flux-general-multi")
        XCTAssertEqual(loaded.stt.effectiveBaseURL, "https://api.deepgram.com")

        let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        XCTAssertTrue(raw.contains("vendor/model-b"))
        // API keys live in the Keychain, never in settings.json. The capability flag `requiresAPIKey` is fine,
        // but no actual secret-bearing key may be persisted anywhere in the settings tree.
        let root = try JSONValue.parse(raw)
        for provider in root["providers"]?.arrayValue ?? [] {
            XCTAssertNil(provider["apiKey"])
            XCTAssertNil(provider["api_key"])
            XCTAssertNil(provider["key"])
            XCTAssertNil(provider["token"])
        }
        XCTAssertNil(root["apiKey"])
        XCTAssertNil(root["apiKeys"])
        XCTAssertNil(root["stt"]?["apiKey"])
        XCTAssertNil(root["stt"]?["api_key"])
    }

    func testContinuousVoiceSettingDefaultsOnAndDecodesOlderSettings() throws {
        XCTAssertTrue(AppSettings.default.stt.continuousVoice)
        XCTAssertTrue(STTConfig().continuousVoice)

        // A settings file written before continuous voice existed must still decode and default to hands-free on.
        let legacy = """
        {"stt":{"providerID":"deepgram","model":"flux-general-en","language":"en","eagerStart":true,"vadSilenceMs":650,"eagerStableMs":450}}
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))
        XCTAssertTrue(decoded.stt.continuousVoice)
        XCTAssertEqual(decoded.stt.providerID, STTProviderID.deepgram)

        var settings = AppSettings.default
        settings.stt.continuousVoice = false
        let roundTrip = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertFalse(roundTrip.stt.continuousVoice)
        XCTAssertFalse(roundTrip == AppSettings.default)
    }

    func testSettingsModelSelectionPerProviderAndManualOverride() {
        var settings = AppSettings.default
        settings.setSelectedModel("google/something", for: "gemini")
        XCTAssertEqual(settings.selectedModels["gemini"], "google/something")
        var gemini = ProviderConfig(id: "gemini", name: "Gemini", api: .openAIChatCompletions, baseURL: "https://generativelanguage.googleapis.com/v1beta/openai", defaultModel: "default-model")
        XCTAssertEqual(settings.selectedModel(for: gemini), "google/something")
        gemini.id = "another"
        settings.selectedModels = [:]
        XCTAssertEqual(settings.selectedModel(for: gemini), "default-model")
        settings.setSelectedModel("chosen", for: "another")
        XCTAssertEqual(settings.selectedModel(for: gemini), "chosen")
    }

    func testSettingsLoadRecoversFromCorruptFileWithBackup() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("glidepath-corrupt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("settings.json")
        try Data("{ this is not json".utf8).write(to: url)
        let store = SettingsStore(fileURL: url)
        let loaded = store.load()
        XCTAssertEqual(loaded.selectedProviderID, ProviderPresetCatalog.kiloID)
        let backup = directory.appendingPathComponent("settings.corrupt.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backup.path))
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), "{ this is not json")
    }

    func testMergeBuiltInProvidersAddsMissingWithoutDuplicating() {
        var settings = AppSettings.default
        settings.providers = [ProviderPresetCatalog.makeCustomConfig()]
        settings.mergeBuiltInProviders()
        XCTAssertEqual(settings.providers.filter(\.isBuiltIn).count, ProviderPresetCatalog.presets.count)
        XCTAssertEqual(settings.providers.filter { $0.id == ProviderPresetCatalog.kiloID }.count, 1)
        settings.mergeBuiltInProviders()
        XCTAssertEqual(settings.providers.filter(\.isBuiltIn).count, ProviderPresetCatalog.presets.count)
        XCTAssertEqual(settings.providers.first?.isBuiltIn, false, "Custom provider stays first/preserved")
    }

    func testProviderPresetsUseVerifiedBaseURLs() {
        XCTAssertEqual(ProviderPresetCatalog.preset(for: "kilo")?.baseURL, "https://ai-gateway.kilo.ai/api/v1")
        XCTAssertEqual(ProviderPresetCatalog.preset(for: "anthropic")?.api, .anthropicMessages)
        XCTAssertEqual(ProviderPresetCatalog.preset(for: "openai")?.api, .openAIResponses)
        XCTAssertEqual(ProviderPresetCatalog.preset(for: "ollama")?.requiresAPIKey, false)
        let kilo = ProviderPresetCatalog.preset(for: "kilo")!.makeConfig()
        XCTAssertEqual(kilo.chatURL?.absoluteString, "https://ai-gateway.kilo.ai/api/v1/chat/completions")
        XCTAssertEqual(kilo.modelsURL?.absoluteString, "https://ai-gateway.kilo.ai/api/v1/models")
    }

    func testEndpointOverrideWinsForCustomProviders() {
        let config = ProviderConfig(
            id: "custom-1",
            name: "My endpoint",
            api: .anthropicMessages,
            baseURL: "https://ignored.example/v1",
            endpointOverride: "https://actual.example/messages",
            requiresAPIKey: false
        )
        XCTAssertEqual(config.chatURL?.absoluteString, "https://actual.example/messages")
        XCTAssertEqual(config.modelsURL?.absoluteString, "https://ignored.example/v1/models")
    }

    // MARK: - Turn detection

    private func makeTurnDetector(
        eager: Bool = true,
        stableMs: Int = 300,
        local: Bool = false,
        silenceMs: Int = 600
    ) -> TurnDetector {
        TurnDetector(config: TurnDetectorConfig(
            eagerStartEnabled: eager,
            eagerStableMs: stableMs,
            localEndpointing: local,
            vadSilenceMs: silenceMs
        ))
    }

    func testTurnDetectorEagerStartRequiresStableEligibleTranscript() {
        var detector = makeTurnDetector(stableMs: 300)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(detector.ingestPartial("  open   the ", at: t0), [.display("open the")])
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(1.0)), [], "Weak trailing article should not eager-start")

        let t1 = t0.addingTimeInterval(1.1)
        XCTAssertEqual(detector.ingestPartial("open the settings app", at: t1), [.display("open the settings app")])
        XCTAssertEqual(detector.tick(at: t1.addingTimeInterval(0.2)), [], "Not stable long enough yet")
        XCTAssertEqual(detector.tick(at: t1.addingTimeInterval(0.31)), [.eagerStart("open the settings app")])
        XCTAssertEqual(detector.tick(at: t1.addingTimeInterval(0.5)), [], "Eager start fires once per transcript")

        let t2 = t1.addingTimeInterval(0.8)
        XCTAssertEqual(detector.ingestPartial("open the settings app and click general", at: t2), [.display("open the settings app and click general")])
        XCTAssertEqual(detector.tick(at: t2.addingTimeInterval(0.35)), [.eagerStart("open the settings app and click general")])
        XCTAssertEqual(detector.ingestFinal("Open the settings app and click General.", at: t2.addingTimeInterval(0.6)), [.commit("Open the settings app and click General.", reason: .providerFinal)])
        XCTAssertFalse(detector.hasPendingTurn)
    }

    func testTurnDetectorIgnoresDuplicateFinalsAndStartsNextTurn() {
        var detector = makeTurnDetector()
        let t0 = Date(timeIntervalSince1970: 2000)
        _ = detector.ingestPartial("click save", at: t0)
        XCTAssertEqual(detector.ingestFinal("Click save.", at: t0.addingTimeInterval(1.0)), [.commit("Click save.", reason: .providerFinal)])
        XCTAssertEqual(detector.ingestFinal("click save", at: t0.addingTimeInterval(1.2)), [], "Duplicate final with different punctuation is ignored")
        XCTAssertEqual(detector.ingestPartial("Click save.", at: t0.addingTimeInterval(1.3)), [])
        XCTAssertEqual(detector.ingestPartial("click save and close", at: t0.addingTimeInterval(1.35)), [], "Near-duplicate extension of the same committed phrase is ignored")

        let t1 = t0.addingTimeInterval(3.0)
        XCTAssertEqual(detector.ingestPartial("open safari", at: t1), [.display("open safari")])
        XCTAssertEqual(detector.ingestFinal("Open Safari.", at: t1.addingTimeInterval(0.4)), [.commit("Open Safari.", reason: .providerFinal)])
    }

    func testTurnDetectorLocalEndpointingCommitsAfterSilence() {
        var detector = makeTurnDetector(eager: false, local: true, silenceMs: 500)
        let t0 = Date(timeIntervalSince1970: 3000)
        _ = detector.ingestPartial("search for the weather", at: t0)
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.4)), [], "Last speech/partial was only 400 ms ago")
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.55)), [.commit("search for the weather", reason: .localSilence)])
        // Provider final arriving later for the same text must not double-commit.
        XCTAssertEqual(detector.ingestFinal("Search for the weather.", at: t0.addingTimeInterval(0.8)), [])
    }

    func testTurnDetectorLocalEndpointingIgnoresRefinedFinalUntilNewSpeech() {
        var detector = makeTurnDetector(eager: false, local: true, silenceMs: 500)
        let t0 = Date(timeIntervalSince1970: 3500)
        _ = detector.ingestPartial("open the blue folder", at: t0)
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.55)), [.commit("open the blue folder", reason: .localSilence)])
        // A later provider final for the same utterance can refine wording differently; it is still stale.
        XCTAssertEqual(detector.ingestFinal("Open the bright blue folder.", at: t0.addingTimeInterval(0.9)), [])
        // New local speech marks the next utterance, so a repeated command commits again.
        detector.noteSpeechActivity(at: t0.addingTimeInterval(2.0))
        XCTAssertEqual(detector.ingestPartial("open the blue folder", at: t0.addingTimeInterval(2.2)), [.display("open the blue folder")])
        XCTAssertEqual(detector.ingestFinal("Open the blue folder.", at: t0.addingTimeInterval(2.6)), [.commit("Open the blue folder.", reason: .providerFinal)])
    }

    func testTurnDetectorSpeechActivityDelaysLocalCommitButNotForever() {
        var detector = makeTurnDetector(eager: false, local: true, silenceMs: 500)
        let t0 = Date(timeIntervalSince1970: 4000)
        _ = detector.ingestPartial("hello there", at: t0)
        detector.noteSpeechActivity(at: t0.addingTimeInterval(0.3))
        // lastPartialChangeAt is t0, but speech was active at t0+0.3; current implementation uses speech time when present.
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.5)), [])
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.85)), [.commit("hello there", reason: .localSilence)])
    }

    func testTurnDetectorDoesNotEagerStartShortOrIneligibleText() {
        var detector = makeTurnDetector(stableMs: 100)
        let t0 = Date(timeIntervalSince1970: 5000)
        XCTAssertEqual(detector.ingestPartial("hi", at: t0), [.display("hi")])
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(0.5)), [])
        _ = detector.ingestPartial("please", at: t0.addingTimeInterval(0.6))
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(1.0)), [])
        _ = detector.ingestPartial("please open notes", at: t0.addingTimeInterval(1.1))
        XCTAssertEqual(detector.tick(at: t0.addingTimeInterval(1.25)), [.eagerStart("please open notes")])
    }

    func testTurnDetectorPersistentSessionHandlesMultipleTurnsAndFreshLocalTimestamps() {
        var local = makeTurnDetector(eager: false, local: true, silenceMs: 500)
        let t0 = Date(timeIntervalSince1970: 6000)
        _ = local.ingestPartial("open notes", at: t0)
        XCTAssertEqual(local.tick(at: t0.addingTimeInterval(0.6)), [.commit("open notes", reason: .localSilence)])
        XCTAssertEqual(local.ingestFinal("Open Notes.", at: t0.addingTimeInterval(0.7)), [], "Late duplicate provider final is ignored")
        // A new turn starts much later: the previous turn's speech timestamp must not commit it immediately.
        let t1 = t0.addingTimeInterval(60)
        XCTAssertEqual(local.ingestPartial("search for weather", at: t1), [.display("search for weather")])
        XCTAssertEqual(local.tick(at: t1.addingTimeInterval(0.05)), [])
        XCTAssertEqual(local.tick(at: t1.addingTimeInterval(0.55)), [.commit("search for weather", reason: .localSilence)])

        // Server-endpointed provider reusing one detector across turns.
        var server = makeTurnDetector(eager: false)
        XCTAssertEqual(server.ingestFinal("First instruction.", at: t0), [.commit("First instruction.", reason: .providerFinal)])
        XCTAssertEqual(server.ingestFinal("First instruction.", at: t0.addingTimeInterval(0.1)), [], "Duplicate final is ignored")
        XCTAssertEqual(server.ingestPartial("second", at: t0.addingTimeInterval(20)), [.display("second")])
        XCTAssertEqual(server.ingestFinal("Second instruction.", at: t0.addingTimeInterval(20.3)), [.commit("Second instruction.", reason: .providerFinal)])
        XCTAssertEqual(server.ingestFinal("First instruction.", at: t0.addingTimeInterval(21)), [.commit("First instruction.", reason: .providerFinal)], "A genuinely late, unrelated final is a new provider turn")
    }

    func testSpeechAudioGatePrerollTrailingSilenceAndReset() {
        var gate = SpeechAudioGate(sampleRate: 16000, prerollMilliseconds: 10) // 320 bytes of pre-roll
        let silence = Data(repeating: 0, count: 200)
        let speech = Data(repeating: 1, count: 200)
        let louder = Data(repeating: 2, count: 200)
        XCTAssertNil(gate.ingest(silence, speech: false))
        XCTAssertNil(gate.ingest(silence, speech: false))
        XCTAssertEqual(gate.bufferedPrerollBytes, 320, "Pre-roll stays bounded")
        XCTAssertFalse(gate.isSending)

        // Speech onset flushes the bounded pre-roll plus the current chunk.
        let onset = gate.ingest(speech, speech: true)
        XCTAssertEqual(onset, Data(repeating: 0, count: 320) + speech, "Onset flushes the bounded pre-roll plus speech")
        XCTAssertTrue(gate.isSending)
        XCTAssertEqual(gate.ingest(speech, speech: true), speech)
        // Trailing silence is forwarded while sending so server endpointing can hear the pause.
        XCTAssertEqual(gate.ingest(silence, speech: false), silence)
        XCTAssertEqual(gate.ingest(louder, speech: true), louder)

        gate.finishTurn()
        XCTAssertFalse(gate.isSending)
        XCTAssertNil(gate.ingest(silence, speech: false), "After a committed turn, silence is no longer streamed")
        XCTAssertNil(gate.ingest(Data(repeating: 0, count: 100), speech: false))
        XCTAssertEqual(gate.bufferedPrerollBytes, 300)
        let next = gate.ingest(speech, speech: true)
        XCTAssertEqual(next?.count, 500, "Next turn's pre-roll contains only audio since the last turn ended")

        gate.stopSending()
        XCTAssertFalse(gate.isSending)
        XCTAssertEqual(gate.bufferedPrerollBytes, 0)
        XCTAssertNil(gate.ingest(Data(), speech: true))
    }

    func testVoiceTextMatchRecognizesEagerFinalContinuations() {
        XCTAssertTrue(VoiceTextMatch.isEagerContinuation(partial: "open the settings app", final: "Open the settings app and click General."))
        XCTAssertTrue(VoiceTextMatch.isEagerContinuation(partial: "open settings", final: "Open the settings app and click General."))
        XCTAssertTrue(VoiceTextMatch.isEagerContinuation(partial: "click save please", final: "Click save."))
        XCTAssertFalse(VoiceTextMatch.isEagerContinuation(partial: "click save", final: "Click cancel."))
        XCTAssertFalse(VoiceTextMatch.isEagerContinuation(partial: "open safari", final: "Close the window."))
        XCTAssertFalse(VoiceTextMatch.isEagerContinuation(partial: "", final: "open notes"))
        XCTAssertFalse(VoiceTextMatch.isEagerContinuation(partial: "open notes", final: "   "))
        XCTAssertEqual(VoiceTextMatch.canonical("  Open   the Settings-App, please! "), "open settings app")
    }

    // MARK: - Safety

    func testSafetyPolicyFlagsDisruptiveShortcuts() {
        let policy = SafetyPolicy()
        func key(_ key: String, _ modifiers: [String]) -> ToolCall {
            let args: JSONValue = ["key": .string(key), "modifiers": .array(modifiers.map { .string($0) })]
            return ToolCall(id: "c", name: AgentToolName.pressKey, arguments: args.jsonString())
        }
        XCTAssertEqual(policy.assess(key("q", ["cmd"])), .requireConfirmation(summary: "Quit the active app with ⌘Q", reason: "Could discard unsaved work"))
        XCTAssertEqual(policy.assess(key("escape", ["command", "option"])), .requireConfirmation(summary: "Open Force Quit", reason: "System-level shortcut (⌘⌥Esc)"))
        XCTAssertEqual(policy.assess(key("delete", ["cmd", "shift"])), .requireConfirmation(summary: "Empty the Trash", reason: "Irreversible deletion shortcut"))
        XCTAssertEqual(policy.assess(key("backspace", ["cmd", "alt"])), .requireConfirmation(summary: "Force Delete with ⌘⌥⌫", reason: "Irreversible deletion shortcut"))
        XCTAssertEqual(policy.assess(key("a", ["cmd"])), .allow)
        XCTAssertEqual(policy.assess(key("escape", [])), .allow)
        XCTAssertEqual(policy.assess(ToolCall(id: "c", name: AgentToolName.click, arguments: #"{"x":1,"y":2}"#)), .allow)
        XCTAssertEqual(SafetyPolicy(confirmDisruptiveShortcuts: false).assess(key("q", ["cmd"])), .allow)
    }

    // MARK: - Camera intent

    func testCameraIntentRecognizesExplicitRequests() {
        let positive = [
            "Take a photo and tell me what you see.",
            "Can you take a picture with the webcam?",
            "Use the camera to look at this plant and tell me if it needs water.",
            "Snap a photo, please.",
            "What's in front of me right now?",
            "What do you see in front of you?",
            "Can you see me?",
            "Take a selfie.",
            "Read this receipt using the webcam.",
            "Show me what's around me.",
            "Could you take a photo and save it to my Pictures folder?",
        ]
        for phrase in positive {
            XCTAssertTrue(CameraIntent.requestsPhoto(phrase), "Expected camera request: \(phrase)")
        }
    }

    func testCameraIntentRejectsScreenshotsAppsAndUnrelatedRequests() {
        let negative = [
            "Take a screenshot of the window.",
            "Take a screenshot and save it to my desktop.",
            "Take a photo of the screen.",
            "Take a photo of the screenshot.",
            "Open the Photos app and find my vacation picture.",
            "Edit this photo to make it brighter.",
            "What's on my screen?",
            "Look at the photo library in Finder.",
            "Click the camera icon in the toolbar.",
            "Can you see the Save button?",
            "Tell me what's in the photo album.",
            "Search for camera reviews.",
            "",
        ]
        for phrase in negative {
            XCTAssertFalse(CameraIntent.requestsPhoto(phrase), "Should not open the camera for: \(phrase)")
        }
    }

    func testCameraSaveIntentRequiresExplicitSaveRequest() {
        XCTAssertTrue(CameraIntent.requestsSave("Take a photo and save it to my Pictures folder."))
        XCTAssertTrue(CameraIntent.requestsSave("Snap a picture and keep the photo."))
        XCTAssertFalse(CameraIntent.requestsSave("Take a photo and tell me what this is."))
        XCTAssertTrue(CameraIntent.shouldSavePhoto(modelRequestedSave: true, instruction: "Take a photo and save it."))
        XCTAssertFalse(CameraIntent.shouldSavePhoto(modelRequestedSave: true, instruction: "Take a photo and describe it."))
        XCTAssertFalse(CameraIntent.shouldSavePhoto(modelRequestedSave: false, instruction: "Take a photo and save it."))
    }

    // MARK: - Context window

    private func makeStep(index: Int, image: ImageAttachment? = nil) -> [ChatMessage] {
        var messages: [ChatMessage] = [
            .assistant(text: "step \(index)", toolCalls: [ToolCall(id: "call_\(index)", name: "click", arguments: "{\"x\":\(index),\"y\":1}")]),
            .tool(callID: "call_\(index)", name: "click", output: "ok \(index)"),
        ]
        if let image {
            messages.append(.user("Screenshot after actions \(index)", images: [image]))
        }
        return messages
    }

    func testContextWindowGroupsToolCallWithResultsAndContext() {
        let messages: [ChatMessage] = [
            .system("sys"),
            .user("Task", images: [sampleImage(colorByte: 0)]),
            .assistant(text: "", toolCalls: [ToolCall(id: "call_1", name: "click", arguments: "{}")]),
            .tool(callID: "call_1", name: "click", output: "ok"),
            .user("Screenshot after actions", images: [sampleImage(colorByte: 1)]),
            .assistant(text: "Done", toolCalls: []),
        ]
        let units = ContextWindow.units(from: messages.filter { $0.role != .system })
        XCTAssertEqual(units.count, 3)
        XCTAssertEqual(units[0].map(\.role), [.user])
        XCTAssertEqual(units[1].map(\.role), [.assistant, .tool, .user])
        XCTAssertEqual(units[2].map(\.role), [.assistant])
    }

    func testContextWindowKeepsInitialTaskAndNewestScreenshotsWithinBudget() {
        let system = ChatMessage.system("stable system prompt")
        var history: [ChatMessage] = [system, .user("Do the thing", images: [sampleImage(colorByte: 10)])]
        // Six steps, each with a new color byte. Step 6's assistant call has no following context yet.
        for step in 1...5 {
            history.append(contentsOf: makeStep(index: step, image: sampleImage(colorByte: UInt8(step))))
        }
        history.append(contentsOf: [
            .assistant(text: "", toolCalls: [ToolCall(id: "call_6", name: "click", arguments: "{}")]),
            .tool(callID: "call_6", name: "click", output: "ok 6"),
            .user("Screenshot after actions 6", images: [sampleImage(colorByte: 6)]),
        ])

        let pruned = ContextWindow.trim(history, configuration: .init(maxUnits: 3, maxImages: 2, maxCharacters: 140_000))
        XCTAssertEqual(pruned.first?.role, .system)
        XCTAssertEqual(pruned.first?.text, "stable system prompt")
        // The initial task survives even though its screenshot is older than the two newest ones; the omitted
        // image is replaced by a placeholder in place.
        XCTAssertEqual(pruned[1].text, "Do the thing\n[Earlier screenshot omitted]")
        // Initial task is kept, plus the two most recent units: step 5 and step 6. Steps 1-4 are dropped.
        let allText = pruned.map(\.text).joined(separator: "\n")
        XCTAssertTrue(allText.contains("step 5"))
        XCTAssertTrue(allText.contains("Screenshot after actions 6"))
        XCTAssertFalse(allText.contains("step 1\n"))
        XCTAssertFalse(allText.contains("step 2"))
        // Only the two newest images survive; earlier ones become placeholders.
        let keptBytes = pruned.flatMap(\.images).compactMap { $0.data.count > 3 ? $0.data[2] : nil }
        XCTAssertEqual(Set(keptBytes), Set([5, 6]))
        XCTAssertEqual(pruned.flatMap(\.images).count, 2)
        XCTAssertTrue(allText.contains("[Earlier screenshot omitted]"))

        // Structural integrity: every tool message is preceded (within its unit) by the assistant call it answers.
        var pendingCallIDs = Set<String>()
        for message in pruned where message.role != .system {
            if message.role == .assistant {
                pendingCallIDs = Set(message.toolCalls.map(\.id))
            } else if message.role == .tool {
                let id = message.toolCallID ?? ""
                XCTAssertTrue(pendingCallIDs.contains(id), "Tool result \(id) was orphaned")
            } else if message.role == .user {
                // A user context message may follow tool results; the pending calls stay valid until the next assistant call.
                XCTAssertTrue(true)
            }
        }
        // No tool result exists without its assistant call in the trimmed output.
        XCTAssertEqual(pruned.filter { $0.role == .assistant && !$0.toolCalls.isEmpty }.count, 2)
        XCTAssertEqual(pruned.filter { $0.role == .tool }.count, 2)
    }

    func testContextWindowBudgetDropsOldestUnitsButAlwaysKeepsLatest() {
        var history: [ChatMessage] = [.system("s"), .user("start")]
        for step in 1...4 {
            history.append(contentsOf: makeStep(index: step, image: nil))
            history.append(.assistant(text: "reply \(step) " + String(repeating: "x", count: 400), toolCalls: []))
        }
        let pruned = ContextWindow.trim(history, configuration: .init(maxUnits: 10, maxImages: 3, maxCharacters: 1200))
        XCTAssertEqual(pruned.first?.role, .system)
        let text = pruned.filter { $0.role != .system }.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.hasPrefix("start"))
        XCTAssertTrue(text.contains("reply 4"))
        XCTAssertFalse(text.contains("reply 1"), "Oldest units should be dropped once the character budget is exceeded")
    }

    // MARK: - Streaming accumulator

    func testStreamAccumulatorKeepsFirstToolNameAndSortsByIndex() {
        var accumulator = StreamAccumulator()
        accumulator.apply(.textDelta("Hi "))
        accumulator.apply(.textDelta("there"))
        accumulator.apply(.toolCallDelta(ToolCallDelta(index: 1, id: "call_b", name: "type_text", argumentsDelta: #"{"text":"#)))
        accumulator.apply(.toolCallDelta(ToolCallDelta(index: 0, id: "call_a", name: "click", argumentsDelta: "{\"x\":1")))
        accumulator.apply(.toolCallDelta(ToolCallDelta(index: 1, name: "ignored_second_name", argumentsDelta: #""hi"}"#)))
        accumulator.apply(.toolCallDelta(ToolCallDelta(index: 0, argumentsDelta: ",\"y\":2}")))
        accumulator.apply(.usage(TokenUsage(inputTokens: 10, outputTokens: 5)))
        accumulator.apply(.usage(TokenUsage(inputTokens: 10, outputTokens: 5)))
        accumulator.apply(.finished(finishReason: "tool_calls"))
        accumulator.apply(.finished(finishReason: nil))
        XCTAssertEqual(accumulator.text, "Hi there")
        XCTAssertEqual(accumulator.toolCalls, [
            ToolCall(id: "call_a", name: "click", arguments: #"{"x":1,"y":2}"#),
            ToolCall(id: "call_b", name: "type_text", arguments: #"{"text":"hi"}"#),
        ])
        XCTAssertEqual(accumulator.finishReason, "tool_calls")
        XCTAssertEqual(accumulator.usage, TokenUsage(inputTokens: 20, outputTokens: 10))
        XCTAssertEqual(accumulator.assistantMessage.text, "Hi there")
    }

    func testJSONValueRoundTripAndHelpers() throws {
        let value = try JSONValue.parse(#"{"a":1,"b":true,"c":[1.5,"x",null],"d":{"e":"f"}}"#)
        XCTAssertEqual(value["a"]?.intValue, 1)
        XCTAssertEqual(value["b"]?.boolValue, true)
        XCTAssertEqual(value["c"]?[1]?.stringValue, "x")
        XCTAssertTrue(value["c"]?[2]?.isNull ?? false)
        XCTAssertEqual(value["d"]?["e"]?.stringValue, "f")
        XCTAssertEqual(value.merging(["z": .string("new")])["z"]?.stringValue, "new")
        XCTAssertEqual(value.merging(["z": .string("new")])["a"]?.intValue, 1)
        let encoded = value.jsonString()
        let decoded = try JSONValue.parse(encoded)
        XCTAssertEqual(decoded, value)
        XCTAssertEqual(JSONSchema.object(properties: ["x": JSONSchema.integer(minimum: 0)], required: ["x"])["required"]?[0]?.stringValue, "x")
    }
}
