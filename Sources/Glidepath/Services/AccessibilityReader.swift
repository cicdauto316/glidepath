import AppKit
import ApplicationServices
import Foundation

enum AccessibilityReaderError: LocalizedError {
    case permissionDenied
    case noFrontmostApplication

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Accessibility permission is not granted. Open Glidepath → Settings → Permissions, enable Accessibility, then try again."
        case .noFrontmostApplication:
            return "There is no frontmost application to read."
        }
    }
}

/// Frame and title of an application's focused (or main) window, used to detect when a window moves or is
/// replaced between a screenshot and an action.
struct FocusedWindowSummary: Equatable, Sendable {
    var frame: CGRect?
    var title: String?
}

/// Reads a compact, model-friendly description of the frontmost app's accessibility tree.
/// `AXUIElement` is thread-safe, so the queries are `nonisolated` and can run off the main actor.
enum AccessibilityReader {
    private static let maxVisited = 1600
    private static let maxDepth = 8

    /// Lightweight query for the target-state guard. Returns nil when Accessibility is not trusted, the app
    /// exposes no window, or the window has no describable frame/title.
    /// Per-call AX messaging timeout. The system default is several seconds, so a busy or hung app (a
    /// launching browser, a video call) can stall the main actor for seconds per attribute. Failing fast lets
    /// the target guard and capture loop move on instead of freezing the whole app.
    private static let quickTimeout: Float = 0.3

    static func focusedWindowSummary(forPID pid: pid_t) -> FocusedWindowSummary? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, quickTimeout)
        var window: AXUIElement?
        if let focused = attribute(appElement, kAXFocusedWindowAttribute) {
            window = (focused as! AXUIElement)
        } else if let main = attribute(appElement, kAXMainWindowAttribute) {
            window = (main as! AXUIElement)
        }
        guard let window else { return nil }
        AXUIElementSetMessagingTimeout(window, quickTimeout)
        let summary = FocusedWindowSummary(frame: frame(of: window), title: string(window, kAXTitleAttribute))
        return summary.frame == nil && summary.title == nil ? nil : summary
    }

    static func readFrontmost(filter: String?, maxElements: Int) throws -> String {
        guard AXIsProcessTrusted() else { throw AccessibilityReaderError.permissionDenied }
        guard let app = NSWorkspace.shared.frontmostApplication else {
            throw AccessibilityReaderError.noFrontmostApplication
        }
        let limit = min(150, max(10, maxElements))
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.5)

        // Prefer the focused window, then the main window, then the app element itself (for menu bar / no-window apps).
        var roots: [AXUIElement] = []
        var windowTitle: String?
        if let focused = attribute(appElement, kAXFocusedWindowAttribute) {
            let element = focused as! AXUIElement
            roots.append(element)
            windowTitle = string(element, kAXTitleAttribute)
        }
        if roots.isEmpty, let main = attribute(appElement, kAXMainWindowAttribute) {
            let element = main as! AXUIElement
            roots.append(element)
            windowTitle = string(element, kAXTitleAttribute)
        }
        if roots.isEmpty && app.processIdentifier == getpid() {
            return "Glidepath's own window is frontmost. Switch to the target app, or use the screenshot."
        }
        if roots.isEmpty { roots = [appElement] }

        let needle = filter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let maxVisitedLocal = maxVisited
        var visited = 0
        var truncated = false
        var lines: [String] = []

        func visit(_ element: AXUIElement, depth: Int) {
            if visited >= maxVisitedLocal || lines.count >= limit {
                truncated = true
                return
            }
            visited += 1
            let line = describe(element, depth: depth)
            if !needle.isEmpty {
                if line.lowercased().contains(needle) {
                    lines.append(line)
                }
            } else {
                lines.append(line)
            }
            if lines.count >= limit {
                truncated = true
                return
            }
            guard depth < maxDepth, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children {
                if visited >= maxVisitedLocal || lines.count >= limit {
                    truncated = true
                    break
                }
                visit(child, depth: depth + 1)
            }
        }

        for root in roots {
            visit(root, depth: 0)
            if truncated { break }
        }

        let appName = app.localizedName ?? "Frontmost app"
        var header = "Accessibility tree of \(appName)"
        if let windowTitle, !windowTitle.isEmpty { header += " — window \"\(windowTitle)\"" }
        if !needle.isEmpty { header += " (filter: \"\(filter ?? "")\")" }
        var output = header + ":\n"
        output += lines.isEmpty ? "(no matching elements)" : lines.joined(separator: "\n")
        if truncated {
            output += "\n… truncated (raise max_elements or add a filter for a narrower view)"
        }
        return output
    }

    // MARK: - Helpers

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard error == .success else { return nil }
        return value
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        guard let value = attribute(element, name) as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        guard let rawPosition = attribute(element, kAXPositionAttribute),
              let rawSize = attribute(element, kAXSizeAttribute),
              CFGetTypeID(rawPosition) == AXValueGetTypeID(),
              CFGetTypeID(rawSize) == AXValueGetTypeID() else {
            return nil
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        let positionOK = AXValueGetValue(rawPosition as! AXValue, .cgPoint, &position)
        let sizeOK = AXValueGetValue(rawSize as! AXValue, .cgSize, &size)
        guard positionOK, sizeOK, size.width > 0, size.height > 0 else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func describe(_ element: AXUIElement, depth: Int) -> String {
        let rawRole = string(element, kAXRoleAttribute) ?? "element"
        let role = rawRole.hasPrefix("AX") ? String(rawRole.dropFirst(2)) : rawRole
        var parts: [String] = [role]

        var seen = Set<String>([role.lowercased()])
        func appendLabel(_ key: String, _ value: String?, quote: Bool = true) {
            guard let value else { return }
            let clipped = value.count > 140 ? String(value.prefix(140)) + "…" : value
            let normalized = clipped.lowercased()
            // Avoid repeating the same text as title, description and value.
            if seen.contains(normalized) { return }
            if key == "title" || key == "desc" || key == "value" { seen.insert(normalized) }
            let cleaned = clipped.replacingOccurrences(of: "\n", with: " ")
            if quote {
                parts.append("\(key)=\"\(cleaned.replacingOccurrences(of: "\"", with: "'"))\"")
            } else {
                parts.append("\(key)=\(cleaned)")
            }
        }

        appendLabel("title", string(element, kAXTitleAttribute))
        appendLabel("desc", string(element, kAXDescriptionAttribute))
        appendLabel("placeholder", string(element, kAXPlaceholderValueAttribute))

        if let rawValue = attribute(element, kAXValueAttribute) {
            if let text = rawValue as? String {
                appendLabel("value", text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text)
            } else if let number = rawValue as? NSNumber {
                if CFGetTypeID(rawValue) == CFBooleanGetTypeID() {
                    appendLabel("value", number.boolValue ? "true" : "false", quote: false)
                } else {
                    appendLabel("value", number.stringValue, quote: false)
                }
            }
        }

        if let enabled = attribute(element, kAXEnabledAttribute) as? Bool, !enabled {
            parts.append("[disabled]")
        }
        if let focused = attribute(element, kAXFocusedAttribute) as? Bool, focused {
            parts.append("[focused]")
        }
        if let frame = frame(of: element) {
            parts.append("@(\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height)))")
        }
        let indent = String(repeating: "  ", count: min(depth, 10))
        return indent + parts.joined(separator: " ")
    }
}
