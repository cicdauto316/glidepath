import Foundation
import SwiftUI
import GlidepathCore

enum FloatingBarMetrics {
    static let cardWidth: CGFloat = 720
    /// Transparent margin around the card so its soft shadow has room to draw inside the panel.
    static let shadowMargin: CGFloat = 22
    /// Visual gap between the top of the visible card and the top of the screen's visible frame.
    static let topGap: CGFloat = 8
    static let sideGap: CGFloat = 12
}

private struct BarContentSizeKey: PreferenceKey {
    static var defaultValue: CGSize = .zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next.width > 1, next.height > 1 { value = next }
    }
}

private struct ResponseContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 1 { value = next }
    }
}

/// The floating control bar: `⌃Space` to talk, `⌘D` to switch between voice and typing, live model switching,
/// streamed responses, tool activity, latency HUD, and a compact collapsed pill that can dock to a top corner.
struct FloatingBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController
    @FocusState private var instructionFocused: Bool
    @State private var showModelPicker = false
    /// Height of the response content measured inside the scroll view. The scroll view gets an explicit,
    /// capped height from this so the bar's ideal height stays deterministic while scrolling still works.
    @State private var responseContentHeight: CGFloat = 0

    private static let maxResponseScrollHeight: CGFloat = 250

    var body: some View {
        Group {
            if model.isBarCollapsed {
                CollapsedBarView(model: model, voice: voice)
            } else {
                expandedCard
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
                responseContentHeight = 0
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

    // MARK: - Expanded card

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.horizontal, 10)
                .padding(.top, 9)
                .padding(.bottom, 8)
            inputArea
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            if let status = model.statusMessage {
                statusBanner(status)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
            if hasResponseCard {
                responseCard
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
            }
        }
        .frame(width: FloatingBarMetrics.cardWidth, alignment: .leading)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blending: .behindWindow)
                Theme.panelTint.opacity(0.80)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.06)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .shadow(color: .black.opacity(0.42), radius: 18, x: 0, y: 8)
        .padding(FloatingBarMetrics.shadowMargin)
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(spacing: 8) {
            ZStack {
                WindowDragHandle()
                GripDots().allowsHitTesting(false)
            }
            .frame(width: 22, height: 28)

            BrandMark(size: 24)

            modelButton

            modeButton

            Spacer(minLength: 4)

            if model.isRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                        .frame(width: 13, height: 13)
                    Text(model.statusLine)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(maxWidth: 190, alignment: .trailing)
            } else if voice.isListening {
                HStack(spacing: 5) {
                    Circle()
                        .fill(Theme.accent)
                        .frame(width: 6, height: 6)
                    Text("Listening")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }

            headerIconButton(icon: "chevron.up", help: "Collapse to the top corner (or drag the grip to a corner)") {
                model.collapseBar(to: model.dockCorner == .center ? .topRight : model.dockCorner)
            }
            headerIconButton(icon: "gearshape", help: "Settings — providers, speech, camera, permissions") {
                if model.isBarCollapsed { model.expandBar() }
                model.openSettings()
            }
        }
    }

    private var modelButtonModelText: String {
        let modelID = model.activeModel.trimmingCharacters(in: .whitespacesAndNewlines)
        return modelID.isEmpty ? "Select model" : modelID
    }

    private var modelButton: some View {
        Button {
            showModelPicker.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.activeProvider?.name ?? "Choose provider")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                HStack(spacing: 5) {
                    Text(modelButtonModelText)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(model.activeModel.isEmpty ? Theme.warning : Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(width: 210, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(showModelPicker ? 0.12 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(showModelPicker ? 0.24 : 0.07), lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Switch provider or model — changes apply immediately, even between steps of a running task.")
        .popover(isPresented: $showModelPicker, arrowEdge: .bottom) {
            ProviderModelPicker(
                model: model,
                providerID: model.activeProviderID ?? ProviderPresetCatalog.kiloID,
                showsProviderSwitcher: true,
                listMaxHeight: 300,
                onPick: { showModelPicker = false }
            )
            .padding(14)
            .frame(width: 430)
            .background(Theme.cardTint)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
        }
    }

    private var modeButton: some View {
        Button {
            model.toggleInputMode()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: model.inputMode.iconName)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(model.inputMode.title)
                    .font(.system(size: 11.5, weight: .semibold))
                Text("⌘D")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textTertiary)
            }
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Capsule().fill(Color.white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Switch between voice and typing (⌘D)")
    }

    private func headerIconButton(icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.white.opacity(0.05)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Input area

    @ViewBuilder
    private var inputArea: some View {
        if model.isRunning {
            runningRow
        } else if model.inputMode == .typing {
            typingRow
        } else {
            voiceRow
        }
    }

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

    private var runningRowStroke: Color {
        if model.isContinuousVoiceMode && voice.isListening { return Theme.accent.opacity(0.38) }
        if model.isContinuousVoiceMode && (model.isHandsFreePausedForDisplay || model.isHandsFreeBlockedForDisplay) {
            return Theme.warning.opacity(0.32)
        }
        return Color.white.opacity(0.08)
    }

    private var runningRow: some View {
        let handsFree = model.isContinuousVoiceMode
        return HStack(spacing: 10) {
            if handsFree {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill((voice.isListening ? Theme.accent : Theme.textTertiary).opacity(0.18))
                            .frame(width: 30, height: 30)
                        Image(systemName: voice.isListening ? "mic.fill" : "mic.slash.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(voice.isListening ? Theme.accent : Theme.textTertiary)
                    }
                    if voice.isListening {
                        VoiceLevelBars(level: voice.level, active: voice.isSpeechActive, barCount: 4)
                            .frame(width: 20)
                    }
                }
            } else {
                ZStack {
                    Circle()
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: 30, height: 30)
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(runningRowEyebrow)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(runningRowEyebrowColor)
                    .lineLimit(1)
                Text(model.currentInstruction)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            if handsFree {
                Button {
                    model.toggleDictation()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: voice.isListening ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(runningMicButtonTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(voice.isListening ? Color.white.opacity(0.92) : Color.black.opacity(0.82))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule().fill(
                            voice.isListening
                            ? AnyShapeStyle(Color.white.opacity(0.10))
                            : AnyShapeStyle(Theme.accentGradient)
                        )
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.white.opacity(voice.isListening ? 0.14 : 0), lineWidth: 0.8)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(runningMicButtonHelp)
            }
            Button {
                model.stopTask()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("Stop")
                        .font(.system(size: 12, weight: .semibold))
                    Text("esc esc")
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white.opacity(0.72))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(Theme.danger.opacity(0.86)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop the task (Esc Esc)")
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.fieldTint))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(runningRowStroke, lineWidth: 0.9)
        )
    }

    private var typingRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "keyboard")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
                .padding(.leading, 3)
            TextField("Ask Glidepath to do something on your Mac…", text: $model.draftText)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.textPrimary)
                .focused($instructionFocused)
                .onSubmit { model.submitTypedInstruction() }
            if model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("↵ to send")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
            } else {
                Button {
                    model.submitTypedInstruction()
                } label: {
                    HStack(spacing: 4) {
                        Text("Send")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "arrow.up")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Color.black.opacity(0.82))
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(Capsule().fill(Theme.accentGradient))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Send instruction (Return)")
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 42)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.fieldTint))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    instructionFocused ? Theme.accent.opacity(0.65) : Color.white.opacity(0.08),
                    lineWidth: 1
                )
        )
    }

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
        return "Press \(model.settings.hotkey.displayString) or Talk to speak your request"
    }

    private var voiceDetail: String {
        if let notice = voice.noticeText, !voice.displayText.isEmpty || !voice.isListening {
            return notice
        }
        if model.isHandsFreePausedForDisplay {
            return "Press \(model.settings.hotkey.displayString) or Resume — auto-listen stays off until you unmute."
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
            return model.isHandsFreeListening ? "Mute" : "Stop listening"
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
        let hotkey = model.settings.hotkey.displayString
        if voice.isListening {
            return model.isHandsFreeListening
                ? "Mute hands-free listening (\(hotkey)) — auto-listen pauses until you resume"
                : "Stop listening (\(hotkey))"
        }
        if model.isHandsFreePausedForDisplay { return "Resume hands-free listening (\(hotkey))" }
        if model.isHandsFreeBlockedForDisplay { return "Retry listening (\(hotkey))" }
        return "Start listening (\(hotkey))"
    }

    private var voiceIdleHint: String {
        let hotkey = model.settings.hotkey.displayString
        if model.isHandsFreePausedForDisplay { return "\(hotkey) to resume" }
        if model.isHandsFreeBlockedForDisplay || model.isHandsFreeReconnecting { return "\(hotkey) to retry" }
        return "\(hotkey) to talk"
    }

    private var voiceRowStroke: Color {
        if voice.isListening { return Theme.accent.opacity(0.45) }
        if model.isHandsFreePausedForDisplay { return Theme.warning.opacity(0.32) }
        if model.isHandsFreeBlockedForDisplay { return Theme.danger.opacity(0.35) }
        return Color.white.opacity(0.08)
    }

    private var voiceRow: some View {
        HStack(spacing: 10) {
            Button {
                model.toggleDictation()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: voiceButtonIcon)
                        .font(.system(size: 10.5, weight: .bold))
                    Text(voiceButtonTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(voice.isListening ? Color.white : Color.black.opacity(0.82))
                .padding(.horizontal, 13)
                .frame(height: 32)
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
                VoiceLevelBars(level: voice.level, active: voice.isSpeechActive, barCount: 7)
                    .frame(width: 34)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(voiceHeadline)
                    .font(.system(size: 13, weight: voice.displayText.isEmpty ? .regular : .medium))
                    .foregroundStyle(voice.displayText.isEmpty ? Theme.textSecondary : Theme.textPrimary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(voiceDetail)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if !voice.isListening {
                Text(voiceIdleHint)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Theme.fieldTint))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(voiceRowStroke, lineWidth: 1)
        )
    }

    private func statusBanner(_ text: String) -> some View {
        let color = model.statusIsError ? Theme.danger : Theme.accent
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: model.statusIsError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(color)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textPrimary.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button {
                model.dismissStatus()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(model.statusIsError ? Theme.danger.opacity(0.14) : Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(model.statusIsError ? Theme.danger.opacity(0.35) : Color.white.opacity(0.08), lineWidth: 0.8)
        )
    }

    // MARK: - Response card

    private var hasResponseCard: Bool {
        model.isRunning || !model.finalText.isEmpty || !model.streamedText.isEmpty || !model.activityLog.isEmpty
    }

    private var hasConversationContent: Bool {
        !model.finalText.isEmpty || !model.activityLog.isEmpty
    }

    private var responseDisplayText: String {
        model.isRunning ? model.streamedText : model.finalText
    }

    private var responseCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(model.isRunning ? model.statusLine : "Glidepath")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if model.settings.showLatencyHUD, !model.latencySnapshot.summary.isEmpty {
                    Text(model.latencySnapshot.summary)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .fixedSize()
                        .help("Latency measured on this Mac for the current task")
                }
                if !model.isRunning && hasConversationContent {
                    Button("Clear") {
                        model.clearConversation()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .help("Clear this response and activity log")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.activityLog) { item in
                            ActivityRow(item: item)
                        }
                        if model.isRunning && responseDisplayText.isEmpty && model.activityLog.isEmpty {
                            HStack(spacing: 7) {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                                    .frame(width: 13, height: 13)
                                Text("Looking at your screen…")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                        if !responseDisplayText.isEmpty {
                            responseText(responseDisplayText)
                        }
                        Color.clear.frame(height: 1).id("responseBottom")
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 11)
                    .padding(.top, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: ResponseContentHeightKey.self, value: proxy.size.height)
                        }
                    )
                }
                .frame(height: responseScrollHeight)
                .onPreferenceChange(ResponseContentHeightKey.self) { height in
                    if height > 1, abs(responseContentHeight - height) > 0.5 {
                        responseContentHeight = height
                    }
                }
                .onChange(of: model.activityLog) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: responseDisplayText) { _, _ in
                    scrollToBottom(proxy)
                }
                .onChange(of: model.isRunning) { _, _ in
                    scrollToBottom(proxy)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.black.opacity(0.28)))
        .overlay(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.8)
        )
    }

    private func responseText(_ text: String) -> some View {
        Text(model.isRunning ? text + " ▍" : text)
            .font(.system(size: 13.5))
            .foregroundStyle(Theme.textPrimary)
            .lineSpacing(3.5)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var responseScrollHeight: CGFloat {
        let measured = responseContentHeight > 1 ? responseContentHeight : 60
        return min(max(measured, 44), Self.maxResponseScrollHeight)
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.15)) {
            proxy.scrollTo("responseBottom", anchor: .bottom)
        }
    }
}

private struct ActivityRow: View {
    let item: ActivityItem

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Group {
                if !item.isFinished {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }
            .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: item.kind == .info ? .regular : .medium))
                    .foregroundStyle(item.kind == .info ? Theme.textSecondary : Theme.textPrimary.opacity(0.93))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(item.isError ? Theme.danger.opacity(0.92) : Theme.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var iconName: String {
        switch item.kind {
        case .tool:
            return item.isError ? "xmark.octagon.fill" : "checkmark.circle.fill"
        case .info:
            return "text.bubble.fill"
        case .photo:
            return "camera.fill"
        case .confirmation:
            return "hand.raised.fill"
        }
    }

    private var iconColor: Color {
        switch item.kind {
        case .tool:
            return item.isError ? Theme.danger : Theme.success
        case .info:
            return Theme.textTertiary
        case .photo:
            return Theme.accent
        case .confirmation:
            return Theme.warning
        }
    }
}

/// Compact pill shown when the bar is collapsed to a top corner. Click to expand; drag to reposition.
struct CollapsedBarView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController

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

    var body: some View {
        ZStack {
            HStack(spacing: 7) {
                BrandMark(size: 20)
                if voice.isListening {
                    VoiceLevelBars(level: voice.level, active: voice.isSpeechActive, barCount: 4)
                        .frame(width: 24)
                } else if model.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.72)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: collapsedIconName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(model.isHandsFreePausedForDisplay || model.isHandsFreeBlockedForDisplay ? Theme.warning : Theme.textSecondary)
                        .frame(width: 14)
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .allowsHitTesting(false)

            WindowDragHandle(onClick: { model.expandBar() })
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blending: .behindWindow)
                Theme.panelTint.opacity(0.82)
            }
            .clipShape(Capsule())
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.07)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        )
        .overlay(
            Capsule()
                .strokeBorder(collapsedHighlight, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.38), radius: 12, x: 0, y: 5)
        .padding(FloatingBarMetrics.shadowMargin)
        .help("Click to expand · drag to move or to a top corner")
    }
}
