import Foundation

public struct TurnDetectorConfig: Equatable, Sendable {
    public var eagerStartEnabled: Bool
    public var eagerStableMs: Int
    public var localEndpointing: Bool
    public var vadSilenceMs: Int
    public var minimumEagerCharacters: Int
    public var minimumEagerWords: Int

    public init(
        eagerStartEnabled: Bool = true,
        eagerStableMs: Int = 450,
        localEndpointing: Bool = false,
        vadSilenceMs: Int = 650,
        minimumEagerCharacters: Int = 7,
        minimumEagerWords: Int = 2
    ) {
        self.eagerStartEnabled = eagerStartEnabled
        self.eagerStableMs = max(100, eagerStableMs)
        self.localEndpointing = localEndpointing
        self.vadSilenceMs = max(150, vadSilenceMs)
        self.minimumEagerCharacters = minimumEagerCharacters
        self.minimumEagerWords = minimumEagerWords
    }

    public init(stt: STTConfig) {
        let preset = STTPresetCatalog.preset(for: stt.providerID)
        self.init(
            eagerStartEnabled: stt.eagerStart,
            eagerStableMs: stt.eagerStableMs,
            localEndpointing: preset.usesLocalEndpointing,
            vadSilenceMs: stt.vadSilenceMs
        )
    }
}

public enum TurnDetectorOutput: Equatable, Sendable {
    /// New transcript text to display. Replaces the current partial turn, not append.
    case display(String)
    /// Start working speculatively on the transcript while the user may still be speaking.
    case eagerStart(String)
    /// The turn is complete; send this instruction to the agent.
    case commit(String, reason: TurnCommitReason)
}

public enum TurnCommitReason: String, Equatable, Sendable {
    case providerFinal
    case localSilence
}

/// Turns partial/final transcript updates and audio activity into eager-start and commit decisions.
///
/// Providers with server-side endpointing (Deepgram Flux, AssemblyAI, ElevenLabs VAD) commit when they send a final
/// transcript. Providers without it (OpenAI realtime, Apple Speech, chunked Whisper/HTTP) commit after a VAD silence.
public struct TurnDetector: Sendable {
    public let config: TurnDetectorConfig
    private var currentText: String = ""
    private var lastPartialChangeAt: Date?
    private var lastSpeechActivityAt: Date?
    private var eagerStartedText: String?
    private var committedText: String?
    private var committedAt: Date?
    private var isCommitted: Bool = false
    /// Local VAD has heard speech strictly after the last commit, so a following transcript is a new turn
    /// even when it repeats the previous instruction word for word.
    private var speechAfterCommit: Bool = false

    public init(config: TurnDetectorConfig) {
        self.config = config
    }

    public var displayText: String { currentText }
    public var hasPendingTurn: Bool { !currentText.isEmpty && !isCommitted }

    public mutating func reset() {
        currentText = ""
        lastPartialChangeAt = nil
        lastSpeechActivityAt = nil
        eagerStartedText = nil
        committedText = nil
        committedAt = nil
        isCommitted = false
        speechAfterCommit = false
    }

    private func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Lowercased, punctuation-free words used to compare stale partials/finals with a committed transcript.
    private func canonical(_ text: String) -> String {
        let scalars = normalize(text).lowercased().unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return " "
        }
        return String(scalars).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private func isEagerEligible(_ text: String) -> Bool {
        let normalized = normalize(text)
        guard normalized.count >= config.minimumEagerCharacters else { return false }
        let words = normalized.split(separator: " ")
        guard words.count >= config.minimumEagerWords else { return false }
        // Do not eagerly start on a bare filler/fragment ending with a conjunction or article.
        let trailing = normalized.lowercased().split(separator: " ").last.map(String.init) ?? ""
        let weakTrailing: Set<String> = ["a", "an", "the", "and", "or", "but", "to", "of", "in", "on", "with", "for", "at", "my", "your", "please"]
        if weakTrailing.contains(trailing) { return false }
        return true
    }

    private mutating func commit(_ text: String, reason: TurnCommitReason, at now: Date) -> [TurnDetectorOutput] {
        let cleaned = normalize(text)
        guard !cleaned.isEmpty else { return [] }
        currentText = cleaned
        eagerStartedText = nil
        isCommitted = true
        committedText = cleaned
        committedAt = now
        lastPartialChangeAt = nil
        speechAfterCommit = false
        return [.commit(cleaned, reason: reason)]
    }

    /// A newer partial transcript for the current utterance. Many providers replace (not append) the partial.
    public mutating func ingestPartial(_ rawText: String, at now: Date = Date()) -> [TurnDetectorOutput] {
        let text = normalize(rawText)
        guard !text.isEmpty else { return [] }

        // Ignore a duplicate/stale partial for an utterance we already committed.
        if isCommitted {
            let candidate = canonical(text)
            let committed = canonical(committedText ?? "")
            let elapsed = committedAt.map { now.timeIntervalSince($0) } ?? .infinity
            if candidate == committed {
                // The exact same partial normally is stale/duplicate. Once the user has clearly started
                // another spoken utterance, let the repeated words begin a fresh turn instead of dropping
                // a repeated command forever in a persistent session.
                if !(speechAfterCommit && elapsed >= 1.0) { return [] }
            } else if elapsed < 1.5 && (candidate.hasPrefix(committed) || committed.hasPrefix(candidate)) {
                // A final transcript can show up once more with punctuation/capitalization changes, or a stale
                // partial can extend the already-finalized text ("click save" -> "click save and close").
                return []
            }
            // Start of a fresh turn.
            currentText = ""
            committedText = nil
            committedAt = nil
            isCommitted = false
            speechAfterCommit = false
            // Do not let the previous turn's last speech timestamp commit this new turn immediately.
            lastSpeechActivityAt = nil
        }

        if text == currentText {
            // No textual change; nothing to display. Eager timing is evaluated in tick().
            return []
        }
        currentText = text
        lastPartialChangeAt = now
        eagerStartedText = nil
        return [.display(text)]
    }

    /// Provider finalized a turn.
    public mutating func ingestFinal(_ rawText: String, at now: Date = Date()) -> [TurnDetectorOutput] {
        let text = normalize(rawText)
        guard !text.isEmpty else { return [] }
        if isCommitted {
            let elapsed = committedAt.map { now.timeIntervalSince($0) } ?? .infinity
            // With local endpointing, provider finals only refine turns local VAD already committed. Until
            // local VAD hears new speech, a final is stale even if its wording differs from the partial.
            if config.localEndpointing && !speechAfterCommit && elapsed < 6.0 {
                return []
            }
            let committed = committedText ?? ""
            let already = committedText.map { canonical($0) == canonical(text) } ?? false
            if already {
                // A duplicate final for the committed turn, unless the user has started a new spoken
                // utterance since the commit (a repeated command in continuous voice). Even without local
                // speech detection, allow a repeat after the late-refinement window instead of dropping it
                // for the lifetime of the session.
                if speechAfterCommit && elapsed >= 1.0 {
                    return commit(text, reason: .providerFinal, at: now)
                }
                if elapsed < 6.0 {
                    return []
                }
            } else if isLocalPrefixOrExtension(text, of: committed) {
                // A provider final refining the turn we just committed (locally or in a duplicate event).
                // Ignore it briefly; with no new local speech since the commit, ignore it for longer.
                if elapsed < 1.0 { return [] }
                if !speechAfterCommit && elapsed < 6.0 { return [] }
            }
        }
        // Provider finals are authoritative; a stale final for unrelated text is still a new provider turn.
        return commit(text, reason: .providerFinal, at: now)
    }

    private func isLocalPrefixOrExtension(_ text: String, of committed: String) -> Bool {
        let a = canonical(text)
        let b = canonical(committed)
        return !a.isEmpty && !b.isEmpty && (a.hasPrefix(b) || b.hasPrefix(a))
    }

    /// Local VAD reports that speech is currently present.
    public mutating func noteSpeechActivity(at now: Date = Date()) {
        lastSpeechActivityAt = now
        if isCommitted, let committedAt, now > committedAt {
            speechAfterCommit = true
        }
    }

    /// Local VAD reports the user went quiet (informational only).
    public mutating func noteSilence(at now: Date = Date()) {
        _ = now
    }

    /// Call periodically (e.g. every 25 ms) while listening. Emits eager starts and local-silence commits.
    public mutating func tick(at now: Date = Date()) -> [TurnDetectorOutput] {
        var outputs: [TurnDetectorOutput] = []
        guard !currentText.isEmpty else { return outputs }

        if config.eagerStartEnabled,
           !isCommitted,
           let lastPartialChangeAt,
           eagerStartedText != currentText,
           now.timeIntervalSince(lastPartialChangeAt) * 1000 >= Double(config.eagerStableMs),
           isEagerEligible(currentText) {
            eagerStartedText = currentText
            outputs.append(.eagerStart(currentText))
        }

        if config.localEndpointing,
           !isCommitted,
           let silenceStart = lastSpeechActivityAt ?? lastPartialChangeAt,
           now.timeIntervalSince(silenceStart) * 1000 >= Double(config.vadSilenceMs) {
            outputs.append(contentsOf: commit(currentText, reason: .localSilence, at: now))
        }
        return outputs
    }
}
