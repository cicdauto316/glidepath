import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import GlidepathCore

/// Main-actor implementation of every computer-use tool. GlidepathCore's agent loop calls it through the
/// `MacToolExecutor` wrapper below.
@MainActor
final class MacToolCore {
    let overlay: OverlayController
    let input: InputController
    let camera: CameraCaptureService
    private let capture = ScreenCaptureService()
    private let settingsProvider: () -> AppSettings
    private let onPhotoCaptured: (CameraPhoto) -> Void

    private var latestGeometry: ScreenGeometry?
    private var latestSnapshot: TargetSnapshot?
    private var snapshotGeneration = 0
    private var activeInstruction: String = ""

    init(
        overlay: OverlayController,
        input: InputController,
        camera: CameraCaptureService,
        settingsProvider: @escaping () -> AppSettings,
        onPhotoCaptured: @escaping (CameraPhoto) -> Void
    ) {
        self.overlay = overlay
        self.input = input
        self.camera = camera
        self.settingsProvider = settingsProvider
        self.onPhotoCaptured = onPhotoCaptured
    }

    func setInstruction(_ instruction: String) {
        activeInstruction = instruction
    }

    /// Warms the screenshot pipeline at launch so the first task does not pay ScreenCaptureKit's cold start.
    func prewarm() async {
        await capture.prewarm()
    }

    // MARK: - Context capture

    func captureInitialContext() async throws -> TurnContext? {
        try await captureContext(includeScreenshot: true, forceScreenshot: true)
    }

    func captureContext(includeScreenshot: Bool, forceScreenshot: Bool) async throws -> TurnContext? {
        guard includeScreenshot || forceScreenshot else { return nil }
        let afterAction = includeScreenshot && !forceScreenshot
        if afterAction {
            let settleMs = settingsProvider().actionSpeed.postActionSettleMs
            if settleMs > 0 {
                try await Task.sleep(nanoseconds: UInt64(settleMs) * 1_000_000)
            }
        }
        try Task.checkCancellation()
        let captured = afterAction ? try await captureSettledEncoded() : try await captureOnceEncoded()
        recordCapture(captured.result, frontmost: captured.frontmost)
        return TurnContext(text: nil, images: [captured.result.image])
    }

    private func requireScreenshotGeometry() async throws -> ScreenGeometry {
        guard latestSnapshot != nil else { throw TargetGuardError.noScreenshotContext }
        return try await requireGeometry()
    }

    private func requireGeometry() async throws -> ScreenGeometry {
        if let latestGeometry {
            overlay.updateGeometry(latestGeometry)
            return latestGeometry
        }
        let captured = try await captureOnceEncoded()
        recordCapture(captured.result, frontmost: captured.frontmost)
        return captured.result.geometry
    }

    // MARK: - Target guard

    private static let interactiveTools: Set<String> = [
        AgentToolName.movePointer,
        AgentToolName.click,
        AgentToolName.drag,
        AgentToolName.scroll,
        AgentToolName.pressKey,
        AgentToolName.typeText,
        AgentToolName.focusApp,
        AgentToolName.wait,
    ]

    /// Grabs a raw frame, retrying when the frontmost application changes while the frame is being captured
    /// (fast Cmd-Tab / Dock switches) so the screenshot and the target snapshot always describe the same app.
    private func captureFrameWithStableFrontmost(computeSignature: Bool = false) async throws -> (frame: CapturedFrame, frontmost: FrontmostWindowInfo?) {
        var lastFrame: CapturedFrame?
        var lastFrontmost: FrontmostWindowInfo?
        for attempt in 0..<3 {
            try Task.checkCancellation()
            let pidBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
            // Probe the frontmost window off the main actor while ScreenCaptureKit renders the frame, so a
            // slow AX reply never delays the screenshot the model is waiting for.
            async let frontmostProbe = TargetEnvironment.currentFrontmost()
            let frame = try await capture.captureFrame(computeSignature: computeSignature)
            let frontmost = await frontmostProbe
            lastFrame = frame
            lastFrontmost = frontmost
            if frontmost == nil || frontmost?.pid == pidBefore || attempt == 2 {
                return (frame, frontmost)
            }
            // The frontmost app changed mid-capture; let the switch finish, then grab a matching frame.
            try? await Task.sleep(nanoseconds: 110_000_000)
        }
        guard let lastFrame else { throw ScreenCaptureError.noDisplay }
        return (lastFrame, lastFrontmost)
    }

    private func captureOnceEncoded() async throws -> (result: ScreenCaptureResult, frontmost: FrontmostWindowInfo?) {
        let captured = try await captureFrameWithStableFrontmost()
        let encoded = try await capture.encodeFrame(
            captured.frame,
            jpegQuality: 0.82,
            maxEdge: settingsProvider().actionSpeed.screenshotMaxEdge
        )
        return (encoded, captured.frontmost)
    }

    /// Captures the screen after an action and keeps re-checking until two consecutive frames are visually
    /// identical below the menu bar (or three frames have been taken). Late-opening menus, popovers, sheets and
    /// finishing animations are therefore included in the screenshot the model sees next, instead of being one
    /// step behind. Bounded so videos or spinners can never hang the loop.
    private func captureSettledEncoded() async throws -> (result: ScreenCaptureResult, frontmost: FrontmostWindowInfo?) {
        let quietMs = settingsProvider().actionSpeed.settleQuietMs
        var current = try await captureFrameWithStableFrontmost(computeSignature: true)
        for attempt in 1..<3 {
            guard let previousSignature = current.frame.signature else { break }
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: UInt64(max(0, quietMs)) * 1_000_000)
            try Task.checkCancellation()
            // If two frames already differ, the third frame is used no matter what its signature is, so skip hashing it.
            let needsSignature = attempt < 2
            let next = try await captureFrameWithStableFrontmost(computeSignature: needsSignature)
            current = next
            if needsSignature, let nextSignature = next.frame.signature, nextSignature == previousSignature {
                break
            }
        }
        let encoded = try await capture.encodeFrame(
            current.frame,
            jpegQuality: 0.82,
            maxEdge: settingsProvider().actionSpeed.screenshotMaxEdge
        )
        return (encoded, current.frontmost)
    }

    /// Records a screenshot's geometry and the live target state together. If the display geometry changed since
    /// the previous capture, stale overlay cursor/annotations are cleared so nothing is drawn at old coordinates.
    private func recordCapture(_ result: ScreenCaptureResult, frontmost: FrontmostWindowInfo?) {
        if let old = latestGeometry, old != result.geometry {
            overlay.clearAll()
        }
        latestGeometry = result.geometry
        overlay.updateGeometry(result.geometry)
        snapshotGeneration += 1
        latestSnapshot = TargetSnapshot(
            frontmost: frontmost,
            displayID: result.geometry.displayID,
            displayBounds: result.geometry.cgBounds,
            pixelWidth: result.geometry.pixelWidth,
            pixelHeight: result.geometry.pixelHeight,
            capturedAt: Date(),
            generation: snapshotGeneration
        )
    }

    private func refreshSnapshotFrontmost() async {
        guard let snapshot = latestSnapshot else { return }
        let frontmost = await TargetEnvironment.currentFrontmost()
        snapshotGeneration += 1
        latestSnapshot = TargetSnapshot(
            frontmost: frontmost,
            displayID: snapshot.displayID,
            displayBounds: snapshot.displayBounds,
            pixelWidth: snapshot.pixelWidth,
            pixelHeight: snapshot.pixelHeight,
            capturedAt: snapshot.capturedAt,
            generation: snapshotGeneration
        )
    }

    /// Validates pixel coordinates and the live target state (display, Glidepath's own windows, frontmost app,
    /// focused window frame) before a pointer or keyboard action. Throws `TargetGuardError` when stale.
    private func validateTarget(geometry: ScreenGeometry, pointerPixels: [CGPoint] = []) async throws {
        guard let snapshot = latestSnapshot else { throw TargetGuardError.noScreenshotContext }

        if let issue = TargetEnvironment.displayChangeMessage(displayID: snapshot.displayID, expectedBounds: snapshot.displayBounds) {
            throw TargetGuardError.displayChanged(issue)
        }

        for pixel in pointerPixels {
            if TargetEnvironment.pointIsCoveredByOwnWindow(geometry.cgPoint(pixel: pixel)) {
                throw TargetGuardError.coveredByGlidepath(x: Int(pixel.x.rounded()), y: Int(pixel.y.rounded()))
            }
        }

        guard let expected = snapshot.frontmost else { return }
        var probed = await TargetEnvironment.currentFrontmost()
        if probed == nil {
            try? await Task.sleep(nanoseconds: 120_000_000)
            probed = await TargetEnvironment.currentFrontmost()
        }
        guard let initialFrontmost = probed else { return }
        var current = initialFrontmost

        if current.pid == getpid() && expected.pid != getpid() {
            // Glidepath was activated for the approval card or Settings; focus normally returns to the target app
            // right after dismissal. Give activation a short window to finish before refusing.
            for _ in 0..<15 {
                try Task.checkCancellation()
                try? await Task.sleep(nanoseconds: 80_000_000)
                if let now = await TargetEnvironment.currentFrontmost(), now.pid != getpid() {
                    current = now
                    break
                }
            }
        }

        guard current.pid == expected.pid else {
            if current.pid == getpid() {
                throw TargetGuardError.glidepathStillFrontmost(expected: expected.appName)
            }
            throw TargetGuardError.frontmostAppChanged(expected: expected.appName, actual: current.appName)
        }

        if let expectedFrame = expected.windowFrame, let actualFrame = current.windowFrame,
           !TargetEnvironment.frameIsClose(expectedFrame, actualFrame) {
            throw TargetGuardError.windowChanged(
                app: expected.appName,
                expected: TargetEnvironment.describe(expectedFrame),
                actual: TargetEnvironment.describe(actualFrame)
            )
        }
    }

    private func checkedPixel(x: CGFloat, y: CGFloat, geometry: ScreenGeometry, label: String) throws -> CGPoint {
        let maxX = CGFloat(max(0, geometry.pixelWidth - 1))
        let maxY = CGFloat(max(0, geometry.pixelHeight - 1))
        let tolerance: CGFloat = 2
        guard x >= -tolerance, y >= -tolerance, x <= maxX + tolerance, y <= maxY + tolerance else {
            throw TargetGuardError.outsideScreenshot(
                label: label,
                x: Int(x.rounded()),
                y: Int(y.rounded()),
                width: geometry.pixelWidth,
                height: geometry.pixelHeight
            )
        }
        return CGPoint(x: min(max(0, x), maxX), y: min(max(0, y), maxY))
    }

    /// Where to scroll when the model did not give x/y: the existing cursor position, otherwise a point inside
    /// the frontmost window (if it lies on the captured display), skipping any point covered by Glidepath's UI.
    private func defaultScrollPixel(geometry: ScreenGeometry) -> CGPoint {
        let maxX = CGFloat(max(0, geometry.pixelWidth - 1))
        let maxY = CGFloat(max(0, geometry.pixelHeight - 1))
        func clamp(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(0, point.x), maxX), y: min(max(0, point.y), maxY))
        }
        var candidates: [CGPoint] = []
        if let cursor = overlay.cursorPixel {
            candidates.append(clamp(cursor))
        }
        if let frame = latestSnapshot?.frontmost?.windowFrame, geometry.scaleX > 0, geometry.scaleY > 0 {
            let centerX = (frame.midX - geometry.cgBounds.minX) / geometry.scaleX
            let centerY = (frame.midY - geometry.cgBounds.minY) / geometry.scaleY
            if centerX >= 0, centerY >= 0, centerX <= maxX, centerY <= maxY {
                candidates.append(clamp(CGPoint(x: centerX, y: centerY)))
                let lower = centerY + (frame.height / geometry.scaleY) * 0.25
                candidates.append(clamp(CGPoint(x: centerX, y: lower)))
            }
        }
        let displayCenter = CGPoint(x: maxX / 2, y: maxY / 2)
        candidates.append(displayCenter)
        candidates.append(clamp(CGPoint(x: displayCenter.x, y: displayCenter.y + 140)))
        let ownFrames = TargetEnvironment.ownInteractiveWindowFrames()
        for candidate in candidates {
            let cgPoint = geometry.cgPoint(pixel: candidate)
            if !ownFrames.contains(where: { $0.insetBy(dx: -2, dy: -2).contains(cgPoint) }) {
                return candidate
            }
        }
        return displayCenter
    }

    // MARK: - Tool execution

    func execute(_ call: ToolCall) async throws -> ToolExecutionResult {
        do {
            return try await perform(call)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as TargetGuardError {
            let detail = error.errorDescription ?? "the screen state no longer matches your screenshot."
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "Action not performed — \(detail) Nothing was \(Self.actionNoun(for: call.name)). A fresh screenshot is attached below; inspect it and re-plan with the current screen state.",
                isError: true,
                screenChanged: true
            )
        } catch let error as ToolToolError {
            let message = error.errorDescription ?? "Invalid tool arguments."
            return ToolExecutionResult(toolCallID: call.id, output: "\(call.name) failed: \(message)", isError: true)
        } catch {
            let message = error.localizedDescription
            let interactive = Self.interactiveTools.contains(call.name)
            return ToolExecutionResult(toolCallID: call.id, output: "\(call.name) failed: \(message)", isError: true, screenChanged: interactive)
        }
    }

    private static func actionNoun(for toolName: String) -> String {
        switch toolName {
        case AgentToolName.click: return "clicked"
        case AgentToolName.drag: return "dragged"
        case AgentToolName.scroll: return "scrolled"
        case AgentToolName.pressKey: return "pressed"
        case AgentToolName.typeText: return "typed"
        case AgentToolName.movePointer: return "moved"
        case AgentToolName.annotate: return "drawn"
        default: return "performed"
        }
    }

    private func perform(_ call: ToolCall) async throws -> ToolExecutionResult {
        guard let args = call.argumentObject else {
            throw ToolToolError.invalidArguments("Arguments must be a JSON object.")
        }
        let settings = settingsProvider()

        switch call.name {
        case AgentToolName.takeScreenshot:
            let captured = try await captureSettledEncoded()
            let result = captured.result
            recordCapture(result, frontmost: captured.frontmost)
            let width = result.image.width ?? 0
            let height = result.image.height ?? 0
            let note = args["note"]?.stringValue
            var output = "Fresh screenshot attached (\(width)x\(height) pixels). Coordinates use this image."
            if let note, !note.isEmpty { output += " Note: \(note)" }
            return ToolExecutionResult(toolCallID: call.id, output: output, images: [result.image], screenChanged: false)

        case AgentToolName.movePointer:
            let geometry = try await requireScreenshotGeometry()
            let point = try checkedPixel(x: try number(args, "x"), y: try number(args, "y"), geometry: geometry, label: "pointer target")
            try await validateTarget(geometry: geometry, pointerPixels: [point])
            try await input.movePointer(pixelX: point.x, pixelY: point.y, in: geometry)
            return ToolExecutionResult(toolCallID: call.id, output: "Moved the pointer to (\(fmt(point.x)), \(fmt(point.y))).", screenChanged: false)

        case AgentToolName.click:
            let geometry = try await requireScreenshotGeometry()
            let point = try checkedPixel(x: try number(args, "x"), y: try number(args, "y"), geometry: geometry, label: "click target")
            let button = (args["button"]?.stringValue ?? "left").lowercased()
            let clicks = min(3, max(1, args["clicks"]?.intValue ?? 1))
            let modifiers = args["modifiers"]?.arrayValue?.compactMap(\.stringValue) ?? []
            try await validateTarget(geometry: geometry, pointerPixels: [point])
            try await input.click(pixelX: point.x, pixelY: point.y, button: button, clicks: clicks, modifiers: modifiers, in: geometry)
            let clickPhrase = clicks > 1 ? "\(clicks)× " : ""
            var output = "\(clickPhrase)\(button) click at (\(fmt(point.x)), \(fmt(point.y))) pixels."
            if !modifiers.isEmpty { output += " Modifiers: \(modifiers.joined(separator: "+"))." }
            return ToolExecutionResult(toolCallID: call.id, output: output, screenChanged: true)

        case AgentToolName.drag:
            let geometry = try await requireScreenshotGeometry()
            let start = try checkedPixel(x: try number(args, "from_x"), y: try number(args, "from_y"), geometry: geometry, label: "drag start")
            let end = try checkedPixel(x: try number(args, "to_x"), y: try number(args, "to_y"), geometry: geometry, label: "drag end")
            let duration = args["duration_ms"]?.intValue
            let button = (args["button"]?.stringValue ?? "left").lowercased()
            let modifiers = args["modifiers"]?.arrayValue?.compactMap(\.stringValue) ?? []
            try await validateTarget(geometry: geometry, pointerPixels: [start])
            try await input.drag(
                fromX: start.x,
                fromY: start.y,
                toX: end.x,
                toY: end.y,
                durationMs: duration,
                button: button,
                modifiers: modifiers,
                in: geometry
            )
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "Dragged from (\(fmt(start.x)), \(fmt(start.y))) to (\(fmt(end.x)), \(fmt(end.y))) pixels.",
                screenChanged: true
            )

        case AgentToolName.scroll:
            let geometry = try await requireScreenshotGeometry()
            let direction = (args["direction"]?.stringValue ?? "down").lowercased()
            let amount = min(40, max(1, args["amount"]?.intValue ?? 5))
            let explicitX = try optionalNumber(args, "x")
            let explicitY = try optionalNumber(args, "y")
            if (explicitX == nil) != (explicitY == nil) {
                throw ToolToolError.invalidArguments("Provide both \"x\" and \"y\" for scroll, or leave both out.")
            }
            let scrollPoint: CGPoint
            if let x = explicitX, let y = explicitY {
                scrollPoint = try checkedPixel(x: x, y: y, geometry: geometry, label: "scroll position")
            } else {
                scrollPoint = defaultScrollPixel(geometry: geometry)
            }
            try await validateTarget(geometry: geometry, pointerPixels: [scrollPoint])
            try await input.scroll(direction: direction, amount: amount, pixelX: scrollPoint.x, pixelY: scrollPoint.y, in: geometry)
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "Scrolled \(direction) \(amount) line\(amount == 1 ? "" : "s") at (\(fmt(scrollPoint.x)), \(fmt(scrollPoint.y))).",
                screenChanged: true
            )

        case AgentToolName.pressKey:
            guard let key = args["key"]?.stringValue, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolToolError.invalidArguments("Missing \"key\".")
            }
            let modifiers = args["modifiers"]?.arrayValue?.compactMap(\.stringValue) ?? []
            let geometry = try await requireScreenshotGeometry()
            try await validateTarget(geometry: geometry)
            try await input.pressKey(key, modifiers: modifiers)
            var output = "Pressed \(key)."
            if !modifiers.isEmpty { output = "Pressed \(modifiers.joined(separator: "+"))+\(key)." }
            return ToolExecutionResult(toolCallID: call.id, output: output, screenChanged: true)

        case AgentToolName.typeText:
            guard let text = args["text"]?.stringValue else {
                throw ToolToolError.invalidArguments("Missing \"text\".")
            }
            guard !text.isEmpty else {
                throw ToolToolError.invalidArguments("\"text\" must not be empty.")
            }
            let geometry = try await requireScreenshotGeometry()
            try await validateTarget(geometry: geometry)
            try await input.typeText(text)
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "Typed \(text.count) character\(text.count == 1 ? "" : "s") into the focused field.",
                screenChanged: true
            )

        case AgentToolName.focusApp:
            guard let app = args["app"]?.stringValue, !app.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolToolError.invalidArguments("Missing \"app\".")
            }
            let message = try await input.focusApp(app)
            await refreshSnapshotFrontmost()
            return ToolExecutionResult(toolCallID: call.id, output: message, screenChanged: true)

        case AgentToolName.runCommand:
            guard let command = args["command"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !command.isEmpty else {
                throw ToolToolError.invalidArguments("Missing \"command\".")
            }
            let timeoutMs = min(60_000, max(500, args["timeout_ms"]?.intValue ?? 15_000))
            let background = args["background"]?.boolValue ?? false
            if background {
                do {
                    let job = try ShellJobStore.shared.start(command: command)
                    return ToolExecutionResult(
                        toolCallID: call.id,
                        output: "Started background command \(job.id) (pid \(job.pid)): \(command)\nUse check_command with id=\"\(job.id)\" to read its status and output, or stop=true to terminate it.",
                        screenChanged: false
                    )
                } catch {
                    throw ToolToolError.invalidArguments("Could not start background command: \(error.localizedDescription)")
                }
            }
            let output = await Self.runShellCommand(command, timeoutMs: timeoutMs)
            return ToolExecutionResult(toolCallID: call.id, output: output, screenChanged: true)

        case AgentToolName.checkCommand:
            let rawID = args["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let jobID = (rawID?.isEmpty ?? true) ? nil : rawID
            let stop = args["stop"]?.boolValue ?? false
            let summary = ShellJobStore.shared.describe(id: jobID, stop: stop)
            return ToolExecutionResult(toolCallID: call.id, output: summary, screenChanged: false)

        case AgentToolName.listApps:
            return ToolExecutionResult(toolCallID: call.id, output: input.listRunningApps(), screenChanged: false)

        case AgentToolName.readUI:
            let filter = args["filter"]?.stringValue
            let maxElements = min(150, max(10, args["max_elements"]?.intValue ?? 80))
            let text = try AccessibilityReader.readFrontmost(filter: filter, maxElements: maxElements)
            var output = text
            if let expected = latestSnapshot?.frontmost, let current = await TargetEnvironment.currentFrontmost(), current.pid != expected.pid {
                output = "Note: the frontmost app is now “\(current.appName)”, but your latest screenshot was taken while “\(expected.appName)” was in front.\n" + text
            }
            return ToolExecutionResult(toolCallID: call.id, output: output, screenChanged: false)

        case AgentToolName.annotate:
            let geometry = try await requireScreenshotGeometry()
            if let snapshot = latestSnapshot,
               let issue = TargetEnvironment.displayChangeMessage(displayID: snapshot.displayID, expectedBounds: snapshot.displayBounds) {
                throw TargetGuardError.displayChanged(issue)
            }
            let annotation = try makeAnnotation(args: args, geometry: geometry)
            overlay.addAnnotation(annotation)
            let hasLabel = (annotation.label?.isEmpty == false) || (annotation.text?.isEmpty == false)
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "Drew a \(annotation.kind.rawValue) annotation\(hasLabel ? " with label" : "") on the user's screen.",
                screenChanged: false
            )

        case AgentToolName.clearAnnotations:
            overlay.clearAnnotations()
            return ToolExecutionResult(toolCallID: call.id, output: "Cleared all annotations.", screenChanged: false)

        case AgentToolName.takePhoto:
            return await takePhoto(call: call, args: args, settings: settings)

        case AgentToolName.wait:
            let requested = args["milliseconds"]?.intValue ?? 500
            let ms = min(5000, max(50, requested))
            try await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
            return ToolExecutionResult(toolCallID: call.id, output: "Waited \(ms) ms.", screenChanged: true)

        case AgentToolName.requestConfirmation:
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "request_confirmation is handled by the agent loop before tool execution.",
                isError: true
            )

        default:
            throw ToolToolError.unknownTool(call.name)
        }
    }

    // MARK: - Shell

    /// Runs a non-interactive zsh command with a timeout, returning the exit code plus captured stdout/stderr.
    private nonisolated static func runShellCommand(_ command: String, timeoutMs: Int) async -> String {
        await Task.detached(priority: .userInitiated) { () async -> String in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", command]
            var env = ProcessInfo.processInfo.environment
            let defaultPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            if let path = env["PATH"], !path.isEmpty {
                env["PATH"] = "\(defaultPath):\(path)"
            } else {
                env["PATH"] = defaultPath
            }
            env["TERM"] = "dumb"
            env["NO_COLOR"] = "1"
            process.environment = env
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe
            process.standardInput = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                return "Could not run command: \(error.localizedDescription)"
            }
            let outHandle = stdoutPipe.fileHandleForReading
            let errHandle = stderrPipe.fileHandleForReading
            let readLock = NSLock()
            var outData = Data()
            var errData = Data()
            let readGroup = DispatchGroup()
            readGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = outHandle.readDataToEndOfFile()
                readLock.lock(); outData = data; readLock.unlock()
                readGroup.leave()
            }
            readGroup.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                let data = errHandle.readDataToEndOfFile()
                readLock.lock(); errData = data; readLock.unlock()
                readGroup.leave()
            }
            let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeoutMs) * 1_000_000
            var timedOut = false
            while process.isRunning {
                if DispatchTime.now().uptimeNanoseconds >= deadline {
                    timedOut = true
                    process.terminate()
                    break
                }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            process.waitUntilExit()
            if readGroup.wait(timeout: .now() + 0.5) == .timedOut {
                // A background child inherited the pipe; close our ends so the readers can finish.
                outHandle.closeFile()
                errHandle.closeFile()
                _ = readGroup.wait(timeout: .now() + 0.5)
            }
            readLock.lock()
            let out = outData
            let err = errData
            readLock.unlock()
            let outText = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let errText = String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            var combined = ""
            if !outText.isEmpty { combined = outText }
            if !errText.isEmpty {
                combined += (combined.isEmpty ? "" : "\n") + "stderr: " + errText
            }
            let limit = 12_000
            if combined.count > limit {
                combined = String(combined.prefix(limit)) + "\n… truncated"
            }
            var header = "exit code \(process.terminationStatus)"
            if timedOut { header += " (timed out after \(timeoutMs) ms)" }
            return combined.isEmpty ? header + " — no output" : header + "\n" + combined
        }.value
    }

    // MARK: - Camera

    private func takePhoto(call: ToolCall, args: [String: JSONValue], settings: AppSettings) async -> ToolExecutionResult {
        // Hard gate: the user's instruction must explicitly ask for a camera photo. Never open the camera otherwise.
        guard CameraIntent.requestsPhoto(activeInstruction) else {
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "take_photo was blocked: the user's current request did not explicitly ask for a camera photo. Do not use the camera. Continue with the screen, or ask the user if they want a camera photo.",
                isError: true
            )
        }

        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var authorized = status == .authorized
        if status == .notDetermined {
            // The user explicitly asked for a photo, so this is the one place Glidepath requests camera access.
            authorized = await PermissionService.requestCamera()
        }
        guard authorized else {
            return ToolExecutionResult(
                toolCallID: call.id,
                output: "take_photo failed: camera access is not granted. Ask the user to enable Camera for Glidepath in System Settings → Privacy & Security → Camera.",
                isError: true
            )
        }

        let quality = min(1.0, max(0.4, settings.camera.jpegQuality))
        do {
            let photo = try await camera.captureJPEG(
                deviceUniqueID: settings.camera.deviceUniqueID,
                quality: quality,
                keepWarm: settings.camera.keepWarm
            )
            let attachment = ImageAttachment(
                mimeType: "image/jpeg",
                data: photo.data,
                width: photo.width,
                height: photo.height,
                source: .webcam,
                label: "Camera photo"
            )
            onPhotoCaptured(photo)

            let modelRequestedSave = args["save"]?.boolValue ?? false
            let shouldSave = CameraIntent.shouldSavePhoto(modelRequestedSave: modelRequestedSave, instruction: activeInstruction)
            var output = "Photo captured from \(photo.deviceName) (\(photo.width)x\(photo.height)) and attached to the conversation."
            if shouldSave {
                do {
                    let url = try PhotoFileSaver.saveJPEG(photo.data)
                    output += " Saved to \(url.path)."
                } catch {
                    output += " The user asked to save it, but saving to ~/Pictures/Glidepath failed: \(error.localizedDescription)"
                }
            } else {
                output += " It was not saved to disk because the user did not ask to save it; tell them they can ask you to save it if they want a copy."
            }
            return ToolExecutionResult(toolCallID: call.id, output: output, images: [attachment], screenChanged: false)
        } catch {
            return ToolExecutionResult(toolCallID: call.id, output: "take_photo failed: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: - Annotations

    private func makeAnnotation(args: [String: JSONValue], geometry: ScreenGeometry) throws -> OverlayAnnotation {
        let kindRaw = (args["kind"]?.stringValue ?? "").lowercased()
        let allowedColors: Set<String> = ["orange", "red", "yellow", "green", "blue", "white"]
        let requestedColor = (args["color"]?.stringValue ?? "orange").lowercased()
        let color = allowedColors.contains(requestedColor) ? requestedColor : "orange"
        let label = args["label"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        let text = args["text"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }

        switch kindRaw {
        case "circle", "rectangle":
            guard let kind = OverlayAnnotationKind(rawValue: kindRaw) else {
                throw ToolToolError.invalidArguments("Unknown annotation kind \"\(kindRaw)\".")
            }
            let x = try number(args, "x")
            let y = try number(args, "y")
            let width = try number(args, "width")
            let height = try number(args, "height")
            return OverlayAnnotation(
                kind: kind,
                displayID: geometry.displayID,
                points: [CGPoint(x: x, y: y), CGPoint(x: x + width, y: y + height)],
                label: label,
                colorName: color
            )

        case "arrow":
            let fromX = try number(args, "from_x")
            let fromY = try number(args, "from_y")
            let toX = try number(args, "to_x")
            let toY = try number(args, "to_y")
            return OverlayAnnotation(
                kind: .arrow,
                displayID: geometry.displayID,
                points: [CGPoint(x: fromX, y: fromY), CGPoint(x: toX, y: toY)],
                label: label,
                colorName: color
            )

        case "text":
            guard let text, !text.isEmpty else {
                throw ToolToolError.invalidArguments("A text annotation requires a non-empty \"text\".")
            }
            let x = try number(args, "x")
            let y = try number(args, "y")
            return OverlayAnnotation(
                kind: .text,
                displayID: geometry.displayID,
                points: [CGPoint(x: x, y: y)],
                text: text,
                label: label,
                colorName: color
            )

        case "pointer":
            let x = try number(args, "x")
            let y = try number(args, "y")
            return OverlayAnnotation(
                kind: .pointer,
                displayID: geometry.displayID,
                points: [CGPoint(x: x, y: y)],
                label: label,
                colorName: color
            )

        case "freehand":
            guard let rawPoints = args["points"]?.arrayValue, !rawPoints.isEmpty else {
                throw ToolToolError.invalidArguments("A freehand annotation requires \"points\": [[x,y], ...].")
            }
            var points: [CGPoint] = []
            for raw in rawPoints {
                guard let pair = raw.arrayValue, pair.count >= 2,
                      let px = pair[0].doubleValue, let py = pair[1].doubleValue else {
                    throw ToolToolError.invalidArguments("Each freehand point must be [x, y].")
                }
                points.append(CGPoint(x: px, y: py))
            }
            return OverlayAnnotation(
                kind: .freehand,
                displayID: geometry.displayID,
                points: points,
                label: label,
                colorName: color
            )

        default:
            throw ToolToolError.invalidArguments("Unsupported annotation kind \"\(kindRaw)\". Use circle, rectangle, arrow, text, pointer, or freehand.")
        }
    }

    // MARK: - Argument helpers

    private func number(_ args: [String: JSONValue], _ key: String) throws -> CGFloat {
        guard let value = args[key]?.doubleValue, value.isFinite else {
            throw ToolToolError.invalidArguments("Missing or invalid number \"\(key)\".")
        }
        return CGFloat(value)
    }

    private func optionalNumber(_ args: [String: JSONValue], _ key: String) throws -> CGFloat? {
        guard let raw = args[key], !raw.isNull else { return nil }
        guard let value = raw.doubleValue, value.isFinite else {
            throw ToolToolError.invalidArguments("Invalid number \"\(key)\".")
        }
        return CGFloat(value)
    }

    private func fmt(_ value: CGFloat) -> String {
        String(Int(value.rounded()))
    }
}

/// Sendable seam handed to GlidepathCore's AgentLoop. Every call hops to the main actor.
final class MacToolExecutor: AgentToolExecutor, Sendable {
    private let core: MacToolCore

    init(core: MacToolCore) {
        self.core = core
    }

    func execute(_ call: ToolCall) async throws -> ToolExecutionResult {
        try await core.execute(call)
    }

    func captureContext(includeScreenshot: Bool, forceScreenshot: Bool) async throws -> TurnContext? {
        try await core.captureContext(includeScreenshot: includeScreenshot, forceScreenshot: forceScreenshot)
    }

    func captureInitialContext() async throws -> TurnContext? {
        try await core.captureInitialContext()
    }
}
