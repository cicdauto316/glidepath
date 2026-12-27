import AppKit
import SwiftUI
import GlidepathCore

/// Blocking approval card shown whenever the model asks for confirmation or requests a sensitive shortcut.
struct ConfirmationDialogView: View {
    let request: ConfirmationRequest
    let onDecision: (ConfirmationDecision) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Theme.accent.opacity(0.20))
                        .frame(width: 34, height: 34)
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Glidepath needs your approval")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text(request.reason)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            Text(request.summary)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let details = request.details, !details.isEmpty {
                ScrollView(.vertical) {
                    Text(details)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.textSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(9)
                }
                .frame(maxHeight: 96)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.26)))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
                )
            }

            HStack(spacing: 8) {
                Button {
                    onDecision(.stop)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("Stop task")
                    }
                }
                .buttonStyle(QuietDialogButtonStyle(tint: Theme.danger))
                .help("Stop the whole task")

                Spacer(minLength: 0)

                Button {
                    onDecision(.deny(reason: "The user declined the action."))
                } label: {
                    Text("Deny")
                }
                .buttonStyle(QuietDialogButtonStyle(tint: nil))
                .keyboardShortcut(.cancelAction)
                .help("Don't do this; Glidepath will try another way or stop (Esc)")

                Button {
                    onDecision(.approve)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                        Text("Approve")
                    }
                }
                .buttonStyle(PrimaryDialogButtonStyle())
                .keyboardShortcut(.defaultAction)
                .help("Allow this single action (Return)")
            }

            Text("Approve allows this one action only. Glidepath asks again before any other sensitive step.")
                .font(.system(size: 10.5))
                .foregroundStyle(Theme.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(width: 470, alignment: .leading)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blending: .behindWindow)
                Theme.panelTint.opacity(0.94)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), Color.white.opacity(0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.46), radius: 22, x: 0, y: 10)
        .padding(FloatingBarMetrics.shadowMargin + 4)
    }
}

private struct PrimaryDialogButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.black.opacity(0.84))
            .padding(.horizontal, 15)
            .frame(height: 32)
            .background(
                Capsule()
                    .fill(Theme.accentGradient)
                    .opacity(configuration.isPressed ? 0.82 : 1)
            )
            .contentShape(Capsule())
    }
}

private struct QuietDialogButtonStyle: ButtonStyle {
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(tint ?? Theme.textPrimary.opacity(0.9))
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(
                Capsule()
                    .fill((tint ?? Color.white).opacity(configuration.isPressed ? 0.20 : 0.09))
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8))
            .contentShape(Capsule())
    }
}

/// Presents the approval card in a key, high-level panel above the bar, then hands focus back to the app
/// the user was working in once a decision is made.
@MainActor
final class ConfirmationDialogController {
    private final class DialogPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private let panel: DialogPanel
    private var hostingView: NSHostingView<ConfirmationDialogView>?
    private var onDecision: ((ConfirmationDecision) -> Void)?
    private var previousApp: NSRunningApplication?
    private var isShowing = false

    init() {
        panel = DialogPanel(
            contentRect: NSRect(x: 0, y: 0, width: 526, height: 340),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.animationBehavior = .utilityWindow
    }

    func show(request: ConfirmationRequest, onDecision: @escaping (ConfirmationDecision) -> Void) {
        self.onDecision = onDecision
        if !isShowing {
            let frontmost = NSWorkspace.shared.frontmostApplication
            if frontmost?.processIdentifier != getpid() {
                previousApp = frontmost
            }
        }

        let view = ConfirmationDialogView(request: request) { [weak self] decision in
            self?.onDecision?(decision)
        }
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 526, height: 340)
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        let fitting = host.fittingSize
        let width = fitting.width > 10 && fitting.width.isFinite ? fitting.width : 526
        let height = fitting.height > 10 && fitting.height.isFinite ? fitting.height : 340
        let screen = screenForDialog() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let origin = NSPoint(
            x: (visible.midX - width / 2).rounded(),
            y: (visible.maxY - visible.height * 0.30 - height).rounded()
        )
        panel.setFrame(NSRect(origin: origin, size: CGSize(width: width, height: height)), display: true)
        hostingView = host
        isShowing = true
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        guard isShowing else { return }
        isShowing = false
        onDecision = nil
        // Order out only. The hosting view is replaced on the next `show`, never torn down inside the
        // button action that triggered the dismissal.
        panel.orderOut(nil)
        restoreFocus()
    }

    private func restoreFocus() {
        if let previousApp, !previousApp.isTerminated, previousApp.processIdentifier != getpid() {
            previousApp.activate(options: [])
        } else if NSApp.isActive {
            NSApp.deactivate()
        }
        previousApp = nil
    }

    private func screenForDialog() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
    }
}
