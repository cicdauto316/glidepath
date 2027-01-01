import SwiftUI
import GlidepathCore

private struct HotkeyOption: Hashable {
    let keyCode: UInt32
    let modifiers: [String]

    var config: HotkeyConfig { HotkeyConfig(keyCode: keyCode, modifiers: modifiers) }
    var display: String { config.displayString }
}

struct GeneralSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var showResetConfirm = false

    private static let baseHotkeys: [HotkeyOption] = [
        HotkeyOption(keyCode: 49, modifiers: ["control"]),
        HotkeyOption(keyCode: 49, modifiers: ["option"]),
        HotkeyOption(keyCode: 49, modifiers: ["control", "option"]),
        HotkeyOption(keyCode: 49, modifiers: ["command", "shift"]),
        HotkeyOption(keyCode: 50, modifiers: ["control"]),
    ]

    private var speedBinding: Binding<ActionSpeed> {
        Binding(get: { model.settings.actionSpeed }, set: { model.settings.actionSpeed = $0 })
    }

    private var showLatencyBinding: Binding<Bool> {
        Binding(get: { model.settings.showLatencyHUD }, set: { model.settings.showLatencyHUD = $0 })
    }

    private var maxStepsBinding: Binding<Int> {
        Binding(
            get: { model.settings.maxAgentSteps },
            set: { model.settings.maxAgentSteps = min(200, max(1, $0)) }
        )
    }

    private var maxImagesBinding: Binding<Int> {
        Binding(
            get: { model.settings.maxImagesInContext },
            set: { model.settings.maxImagesInContext = min(10, max(0, $0)) }
        )
    }

    private var maxHistoryBinding: Binding<Int> {
        Binding(
            get: { model.settings.maxHistoryUnits },
            set: { model.settings.maxHistoryUnits = min(40, max(2, $0)) }
        )
    }

    private var instructionsBinding: Binding<String> {
        Binding(
            get: { model.settings.customInstructions },
            set: { model.settings.customInstructions = $0 }
        )
    }

    private var currentHotkeyOption: HotkeyOption {
        HotkeyOption(keyCode: model.settings.hotkey.keyCode, modifiers: model.settings.hotkey.modifiers)
    }

    private var hotkeyOptions: [HotkeyOption] {
        let current = currentHotkeyOption
        if Self.baseHotkeys.contains(current) { return Self.baseHotkeys }
        return [current] + Self.baseHotkeys
    }

    private var hotkeyBinding: Binding<HotkeyOption> {
        Binding(
            get: { currentHotkeyOption },
            set: { model.settings.hotkey = $0.config }
        )
    }

    var body: some View {
        SettingsPage(
            title: "General",
            subtitle: "Tune how Glidepath acts, how much context it keeps, and how the floating pill is summoned."
        ) {
            speedCard
            contextCard
            hotkeysCard
            instructionsCard
            updatesCard
            resetCard
        }
    }

    // MARK: - Action speed

    private var speedCard: some View {
        SettingsCard(title: "Action Speed", systemImage: "speedometer") {
            Picker("Action speed", selection: speedBinding) {
                ForEach(ActionSpeed.allCases, id: \.self) { speed in
                    Text(speed.displayName).tag(speed)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 360, alignment: .leading)

            Text(speedDetail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SettingsToggleRow(
                title: "Show latency HUD",
                detail: "Shows first-token latency, model step time, tool time, and total task time at the bottom of the reply textbox. Measured locally on this Mac for the current task.",
                isOn: showLatencyBinding
            )

            Text("Action speed controls the synthetic cursor glide, click dwell, typing/paste threshold, scroll step, and how long Glidepath waits for the screen to settle after each action. Fast is the default; Deliberate helps on remote desktops, VNC, or laggy web apps.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var speedDetail: String {
        switch model.settings.actionSpeed {
        case .deliberate:
            return "Deliberate — 420 ms cursor glide, 70 ms click dwell, 220 ms settle after actions, and small scroll steps. Best for remote desktops and slow interfaces."
        case .balanced:
            return "Balanced — 180 ms cursor glide, 25 ms click dwell, 110 ms settle after actions. A good middle ground for most Macs."
        case .fast:
            return "Fast — 45 ms cursor glide, 8 ms click dwell, 30 ms settle after actions, and paste for almost any typed text. Snappiest option for native Mac apps."
        }
    }

    // MARK: - Context

    private var contextCard: some View {
        SettingsCard(title: "Agent Limits & Context", systemImage: "gauge.with.dots.needle.67percent") {
            LabeledField("Maximum agent steps", hint: "Upper bound on see → think → act cycles for a single task. When reached, Glidepath reports back instead of looping forever.") {
                Stepper(value: maxStepsBinding, in: 1...200) {
                    Text("\(model.settings.maxAgentSteps) step\(model.settings.maxAgentSteps == 1 ? "" : "s")")
                        .font(.system(size: 12, design: .monospaced))
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
            LabeledField("Screenshots kept in model context", hint: "Newest images win. Older screenshots are replaced with a short text placeholder so the model still knows an image was dropped.") {
                Stepper(value: maxImagesBinding, in: 0...10) {
                    Text("\(model.settings.maxImagesInContext) image\(model.settings.maxImagesInContext == 1 ? "" : "s")")
                        .font(.system(size: 12, design: .monospaced))
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
            LabeledField("Recent history kept", hint: "How many recent message/tool-exchange units stay in the prompt. More history remembers more but costs more tokens per step.") {
                Stepper(value: maxHistoryBinding, in: 2...40) {
                    Text("\(model.settings.maxHistoryUnits) unit\(model.settings.maxHistoryUnits == 1 ? "" : "s")")
                        .font(.system(size: 12, design: .monospaced))
                }
                .frame(maxWidth: 220, alignment: .leading)
            }
        }
    }

    // MARK: - Hotkeys

    private var hotkeysCard: some View {
        SettingsCard(title: "Keyboard Shortcuts", systemImage: "keyboard") {
            LabeledField(
                "Main hotkey — show or hide the centered pill",
                hint: model.hotkeyRegistered
                    ? "Registered system-wide. Shows or hides the small centered pill; click the pill to open the input capsule and ask. While a task is running, click the pill to reveal Stop and the live running row."
                    : "This combination couldn't be registered — another app is probably using it. Pick a different shortcut."
            ) {
                HStack(spacing: 8) {
                    Picker("Main hotkey", selection: hotkeyBinding) {
                        ForEach(hotkeyOptions, id: \.self) { option in
                            Text(option.display).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 240, alignment: .leading)
                    if !model.hotkeyRegistered {
                        Label("Not registered", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.warning)
                    }
                }
            }
            Divider()
            shortcutRow(keys: "⌘D", text: "Switch between Voice and Typing while Glidepath is listening — including hands-free; switching to Typing stops the microphone. In the capsule, the mic/keyboard button switches modes at any time. At rest ⌘D is not intercepted.")
            shortcutRow(keys: "esc esc", text: "While working: stop the task and mute hands-free listening. When idle: hide the floating pill (the menu bar icon stays). When the pill is already hidden: stop one-shot listening or mute hands-free.")
            shortcutRow(keys: "↩", text: "Send a typed instruction. In the approval dialog, Return approves and Esc denies.")
            shortcutRow(keys: "drag", text: "Drag the brand mark in the pill or capsule to move it. Drop at a top-left or top-right corner to dock the pill there; drop anywhere else to return to top-center.")
        }
    }

    private func shortcutRow(keys: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(keys)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
                .frame(width: 64, alignment: .leading)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Custom instructions

    private var instructionsCard: some View {
        SettingsCard(title: "Custom Instructions", systemImage: "text.alignleft") {
            Text("Optional standing guidance appended to Glidepath's system prompt — preferred apps, naming conventions, or things to avoid.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsCodeEditor(
                text: instructionsBinding,
                placeholder: "e.g. Use Safari unless I name another browser. Ask before deleting anything.",
                height: 96
            )
            HStack {
                Spacer()
                Button("Clear Instructions") {
                    model.settings.customInstructions = ""
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.settings.customInstructions.isEmpty)
            }
        }
    }

    // MARK: - Updates

    private var updatesCard: some View {
        SettingsCard(title: "Updates", systemImage: "arrow.triangle.2.circlepath") {
            HStack(alignment: .center, spacing: 10) {
                Text("Version \(model.appVersion)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if model.updateCheckState.isChecking {
                    ProgressView()
                        .controlSize(.small)
                }
                Button("Check for Updates") {
                    Task { await model.checkForUpdates() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.updateCheckState.isChecking)
            }
            updateStatusView
        }
    }

    @ViewBuilder
    private var updateStatusView: some View {
        switch model.updateCheckState {
        case .idle, .checking:
            EmptyView()
        case .upToDate(let current, _):
            Text("You're up to date (v\(current)).")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .updateAvailable(_, let latest, _, _):
            HStack(spacing: 8) {
                Text("Update available: v\(latest)")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 8)
                Button("View Release") {
                    model.openUpdateReleasePage()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        case .failed(let message):
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Reset

    private var resetCard: some View {
        SettingsCard(title: "Reset", systemImage: "arrow.counterclockwise") {
            HStack(alignment: .center, spacing: 10) {
                Text("Reset action speed, context limits, custom instructions, and the latency HUD to defaults. Providers, model selections, API keys, hotkey, camera, and speech preferences are kept.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Reset to Defaults…") {
                    showResetConfirm = true
                }
                .buttonStyle(.bordered)
            }
        }
        .confirmationDialog(
            "Reset Glidepath preferences?",
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset Preferences", role: .destructive) {
                model.resetSettings()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Providers, model selections, saved API keys, hotkey, camera, and speech preferences are kept. Action speed returns to Fast with the default step and context limits.")
        }
    }
}
