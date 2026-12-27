@preconcurrency import AVFoundation
import Foundation
import GlidepathCore
import Speech

enum AppleSpeechError: LocalizedError {
    case unavailable
    case unsupportedLocale(String)
    case missingAudioFormat
    case converterUnavailable
    case notConnected

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "On-device Apple Speech recognition is not available on this Mac. Choose a cloud speech provider in Settings → Speech."
        case .unsupportedLocale(let locale):
            return "Apple's on-device speech model does not support the language \"\(locale)\". Try \"en-US\" or pick a cloud speech provider."
        case .missingAudioFormat:
            return "Could not determine an audio format for on-device speech recognition."
        case .converterUnavailable:
            return "Could not convert microphone audio for on-device speech recognition."
        case .notConnected:
            return "The on-device speech session is not connected."
        }
    }
}

/// Free, private, on-device streaming speech recognition using macOS 26's SpeechAnalyzer + SpeechTranscriber.
/// Speech-to-text only: it never produces synthesized audio.
final class AppleSpeechSession: STTSession, @unchecked Sendable {
    let events: AsyncThrowingStream<STTEvent, Error>

    private let localeIdentifier: String
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<STTEvent, Error>.Continuation
    private var inputContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var analyzer: SpeechAnalyzer?
    private var resultTask: Task<Void, Never>?
    private var converter: AVAudioConverter?
    private var converterLock = NSLock()
    private var finished = false
    private var closed = false
    private var connected = false

    init(localeIdentifier: String) {
        self.localeIdentifier = localeIdentifier
        var captured: AsyncThrowingStream<STTEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { continuation in
            captured = continuation
        }
        self.continuation = captured
    }

    func connect() async throws {
        guard SpeechTranscriber.isAvailable else {
            throw AppleSpeechError.unavailable
        }
        let trimmed = localeIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let requested: Locale
        if trimmed.isEmpty || trimmed.lowercased() == "auto" {
            requested = Locale.current
        } else {
            requested = Locale(identifier: trimmed)
        }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) else {
            throw AppleSpeechError.unsupportedLocale(trimmed)
        }

        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: [.audioTimeRange]
        )

        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            yield(.notice("Downloading the on-device speech model for \(locale.identifier)…"))
            try await request.downloadAndInstall()
        }

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.missingAudioFormat
        }
        guard let sourceFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16000,
            channels: 1,
            interleaved: true
        ), let converter = AVAudioConverter(from: sourceFormat, to: analyzerFormat) else {
            throw AppleSpeechError.converterUnavailable
        }

        let (stream, inputContinuation) = AsyncStream<AnalyzerInput>.makeStream()
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        // Consume results before starting analysis so no early volatile results are missed.
        let consumer = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    guard let self else { break }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if result.isFinal {
                        self.yield(.final(text))
                    } else if !text.isEmpty {
                        self.yield(.partial(text))
                    }
                }
                self?.finish(throwing: nil)
            } catch is CancellationError {
                self?.finish(throwing: nil)
            } catch {
                self?.finish(throwing: error)
            }
        }

        try await analyzer.start(inputSequence: stream)

        let wasClosed: Bool = lock.withLock {
            let wasClosed = closed
            if !wasClosed {
                self.analyzer = analyzer
                self.inputContinuation = inputContinuation
                self.converter = converter
                self.resultTask = consumer
                connected = true
            }
            return wasClosed
        }

        if wasClosed {
            inputContinuation.finish()
            consumer.cancel()
            await analyzer.cancelAndFinishNow()
            throw AppleSpeechError.notConnected
        }
        yield(.ready)
    }

    func sendAudio(_ pcm16: Data) async throws {
        let state: (connected: Bool, finished: Bool, closed: Bool, converter: AVAudioConverter?, input: AsyncStream<AnalyzerInput>.Continuation?) = lock.withLock {
            (connected, finished, closed, converter, inputContinuation)
        }
        let isConnected = state.connected && !state.finished && !state.closed
        guard isConnected, let converter = state.converter, let inputContinuation = state.input else {
            throw AppleSpeechError.notConnected
        }
        guard !pcm16.isEmpty else { return }
        guard let sourceFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16000,
            channels: 1,
            interleaved: true
        ) else { return }
        let frameCount = pcm16.count / MemoryLayout<Int16>.size
        guard frameCount > 0,
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: AVAudioFrameCount(frameCount)),
              let destinationChannel = inputBuffer.int16ChannelData?[0] else { return }
        inputBuffer.frameLength = AVAudioFrameCount(frameCount)
        pcm16.withUnsafeBytes { raw in
            if let base = raw.bindMemory(to: Int16.self).baseAddress {
                destinationChannel.update(from: base, count: frameCount)
            }
        }

        let outputFormat = converter.outputFormat
        let ratio = outputFormat.sampleRate / sourceFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(frameCount) * ratio) + 128
        guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }

        let (status, conversionError): (AVAudioConverterOutputStatus, NSError?) = converterLock.withLock {
            var fed = false
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, outStatus in
                if fed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                fed = true
                outStatus.pointee = .haveData
                return inputBuffer
            }
            return (status, conversionError)
        }

        guard conversionError == nil, status != .error, outputBuffer.frameLength > 0 else { return }
        inputContinuation.yield(AnalyzerInput(buffer: outputBuffer))
    }

    func commit() async throws {
        // SpeechTranscriber finalizes phrases on its own; local VAD in VoiceController decides when a turn ends.
    }

    func close() async {
        let (alreadyClosed, analyzer, inputContinuation, consumer): (Bool, SpeechAnalyzer?, AsyncStream<AnalyzerInput>.Continuation?, Task<Void, Never>?) = lock.withLock {
            if closed {
                return (true, nil, nil, nil)
            }
            closed = true
            defer {
                self.analyzer = nil
                self.inputContinuation = nil
                self.resultTask = nil
                connected = false
            }
            return (false, analyzer, inputContinuation, resultTask)
        }
        guard !alreadyClosed else { return }

        inputContinuation?.finish()
        if let analyzer {
            // Flush pending audio so the last words are finalized before the result stream ends.
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                await analyzer.cancelAndFinishNow()
            }
        }
        consumer?.cancel()
        finish(throwing: nil)
    }

    // MARK: - Stream helpers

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
