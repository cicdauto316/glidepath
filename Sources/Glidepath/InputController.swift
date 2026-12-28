import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import GlidepathCore

enum InputError: LocalizedError, Equatable {
    case accessibilityDenied
    case unknownKey(String)
    case applicationNotFound(String)
    case eventCreationFailed
    /// Another process or the system moved the pointer away from where Glidepath placed it, even after a retry.
    case pointerDrift
    /// The app was found or launched, but macOS never made it the frontmost application.
    case applicationNotFrontmost(String)

    var errorDescription: String? {
        switch self {
        case .accessibilityDenied:
            return "Accessibility permission is not granted. Open Glidepath → Settings → Permissions, enable Accessibility, then try again."
        case .unknownKey(let key):
            return "Unsupported key \"\(key)\". Use a letter, digit, single character, or a named key such as return, escape, tab, space, delete, up, down, left, right, f1-f12."
        case .applicationNotFound(let name):
            return "Could not find or launch an application named \"\(name)\"."
        case .eventCreationFailed:
            return "macOS rejected a synthetic input event."
        case .pointerDrift:
            return "The pointer was moved away from the target position by another app or the system, even after Glidepath put it back. The action was stopped so it would not land somewhere else."
        case .applicationNotFrontmost(let name):
            return "\"\(name)\" did not come to the front. It may still be launching, showing a startup dialog, or blocked by another app. Look at the fresh screenshot before trying again."
        }
    }
}

/// Generates tagged CGEvents for the agent, animates Glidepath's own overlay cursor, and performs app
/// switching. Every synthetic event carries `syntheticUserDataMagic` so the physical-input monitor can
/// distinguish real user input from Glidepath's own actions.
@MainActor
final class InputController {
    nonisolated static let syntheticUserDataMagic: Int64 = 0x474C4944455041 // "GLIDEPA"

    private let overlay: OverlayController
    private let actionSpeedProvider: () -> ActionSpeed
    private let source: CGEventSource?

    init(overlay: OverlayController, actionSpeedProvider: @escaping () -> ActionSpeed) {
        self.overlay = overlay
        self.actionSpeedProvider = actionSpeedProvider
        self.source = CGEventSource(stateID: .hidSystemState)
    }

    // MARK: - Pointer

    func movePointer(pixelX: CGFloat, pixelY: CGFloat, in geometry: ScreenGeometry, durationMs: Int? = nil) async throws {
        try requireAccessibility()
        let targetPixel = clampedPixel(x: pixelX, y: pixelY, geometry: geometry)
        let targetCG = geometry.cgPoint(pixel: targetPixel)
        let startCG = CGEvent(source: nil)?.location ?? targetCG
        let startPixel = overlay.cursorPixel ?? inversePixel(startCG, geometry: geometry)
        let distance = hypot(targetCG.x - startCG.x, targetCG.y - startCG.y)
        let speed = actionSpeedProvider()
        let total = durationMs ?? (distance < 4 ? 0 : speed.cursorMoveDurationMs)
        if total <= 0 {
            postMouse(.mouseMoved, at: targetCG, button: .left)
            overlay.setCursor(pixel: targetPixel)
            try await ensurePointer(at: targetCG)
            return
        }
        let stepCount = max(1, min(48, total / 12))
        for index in 1...stepCount {
            try Task.checkCancellation()
            let t = Double(index) / Double(stepCount)
            let eased = 1 - pow(1 - t, 3)
            let cg = CGPoint(
                x: startCG.x + (targetCG.x - startCG.x) * CGFloat(eased),
                y: startCG.y + (targetCG.y - startCG.y) * CGFloat(eased)
            )
            let pixel = CGPoint(
                x: startPixel.x + (targetPixel.x - startPixel.x) * CGFloat(eased),
                y: startPixel.y + (targetPixel.y - startPixel.y) * CGFloat(eased)
            )
            postMouse(.mouseMoved, at: cg, button: .left)
            overlay.setCursor(pixel: pixel)
            try await pause(milliseconds: max(4, total / stepCount))
        }
        postMouse(.mouseMoved, at: targetCG, button: .left)
        overlay.setCursor(pixel: targetPixel)
        try await ensurePointer(at: targetCG)
    }

    func click(
        pixelX: CGFloat,
        pixelY: CGFloat,
        button: String,
        clicks: Int,
        modifiers: [String],
        in geometry: ScreenGeometry
    ) async throws {
        try requireAccessibility()
        let targetPixel = clampedPixel(x: pixelX, y: pixelY, geometry: geometry)
        try await movePointer(pixelX: targetPixel.x, pixelY: targetPixel.y, in: geometry)
        let targetCG = geometry.cgPoint(pixel: targetPixel)
        let (mouseButton, downType, upType) = mouseTypes(for: button)
        let flags = modifierFlags(modifiers)
        let speed = actionSpeedProvider()
        let count = max(1, min(3, clicks))

        for index in 1...count {
            try Task.checkCancellation()
            try await ensurePointer(at: targetCG)
            postMouse(downType, at: targetCG, button: mouseButton, flags: flags, clickState: index)
            try await pause(milliseconds: speed.clickDwellMs)
            postMouse(upType, at: targetCG, button: mouseButton, flags: flags, clickState: index)
            if index < count {
                try await pause(milliseconds: speed.multiClickIntervalMs)
            }
        }
    }

    func drag(
        fromX: CGFloat,
        fromY: CGFloat,
        toX: CGFloat,
        toY: CGFloat,
        durationMs: Int?,
        button: String,
        modifiers: [String],
        in geometry: ScreenGeometry
    ) async throws {
        try requireAccessibility()
        let startPixel = clampedPixel(x: fromX, y: fromY, geometry: geometry)
        let endPixel = clampedPixel(x: toX, y: toY, geometry: geometry)
        let speed = actionSpeedProvider()
        let total = max(60, durationMs ?? max(120, speed.dragDurationMs))

        try await movePointer(pixelX: startPixel.x, pixelY: startPixel.y, in: geometry)
        let startCG = geometry.cgPoint(pixel: startPixel)
        let endCG = geometry.cgPoint(pixel: endPixel)
        let (mouseButton, downType, upType) = mouseTypes(for: button)
        let dragType: CGEventType
        switch mouseButton {
        case .left: dragType = .leftMouseDragged
        case .right: dragType = .rightMouseDragged
        default: dragType = .otherMouseDragged
        }
        let flags = modifierFlags(modifiers)

        var lastCG = startCG
        var lastPixel = startPixel
        try await ensurePointer(at: startCG)
        postMouse(downType, at: startCG, button: mouseButton, flags: flags, clickState: 1)
        defer {
            postMouse(upType, at: lastCG, button: mouseButton, flags: flags, clickState: 1)
            overlay.setCursor(pixel: lastPixel)
        }

        let stepCount = max(2, min(60, total / 12))
        for index in 1...stepCount {
            try Task.checkCancellation()
            let t = Double(index) / Double(stepCount)
            let eased = t * t * (3 - 2 * t)
            let cg = CGPoint(x: startCG.x + (endCG.x - startCG.x) * CGFloat(eased), y: startCG.y + (endCG.y - startCG.y) * CGFloat(eased))
            let pixel = CGPoint(x: startPixel.x + (endPixel.x - startPixel.x) * CGFloat(eased), y: startPixel.y + (endPixel.y - startPixel.y) * CGFloat(eased))
            lastCG = cg
            lastPixel = pixel
            postMouse(dragType, at: cg, button: mouseButton, flags: flags, clickState: 1)
            overlay.setCursor(pixel: pixel)
            try await pause(milliseconds: max(4, total / stepCount))
        }
        lastCG = endCG
        lastPixel = endPixel
    }

    func scroll(direction: String, amount: Int, pixelX: CGFloat?, pixelY: CGFloat?, in geometry: ScreenGeometry) async throws {
        try requireAccessibility()
        let speed = actionSpeedProvider()
        // Wheel events are delivered to the window under the system pointer, so anchor the pointer first and keep
        // it there before every chunk. Without explicit coordinates, use the pointer's current location.
        let referencePoint: CGPoint
        if let pixelX, let pixelY {
            let targetPixel = clampedPixel(x: pixelX, y: pixelY, geometry: geometry)
            try await movePointer(pixelX: targetPixel.x, pixelY: targetPixel.y, in: geometry)
            referencePoint = geometry.cgPoint(pixel: targetPixel)
        } else if let current = CGEvent(source: nil)?.location {
            referencePoint = current
        } else {
            throw InputError.pointerDrift
        }
        let lines = max(1, min(40, amount))
        var dy: Int32 = 0
        var dx: Int32 = 0
        switch direction.lowercased() {
        case "up": dy = Int32(lines)
        case "down": dy = -Int32(lines)
        case "left": dx = Int32(lines)
        case "right": dx = -Int32(lines)
        default: dy = -Int32(lines)
        }
        // Send in small groups so apps receive a natural, smooth scroll rather than one giant jump.
        let chunks = max(1, min(5, lines))
        for index in 0..<chunks {
            try Task.checkCancellation()
            try await ensurePointer(at: referencePoint)
            let remaining = chunks - index
            let chunkY = Int32((Double(dy) / Double(remaining)).rounded())
            let chunkX = Int32((Double(dx) / Double(remaining)).rounded())
            if let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: chunkY, wheel2: chunkX, wheel3: 0) {
                tag(event)
                event.post(tap: .cghidEventTap)
            }
            dy -= chunkY
            dx -= chunkX
            // No trailing pause after the final chunk; the post-action settle wait covers it.
            if index < chunks - 1 {
                try await pause(milliseconds: speed.scrollChunkDelayMs)
            }
        }
    }

    // MARK: - Keyboard

    func pressKey(_ key: String, modifiers: [String]) async throws {
        try requireAccessibility()
        let resolved = try Self.resolveKey(key)
        var flags = modifierFlags(modifiers)
        flags.formUnion(resolved.extraFlags)
        postKey(resolved.keyCode, down: true, flags: flags)
        try await pause(milliseconds: actionSpeedProvider().keyDwellMs)
        postKey(resolved.keyCode, down: false, flags: flags)
    }

    func typeText(_ text: String) async throws {
        try requireAccessibility()
        guard !text.isEmpty else { return }
        let speed = actionSpeedProvider()
        if text.count >= speed.pasteThresholdCharacters {
            try await pasteText(text, speed: speed)
        } else {
            try await typeTextDirectly(text, speed: speed)
        }
    }

    private func pasteText(_ text: String, speed: ActionSpeed) async throws {
        let pasteboard = NSPasteboard.general
        let saved = Self.snapshotPasteboard(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        defer { Self.restorePasteboard(pasteboard, saved: saved) }
        try await pressKey("v", modifiers: ["cmd"])
        // Give the target app time to read the pasteboard before the previous clipboard contents are restored.
        try await pause(milliseconds: speed.pasteboardRestoreMs)
    }

    private func typeTextDirectly(_ text: String, speed: ActionSpeed) async throws {
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            try Task.checkCancellation()
            let end = min(characters.count, index + 16)
            let chunk = String(characters[index..<end])
            let utf16 = Array(chunk.utf16)
            if let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true) {
                utf16.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: base)
                    }
                }
                tag(down)
                down.post(tap: .cghidEventTap)
            }
            if let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) {
                tag(up)
                up.post(tap: .cghidEventTap)
            }
            index = end
            if index < characters.count {
                try await pause(milliseconds: speed.directTypeChunkDelayMs)
            }
        }
    }

    // MARK: - Applications

    func focusApp(_ name: String) async throws -> String {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { throw InputError.applicationNotFound(name) }
        let running = NSWorkspace.shared.runningApplications
        if let existing = Self.matchRunningApp(query: query, in: running) {
            let brought = await bringToFront(existing, attempts: 3, timeoutPerAttempt: 0.8)
            guard brought else {
                throw InputError.applicationNotFrontmost(existing.localizedName ?? query)
            }
            return "Focused \(existing.localizedName ?? query)."
        }

        guard let url = Self.applicationURL(for: query) else {
            // Last resort: let LaunchServices resolve the name itself (`open -a "VS Code"`).
            if let launched = await Self.openViaLaunchServices(name: query) {
                let brought = await bringToFront(launched, attempts: 3, timeoutPerAttempt: 1.0)
                guard brought else {
                    throw InputError.applicationNotFrontmost(launched.localizedName ?? query)
                }
                return "Launched and focused \(launched.localizedName ?? query)."
            }
            throw InputError.applicationNotFound(name)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false
        let launched: NSRunningApplication = try await withCheckedThrowingContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
                if let app {
                    continuation.resume(returning: app)
                } else {
                    continuation.resume(throwing: error ?? InputError.applicationNotFound(name))
                }
            }
        }
        let brought = await bringToFront(launched, attempts: 3, timeoutPerAttempt: 1.0)
        guard brought else {
            throw InputError.applicationNotFrontmost(launched.localizedName ?? query)
        }
        return "Launched and focused \(launched.localizedName ?? query)."
    }

    /// Finds the running app a model instruction refers to. Exact name, bundle ID and file name win; otherwise
    /// a case-insensitive prefix, word-prefix or substring match is used so "Chrome" focuses "Google Chrome" and
    /// "Code" focuses "Visual Studio Code" without burning an extra model round trip on a not-found error.
    static func matchRunningApp(query: String, in running: [NSRunningApplication]) -> NSRunningApplication? {
        let needle = normalizedAppName(query)
        guard !needle.isEmpty else { return nil }
        let candidates = running.filter { $0.activationPolicy != .prohibited }
        var best: (app: NSRunningApplication, score: Int)?
        for app in candidates {
            let localized = normalizedAppName(app.localizedName ?? "")
            let fileName = normalizedAppName(app.bundleURL?.deletingPathExtension().lastPathComponent ?? "")
            let bundleID = (app.bundleIdentifier ?? "").lowercased()
            if let score = matchScore(needle: needle, names: [localized, fileName], bundleID: bundleID),
               score > (best?.score ?? Int.min) {
                best = (app, score)
            }
        }
        return best?.app
    }

    private static func normalizedAppName(_ name: String) -> String {
        var value = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasSuffix(".app") { value = String(value.dropLast(4)) }
        return value
    }

    /// Lets LaunchServices resolve an app name or alias (`open -a <name>`) when our own catalog misses it.
    private static func openViaLaunchServices(name: String) async -> NSRunningApplication? {
        let exited: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-a", name]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: -1)
                    return
                }
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus)
            }
        }
        guard exited == 0 else { return nil }
        // Give LaunchServices a moment to register/activate the app, then find the best matching running app.
        let needle = normalizedAppName(name)
        for _ in 0..<20 {
            if let match = matchRunningApp(query: name, in: NSWorkspace.shared.runningApplications) {
                return match
            }
            if let front = NSWorkspace.shared.frontmostApplication,
               matchScore(needle: needle, names: [normalizedAppName(front.localizedName ?? "")], bundleID: (front.bundleIdentifier ?? "").lowercased()) != nil {
                return front
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return NSWorkspace.shared.frontmostApplication
    }

    /// Scores how well an app matches a model-supplied name. Handles exact names, prefixes, word prefixes,
    /// substrings, bundle IDs, compact bundle-ID matches ("vscode" → com.microsoft.vscode) and vendor-prefixed
    /// names ("Apple Pages" → Pages Creator Studio).
    static func matchScore(needle: String, names: [String], bundleID: String) -> Int? {
        guard !needle.isEmpty else { return nil }
        var variants = [needle]
        for prefix in ["apple ", "microsoft ", "google ", "macos ", "mac ", "the "] where needle.hasPrefix(prefix) {
            let rest = String(needle.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.count >= 2 { variants.append(rest) }
        }
        var best: Int?
        for variant in variants {
            let compactVariant = variant.replacingOccurrences(of: " ", with: "")
            for value in names where !value.isEmpty {
                if value == variant {
                    best = max(best ?? 0, 400)
                } else if value.hasPrefix(variant) {
                    best = max(best ?? 0, 300 - value.count)
                } else if value.split(separator: " ").contains(where: { $0.hasPrefix(variant) }) {
                    best = max(best ?? 0, 200 - value.count)
                } else if variant.count >= 3, value.contains(variant) {
                    best = max(best ?? 0, 100 - value.count)
                }
            }
            if !bundleID.isEmpty, variant.contains("."), bundleID == variant || bundleID.hasSuffix(variant) {
                best = max(best ?? 0, 380)
            }
            if compactVariant.count >= 4, !bundleID.isEmpty,
               bundleID.replacingOccurrences(of: ".", with: "").contains(compactVariant) {
                best = max(best ?? 0, 150)
            }
        }
        return best
    }

    struct InstalledApp {
        let name: String
        let fileName: String
        let bundleID: String
        let url: URL
        let isBackground: Bool
    }

    /// User-facing apps installed in the standard Applications folders. Cached briefly because `list_apps`
    /// and `focus_app` lookups run on the main actor.
    private static var installedCache: (apps: [InstalledApp], fetchedAt: Date)?

    static func installedApplications(includeBackground: Bool = false) -> [InstalledApp] {
        let now = Date()
        if let cache = installedCache, now.timeIntervalSince(cache.fetchedAt) < 60 {
            return includeBackground ? cache.apps : cache.apps.filter { !$0.isBackground }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let roots = ["/Applications", "/System/Applications", "\(home)/Applications"]
        var seen = Set<String>()
        var apps: [InstalledApp] = []
        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: URL(fileURLWithPath: root),
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            var visited = 0
            for case let url as URL in enumerator {
                visited += 1
                if visited > 4000 { break }
                guard url.pathExtension.lowercased() == "app" else { continue }
                enumerator.skipDescendants()
                let path = url.standardizedFileURL.path
                guard !seen.contains(path) else { continue }
                seen.insert(path)
                let plist = (try? Data(contentsOf: url.appendingPathComponent("Contents/Info.plist")))
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
                let file = url.deletingPathExtension().lastPathComponent
                let display = (plist?["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? file
                let bundleID = plist?["CFBundleIdentifier"] as? String ?? ""
                let background = (plist?["LSUIElement"] as? Bool) == true || (plist?["LSBackgroundOnly"] as? Bool) == true
                apps.append(InstalledApp(name: display, fileName: file, bundleID: bundleID, url: url, isBackground: background))
            }
        }
        apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        installedCache = (apps, now)
        return includeBackground ? apps : apps.filter { !$0.isBackground }
    }

    /// Activates an app, verifies that it actually became frontmost, and retries a few times. A launch that is
    /// still bouncing, a hidden app, or a Space switch can delay activation; reporting success before the app is
    /// really frontmost would make the next action land in the wrong app.
    ///
    /// On macOS 14+ `NSRunningApplication.activate(options:)` is cooperative: called from a background menu-bar
    /// app it returns `true` but is silently ignored. Asking LaunchServices to open the running bundle again
    /// (`activates = true`, `createsNewApplicationInstance = false`) delivers a reopen/activate event instead,
    /// which brings the app and its windows to the front in a few milliseconds.
    private func bringToFront(_ app: NSRunningApplication, attempts: Int, timeoutPerAttempt: TimeInterval) async -> Bool {
        let totalAttempts = max(1, attempts)
        for attempt in 0..<totalAttempts {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            if app.isHidden { _ = app.unhide() }
            if let bundleURL = app.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                configuration.promptsUserIfNeeded = false
                _ = try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<NSRunningApplication?, Error>) in
                    NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { running, error in
                        if let error {
                            continuation.resume(throwing: error)
                        } else {
                            continuation.resume(returning: running)
                        }
                    }
                }
            } else {
                _ = app.activate(options: [.activateAllWindows])
            }
            if await waitForFrontmost(app, timeout: timeoutPerAttempt) { return true }
            if attempt < totalAttempts - 1 {
                try? await Task.sleep(nanoseconds: 60_000_000)
            }
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    func listRunningApps() -> String {
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let lines = apps.map { app -> String in
            let name = app.localizedName ?? "Unknown"
            let bundleID = app.bundleIdentifier ?? "no bundle id"
            let marker = app.processIdentifier == front ? " [frontmost]" : ""
            return "- \(name) (\(bundleID))\(marker)"
        }
        var output = "Running applications:\n" + (lines.isEmpty ? "(none)" : lines.joined(separator: "\n"))
        let installed = Self.installedApplications()
            .map { app -> String in
                let name = app.name == app.fileName ? app.name : "\(app.name) [\(app.fileName)]"
                return app.bundleID.isEmpty ? "- \(name)" : "- \(name) (\(app.bundleID))"
            }
        if !installed.isEmpty {
            output += "\n\nInstalled applications (call focus_app with a name or bundle ID to open or switch):\n"
            output += installed.joined(separator: "\n")
        }
        return output
    }

    private func waitForFrontmost(_ app: NSRunningApplication, timeout: TimeInterval) async -> Bool {
        let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(max(0, timeout) * 1_000_000_000)
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    /// Re-asserts the pointer position and verifies it actually stuck. Some utilities, display managers or Remote
    /// Desktop sessions warp the cursor asynchronously; retrying once and then refusing is safer than letting a
    /// click, drag or scroll land on a different control.
    private func ensurePointer(at target: CGPoint, tolerance: CGFloat = 2.5) async throws {
        for attempt in 0..<3 {
            if let current = CGEvent(source: nil)?.location, hypot(current.x - target.x, current.y - target.y) <= tolerance {
                return
            }
            postMouse(.mouseMoved, at: target, button: .left)
            if attempt < 2 {
                try await pause(milliseconds: 14)
            }
        }
        if let current = CGEvent(source: nil)?.location, hypot(current.x - target.x, current.y - target.y) <= tolerance {
            return
        }
        throw InputError.pointerDrift
    }

    private static func applicationURL(for query: String) -> URL? {
        if query.contains("/") {
            let url = URL(fileURLWithPath: (query as NSString).expandingTildeInPath)
            if FileManager.default.fileExists(atPath: url.path) { return url }
        }
        if query.contains("."), !query.hasSuffix(".app"),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) {
            return url
        }
        let name = query.hasSuffix(".app") ? String(query.dropLast(4)) : query
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [
            "/Applications/\(name).app",
            "/System/Applications/\(name).app",
            "/System/Applications/Utilities/\(name).app",
            "/Applications/Utilities/\(name).app",
            "\(home)/Applications/\(name).app",
            "/System/Library/CoreServices/\(name).app",
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) {
            return url
        }
        // Fuzzy match every installed app ("Chrome" → Google Chrome, "Pages" → Pages Creator Studio,
        // "VS Code" → Visual Studio Code, "Apple Pages" → Pages Creator Studio). Matching uses the file name,
        // Info.plist display name, bundle name and bundle identifier.
        let needle = normalizedAppName(query)
        if needle.count >= 2 {
            var best: (url: URL, score: Int)?
            for app in installedApplications(includeBackground: true) {
                let names = [normalizedAppName(app.fileName), normalizedAppName(app.name)]
                if let score = matchScore(needle: needle, names: names, bundleID: app.bundleID.lowercased()),
                   score > (best?.score ?? Int.min) {
                    best = (app.url, score)
                }
            }
            if let best { return best.url }
        }
        return nil
    }

    // MARK: - Event helpers

    private func requireAccessibility() throws {
        guard AXIsProcessTrusted() else { throw InputError.accessibilityDenied }
    }

    private func clampedPixel(x: CGFloat, y: CGFloat, geometry: ScreenGeometry) -> CGPoint {
        let maxX = CGFloat(max(0, geometry.pixelWidth - 1))
        let maxY = CGFloat(max(0, geometry.pixelHeight - 1))
        return CGPoint(x: min(max(0, x), maxX), y: min(max(0, y), maxY))
    }

    private func inversePixel(_ point: CGPoint, geometry: ScreenGeometry) -> CGPoint {
        guard geometry.scaleX > 0, geometry.scaleY > 0 else { return .zero }
        return CGPoint(
            x: min(max(0, (point.x - geometry.cgBounds.minX) / geometry.scaleX), CGFloat(max(0, geometry.pixelWidth - 1))),
            y: min(max(0, (point.y - geometry.cgBounds.minY) / geometry.scaleY), CGFloat(max(0, geometry.pixelHeight - 1)))
        )
    }

    private func mouseTypes(for button: String) -> (CGMouseButton, CGEventType, CGEventType) {
        switch button.lowercased() {
        case "right":
            return (.right, .rightMouseDown, .rightMouseUp)
        case "middle", "center":
            return (.center, .otherMouseDown, .otherMouseUp)
        default:
            return (.left, .leftMouseDown, .leftMouseUp)
        }
    }

    private func modifierFlags(_ modifiers: [String]) -> CGEventFlags {
        var flags: CGEventFlags = []
        for modifier in modifiers {
            switch modifier.lowercased() {
            case "cmd", "command", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "option", "alt", "opt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            default: break
            }
        }
        return flags
    }

    private func tag(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: Self.syntheticUserDataMagic)
    }

    private func postMouse(
        _ type: CGEventType,
        at point: CGPoint,
        button: CGMouseButton,
        flags: CGEventFlags = [],
        clickState: Int = 0
    ) {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { return }
        event.flags = flags
        if clickState > 0 {
            event.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
        }
        tag(event)
        event.post(tap: .cghidEventTap)
    }

    private func postKey(_ keyCode: CGKeyCode, down: Bool, flags: CGEventFlags) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: down) else { return }
        event.flags = flags
        tag(event)
        event.post(tap: .cghidEventTap)
    }

    private func pause(milliseconds: Int) async throws {
        guard milliseconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }

    // MARK: - Pasteboard preservation

    private static func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var stored: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored[type] = data
                }
            }
            return stored
        }
    }

    private static func restorePasteboard(_ pasteboard: NSPasteboard, saved: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !saved.isEmpty else { return }
        let items: [NSPasteboardItem] = saved.map { stored in
            let item = NSPasteboardItem()
            for (type, data) in stored {
                item.setData(data, forType: type)
            }
            return item
        }
        pasteboard.writeObjects(items)
    }

    // MARK: - Key map (ANSI US layout)

    static func resolveKey(_ raw: String) throws -> (keyCode: CGKeyCode, extraFlags: CGEventFlags) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw InputError.unknownKey(raw) }
        let lower = trimmed.lowercased()
        var extra: CGEventFlags = []
        if let named = namedKeys[lower] {
            return (named, [])
        }
        if lower.count == 1, let character = lower.first {
            if let original = trimmed.first, original.isUppercase { extra.insert(.maskShift) }
            if let code = characterKeys[String(character)] {
                return (code, extra)
            }
        }
        if trimmed.count == 1, let character = trimmed.first, let shifted = shiftedKeys[character] {
            return shifted
        }
        throw InputError.unknownKey(raw)
    }

    private static let namedKeys: [String: CGKeyCode] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "spacebar": 49,
        "delete": 51, "backspace": 51, "del": 51, "forward_delete": 117, "forwarddelete": 117, "forward delete": 117,
        "escape": 53, "esc": 53,
        "home": 115, "end": 119, "page_up": 116, "pageup": 116, "page down": 121, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    private static let characterKeys: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26,
        "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "`": 50,
    ]

    private static let shiftedKeys: [Character: (CGKeyCode, CGEventFlags)] = [
        "!": (18, .maskShift), "@": (19, .maskShift), "#": (20, .maskShift), "$": (21, .maskShift),
        "%": (23, .maskShift), "^": (22, .maskShift), "&": (26, .maskShift), "*": (28, .maskShift),
        "(": (25, .maskShift), ")": (29, .maskShift), "_": (27, .maskShift), "+": (24, .maskShift),
        "{": (33, .maskShift), "}": (30, .maskShift), "|": (42, .maskShift), ":": (41, .maskShift),
        "\"": (39, .maskShift), "<": (43, .maskShift), ">": (47, .maskShift), "?": (44, .maskShift),
        "~": (50, .maskShift),
    ]
}
