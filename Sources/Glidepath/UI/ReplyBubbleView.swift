import SwiftUI

enum ReplyBubbleMetrics {
    static let width: CGFloat = 360
    static let maxTextLines: Int = 10
}

private struct ReplyContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 1 { value = next }
    }
}

/// Skydive-style reply textbox: a small glass box that appears under the pill whenever there is a status,
/// tool activity or assistant text to show. The pill itself never grows — replies live here.
struct ReplyBubbleView: View {
    @ObservedObject var model: AppModel
    var onSizeChange: (CGSize) -> Void = { _ in }
    @State private var contentHeight: CGFloat = 0

    private var displayText: String {
        model.isRunning ? model.streamedText : model.finalText
    }

    private var recentActivity: [ActivityItem] {
        Array(model.activityLog.suffix(2))
    }

    private var hasContent: Bool {
        model.statusMessage != nil || model.isRunning || !displayText.isEmpty || !model.activityLog.isEmpty
    }

    private var latencySummary: String {
        guard model.settings.showLatencyHUD, model.latencySnapshot.totalMs != nil else { return "" }
        return model.latencySnapshot.summary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasContent {
                content
            }
        }
        .frame(width: ReplyBubbleMetrics.width, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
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
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { onSizeChange($0) }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let status = model.statusMessage {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: model.statusIsError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(model.statusIsError ? Theme.danger : Theme.accent)
                        .padding(.top, 1)
                    Text(status)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(recentActivity) { item in
                ActivityRow(item: item)
            }
            if model.isRunning && displayText.isEmpty && model.activityLog.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                        .frame(width: 11, height: 11)
                    Text("Looking at your screen…")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if !displayText.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        Text(model.isRunning ? displayText + " ▍" : displayText)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textPrimary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                GeometryReader { geometry in
                                    Color.clear.preference(key: ReplyContentHeightKey.self, value: geometry.size.height)
                                }
                            )
                        Color.clear.frame(height: 1).id("replyBottom")
                    }
                    .frame(height: min(max(contentHeight > 1 ? contentHeight : 18, 18), 140))
                    .onPreferenceChange(ReplyContentHeightKey.self) { height in
                        if height > 1, abs(contentHeight - height) > 0.5 {
                            contentHeight = height
                        }
                    }
                    .onChange(of: displayText) { _, _ in
                        if contentHeight > 140 {
                            proxy.scrollTo("replyBottom", anchor: .bottom)
                        }
                    }
                }
            }
            if !latencySummary.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 9, weight: .semibold))
                    Text(latencySummary)
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
                .foregroundStyle(Theme.textTertiary)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ActivityRow: View {
    let item: ActivityItem

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Group {
                if !item.isFinished {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.68)
                } else {
                    Image(systemName: iconName)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(iconColor)
                }
            }
            .frame(width: 13, height: 13)

            VStack(alignment: .leading, spacing: 0) {
                Text(item.title)
                    .font(.system(size: 10.5, weight: item.kind == .info ? .regular : .medium))
                    .foregroundStyle(item.kind == .info ? Theme.textSecondary : Theme.textPrimary.opacity(0.93))
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(item.isError ? Theme.danger.opacity(0.92) : Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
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
