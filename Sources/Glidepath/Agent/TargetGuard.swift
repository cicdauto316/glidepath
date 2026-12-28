import AppKit
import CoreGraphics
import Foundation

/// The frontmost application and (when Accessibility can describe it) its focused window.
struct FrontmostWindowInfo: Equatable, Sendable {
    let pid: pid_t
    let appName: String
    let bundleID: String?
    let windowFrame: CGRect?
    let windowTitle: String?
}

/// Everything a screenshot's pixel coordinates depend on: the display geometry it was captured from, the
/// frontmost app and focused window at that moment, and a monotonically increasing capture generation.
struct TargetSnapshot: Equatable, Sendable {
    let frontmost: FrontmostWindowInfo?
    let displayID: CGDirectDisplayID
    let displayBounds: CGRect
    let pixelWidth: Int
    let pixelHeight: Int
    let capturedAt: Date
    let generation: Int
}

/// Errors produced when the live screen state no longer matches the model's latest screenshot. They are turned
/// into ordinary (error) tool results with `screenChanged = true`, so the agent loop automatically shows the
/// model a fresh screenshot and a precise explanation instead of letting it act on stale coordinates.
enum TargetGuardError: LocalizedError, Equatable {
    case noScreenshotContext
    case displayChanged(String)
    case frontmostAppChanged(expected: String, actual: String)
    case glidepathStillFrontmost(expected: String)
    case windowChanged(app: String, expected: String, actual: String)
    case coveredByGlidepath(x: Int, y: Int)
    case outsideScreenshot(label: String, x: Int, y: Int, width: Int, height: Int)

    var errorDescription: String? {
        switch self {
        case .noScreenshotContext:
            return "there is no screenshot yet to anchor this action to."
        case .displayChanged(let detail):
            return "\(detail), so the pixel coordinates from your screenshot no longer map to the screen."
        case .frontmostAppChanged(let expected, let actual):
            return "the frontmost app is now “\(actual)”, but your screenshot was taken while “\(expected)” was in front."
        case .glidepathStillFrontmost(let expected):
            return "Glidepath's own window is still in front instead of “\(expected)”."
        case .windowChanged(let app, let expected, let actual):
            return "the focused window of “\(app)” moved, resized or was replaced since your screenshot (was \(expected), now \(actual)), so its pixel coordinates are stale."
        case .coveredByGlidepath(let x, let y):
            return "the point (\(x), \(y)) lies under Glidepath's floating bar or another Glidepath window, which is hidden from screenshots. Choose an unobstructed point inside the target app, or scroll the content out from under Glidepath's controls."
        case .outsideScreenshot(let label, let x, let y, let width, let height):
            return "\(label) at (\(x), \(y)) is outside the \(width)x\(height) screenshot."
        }
    }
}

/// Live environment probes for the target guard. Main-actor confined because AppKit and AX queries are.
@MainActor
enum TargetEnvironment {
    /// Reads the frontmost app on the main actor, then queries its focused window off the main actor so a
    /// busy or unresponsive app can never freeze the UI or delay a screenshot.
    static func currentFrontmost() async -> FrontmostWindowInfo? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let name = app.localizedName ?? app.bundleIdentifier ?? "Unknown app"
        let bundleID = app.bundleIdentifier
        let window = await Task.detached(priority: .userInitiated) {
            AccessibilityReader.focusedWindowSummary(forPID: pid)
        }.value
        return FrontmostWindowInfo(
            pid: pid,
            appName: name,
            bundleID: bundleID,
            windowFrame: window?.frame,
            windowTitle: window?.title
        )
    }

    /// Compares the display a screenshot was captured from with the live display configuration.
    static func displayChangeMessage(displayID: CGDirectDisplayID, expectedBounds: CGRect) -> String? {
        let stillConnected = NSScreen.screens.contains { ScreenCaptureService.displayID(for: $0) == displayID }
        guard stillConnected else {
            return "the display your screenshot came from is no longer connected or active"
        }
        let current = CGDisplayBounds(displayID)
        let tolerance: CGFloat = 1
        if abs(current.minX - expectedBounds.minX) > tolerance ||
            abs(current.minY - expectedBounds.minY) > tolerance ||
            abs(current.width - expectedBounds.width) > tolerance ||
            abs(current.height - expectedBounds.height) > tolerance {
            return "the display's size or position changed since your screenshot"
        }
        return nil
    }

    static func frameIsClose(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 3) -> Bool {
        abs(lhs.minX - rhs.minX) <= tolerance &&
            abs(lhs.minY - rhs.minY) <= tolerance &&
            abs(lhs.width - rhs.width) <= tolerance &&
            abs(lhs.height - rhs.height) <= tolerance
    }

    static func pointIsCoveredByOwnWindow(_ cgPoint: CGPoint) -> Bool {
        ownInteractiveWindowFrames().contains { $0.insetBy(dx: -2, dy: -2).contains(cgPoint) }
    }

    /// On-screen windows owned by Glidepath that can intercept input: the floating bar (expanded or collapsed),
    /// the approval card, Settings, any popover. The full-screen click-through annotation/pointer overlay sits at
    /// the screen-saver window level and is skipped.
    static func ownInteractiveWindowFrames() -> [CGRect] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = Int(getpid())
        let overlayLevel = Int(CGWindowLevelForKey(.screenSaverWindow))
        var frames: [CGRect] = []
        for info in raw {
            guard let owner = (info[kCGWindowOwnerPID as String] as? NSNumber)?.intValue, owner == ownPID else { continue }
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            if layer >= overlayLevel { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            if alpha <= 0.01 { continue }
            guard let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
                  bounds.width >= 2, bounds.height >= 2 else { continue }
            frames.append(bounds)
        }
        return frames
    }

    static func describe(_ rect: CGRect) -> String {
        "(\(Int(rect.minX.rounded())), \(Int(rect.minY.rounded()))) \(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))"
    }
}
