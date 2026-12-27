import Foundation
import GlidepathCore

/// Speech session for HTTP batch providers (Groq Whisper, custom OpenAI-compatible `/audio/transcriptions`).
/// Audio is buffered while the user speaks; each VAD-delimited turn is uploaded as WAV and answered with `.final`.
final class BatchSTTSession: STTSession, @unchecked Sendable {
    let events: AsyncThrowingStream<STTEvent, Error>

    private let config: STTConfig
    private let apiKey: String?
    private let sampleRate: Int
    private let service = BatchTranscriptionService()
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<STTEvent, Error>.Continuation
    private var buffer = Data()
    private var connected = false
    private var closed = false
    private var finished = false

    /// Cap buffered audio at two minutes so a stuck turn cannot grow without bound.
    private static let maxBufferedBytes = 16000 * 2 * 120
    /// Ignore fragments shorter than ~0.15 s of 16 kHz PCM16.
    private static let minimumCommitBytes = 4800

    init(config: STTConfig, apiKey: String?) throws {
        let preset = config.preset
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if preset.requiresAPIKey && key.isEmpty {
            throw STTError.missingAPIKey(preset.name)
        }
        let base = config.effectiveBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, let url = URL(string: base), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw STTError.invalidEndpoint(config.effectiveBaseURL)
        }
        self.config = config
        self.apiKey = key.isEmpty ? nil : key
        self.sampleRate = STTPresetCatalog.preset(for: config.providerID).sampleRate
        var captured: AsyncThrowingStream<STTEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    func connect() async throws {
        try lock.withLock {
            if closed { throw STTError.closed }
            connected = true
        }
        yield(.ready)
    }

    func sendAudio(_ pcm16: Data) async throws {
        try lock.withLock {
            if closed || finished { throw STTError.closed }
            guard connected else { throw STTError.notConnected }
            if buffer.count < Self.maxBufferedBytes {
                buffer.append(pcm16)
            }
        }
    }

    func commit() async throws {
        let (pcm, unusable): (Data, Bool) = lock.withLock {
            let pcm = buffer
            buffer.removeAll(keepingCapacity: true)
            let unusable = !connected || closed || finished
            return (pcm, unusable)
        }
        guard !unusable, pcm.count >= Self.minimumCommitBytes else { return }

        let config = self.config
        let apiKey = self.apiKey
        let sampleRate = self.sampleRate
        let service = self.service
        yield(.notice("Transcribing…"))
        Task { [weak self] in
            do {
                let text = try await service.transcribe(pcm16: pcm, sampleRate: sampleRate, config: config, apiKey: apiKey)
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    self?.yield(.final(cleaned))
                }
            } catch is CancellationError {
                // Session closed while the upload was in flight.
            } catch {
                self?.finish(throwing: error)
            }
        }
    }

    func close() async {
        lock.withLock {
            closed = true
            buffer.removeAll()
        }
        finish(throwing: nil)
    }

    private func yield(_ event: STTEvent) {
        lock.lock()
        let allowed = !finished && !closed
        let continuation = self.continuation
        lock.unlock()
        guard allowed else { return }
        continuation.yield(event)
    }

    private func finish(throwing error: Error?) {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        lock.unlock()
        if let error {
            continuation.finish(throwing: error)
        } else {
            continuation.finish()
        }
    }
}
