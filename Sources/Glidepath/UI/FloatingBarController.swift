import AppKit
import Combine
import SwiftUI

private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Owns the borderless, non-activating top-center panel that hosts `FloatingBarView`.
/// Handles top-center placement, drag-to-corner collapsing, content-size tracking, and typing focus.
///
/// `@Published` emits in `willSet`, so the controller caches the latest layout inputs from each publisher
/// instead of reading them back from the model inside the sink.
@MainActor
final class FloatingBarController: NSObject, NSWindowDelegate {
    private struct LayoutState {
        var visible: Bool
        var collapsed: Bool
        var corner: BarCorner
        var contentSize: CGSize
    }

    private let model: AppModel
    private let panel: FloatingPanel
    private let hostingView: NSHostingView<FloatingBarView>
    private var cancellables = Set<AnyCancellable>()
    private var layout: LayoutState
    private var anchoredScreen: NSScreen?
    private var hasPositioned = false
    private var programmaticUntil = Date.distantPast
    private var finalizeTask: Task<Void, Never>?
    private var pendingSnapTask: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        self.panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 764, height: 108),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.hostingView = NSHostingView(rootView: FloatingBarView(model: model, voice: model.voice))
        self.layout = LayoutState(
            visible: model.isBarVisible,
            collapsed: model.isBarCollapsed,
            corner: model.dockCorner,
            contentSize: model.barContentSize
        )
        super.init()
        configurePanel()
        configureSubscriptions()
    }

    // MARK: - Setup

    private func configurePanel() {
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .utilityWindow
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.acceptsMouseMovedEvents = true
        panel.delegate = self
        panel.contentView = hostingView
        hostingView.wantsLayer = true
    }

    private func configureSubscriptions() {
        model.$isBarVisible
            .removeDuplicates()
            .sink { [weak self] visible in
                guard let self else { return }
                self.layout.visible = visible
                self.visibilityChanged(visible)
            }
            .store(in: &cancellables)

        model.$isBarCollapsed
            .removeDuplicates()
            .sink { [weak self] collapsed in
                guard let self else { return }
                self.layout.collapsed = collapsed
                self.contentLayoutChanged(animated: true)
            }
            .store(in: &cancellables)

        model.$dockCorner
            .removeDuplicates()
            .sink { [weak self] corner in
                guard let self else { return }
                self.layout.corner = corner
                self.contentLayoutChanged(animated: true)
            }
            .store(in: &cancellables)

        model.$barContentSize
            .removeDuplicates()
            .sink { [weak self] size in
                guard let self else { return }
                self.layout.contentSize = size
                self.contentLayoutChanged(animated: false)
            }
            .store(in: &cancellables)

        model.$focusTypingRequest
            .dropFirst()
            .sink { [weak self] _ in
                self?.focusTypingField()
            }
            .store(in: &cancellables)

        model.$isRunning
            .removeDuplicates()
            .filter { $0 }
            .sink { [weak self] _ in
                self?.releaseKeyboardFocus()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.screensChanged()
            }
            .store(in: &cancellables)
    }

    // MARK: - Visibility & layout

    private func visibilityChanged(_ visible: Bool) {
        if visible {
            if !hasPositioned {
                hasPositioned = true
                snap(animated: false)
            }
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    private func contentLayoutChanged(animated: Bool) {
        guard layout.visible else { return }
        // Never fight the user while they are dragging the bar.
        if NSEvent.pressedMouseButtons != 0 {
            pendingSnapTask?.cancel()
            pendingSnapTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                guard let self, NSEvent.pressedMouseButtons == 0 else { return }
                self.snap(animated: false)
            }
            return
        }
        pendingSnapTask?.cancel()
        snap(animated: animated && hasPositioned)
    }

    private func currentContentSize() -> CGSize {
        let size = layout.contentSize
        if size.width > 1, size.height > 1, size.width.isFinite, size.height.isFinite {
            return size
        }
        let margin = FloatingBarMetrics.shadowMargin * 2
        return layout.collapsed
            ? CGSize(width: 150 + margin, height: 36 + margin)
            : CGSize(width: FloatingBarMetrics.cardWidth + margin, height: 60 + margin)
    }

    private func targetScreen() -> NSScreen? {
        if let anchored = anchoredScreen {
            if let match = NSScreen.screens.first(where: { Self.displayID(of: $0) == Self.displayID(of: anchored) }) {
                return match
            }
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func targetFrame(for size: CGSize, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let margin = FloatingBarMetrics.shadowMargin
        let width = size.width.rounded()
        let height = size.height.rounded()
        // The visible card's top edge sits slightly below the top of the visible frame; the transparent
        // shadow margin extends above it at status-bar level, so the top edge stays anchored while height changes.
        let top = (visible.maxY - FloatingBarMetrics.topGap + margin).rounded()
        var x: CGFloat
        if layout.collapsed {
            switch layout.corner {
            case .topLeft:
                x = visible.minX + FloatingBarMetrics.sideGap - margin
            case .topRight, .center:
                x = visible.maxX - FloatingBarMetrics.sideGap - width + margin
            }
        } else {
            x = visible.midX - width / 2
        }
        return NSRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height)
    }

    private func snap(animated: Bool) {
        guard layout.visible, let screen = targetScreen() else { return }
        let size = currentContentSize()
        let frame = targetFrame(for: size, on: screen)
        guard frame.width > 20, frame.height > 20 else { return }
        if abs(panel.frame.minX - frame.minX) < 0.25,
           abs(panel.frame.minY - frame.minY) < 0.25,
           abs(panel.frame.width - frame.width) < 0.25,
           abs(panel.frame.height - frame.height) < 0.25 {
            return
        }
        programmaticUntil = Date().addingTimeInterval(animated ? 0.45 : 0.06)
        panel.setFrame(frame, display: true, animate: animated)
    }

    private func screensChanged() {
        refreshAnchoredScreen()
        if NSEvent.pressedMouseButtons == 0 {
            snap(animated: false)
        }
    }

    private func refreshAnchoredScreen() {
        guard let anchored = anchoredScreen else { return }
        let id = Self.displayID(of: anchored)
        anchoredScreen = NSScreen.screens.first(where: { Self.displayID(of: $0) == id })
    }

    private static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    // MARK: - Dragging & docking

    func windowDidMove(_ notification: Notification) {
        guard Date() >= programmaticUntil else { return }
        scheduleFinalizeDrop()
    }

    private func scheduleFinalizeDrop() {
        finalizeTask?.cancel()
        finalizeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled, let self else { return }
            if NSEvent.pressedMouseButtons != 0 {
                self.scheduleFinalizeDrop()
                return
            }
            self.finalizeDrop()
        }
    }

    private func finalizeDrop() {
        guard let screen = panel.screen ?? targetScreen() else { return }
        anchoredScreen = screen
        refreshAnchoredScreen()
        let visible = screen.visibleFrame
        let margin = FloatingBarMetrics.shadowMargin
        let card = panel.frame.insetBy(dx: margin, dy: margin)
        let nearTop = card.maxY >= visible.maxY - 150

        if layout.collapsed {
            let nearLeft = card.midX <= visible.minX + 170
            let nearRight = card.midX >= visible.maxX - 170
            if nearTop && nearLeft {
                model.collapseBar(to: .topLeft)
            } else if nearTop && nearRight {
                model.collapseBar(to: .topRight)
            } else {
                model.expandBar()
            }
        } else {
            let nearLeftEdge = card.minX <= visible.minX + 90
            let nearRightEdge = card.maxX >= visible.maxX - 90
            if nearTop && nearLeftEdge {
                model.collapseBar(to: .topLeft)
            } else if nearTop && nearRightEdge {
                model.collapseBar(to: .topRight)
            } else {
                model.expandBar()
            }
        }
        // Snap even when the published collapse state did not change (e.g. dropped in the middle of the screen).
        snap(animated: true)
    }

    // MARK: - Keyboard focus

    private func focusTypingField() {
        guard layout.visible else { return }
        if layout.collapsed {
            model.expandBar()
        }
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func releaseKeyboardFocus() {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        panel.resignKey()
    }
}
