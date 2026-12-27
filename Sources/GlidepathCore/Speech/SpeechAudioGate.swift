import Foundation

/// Gates microphone audio for a speech session so only utterances (plus a short pre-roll and trailing silence)
/// are sent to the provider. The microphone stays armed locally; silence while waiting for the user is kept in a
/// bounded pre-roll buffer and discarded instead of streaming continuously to a cloud API.
public struct SpeechAudioGate: Equatable, Sendable {
    public let prerollMaxBytes: Int
    public private(set) var isSending = false
    private var preroll = Data()

    public init(sampleRate: Int = 16000, prerollMilliseconds: Int = 400) {
        let rate = max(8000, sampleRate)
        let ms = max(0, prerollMilliseconds)
        self.prerollMaxBytes = max(2, rate * 2 * ms / 1000)
    }

    public var bufferedPrerollBytes: Int { preroll.count }

    /// Feeds one PCM16 chunk and returns the bytes that should be sent now, if any.
    /// - While waiting for speech, chunks stay in the bounded pre-roll ring and nothing is sent.
    /// - When speech starts, pre-roll + current chunk are returned together so the first syllable is not clipped.
    /// - Once sending has started, every chunk (including pauses between words) is forwarded so server-side
    ///   end-of-turn detection can hear the silence after the utterance.
    public mutating func ingest(_ chunk: Data, speech: Bool) -> Data? {
        guard !chunk.isEmpty else { return nil }
        if speech {
            if isSending { return chunk }
            isSending = true
            var payload = preroll
            payload.append(chunk)
            preroll.removeAll(keepingCapacity: true)
            return payload
        }
        if isSending { return chunk }
        preroll.append(chunk)
        if preroll.count > prerollMaxBytes {
            preroll.removeFirst(preroll.count - prerollMaxBytes)
        }
        return nil
    }

    /// The current utterance was committed/finalized; stop forwarding until the next speech onset.
    public mutating func finishTurn() {
        isSending = false
        preroll.removeAll(keepingCapacity: true)
    }

    /// Speech started but produced no transcript and went quiet; stop forwarding silence.
    public mutating func stopSending() {
        isSending = false
        preroll.removeAll(keepingCapacity: true)
    }
}
