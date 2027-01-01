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
    /// Skydive-style reply textbox shown below the pill (never inside it, so the pill always stays small).
    private let replyPanel: NSPanel
    private let replyHostingView: NSHostingView<ReplyBubbleView>
    private var replyVisible = false
    private var measuredReplySize: CGSize = .zero
    private var replyUpdateScheduled = false
    /// Hiding the bar — or the auto-dismiss timer firing once an answer is delivered — dismisses the reply
    /// textbox. It stays dismissed when the pill is summoned again until new content arrives.
    private var replyDismissed = false
    private var replyAutoHideTask: Task<Void, Never>?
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
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.hostingView = NSHostingView(rootView: FloatingBarView(model: model, voice: model.voice))
        self.replyHostingView = NSHostingView(rootView: ReplyBubbleView(model: model))
        self.replyPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 388, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.layout = LayoutState(
            visible: model.isBarVisible,
            collapsed: model.isBarCollapsed,
            corner: model.dockCorner,
            contentSize: model.barContentSize
        )
        super.init()
        replyHostingView.rootView = ReplyBubbleView(model: model) { [weak self] size in
            guard let self, size.width > 1, size.height > 1, size != self.measuredReplySize else { return }
            self.measuredReplySize = size
            self.scheduleReplyUpdate()
        }
        configurePanel()
        configureSubscriptions()
    }

    // MARK: - Setup

    private func configurePanel() {
        // Only the floating surfaces use fixed ink colors; Settings keeps the user's appearance.
        panel.appearance = NSAppearance(named: .aqua)
        replyPanel.appearance = panel.appearance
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

        replyPanel.isFloatingPanel = true
        replyPanel.level = .statusBar
        replyPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        replyPanel.isOpaque = false
        replyPanel.backgroundColor = .clear
        replyPanel.hasShadow = false
        replyPanel.hidesOnDeactivate = false
        replyPanel.ignoresMouseEvents = true
        replyPanel.isMovable = false
        replyPanel.isReleasedWhenClosed = false
        replyPanel.animationBehavior = .utilityWindow
        replyPanel.contentView = replyHostingView
        replyHostingView.wantsLayer = true
    }

    private func configureSubscriptions() {
        model.$isBarVisible
            .removeDuplicates()
            .sink { [weak self] visible in
                guard let self else { return }
                self.layout.visible = visible
                self.visibilityChanged(visible)
                self.scheduleReplyUpdate()
            }
            .store(in: &cancellables)

        // Any change to what the reply textbox shows triggers a re-measure and reposition below the pill.
        // @Published emits in willSet, so the update is deferred to the next main-queue turn to read fresh state.
        model.$isRunning.sink { [weak self] _ in self?.replyContentChanged() }.store(in: &cancellables)
        model.$finalText.sink { [weak self] _ in self?.replyContentChanged() }.store(in: &cancellables)
        model.$streamedText.sink { [weak self] _ in self?.replyContentChanged() }.store(in: &cancellables)
        model.$activityLog.sink { [weak self] _ in self?.replyContentChanged() }.store(in: &cancellables)
        model.$statusMessage.sink { [weak self] _ in self?.replyContentChanged() }.store(in: &cancellables)
        model.$latencySnapshot
            .sink { [weak self] _ in
                guard let self, self.model.settings.showLatencyHUD else { return }
                self.replyContentChanged()
            }
            .store(in: &cancellables)
        model.$settings
            .map(\.showLatencyHUD)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.replyContentChanged() }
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
            replyAutoHideTask?.cancel()
            replyAutoHideTask = nil
            replyDismissed = true
            hideReplyBubble()
        }
    }

    // MARK: - Reply textbox

    private func replyContentChanged() {
        replyDismissed = false
        replyAutoHideTask?.cancel()
        replyAutoHideTask = nil
        scheduleReplyUpdate()
    }

    private func scheduleReplyUpdate() {
        guard !replyUpdateScheduled else { return }
        replyUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.replyUpdateScheduled = false
            self?.updateReplyBubble()
        }
    }

    private func updateReplyBubble() {
        guard layout.visible, !replyDismissed else {
            hideReplyBubble()
            return
        }
        let hasContent = model.isRunning
            || !model.finalText.isEmpty
            || !model.streamedText.isEmpty
            || !model.activityLog.isEmpty
            || model.statusMessage != nil
        guard hasContent else {
            hideReplyBubble()
            return
        }
        // SwiftUI reports intrinsic size changes. Streaming another token on the same line
        // does not require synchronously laying out the hosting view or redrawing the window.
        var size = measuredReplySize
        if size.width < 2 || size.height < 2 {
            size = NSSize(width: ReplyBubbleMetrics.width + FloatingBarMetrics.shadowMargin * 2, height: 80)
        }
        let width = size.width.rounded()
        let height = size.height.rounded()
        let barFrame = panel.frame
        let margin = FloatingBarMetrics.shadowMargin
        // The bubble's visible top edge sits a few points below the bar's visible bottom edge; both panels
        // carry a transparent shadow margin, so offset by it.
        let top = barFrame.minY + margin - 3
        var x = (barFrame.midX - width / 2).rounded()
        var y = (top - height).rounded()
        // Keep the textbox fully on-screen even when the pill is docked in a corner or near a display edge.
        if let visible = (panel.screen ?? targetScreen())?.visibleFrame {
            let gap: CGFloat = 6
            let minX = visible.minX + gap
            let maxX = max(minX, visible.maxX - width - gap)
            x = min(max(x, minX), maxX)
            y = max(y, visible.minY + gap)
        }
        let frame = NSRect(x: x, y: y, width: width, height: height)
        if replyPanel.frame != frame {
            replyPanel.setFrame(frame, display: true)
        }
        if !replyVisible || !replyPanel.isVisible {
            replyVisible = true
            replyPanel.orderFrontRegardless()
        }
        scheduleReplyAutoHide()
    }

    /// The reply textbox is transient: while a task runs it stays up with live activity and streaming text;
    /// once the answer is delivered it dismisses itself after a short read window proportional to its length.
    private func scheduleReplyAutoHide() {
        replyAutoHideTask?.cancel()
        replyAutoHideTask = nil
        guard !model.isRunning else { return }
        let statusError = model.statusMessage != nil && model.statusIsError
        let text = model.finalText.isEmpty ? (model.statusMessage ?? "") : model.finalText
        let delay: TimeInterval
        if statusError {
            delay = 6.0
        } else {
            delay = max(1.5, min(4.5, 1.1 + Double(text.count) * 0.018))
        }
        replyAutoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.replyDismissed = true
            self.hideReplyBubble()
        }
    }

    private func hideReplyBubble() {
        guard replyVisible || replyPanel.isVisible else { return }
        replyVisible = false
        replyPanel.orderOut(nil)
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
            ? CGSize(width: 128 + margin, height: 28 + margin)
            : CGSize(width: FloatingBarMetrics.cardWidth + margin, height: 42 + margin)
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
        // `.center` is the Skydive-style summoned pill: top-center of the screen for both the pill and the
        // compact input bar. Dragging the pill to a top corner docks it there instead.
        let top = (visible.maxY - FloatingBarMetrics.topGap + margin).rounded()
        var x: CGFloat
        if layout.collapsed && layout.corner != .center {
            x = layout.corner == .topLeft
                ? visible.minX + FloatingBarMetrics.sideGap - margin
                : visible.maxX - FloatingBarMetrics.sideGap - width + margin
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
        if ProcessInfo.processInfo.environment["GLIDEPATH_TRACE"] == "1" {
            let line = "[glidepath] snap frame=\(frame) visible=\(screen.visibleFrame) panel=\(panel.frame)\n"
            FileHandle.standardError.write(Data(line.utf8))
        }
        updateReplyBubble()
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
                // Dropped anywhere else: the pill returns to the Skydive-style top-center spot.
                model.collapseBar(to: .center)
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
