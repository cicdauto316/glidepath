import Combine
import Foundation
import GlidepathCore

enum VoiceControllerError: LocalizedError {
    case microphoneDenied
    case microphoneUnavailable
    case streamEnded

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return "Microphone access is denied. Enable Glidepath in System Settings → Privacy & Security → Microphone, or switch to typing with ⌘D."
        case .microphoneUnavailable:
            return "No working microphone input was found."
        case .streamEnded:
            return "The speech service closed the connection. Try listening again."
        }
    }
}

/// Classifies why a listening session failed so continuous voice can auto-retry transient local capture
/// failures without retrying misconfigured providers or denied permissions.
enum VoiceFailureKind: Equatable, Sendable {
    case microphonePermission
    case audioCapture
    case provider
    case other
}

/// High-frequency microphone meter kept separate from `VoiceController` so 25 Hz level updates only
/// invalidate the small level-bars view, never the whole pill and reply hierarchy.
@MainActor
final class VoiceLevelModel: ObservableObject {
    private(set) var envelope: Double = 0
    @Published private(set) var level: Double = 0
    @Published private(set) var isSpeechActive = false

    func setLevel(_ newValue: Double) {
        let clamped = min(1, max(0, newValue))
        envelope = clamped
        let quantized = clamped < 0.02 ? 0 : (clamped * 50).rounded() / 50
        if quantized != level { level = quantized }
    }

    func setSpeechActive(_ newValue: Bool) {
        if isSpeechActive != newValue { isSpeechActive = newValue }
    }

    func reset() {
        envelope = 0
        if level != 0 { level = 0 }
        if isSpeechActive { isSpeechActive = false }
    }
}

/// Drives one listening session: captures the microphone, streams audio to the selected STT provider (or Apple's
/// on-device SpeechAnalyzer), runs local voice-activity detection, and uses GlidepathCore's TurnDetector to decide
/// when an utterance is committed. Input only — no text-to-speech is ever used.
@MainActor
final class VoiceController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case starting
        case listening
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var displayText: String = ""
    @Published private(set) var noticeText: String?
    @Published private(set) var providerName: String = ""
    @Published private(set) var providerModel: String = ""
    let meter = VoiceLevelModel()

    var onCommit: ((String) -> Void)?
    var onEagerStart: ((String) -> Void)?
    var onFailure: ((String, VoiceFailureKind) -> Void)?
    /// Called after the provider closed an active session cleanly (not after our own stop/failure).
    var onDisconnect: (() -> Void)?
    /// Called once the provider acknowledged the session AND local capture is listening.
    var onReady: (() -> Void)?

    private let capture = AudioCaptureEngine()
    private var session: (any STTSession)?
    private var detector: TurnDetector?
    private var eventTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?
    private var sendChain: Task<Void, Never>?
    private var generation = 0
    private var audioGate = SpeechAudioGate()
    private var providerReady = false

    /// Brief in-session retries absorb transient Core Audio start failures (for example wired-memory mlock
    /// pressure) before the app-level reconnect backoff takes over.
    private static let captureRetryDelays: [UInt64] = [400_000_000, 800_000_000, 1_600_000_000]

    private var noiseFloor: Double = 0.0035
    private var lastSpeechAt: Date?
    private var isBatch = false
    private var hasSpeechInBuffer = false
    private var speechChunkCount = 0
    private var vadSilenceMs = 650

    var isListening: Bool { phase == .listening || phase == .starting }

    // MARK: - Lifecycle

    func start(config: STTConfig, apiKey: String?) async {
        stop()
        generation += 1
        let token = generation
        phase = .starting
        displayText = ""
        noticeText = nil
        meter.reset()
        hasSpeechInBuffer = false
        speechChunkCount = 0
        noiseFloor = 0.0035
        lastSpeechAt = nil
        providerReady = false

        let preset = config.preset
        providerName = preset.name
        providerModel = config.effectiveModel
        isBatch = preset.kind == .groq || preset.kind == .customOpenAICompatible
        vadSilenceMs = max(150, config.vadSilenceMs)

        if Task.isCancelled {
            stop()
            return
        }
        let granted = await PermissionService.requestMicrophone()
        guard token == generation else { return }
        if Task.isCancelled {
            stop()
            return
        }
        guard granted else {
            fail(VoiceControllerError.microphoneDenied, kind: .microphonePermission)
            return
        }

        let newSession: any STTSession
        do {
            switch preset.kind {
            case .appleOnDevice:
                newSession = AppleSpeechSession(localeIdentifier: config.language)
            case .groq, .customOpenAICompatible:
                newSession = try BatchSTTSession(config: config, apiKey: apiKey)
            default:
                newSession = try STTSessionFactory.makeStreamingSession(config: config, apiKey: apiKey)
            }
        } catch {
            if token == generation { fail(error) }
            return
        }
        guard token == generation else {
            await newSession.close()
            return
        }

        var detectorConfig = TurnDetectorConfig(stt: config)
        // Batch providers have no partial transcripts, so local VAD triggers the upload instead of TurnDetector.
        detectorConfig.localEndpointing = preset.usesLocalEndpointing && !isBatch
        session = newSession
        detector = TurnDetector(config: detectorConfig)

        eventTask = Task { [weak self] in
            do {
                for try await event in newSession.events {
                    if Task.isCancelled { return }
                    guard let self, token == self.generation else { return }
                    self.handle(event: event)
                }
                guard let self, token == self.generation, !Task.isCancelled else { return }
                self.handleCleanStreamEnd(token: token)
            } catch {
                guard let self, token == self.generation, !Task.isCancelled else { return }
                if error is CancellationError { return }
                self.fail(error)
            }
        }

        do {
            try await newSession.connect()
        } catch {
            if Task.isCancelled || error is CancellationError {
                if token == generation { stop() } else { await newSession.close() }
            } else if token == generation {
                fail(error)
            } else {
                await newSession.close()
            }
            return
        }
        guard token == generation else {
            await newSession.close()
            return
        }
        if Task.isCancelled {
            await newSession.close()
            stop()
            return
        }

        let sampleRate = preset.kind == .appleOnDevice ? 16000 : preset.sampleRate
        audioGate = SpeechAudioGate(sampleRate: sampleRate)
        do {
            try await startCapture(sampleRate: sampleRate, token: token)
        } catch is CancellationError {
            if token == generation { stop() } else { await newSession.close() }
            return
        } catch {
            if token == generation {
                fail(error, kind: .audioCapture)
            } else {
                await newSession.close()
            }
            return
        }
        guard token == generation else {
            await newSession.close()
            return
        }
        if Task.isCancelled {
            await newSession.close()
            stop()
            return
        }

        phase = .listening
        if providerReady {
            providerReady = false
            onReady?()
        }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000)
                if Task.isCancelled { return }
                guard let self, token == self.generation else { return }
                self.tick(token: token)
            }
        }
    }

    /// Stops listening and clears any error state.
    func stop() {
        teardown()
        phase = .idle
        displayText = ""
        noticeText = nil
        meter.reset()
    }

    private func fail(_ error: Error, kind: VoiceFailureKind? = nil) {
        let description: String
        if let localized = error as? LocalizedError, let message = localized.errorDescription, !message.isEmpty {
            description = message
        } else {
            let message = error.localizedDescription
            description = message.isEmpty ? "Speech recognition failed." : message
        }
        let failureKind = kind ?? Self.failureKind(for: error)
        teardown()
        displayText = ""
        noticeText = nil
        phase = .failed(description)
        onFailure?(description, failureKind)
    }

    private static func failureKind(for error: Error) -> VoiceFailureKind {
        if error is AudioCaptureError { return .audioCapture }
        if let voiceError = error as? VoiceControllerError {
            switch voiceError {
            case .microphoneDenied: return .microphonePermission
            case .microphoneUnavailable: return .audioCapture
            case .streamEnded: return .provider
            }
        }
        return .provider
    }

    private func teardown() {
        generation += 1
        eventTask?.cancel()
        tickTask?.cancel()
        sendChain?.cancel()
        eventTask = nil
        tickTask = nil
        sendChain = nil
        providerReady = false
        capture.stop()
        let activeSession = session
        session = nil
        detector = nil
        if let activeSession {
            Task { await activeSession.close() }
        }
        meter.reset()
        hasSpeechInBuffer = false
        speechChunkCount = 0
        audioGate.finishTurn()
    }

    // MARK: - Audio

    /// Starts input-only microphone capture, retrying briefly if Core Audio is transiently unable to start.
    private func startCapture(sampleRate: Int, token: Int) async throws {
        var lastError: Error = VoiceControllerError.microphoneUnavailable
        for attempt in 0...Self.captureRetryDelays.count {
            if attempt > 0 {
                noticeText = "Microphone unavailable — retrying…"
                do {
                    try await Task.sleep(nanoseconds: Self.captureRetryDelays[attempt - 1])
                } catch {
                    throw CancellationError()
                }
                if Task.isCancelled || token != generation {
                    throw CancellationError()
                }
            }
            do {
                try capture.start(sampleRate: sampleRate) { [weak self] data in
                    guard !data.isEmpty else { return }
                    Task { @MainActor [weak self] in
                        guard let self, token == self.generation else { return }
                        self.receiveAudio(data, token: token)
                    }
                }
                noticeText = nil
                return
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func receiveAudio(_ data: Data, token: Int) {
        guard token == generation, let session else { return }
        let now = Date()
        let rms = PCM16Audio.rms(data)
        let threshold = max(0.010, noiseFloor * 2.4)
        let speech = rms > threshold

        if speech {
            detector?.noteSpeechActivity(at: now)
            meter.setSpeechActive(true)
            lastSpeechAt = now
            if isBatch {
                hasSpeechInBuffer = true
                speechChunkCount += 1
            }
        } else {
            noiseFloor = min(0.02, max(0.0008, noiseFloor * 0.985 + rms * 0.015))
            if let lastSpeechAt, now.timeIntervalSince(lastSpeechAt) > 0.45 {
                meter.setSpeechActive(false)
            }
        }

        let targetLevel = min(1.0, rms * 14.0)
        meter.setLevel(max(meter.envelope * 0.5, targetLevel))

        // Only stream audio once speech begins (with a short pre-roll), then keep streaming trailing silence
        // so server-side endpointing hears the pause. Waiting silence never leaves the Mac.
        guard let outbound = audioGate.ingest(data, speech: speech) else { return }
        let previous = sendChain
        sendChain = Task { [weak self] in
            _ = await previous?.value
            guard let self, token == self.generation else { return }
            do {
                try await session.sendAudio(outbound)
            } catch {
                guard token == self.generation, !Task.isCancelled else { return }
                if error is CancellationError { return }
                self.fail(error)
            }
        }
    }

    // MARK: - Transcription events

    private func handle(event: STTEvent) {
        switch event {
        case .ready:
            noticeText = nil
            providerReady = true
            if phase == .listening {
                providerReady = false
                onReady?()
            }

        case .notice(let message):
            noticeText = message

        case .partial(let text):
            noticeText = nil
            guard let outputs = detector?.ingestPartial(text) else { return }
            for output in outputs {
                if case .display(let display) = output {
                    displayText = display
                }
            }

        case .final(let text):
            noticeText = nil
            guard let outputs = detector?.ingestFinal(text) else { return }
            for output in outputs {
                process(output)
            }
        }
    }

    private func tick(token: Int) {
        guard token == generation else { return }
        let now = Date()
        meter.setLevel(meter.envelope * 0.82)

        if let outputs = detector?.tick(at: now) {
            for output in outputs {
                process(output)
                if token != generation { return }
            }
        }

        // Batch providers (Whisper / custom HTTP): upload the buffered utterance once local VAD reports silence.
        if isBatch, hasSpeechInBuffer, speechChunkCount >= 4, let lastSpeechAt,
           now.timeIntervalSince(lastSpeechAt) * 1000 >= Double(vadSilenceMs) {
            hasSpeechInBuffer = false
            speechChunkCount = 0
            commitToProvider(token: token)
        }

        // Local VAD heard a short noise burst that never produced a transcript: stop streaming silence.
        if audioGate.isSending, !(detector?.hasPendingTurn ?? false),
           let lastSpeechAt, now.timeIntervalSince(lastSpeechAt) > 2.5 {
            audioGate.stopSending()
        }
    }

    private func process(_ output: TurnDetectorOutput) {
        switch output {
        case .display(let text):
            displayText = text
        case .eagerStart(let text):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            onEagerStart?(cleaned)
        case .commit(let text, let reason):
            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { return }
            displayText = cleaned
            noticeText = nil
            audioGate.finishTurn()
            hasSpeechInBuffer = false
            speechChunkCount = 0
            if reason == .localSilence {
                // OpenAI Realtime runs with turn_detection disabled, so local VAD must also tell the
                // provider to finalize the buffered utterance. (Apple Speech's commit is a no-op.)
                commitToProvider(token: generation)
            }
            onCommit?(cleaned)
            if phase == .listening || phase == .starting {
                // A persistent continuous session stays open for the next turn.
                displayText = ""
            }
        }
    }

    /// A provider closed the session on its own (for example a Google Live 10-minute cap). Clean up without
    /// treating it as a failure; the app decides whether to surface it or reconnect for continuous voice.
    private func handleCleanStreamEnd(token: Int) {
        guard token == generation else { return }
        teardown()
        phase = .idle
        displayText = ""
        noticeText = nil
        meter.reset()
        onDisconnect?()
    }

    private func commitToProvider(token: Int) {
        guard token == generation, let session else { return }
        let previous = sendChain
        sendChain = Task { [weak self] in
            _ = await previous?.value
            guard let self, token == self.generation else { return }
            do {
                try await session.commit()
            } catch {
                guard token == self.generation, !Task.isCancelled else { return }
                if error is CancellationError { return }
                self.fail(error)
            }
        }
    }
}
