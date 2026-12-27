import AppKit
import SwiftUI
import GlidepathCore

struct SpeechSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var sttKeyDraft = ""
    @State private var keyMessage: String?
    @State private var keyMessageIsError = false

    private var preset: STTPreset { STTPresetCatalog.preset(for: model.settings.stt.providerID) }

    private var modelBinding: Binding<String> {
        Binding(
            get: { model.settings.stt.model },
            set: { model.settings.stt.model = $0 }
        )
    }

    private var languageBinding: Binding<String> {
        Binding(
            get: { model.settings.stt.language },
            set: { model.settings.stt.language = $0 }
        )
    }

    private var endpointBinding: Binding<String> {
        Binding(
            get: { model.settings.stt.endpointOverride },
            set: { model.settings.stt.endpointOverride = $0 }
        )
    }

    private var keytermsBinding: Binding<String> {
        Binding(
            get: { model.settings.stt.keyterms.joined(separator: ", ") },
            set: { newValue in
                let items = newValue
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                model.settings.stt.keyterms = items
            }
        )
    }

    private var eagerStartBinding: Binding<Bool> {
        Binding(
            get: { model.settings.stt.eagerStart },
            set: { model.settings.stt.eagerStart = $0 }
        )
    }

    private var continuousVoiceBinding: Binding<Bool> {
        Binding(
            get: { model.settings.stt.continuousVoice },
            set: { model.settings.stt.continuousVoice = $0 }
        )
    }

    private var silenceBinding: Binding<Double> {
        Binding(
            get: { Double(model.settings.stt.vadSilenceMs) },
            set: { model.settings.stt.vadSilenceMs = Int($0.rounded()) }
        )
    }

    private var eagerStableBinding: Binding<Double> {
        Binding(
            get: { Double(model.settings.stt.eagerStableMs) },
            set: { model.settings.stt.eagerStableMs = Int($0.rounded()) }
        )
    }

    private var isBatchProvider: Bool {
        preset.kind == .groq || preset.kind == .customOpenAICompatible
    }

    private var eagerAvailable: Bool {
        preset.isStreaming && !isBatchProvider
    }

    var body: some View {
        SettingsPage(
            title: "Speech",
            subtitle: "Glidepath is voice-in, screen-out. Speech is only ever transcribed — there is no text-to-speech, no spoken replies, and no TTS provider anywhere in the app. ElevenLabs, Deepgram, and the rest are used strictly for speech recognition."
        ) {
            continuousVoiceCard

            SettingsCard(title: "Speech Recognition Provider", systemImage: "waveform") {
                LabeledField("Provider") {
                    Picker("Provider", selection: Binding(
                        get: { model.settings.stt.providerID },
                        set: { model.selectSTTProvider($0) }
                    )) {
                        ForEach(STTPresetCatalog.presets) { item in
                            Text(item.name).tag(item.id)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(maxWidth: 430, alignment: .leading)
                }
                Text(preset.notes)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                LabeledField(
                    "Model",
                    hint: preset.defaultModel.isEmpty
                        ? "Required for this provider: enter the model ID your endpoint expects."
                        : "Leave empty to use \(preset.defaultModel). Pick a suggestion or type any model ID the provider supports."
                ) {
                    HStack(spacing: 8) {
                        TextField(preset.defaultModel.isEmpty ? "Model ID" : preset.defaultModel, text: modelBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: 340)
                        Menu {
                            Button("Use preset default\(preset.defaultModel.isEmpty ? "" : " (\(preset.defaultModel))")") {
                                model.settings.stt.model = ""
                            }
                            if !preset.modelOptions.isEmpty {
                                Divider()
                                ForEach(preset.modelOptions, id: \.self) { option in
                                    Button(option) {
                                        model.settings.stt.model = option
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text("Suggestions")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                LabeledField(
                    "Language",
                    hint: preset.kind == .appleOnDevice
                        ? "BCP-47 locale such as en-US, en-GB, or fr-FR, or auto to follow this Mac's language. Apple's on-device model must support the locale."
                        : "Language hint such as en or en-US. Leave empty to let providers with auto-detection decide."
                ) {
                    TextField("en", text: languageBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(maxWidth: 180)
                }
                if preset.kind != .appleOnDevice {
                    LabeledField(
                        "Custom endpoint (optional)",
                        hint: "Leave empty for \(preset.defaultBaseURL?.isEmpty == false ? preset.defaultBaseURL! : "the provider's default URL"). For custom OpenAI-compatible transcription, enter the base URL that has /audio/transcriptions under it (usually ends in /v1)."
                    ) {
                        TextField(preset.defaultBaseURL ?? "https://…/v1", text: endpointBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
                if preset.supportsKeyterms {
                    LabeledField("Keyterms (optional)", hint: "Comma-separated names, jargon, or product terms to bias recognition.") {
                        TextField("Glidepath, project names, people…", text: keytermsBinding)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            apiKeyCard
            endpointingCard

            if preset.kind == .appleOnDevice {
                SettingsCard(title: "On-device Speech (macOS 26)", systemImage: "lock.shield.fill") {
                    Text("Uses Apple's SpeechAnalyzer and SpeechTranscriber. The first time you talk, macOS may download the speech model for your language — Glidepath shows “Downloading the on-device speech model…” in the bar while that happens. Everything stays on this Mac and costs nothing.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SettingsCard(title: "Input-Only Guarantee", systemImage: "speaker.slash.fill") {
                VStack(alignment: .leading, spacing: 6) {
                    speechBullet("No text-to-speech and no voice replies: model answers are shown as on-screen text, annotations, and actions.")
                    speechBullet("ElevenLabs is used only for Scribe speech-to-text. Deepgram, Google Gemini, AssemblyAI, OpenAI, Groq, and custom endpoints are also transcription-only.")
                    speechBullet("Speech sends audio only to the provider selected above. With Apple Speech, audio never leaves the Mac.")
                }
            }
        }
        .onChange(of: model.settings.stt.providerID) { _, _ in
            sttKeyDraft = ""
            keyMessage = nil
            keyMessageIsError = false
        }
    }

    // MARK: - Continuous voice

    private var continuousVoiceCard: some View {
        SettingsCard(title: "Continuous Voice (Hands-Free)", systemImage: "mic.fill") {
            SettingsToggleRow(
                title: "Continuous voice (hands-free)",
                detail: "Keep one speech session open across turns: just talk after launch and after each task, without pressing Talk or the hotkey. While Glidepath is working, speaking a new instruction interrupts the current task and starts the new one instead.",
                isOn: continuousVoiceBinding
            )
            VStack(alignment: .leading, spacing: 6) {
                speechBullet("Auto-listen: when enabled in Voice mode, Glidepath arms itself at launch and again when a task finishes. The first microphone permission prompt only appears when you press Talk or the hotkey — launch never asks on its own.")
                speechBullet("Mute and resume: click Mute (or press the hotkey while listening, or Esc Esc) to stop listening and keep auto-listen off. Click Resume or press the hotkey to start again. Switching to Typing with ⌘D stops listening; switching back rearms it.")
                speechBullet("Interrupt while working: with a persistent session, just start talking while Glidepath works. The finished transcript cancels the old task and the new instruction starts as soon as it stops.")
                speechBullet("Local voice gate and privacy: the microphone stays armed locally while hands-free is listening, but waiting silence is held in a short local pre-roll and is not streamed to a cloud provider. Only speech (plus trailing silence for turn detection) goes to the provider selected above. With Apple Speech, audio never leaves this Mac.")
                speechBullet("Errors and reconnects: a missing key, denied microphone, or provider failure pauses auto-listen until you retry, switch provider, fix the setting, or save a key. If a provider closes a healthy session (for example Google Live's 10-minute cap), Glidepath reconnects automatically with backoff.")
            }
            .padding(.top, 2)
        }
    }

    // MARK: - API key

    @ViewBuilder
    private var apiKeyCard: some View {
        SettingsCard(title: "Speech API Key", systemImage: "key.fill") {
            if !preset.requiresAPIKey {
                Text(preset.id == STTProviderID.apple
                     ? "Apple's on-device speech recognition needs no API key and works offline. Audio never leaves this Mac."
                     : "No API key is required by default for custom transcription endpoints. If yours needs one, save it below and Glidepath sends it as a Bearer token.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if preset.requiresAPIKey || preset.id == STTProviderID.custom {
                HStack(spacing: 8) {
                    SecureField("Paste \(preset.name) API key", text: $sttKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit { saveSTTKey() }
                    Button("Save Key") { saveSTTKey() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .disabled(sttKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasSTTAPIKey(forProviderID: preset.id) {
                        Button("Remove") {
                            model.removeSTTAPIKey(providerID: preset.id)
                            sttKeyDraft = ""
                            keyMessage = "Key removed from Keychain."
                            keyMessageIsError = false
                        }
                        .buttonStyle(.bordered)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if model.hasSTTAPIKey(forProviderID: preset.id) {
                        Label("A key is saved for \(preset.name) in the macOS Keychain.", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.success)
                    } else if preset.requiresAPIKey {
                        Label("No key saved yet for \(preset.name).", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.warning)
                    } else {
                        Label("Optional for this endpoint.", systemImage: "info.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let console = preset.consoleURL, let url = URL(string: console) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            HStack(spacing: 3) {
                                Text("Get an API key")
                                Image(systemName: "arrow.up.right")
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                    }
                }
                if let keyMessage {
                    Text(keyMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(keyMessageIsError ? Theme.danger : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func saveSTTKey() {
        let trimmed = sttKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            keyMessage = "Paste a key first."
            keyMessageIsError = true
            return
        }
        if let error = model.saveSTTAPIKey(trimmed, providerID: preset.id) {
            keyMessage = "Couldn't save to Keychain: \(error)"
            keyMessageIsError = true
        } else {
            sttKeyDraft = ""
            keyMessage = "Saved the key for \(preset.name) to your macOS Keychain."
            keyMessageIsError = false
        }
    }

    // MARK: - Endpointing

    private var endpointingCard: some View {
        SettingsCard(title: "Turn Detection & Latency", systemImage: "timer") {
            SettingsToggleRow(
                title: "Eager start",
                detail: "Begin the task as soon as a partial transcript stays stable for a moment instead of waiting for the end of your utterance. When the final transcript arrives it is matched against the eager text so the task is not sent twice. In continuous mode the listening session stays open after an eager start.",
                isOn: eagerStartBinding
            )
            .disabled(!eagerAvailable)
            .opacity(eagerAvailable ? 1 : 0.55)
            if isBatchProvider {
                Text("This provider transcribes after you pause: audio is buffered, uploaded when local voice activity detection hears silence, and returned in one piece. Eager start is only available for streaming providers.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            LabeledField(
                "Pause before committing a turn: \(model.settings.stt.vadSilenceMs) ms",
                hint: preset.usesLocalEndpointing
                    ? "Silence needed to end your turn for local endpointing and batch Whisper uploads. Shorter feels snappier; longer tolerates thinking pauses."
                    : "Local fallback only — this provider detects the end of your turn on its servers."
            ) {
                Slider(value: silenceBinding, in: 250...1500, step: 50)
                    .frame(maxWidth: 360)
            }
            LabeledField(
                "Eager-start stability: \(model.settings.stt.eagerStableMs) ms",
                hint: "How long a partial transcript must remain unchanged before an eager start fires."
            ) {
                Slider(value: eagerStableBinding, in: 250...1000, step: 50)
                    .frame(maxWidth: 360)
                    .disabled(!model.settings.stt.eagerStart || !eagerAvailable)
                    .opacity(model.settings.stt.eagerStart && eagerAvailable ? 1 : 0.55)
            }
        }
    }

    private func speechBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 4, height: 4)
                .padding(.top, 5.5)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
