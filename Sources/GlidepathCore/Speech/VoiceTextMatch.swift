import Foundation

/// Compares a stable partial transcript that triggered an eager start with the provider's final transcript for
/// the same utterance, so a persistent continuous-listening session does not mistake that final for a second
/// instruction (or treat it as an interruption of the task it just started).
public enum VoiceTextMatch {
    /// Only words that never change the action are ignored. Prepositions and particles stay significant:
    /// "turn on" vs "turn off" or "open" vs "close" must not look like the same utterance.
    private static let fillerWords: Set<String> = [
        "a", "an", "the", "please", "uh", "um", "er", "ah",
    ]

    /// Lowercased alphanumeric words with filler words removed (falls back to raw words if all were filler).
    public static func tokens(_ text: String) -> [String] {
        let scalars = text.lowercased().unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return " "
        }
        let words = String(scalars).split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let meaningful = words.filter { !fillerWords.contains($0) }
        return meaningful.isEmpty ? words : meaningful
    }

    public static func canonical(_ text: String) -> String {
        tokens(text).joined(separator: " ")
    }

    /// True when `final` is plausibly the same utterance that already eager-started from `partial`.
    public static func isEagerContinuation(partial: String, final: String) -> Bool {
        let a = tokens(partial)
        let b = tokens(final)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if b.starts(with: a) || a.starts(with: b) { return true }
        // Partials may drop or insert a word in the middle ("click blue save button" -> "click save button")
        // or the final may refine a word. Require strong overlap so a changed verb ("open settings" ->
        // "close settings") is treated as a corrected new instruction, not swallowed as the same turn.
        let setA = Set(a)
        let setB = Set(b)
        let matchedInA = a.filter { setB.contains($0) }.count
        let matchedInB = b.filter { setA.contains($0) }.count
        let containmentA = Double(matchedInA) / Double(a.count)
        let containmentB = Double(matchedInB) / Double(b.count)
        return containmentA >= 0.8 || containmentB >= 0.8
    }
}
