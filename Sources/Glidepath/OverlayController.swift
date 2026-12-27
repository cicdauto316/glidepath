import AppKit
import CoreGraphics
import Foundation

enum OverlayAnnotationKind: String, Sendable {
    case circle
    case rectangle
    case arrow
    case text
    case pointer
    case freehand
}

/// A model-drawn annotation stored in the pixel coordinate space of the latest screenshot.
struct OverlayAnnotation: Identifiable, Equatable, Sendable {
    let id: UUID
    var kind: OverlayAnnotationKind
    var displayID: CGDirectDisplayID
    var points: [CGPoint]
    var text: String?
    var label: String?
    var colorName: String

    init(
        id: UUID = UUID(),
        kind: OverlayAnnotationKind,
        displayID: CGDirectDisplayID,
        points: [CGPoint],
        text: String? = nil,
        label: String? = nil,
        colorName: String = "orange"
    ) {
        self.id = id
        self.kind = kind
        self.displayID = displayID
        self.points = points
        self.text = text
        self.label = label
        self.colorName = colorName
    }
}

private final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class OverlayView: NSView {
    weak var controller: OverlayController?
    let displayID: CGDirectDisplayID

    init(frame: NSRect, displayID: CGDirectDisplayID, controller: OverlayController) {
        self.displayID = displayID
        self.controller = controller
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller,
              let geometry = controller.geometry,
              geometry.displayID == displayID,
              let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(bounds)
        let annotations = controller.annotations.filter { $0.displayID == displayID }
        let cursor = controller.cursorPixel
        guard !annotations.isEmpty || cursor != nil else { return }
        OverlayRenderer.draw(
            geometry: geometry,
            annotations: annotations,
            cursorPixel: cursor,
            in: bounds,
            context: context
        )
    }
}

@MainActor
final class OverlayController {
    fileprivate var geometry: ScreenGeometry?
    private(set) var cursorPixel: CGPoint?
    fileprivate var annotations: [OverlayAnnotation] = []

    private var windows: [CGDirectDisplayID: OverlayPanel] = [:]
    private var views: [CGDirectDisplayID: OverlayView] = [:]
    private var hiddenCursorDisplays: Set<CGDirectDisplayID> = []

    init() {
        ensureWindows()
    }

    func updateGeometry(_ geometry: ScreenGeometry) {
        self.geometry = geometry
        ensureWindows()
        updateVisibility()
    }

    func setCursor(pixel: CGPoint, geometry newGeometry: ScreenGeometry? = nil) {
        if let newGeometry { self.geometry = newGeometry }
        cursorPixel = pixel
        ensureWindows()
        if let geometry {
            hideHardwareCursorIfNeeded(displayID: geometry.displayID)
        }
        updateVisibility()
    }

    /// Hides the overlay cursor and restores the hardware cursor while keeping annotations on screen.
    func hideCursor() {
        cursorPixel = nil
        restoreHardwareCursor()
        updateVisibility()
    }

    func addAnnotation(_ annotation: OverlayAnnotation) {
        annotations.append(annotation)
        ensureWindows()
        updateVisibility()
    }

    func clearAnnotations() {
        guard !annotations.isEmpty else { return }
        annotations.removeAll()
        updateVisibility()
    }

    func clearAll() {
        annotations.removeAll()
        cursorPixel = nil
        restoreHardwareCursor()
        updateVisibility()
    }

    func refreshScreens() {
        ensureWindows()
        updateVisibility()
    }

    func showOverlayWindowIDs() -> [CGWindowID] {
        windows.values.compactMap { window in
            window.windowNumber > 0 ? CGWindowID(window.windowNumber) : nil
        }
    }

    // MARK: - Cursor visibility

    private func hideHardwareCursorIfNeeded(displayID: CGDirectDisplayID) {
        guard !hiddenCursorDisplays.contains(displayID) else { return }
        if CGDisplayHideCursor(displayID) == .success {
            hiddenCursorDisplays.insert(displayID)
        }
    }

    func restoreHardwareCursor() {
        for displayID in hiddenCursorDisplays {
            CGDisplayShowCursor(displayID)
        }
        hiddenCursorDisplays.removeAll()
    }

    // MARK: - Windows

    private func ensureWindows() {
        var screenByDisplay: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let id = ScreenCaptureService.displayID(for: screen) {
                screenByDisplay[id] = screen
            }
        }

        for (id, window) in windows where screenByDisplay[id] == nil {
            window.orderOut(nil)
            windows.removeValue(forKey: id)
            views.removeValue(forKey: id)
        }

        for (id, screen) in screenByDisplay {
            if let window = windows[id], let view = views[id] {
                if window.frame != screen.frame {
                    window.setFrame(screen.frame, display: true)
                    view.frame = NSRect(origin: .zero, size: screen.frame.size)
                }
                continue
            }
            let window = OverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            let view = OverlayView(frame: NSRect(origin: .zero, size: screen.frame.size), displayID: id, controller: self)
            window.contentView = view
            windows[id] = window
            views[id] = view
        }
    }

    private func updateVisibility() {
        var needed = Set<CGDirectDisplayID>()
        if cursorPixel != nil, let geometry {
            needed.insert(geometry.displayID)
        }
        for annotation in annotations {
            needed.insert(annotation.displayID)
        }
        for (id, window) in windows {
            if needed.contains(id) {
                window.orderFrontRegardless()
                views[id]?.needsDisplay = true
            } else {
                window.orderOut(nil)
            }
        }
    }
}

// MARK: - Drawing

@MainActor
private enum OverlayRenderer {
    static func color(named name: String) -> NSColor {
        switch name.lowercased() {
        case "red": return NSColor(srgbRed: 1.0, green: 0.27, blue: 0.24, alpha: 1)
        case "yellow": return NSColor(srgbRed: 1.0, green: 0.82, blue: 0.18, alpha: 1)
        case "green": return NSColor(srgbRed: 0.24, green: 0.86, blue: 0.45, alpha: 1)
        case "blue": return NSColor(srgbRed: 0.25, green: 0.60, blue: 1.0, alpha: 1)
        case "white": return NSColor(srgbRed: 0.96, green: 0.97, blue: 1.0, alpha: 1)
        default: return NSColor(srgbRed: 1.0, green: 0.48, blue: 0.10, alpha: 1)
        }
    }

    static func draw(
        geometry: ScreenGeometry,
        annotations: [OverlayAnnotation],
        cursorPixel: CGPoint?,
        in bounds: NSRect,
        context: CGContext
    ) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scaleX = bounds.width / CGFloat(max(1, geometry.pixelWidth))
        let scaleY = bounds.height / CGFloat(max(1, geometry.pixelHeight))
        func map(_ point: CGPoint) -> CGPoint {
            CGPoint(x: point.x * scaleX, y: point.y * scaleY)
        }

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        _ = context

        for annotation in annotations {
            drawAnnotation(annotation, map: map, bounds: bounds)
        }
        if let cursorPixel {
            drawCursor(at: map(cursorPixel))
        }
    }

    private static func drawAnnotation(
        _ annotation: OverlayAnnotation,
        map: (CGPoint) -> CGPoint,
        bounds: NSRect
    ) {
        let color = color(named: annotation.colorName)
        let points = annotation.points.map(map)
        guard let first = points.first else { return }

        switch annotation.kind {
        case .circle:
            guard points.count >= 2 else { return }
            let rect = normalizedRect(points[0], points[1])
            let path = NSBezierPath(ovalIn: rect)
            stroke(path, color: color, width: 3.5)
            if let label = annotation.label, !label.isEmpty {
                drawLabel(label, at: CGPoint(x: rect.minX, y: max(4, rect.minY - 34)), color: color, bounds: bounds)
            }

        case .rectangle:
            guard points.count >= 2 else { return }
            let rect = normalizedRect(points[0], points[1])
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            stroke(path, color: color, width: 3.5)
            if let label = annotation.label, !label.isEmpty {
                drawLabel(label, at: CGPoint(x: rect.minX, y: max(4, rect.minY - 34)), color: color, bounds: bounds)
            }

        case .arrow:
            guard points.count >= 2 else { return }
            let start = points[0]
            let end = points[1]
            let dx = end.x - start.x
            let dy = end.y - start.y
            let angle = atan2(dy, dx)
            let headLength: CGFloat = 18
            let spread: CGFloat = 0.48
            let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.72, y: end.y - sin(angle) * headLength * 0.72)
            let line = NSBezierPath()
            line.move(to: start)
            line.line(to: shaftEnd)
            line.lineCapStyle = .round
            stroke(line, color: color, width: 3.8)

            let head = NSBezierPath()
            head.move(to: end)
            head.line(to: CGPoint(x: end.x - cos(angle - spread) * headLength, y: end.y - sin(angle - spread) * headLength))
            head.line(to: CGPoint(x: end.x - cos(angle + spread) * headLength, y: end.y - sin(angle + spread) * headLength))
            head.close()
            fillWithShadow(head, color: color, strokeColor: NSColor.black.withAlphaComponent(0.55), strokeWidth: 2)
            if let label = annotation.label, !label.isEmpty {
                drawLabel(label, at: CGPoint(x: end.x + 14, y: max(4, end.y - 38)), color: color, bounds: bounds)
            }

        case .pointer:
            let center = first
            let ringRect = CGRect(x: center.x - 23, y: center.y - 23, width: 46, height: 46)
            let ring = NSBezierPath(ovalIn: ringRect)
            stroke(ring, color: color, width: 3.2)
            let tick = NSBezierPath()
            let inner: CGFloat = 13
            let outer: CGFloat = 31
            tick.move(to: CGPoint(x: center.x - outer, y: center.y)); tick.line(to: CGPoint(x: center.x - inner, y: center.y))
            tick.move(to: CGPoint(x: center.x + inner, y: center.y)); tick.line(to: CGPoint(x: center.x + outer, y: center.y))
            tick.move(to: CGPoint(x: center.x, y: center.y - outer)); tick.line(to: CGPoint(x: center.x, y: center.y - inner))
            tick.move(to: CGPoint(x: center.x, y: center.y + inner)); tick.line(to: CGPoint(x: center.x, y: center.y + outer))
            stroke(tick, color: color, width: 3.2)
            let dot = NSBezierPath(ovalIn: CGRect(x: center.x - 4.5, y: center.y - 4.5, width: 9, height: 9))
            fillWithShadow(dot, color: color, strokeColor: nil, strokeWidth: 0)
            if let label = annotation.label, !label.isEmpty {
                drawLabel(label, at: CGPoint(x: center.x + 30, y: max(4, center.y - 16)), color: color, bounds: bounds)
            }

        case .freehand:
            guard points.count >= 2 else {
                let dot = NSBezierPath(ovalIn: CGRect(x: first.x - 3.5, y: first.y - 3.5, width: 7, height: 7))
                fillWithShadow(dot, color: color, strokeColor: nil, strokeWidth: 0)
                return
            }
            let path = NSBezierPath()
            path.move(to: points[0])
            for point in points.dropFirst() { path.line(to: point) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            stroke(path, color: color, width: 3.5)
            if let label = annotation.label, !label.isEmpty {
                drawLabel(label, at: CGPoint(x: first.x + 12, y: max(4, first.y - 32)), color: color, bounds: bounds)
            }

        case .text:
            let text = annotation.text ?? annotation.label ?? ""
            guard !text.isEmpty else { return }
            drawLabel(text, at: first, color: color, bounds: bounds, fontSize: 15)
        }
    }

    private static func normalizedRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private static func stroke(_ path: NSBezierPath, color: NSColor, width: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 6
        shadow.shadowOffset = NSSize(width: 0, height: 2)
        shadow.set()
        NSColor.black.withAlphaComponent(0.55).setStroke()
        path.lineWidth = width + 4
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()

        color.setStroke()
        path.lineWidth = width
        path.stroke()
    }

    private static func fillWithShadow(_ path: NSBezierPath, color: NSColor, strokeColor: NSColor?, strokeWidth: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = NSSize(width: 0, height: 2)
        shadow.set()
        color.setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        if let strokeColor {
            strokeColor.setStroke()
            path.lineWidth = strokeWidth
            path.stroke()
        }
    }

    private static func drawLabel(
        _ text: String,
        at origin: CGPoint,
        color: NSColor,
        bounds: NSRect,
        fontSize: CGFloat = 14
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let maxWidth = min(340, max(120, bounds.width - 24))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let measured = attributed.boundingRect(
            with: CGSize(width: maxWidth, height: 220),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let textSize = CGSize(width: ceil(measured.width) + 1, height: ceil(measured.height) + 1)
        let padding = CGSize(width: 11, height: 7)
        let boxWidth = min(maxWidth, textSize.width) + padding.width * 2
        let boxHeight = textSize.height + padding.height * 2
        var x = origin.x
        var y = origin.y
        if x + boxWidth > bounds.width - 8 { x = max(8, bounds.width - boxWidth - 8) }
        if y + boxHeight > bounds.height - 8 { y = max(8, bounds.height - boxHeight - 8) }
        x = max(8, x)
        y = max(8, y)

        let rect = CGRect(x: x, y: y, width: boxWidth, height: boxHeight)
        let box = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: 3)
        shadow.set()
        NSColor(srgbRed: 0.045, green: 0.055, blue: 0.075, alpha: 0.93).setFill()
        box.fill()
        NSGraphicsContext.restoreGraphicsState()

        color.withAlphaComponent(0.95).setStroke()
        box.lineWidth = 1.6
        box.stroke()
        attributed.draw(
            with: CGRect(x: rect.minX + padding.width, y: rect.minY + padding.height, width: textSize.width, height: textSize.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
    }

    private static func drawCursor(at point: CGPoint) {
        let accent = color(named: "orange")
        let haloRect = CGRect(x: point.x - 19, y: point.y - 19, width: 38, height: 38)
        let halo = NSBezierPath(ovalIn: haloRect)
        accent.withAlphaComponent(0.22).setFill()
        halo.fill()
        accent.withAlphaComponent(0.85).setStroke()
        halo.lineWidth = 1.8
        halo.stroke()

        let scale: CGFloat = 1.18
        let raw: [(CGFloat, CGFloat)] = [
            (0, 0), (0, 17.5), (4.3, 13.4), (7.6, 21.0), (10.7, 19.6), (7.5, 12.1), (13.0, 12.1),
        ]
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: point.x + raw[0].0 * scale, y: point.y + raw[0].1 * scale))
        for (x, y) in raw.dropFirst() {
            arrow.line(to: CGPoint(x: point.x + x * scale, y: point.y + y * scale))
        }
        arrow.close()
        arrow.lineJoinStyle = .round

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: 3)
        shadow.set()
        accent.setFill()
        arrow.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.95).setStroke()
        arrow.lineWidth = 1.6
        arrow.stroke()
    }
}
