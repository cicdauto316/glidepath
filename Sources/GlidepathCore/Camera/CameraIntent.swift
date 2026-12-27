import Foundation

/// Decides when the user is explicitly asking Glidepath to use the camera. Cameras are never opened in the
/// background: the Mac executor checks this before honoring a `take_photo` tool call.
public enum CameraIntent {
    /// Phrases about app screens, screenshots or photo editing are not camera requests.
    private static let nonCameraScreenPatterns: [String] = [
        #"\bscreen\s*shots?\b"#,
        #"\bscreen\s*captures?\b"#,
        #"\b(photo|picture|image)\s+of\s+(the\s+|this\s+|that\s+|my\s+)?(screen|display|desktop)\b"#,
        #"\b(photo|picture)\s+app\b"#,
        #"\bphotos?\s+(library|album|editor|stream|gallery|collection|editing)\b"#,
        #"\b(apple|google|macos|windows)\s+photos\b"#,
        #"\b(edit|enhance|retouch|crop|resize)\s+(a\s+|the\s+|this\s+|my\s+)?(photo|picture)\b"#,
    ]

    /// Patterns that explicitly request a camera photo or ask about the physical world in front of the camera.
    private static let positivePatterns: [String] = [
        #"\btake\s+(a\s+|another\s+|one\s+|two\s+|some\s+)?(photo|photos|picture|pictures|pic|pics|selfie|snapshot)\b"#,
        #"\bsnap\s+(a\s+|another\s+)?(photo|picture|pic|selfie)\b"#,
        #"\bcapture\s+(a\s+|another\s+)?(photo|picture|selfie)\b"#,
        #"\bgrab\s+(a\s+|another\s+)?(photo|picture|selfie)\b"#,
        #"\buse\s+(the\s+|your\s+|my\s+)?(webcam|camera|facetime\s+camera|continuity\s+camera)\b"#,
        #"\bwith\s+(the\s+|your\s+|my\s+)?(webcam|camera|facetime\s+camera)\b"#,
        #"\bthrough\s+(the\s+|your\s+|my\s+)?(webcam|camera)\b"#,
        #"\bon\s+(the\s+|my\s+)?webcam\b"#,
        #"\b(webcam|camera)\s+(photo|picture|snapshot|view)\b"#,
        #"\bphoto\s+with\s+(the\s+|your\s+|my\s+)?(webcam|camera)\b"#,
        #"\bopen\s+(the\s+)?camera\s+(and|to)\s+(take|see|look|show|scan)\b"#,
        #"\b(show|tell)\s+me\s+what('s|\s+is)\s+(in\s+front\s+of|around)\s+(me|you|the\s+camera|the\s+webcam|my\s+desk)\b"#,
        #"\bwhat('s|\s+is)\s+(in\s+front\s+of|around)\s+(me|you|the\s+camera|the\s+webcam|my\s+desk)\b"#,
        #"\bwhat\s+do\s+you\s+see\s+(in\s+front\s+of|around)\s+(me|you|here|the\s+camera)\b"#,
        #"\bcan\s+you\s+see\s+(me|this|what('s|\s+is)\s+in\s+front\s+of\s+(me|you)|my\s+(room|desk|face))\b"#,
        #"\blook\s+at\s+(me|this\s+(note|page|box|object|thing|label|receipt|plant|room|device))\b"#,
        #"\bwhat\s+am\s+i\s+holding\b"#,
        #"\bread\s+(this|the)\s+(note|label|receipt|book|page|sign|whiteboard|bottle|package)\b"#,
        #"\bscan\s+(this|the|a)\s+(qr|barcode|code)\b"#,
        #"\bdescribe\s+(what\s+you\s+see|my\s+(room|desk|face)|this\s+(object|thing|plant|device))\b"#,
        #"\btake\s+a\s+look\s+at\s+(this|me|my\s+(room|desk|setup))\b"#,
    ]

    private static let savePatterns: [String] = [
        #"\bsave\s+(it|the\s+photo|the\s+picture|this\s+photo|this\s+picture|that\s+photo|that\s+picture|the\s+image|the\s+snapshot)\b"#,
        #"\b(and|then)\s+save\b"#,
        #"\bsave\s+.*\b(to|in|into)\s+(my\s+)?(pictures|photos|desktop|documents|downloads|folder)\b"#,
        #"\bkeep\s+(the|this|that)\s+(photo|picture|image)\b"#,
        #"\bstore\s+(the|this|that)\s+(photo|picture|image)\b"#,
    ]

    public static func requestsPhoto(_ instruction: String) -> Bool {
        let text = normalize(instruction)
        guard !text.isEmpty else { return false }
        let mentionsCamera = matches(#"\b(webcam|camera|facetime\s+camera|continuity\s+camera|selfie)\b"#, text)
        let mentionsScreenshot = nonCameraScreenPatterns.prefix(4).contains { matches($0, text) }
        // "Take a screenshot" or "take a photo of the screen/screenshot" is about the display, not the camera,
        // unless the user also explicitly mentions the camera/webcam.
        if mentionsScreenshot && !mentionsCamera { return false }
        if nonCameraScreenPatterns.dropFirst(4).contains(where: { matches($0, text) }) {
            // Photo-app / editing wording is only a camera request if the user also explicitly asks to take a
            // photo or mentions the camera/webcam.
            let explicitTake = matches(#"\btake\s+(a\s+|another\s+)?(photo|picture|selfie)\b"#, text)
            if !explicitTake && !mentionsCamera { return false }
        }
        return positivePatterns.contains { matches($0, text) }
    }

    /// Whether the instruction explicitly asks for the photo to be saved to disk.
    public static func requestsSave(_ instruction: String) -> Bool {
        let text = normalize(instruction)
        guard !text.isEmpty else { return false }
        return savePatterns.contains { matches($0, text) }
    }

    /// The model's save flag is honored only when the user actually asked to save; otherwise photos stay in memory
    /// and are only optionally saved by an explicit user action afterward.
    public static func shouldSavePhoto(modelRequestedSave: Bool, instruction: String) -> Bool {
        modelRequestedSave && requestsSave(instruction)
    }

    private static func normalize(_ text: String) -> String {
        let replaced = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\n", with: " ")
        return replaced.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range) != nil
    }
}
