import AppKit
import Foundation
import SwiftUI

/// Glidepath's dark "glidepath lights" palette: warm amber/orange accents on smoked glass.
enum Theme {
    static let accent = Color(red: 1.0, green: 0.56, blue: 0.22)
    static let accentWarm = Color(red: 1.0, green: 0.77, blue: 0.32)
    static let accentGradient = LinearGradient(
        colors: [accent, accentWarm],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let panelTint = Color(red: 0.075, green: 0.085, blue: 0.108)
    static let cardTint = Color(red: 0.095, green: 0.108, blue: 0.136)
    static let fieldTint = Color.white.opacity(0.07)
    static let stroke = Color.white.opacity(0.13)
    static let textPrimary = Color.white.opacity(0.95)
    static let textSecondary = Color.white.opacity(0.64)
    static let textTertiary = Color.white.opacity(0.42)
    static let danger = Color(red: 1.0, green: 0.40, blue: 0.38)
    static let success = Color(red: 0.36, green: 0.86, blue: 0.58)
    static let warning = Color(red: 1.0, green: 0.78, blue: 0.34)
    static let info = Color(red: 0.47, green: 0.73, blue: 1.0)
}

/// Native vibrancy behind the bar and confirmation card.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        view.state = .active
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blending
        view.state = .active
    }
}

/// Glidepath's original mark: a paper-plane climbing on an amber gradient tile.
struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .fill(Theme.accentGradient)
            Image(systemName: "paperplane.fill")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundStyle(.white)
                .rotationEffect(.degrees(-6))
                .shadow(color: .black.opacity(0.22), radius: 1, x: 0, y: 1)
        }
        .frame(width: size, height: size)
        .overlay(
            RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                .stroke(Color.white.opacity(0.24), lineWidth: 0.7)
        )
        .accessibilityLabel("Glidepath")
    }
}

/// Small live level meter driven by the microphone RMS published by `VoiceController`.
struct VoiceLevelBars: View {
    var level: Double
    var active: Bool
    var barCount: Int = 6
    var color: Color = Theme.accent

    var body: some View {
        HStack(alignment: .center, spacing: 2.5) {
            ForEach(0..<barCount, id: \.self) { index in
                let phase = Double(index) * 0.9
                let weight = 0.45 + 0.55 * abs(sin(phase + 0.6))
                let idleHeight: CGFloat = 3.5
                let maxHeight: CGFloat = 17
                let height = idleHeight + CGFloat(min(1.0, max(0.0, level)) * weight) * (maxHeight - idleHeight)
                Capsule()
                    .fill(active ? color : color.opacity(0.55))
                    .frame(width: 2.6, height: height)
            }
        }
        .frame(height: 18, alignment: .center)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

/// Drag handle backed by a real AppKit view so the borderless panel can be dragged with `performDrag(with:)`.
/// A click without movement invokes `onClick` (used by the collapsed pill to expand).
final class WindowDragNSView: NSView {
    var onClick: (() -> Void)?
    var onDragStateChange: ((Bool) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let before = window?.frame.origin
        onDragStateChange?(true)
        window?.performDrag(with: event)
        onDragStateChange?(false)
        if let before, let after = window?.frame.origin,
           abs(before.x - after.x) < 1.5, abs(before.y - after.y) < 1.5 {
            onClick?()
        }
    }
}

struct WindowDragHandle: NSViewRepresentable {
    var onClick: (() -> Void)?
    var onDragStateChange: ((Bool) -> Void)?

    func makeNSView(context: Context) -> WindowDragNSView {
        let view = WindowDragNSView()
        view.onClick = onClick
        view.onDragStateChange = onDragStateChange
        return view
    }

    func updateNSView(_ nsView: WindowDragNSView, context: Context) {
        nsView.onClick = onClick
        nsView.onDragStateChange = onDragStateChange
    }
}

struct GripDots: View {
    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                Circle()
                    .fill(Theme.textTertiary)
                    .frame(width: 3, height: 3)
            }
        }
        .frame(width: 22, height: 28)
        .contentShape(Rectangle())
        .help("Drag to move · drag to a top corner to collapse")
    }
}

/// Compact padlock-free status chip used in Settings.
struct StatusChip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .overlay(Capsule().stroke(color.opacity(0.28), lineWidth: 0.7))
    }
}
