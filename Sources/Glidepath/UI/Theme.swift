import AppKit
import Foundation
import SwiftUI

/// Glidepath's light Liquid Glass palette: warm amber accents over clear, light glass with ink text.
enum Theme {
    static let accent = Color(red: 0.93, green: 0.47, blue: 0.11)
    static let accentWarm = Color(red: 1.0, green: 0.68, blue: 0.24)
    static let accentGradient = LinearGradient(
        colors: [accent, accentWarm],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let panelTint = Color.white.opacity(0.62)
    static let cardTint = Color.white.opacity(0.72)
    static let fieldTint = Color.white.opacity(0.52)
    static let stroke = Color.black.opacity(0.08)
    static let textPrimary = Color(red: 0.07, green: 0.08, blue: 0.11).opacity(0.92)
    static let textSecondary = Color(red: 0.09, green: 0.11, blue: 0.15).opacity(0.62)
    static let textTertiary = Color(red: 0.09, green: 0.11, blue: 0.15).opacity(0.42)
    static let danger = Color(red: 0.85, green: 0.21, blue: 0.19)
    static let success = Color(red: 0.06, green: 0.55, blue: 0.33)
    static let warning = Color(red: 0.79, green: 0.47, blue: 0.03)
    static let info = Color(red: 0.09, green: 0.40, blue: 0.84)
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .animation(reduceMotion ? nil : .linear(duration: 0.06), value: level)
    }
}

/// Observes the high-frequency meter on its own so level updates don't re-render the whole bar.
struct VoiceLevelMeterView: View {
    @ObservedObject var meter: VoiceLevelModel
    var barCount: Int = 3

    var body: some View {
        VoiceLevelBars(level: meter.level, active: meter.isSpeechActive, barCount: barCount)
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
