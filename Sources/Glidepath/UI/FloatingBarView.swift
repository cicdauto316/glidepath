import Foundation
import SwiftUI
import GlidepathCore

enum FloatingBarMetrics {
    static let cardWidth: CGFloat = 372
    /// Transparent margin around the pill so its soft shadow has room to draw inside the panel.
    static let shadowMargin: CGFloat = 14
    /// Visual gap between the top of the visible pill and the top of the screen's visible frame.
    static let topGap: CGFloat = 8
    static let sideGap: CGFloat = 12
    static let compactHeight: CGFloat = 28
    static let actionSize: CGFloat = 24
    static let actionInset = (compactHeight - actionSize) / 2
    static let actionFont = Font.system(size: 10, weight: .semibold)
    static let hoverFade = Animation.easeOut(duration: 0.12)
}

private struct BarContentSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 1, next.height > 1 { value = next }
    }
}

/// The floating control pill — deliberately minimal, like Skydive's.
///
/// `⌃Space` summons a small capsule at top center; pressing it again hides it. Clicking the pill expands a
/// single-row input capsule (no model selector, no tabs — `⌘D` switches Voice/Typing, provider and model live
/// in Settings). When a task starts, the input folds back into the small pill; assistant replies and tool
/// activity stream into a separate textbox underneath (see `ReplyBubbleView`) that dismisses itself once the
/// answer is delivered, so the pill itself always stays small.
struct FloatingBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController
    @FocusState private var instructionFocused: Bool

    var body: some View {
        Group {
            if model.isBarCollapsed {
                CollapsedBarView(model: model, voice: voice)
            } else {
                expandedPill
            }
        }
        .fixedSize(horizontal: true, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: BarContentSizeKey.self, value: proxy.size)
            }
        )
        .onPreferenceChange(BarContentSizeKey.self) { size in
            reportContentSize(size)
        }
        .onChange(of: model.focusTypingRequest) { _, _ in
            if model.inputMode == .typing && !model.isBarCollapsed {
                DispatchQueue.main.async {
                    instructionFocused = true
                }
            }
        }
        .onChange(of: model.isRunning) { _, running in
            if running {
                instructionFocused = false
            }
        }
        .onChange(of: model.isBarCollapsed) { _, collapsed in
            if collapsed { instructionFocused = false }
        }
        .onAppear {
            if model.inputMode == .typing && model.focusTypingRequest > 0 {
                DispatchQueue.main.async {
                    instructionFocused = true
                }
            }
        }
    }

    private func reportContentSize(_ size: CGSize) {
        guard size.width > 1, size.height > 1, size.width.isFinite, size.height.isFinite else { return }
        DispatchQueue.main.async {
            if abs(model.barContentSize.width - size.width) > 0.5 || abs(model.barContentSize.height - size.height) > 0.5 {
                model.barContentSize = size
            }
        }
    }

    // MARK: - Expanded input capsule

    private var expandedPill: some View {
        HStack(spacing: 8) {
            ZStack {
                WindowDragHandle()
                BrandMark(size: 18).allowsHitTesting(false)
            }
            .frame(width: 22, height: 26)
            .help("Drag to move · drag to a top corner to dock there")

            if model.isRunning {
                runningContent
            } else if model.inputMode == .typing {
                typingContent
            } else {
                voiceContent
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(width: FloatingBarMetrics.cardWidth, alignment: .leading)
        .glassEffect(.regular, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.78), Color.white.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.16), radius: 10, x: 0, y: 5)
        .padding(FloatingBarMetrics.shadowMargin)
    }

    // MARK: - Typing

    private var typingContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "keyboard")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
            TextField("Instruction", text: $model.draftText,
                      prompt: Text("Ask Glidepath…").foregroundColor(Theme.textPrimary))
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textPrimary)
                .focused($instructionFocused)
                .onSubmit { model.submitTypedInstruction() }
            if model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    model.toggleInputMode()
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.black.opacity(0.055)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Switch to Voice (⌘D)")
            } else {
                Button {
                    model.submitTypedInstruction()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.84))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Theme.accentGradient))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Send (Return)")
            }
        }
        .padding(.leading, 1)
    }

    // MARK: - Voice

    private var voiceHeadline: String {
        if voice.isListening {
            if !voice.displayText.isEmpty { return voice.displayText }
            if let notice = voice.noticeText, !notice.isEmpty { return notice }
            return model.isHandsFreeListening ? "Listening — just talk" : "Listening…"
        }
        if !voice.displayText.isEmpty { return voice.displayText }
        if model.isHandsFreePausedForDisplay { return "Hands-free voice is muted" }
        if model.isHandsFreeBlockedForDisplay { return "Hands-free voice needs attention" }
        if model.isHandsFreeReconnecting { return "Reconnecting…" }
        return "Click Talk to speak"
    }

    private var voiceDetail: String {
        if let notice = voice.noticeText, !voice.displayText.isEmpty || !voice.isListening {
            return notice
        }
        if model.isHandsFreePausedForDisplay {
            return "Click Resume to listen again."
        }
        if model.isHandsFreeBlockedForDisplay {
            return "Fix the issue above, then press Talk to retry."
        }
        if model.isHandsFreeReconnecting {
            return voice.providerName.isEmpty
                ? "Hands-free will resume automatically."
                : "\(voice.providerName) — hands-free resumes automatically."
        }
        if !voice.providerName.isEmpty {
            if model.isHandsFreeListening {
                return "\(voice.providerName) · hands-free · \(voice.providerModel) · input only"
            }
            return "\(voice.providerName) · \(voice.providerModel) · input only"
        }
        return "Speech is input-only — replies stay on screen."
    }

    private var voiceButtonTitle: String {
        if voice.isListening {
            return model.isHandsFreeListening ? "Mute" : "Stop"
        }
        if model.isHandsFreePausedForDisplay { return "Resume" }
        return "Talk"
    }

    private var voiceButtonIcon: String {
        if voice.isListening {
            return model.isHandsFreeListening ? "mic.slash.fill" : "stop.fill"
        }
        return "mic.fill"
    }

    private var voiceButtonHelp: String {
        if voice.isListening {
            return model.isHandsFreeListening
                ? "Mute hands-free listening — auto-listen pauses until you resume"
                : "Stop listening"
        }
        if model.isHandsFreePausedForDisplay { return "Resume hands-free listening" }
        if model.isHandsFreeBlockedForDisplay { return "Retry listening" }
        return "Start listening"
    }

    private var voiceRowStroke: Color {
        if voice.isListening { return Theme.accent.opacity(0.45) }
        if model.isHandsFreePausedForDisplay { return Theme.warning.opacity(0.32) }
        if model.isHandsFreeBlockedForDisplay { return Theme.danger.opacity(0.35) }
        return Color.black.opacity(0.08)
    }

    private var voiceContent: some View {
        HStack(spacing: 7) {
            Button {
                model.toggleDictation()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: voiceButtonIcon)
                        .font(.system(size: 9.5, weight: .bold))
                    Text(voiceButtonTitle)
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(voice.isListening ? Color.white : Color.black.opacity(0.82))
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    Capsule().fill(
                        voice.isListening
                        ? AnyShapeStyle(Theme.danger.opacity(0.88))
                        : AnyShapeStyle(Theme.accentGradient)
                    )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(voiceButtonHelp)

            if voice.isListening {
                VoiceLevelMeterView(meter: voice.meter, barCount: 4)
                    .frame(width: 18)
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(voiceHeadline)
                    .font(.system(size: 11.5, weight: voice.displayText.isEmpty ? .regular : .medium))
                    .foregroundStyle(voice.displayText.isEmpty ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(voiceDetail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            Button {
                model.toggleInputMode()
            } label: {
                Image(systemName: "keyboard")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.black.opacity(0.055)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Switch to Typing (⌘D)")
        }
    }

    // MARK: - Running (shown only if the pill is clicked open while a task runs)

    private var runningRowEyebrow: String {
        guard model.isContinuousVoiceMode else { return "Working on it" }
        if voice.isListening { return "Talk to interrupt" }
        if model.isHandsFreePausedForDisplay { return "Hands-free muted" }
        if model.isHandsFreeBlockedForDisplay { return "Hands-free paused — tap Listen to retry" }
        if model.isHandsFreeReconnecting { return "Reconnecting…" }
        return "Microphone off — tap Listen"
    }

    private var runningRowEyebrowColor: Color {
        guard model.isContinuousVoiceMode else { return Theme.textTertiary }
        if voice.isListening { return Theme.accent }
        if model.isHandsFreePausedForDisplay || model.isHandsFreeBlockedForDisplay { return Theme.warning }
        return Theme.textTertiary
    }

    private var runningMicButtonTitle: String {
        if voice.isListening { return "Mute" }
        if model.isHandsFreePausedForDisplay { return "Resume" }
        return "Listen"
    }

    private var runningMicButtonHelp: String {
        if voice.isListening {
            return "Mute hands-free listening — the task keeps running, and auto-listen stays off until you resume"
        }
        if model.isHandsFreePausedForDisplay { return "Resume hands-free listening for a spoken interruption" }
        return "Listen for a spoken interruption (hands-free)"
    }

    private var runningContent: some View {
        HStack(spacing: 7) {
            if model.isContinuousVoiceMode {
                HStack(spacing: 4) {
                    ZStack {
                        Circle()
                            .fill((voice.isListening ? Theme.accent : Theme.textTertiary).opacity(0.18))
                            .frame(width: 24, height: 24)
                        Image(systemName: voice.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(voice.isListening ? Theme.accent : Theme.textTertiary)
                    }
                    if voice.isListening {
                        VoiceLevelMeterView(meter: voice.meter, barCount: 3)
                            .frame(width: 14)
                    }
                }
            } else {
                ZStack {
                    Circle()
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: 24, height: 24)
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(runningRowEyebrow)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(runningRowEyebrowColor)
                    .lineLimit(1)
                Text(model.currentInstruction)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 6)
            if model.isContinuousVoiceMode {
                Button {
                    model.toggleDictation()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: voice.isListening ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(runningMicButtonTitle)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(voice.isListening ? Theme.textPrimary : Color.black.opacity(0.82))
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        Capsule().fill(
                            voice.isListening
                            ? AnyShapeStyle(Color.black.opacity(0.07))
                            : AnyShapeStyle(Theme.accentGradient)
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.black.opacity(voice.isListening ? 0.08 : 0), lineWidth: 0.8)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(runningMicButtonHelp)
            }
            Button {
                model.stopTask()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Text("Stop")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Capsule().fill(Theme.danger.opacity(0.86)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop the task (Esc Esc)")
        }
    }
}

/// The small top-center pill (or corner-docked pill). Click to expand the input capsule; drag to move, or drop
/// at a top corner to dock it there. It never shows a model selector or grows into a big panel.
struct CollapsedBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @FocusState private var hideFocused: Bool

    private var title: String {
        if model.isRunning { return "Working" }
        if voice.isListening { return "Listening" }
        if model.isHandsFreePausedForDisplay { return "Muted" }
        if model.isHandsFreeBlockedForDisplay { return "Paused" }
        return "Glidepath"
    }

    private var collapsedIconName: String {
        if model.isHandsFreePausedForDisplay { return "mic.slash.fill" }
        if model.isHandsFreeBlockedForDisplay { return "exclamationmark.triangle.fill" }
        return model.inputMode.iconName
    }

    private var collapsedHighlight: Color {
        if voice.isListening { return Theme.accent.opacity(0.65) }
        if model.isHandsFreePausedForDisplay || model.isHandsFreeBlockedForDisplay { return Theme.warning.opacity(0.55) }
        return .clear
    }

    private var status: some View {
        Button { model.expandBar() } label: {
            HStack(spacing: 5) {
                BrandMark(size: 15)
                if voice.isListening {
                    VoiceLevelMeterView(meter: voice.meter, barCount: 3)
                        .frame(width: 16)
                } else if model.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.68)
                        .frame(width: 12, height: 12)
                } else {
                    Image(systemName: collapsedIconName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(model.isHandsFreePausedForDisplay || model.isHandsFreeBlockedForDisplay ? Theme.warning : Theme.textSecondary)
                        .frame(width: 12)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 9)
            .padding(.trailing, 5)
            .frame(height: FloatingBarMetrics.compactHeight)
        }
        .buttonStyle(.plain)
        .overlay {
            WindowDragHandle(onClick: { model.expandBar() })
                .accessibilityHidden(true)
        }
        .accessibilityLabel("Expand Glidepath")
        .accessibilityValue(title)
        .help("Click to ask · drag to move or dock at a top corner")
    }

    @ViewBuilder private var action: some View {
        if model.isRunning {
            Button { model.stopTask() } label: {
                Image(systemName: "stop.fill")
                    .foregroundStyle(.white)
                    .frame(width: FloatingBarMetrics.actionSize, height: FloatingBarMetrics.actionSize)
                    .background(Circle().fill(Theme.danger))
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Stop task")
            .help("Stop the task (Esc Esc)")
        } else {
            // Fade only the label: the slot and accessible button stay in place.
            Button { model.hideBar() } label: {
                Image(systemName: "xmark")
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: FloatingBarMetrics.actionSize, height: FloatingBarMetrics.actionSize)
                    .background(Circle().fill(Theme.stroke))
                    .contentShape(Rectangle())
                    .opacity(hovering || hideFocused ? 1 : 0)
                    .animation(reduceMotion ? nil : FloatingBarMetrics.hoverFade, value: hovering)
            }
            .focused($hideFocused)
            .allowsHitTesting(hovering)
            .accessibilityLabel("Hide Glidepath")
            .help("Hide Glidepath")
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            status
            action
                .font(FloatingBarMetrics.actionFont)
                .buttonStyle(.plain)
        }
        .padding(.trailing, FloatingBarMetrics.actionInset)
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .glassEffect(.regular, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.78), Color.white.opacity(0.12)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
                .allowsHitTesting(false)
        )
        .overlay(
            Capsule()
                .strokeBorder(collapsedHighlight, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.16), radius: 8, x: 0, y: 4)
        .padding(FloatingBarMetrics.shadowMargin)
    }
}
