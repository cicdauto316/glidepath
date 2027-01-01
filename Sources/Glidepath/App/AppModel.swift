import AppKit
import AVFoundation
import Combine
import Foundation
import GlidepathCore
import SwiftUI

enum InputMode: String {
    case voice
    case typing

    var title: String {
        switch self {
        case .voice: return "Voice"
        case .typing: return "Typing"
        }
    }

    var iconName: String {
        switch self {
        case .voice: return "mic.fill"
        case .typing: return "keyboard"
        }
    }

    var other: InputMode { self == .voice ? .typing : .voice }
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case providers
    case speech
    case camera
    case general
    case permissions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .providers: return "Providers"
        case .speech: return "Speech"
        case .camera: return "Camera"
        case .general: return "General"
        case .permissions: return "Permissions"
        }
    }

    var iconName: String {
        switch self {
        case .providers: return "cpu"
        case .speech: return "waveform"
        case .camera: return "camera"
        case .general: return "slider.horizontal.3"
        case .permissions: return "lock.shield"
        }
    }
}

enum BarCorner: String {
    case center
    case topLeft
    case topRight
}

enum ModelFetchState: Equatable {
    case idle
    case loading
    case loaded(Int)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isError: Bool {
        if case .failed = self { return true }
        return false
    }

    var message: String? {
        switch self {
        case .idle: return nil
        case .loading: return "Fetching models…"
        case .loaded(let count): return "Loaded \(count) model\(count == 1 ? "" : "s")."
        case .failed(let message): return message
        }
    }
}

enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(current: String, latest: String)
    case updateAvailable(current: String, latest: String, releaseURL: URL, downloadURL: URL?)
    case failed(String)

    var isChecking: Bool {
        if case .checking = self { return true }
        return false
    }
}

struct ActivityItem: Identifiable, Equatable {
    enum Kind: Equatable {
        case tool
        case info
        case photo
        case confirmation
    }

    let id: UUID
    var kind: Kind
    var title: String
    var detail: String?
    var isError: Bool = false
    var isFinished: Bool = true
}

enum AgentRunError: LocalizedError {
    case noProvider
    case missingAPIKey(String)
    case appUnavailable

    var errorDescription: String? {
        switch self {
        case .noProvider:
            return "No model provider is configured. Open Settings → Providers to add one."
        case .missingAPIKey(let name):
            return "\(name) needs an API key. Open Settings → Providers to add one."
        case .appUnavailable:
            return "Glidepath is shutting down."
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    // MARK: - Persisted settings

    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            settingsDidChange(from: oldValue)
        }
    }

    // MARK: - Model catalog

    @Published private(set) var fetchedModels: [String: [ModelInfo]] = [:]
    @Published private(set) var modelFetchStates: [String: ModelFetchState] = [:]

    // MARK: - Run state

    @Published private(set) var isRunning = false
    @Published private(set) var currentInstruction = ""
    @Published private(set) var streamedText = ""
    @Published private(set) var finalText = ""
    @Published private(set) var activityLog: [ActivityItem] = []
    @Published private(set) var pendingConfirmation: ConfirmationRequest?
    @Published var statusMessage: String?
    @Published var statusIsError = false
    @Published private(set) var latencySnapshot = LatencySnapshot()

    // MARK: - Bar & input state

    @Published var draftText = ""
    @Published var inputMode: InputMode = .voice
    @Published var isBarVisible = false
    @Published private(set) var isBarCollapsed: Bool
    @Published private(set) var dockCorner: BarCorner
    @Published var focusTypingRequest = 0
    @Published var barContentSize: CGSize = .zero
    @Published var settingsTab: SettingsTab = .providers
    @Published var hotkeyRegistered = true
    /// Continuous voice was muted by the user for this app session (hotkey/button/Esc Esc).
    @Published private(set) var isHandsFreePaused = false
    /// Continuous voice auto-rearm was stopped by an explicit speech error until the user retries or edits speech settings.
    @Published private(set) var isHandsFreeBlocked = false

    // MARK: - Permissions & camera

    @Published private(set) var permissions = PermissionService.snapshot()
    @Published private(set) var cameraDevices: [CameraDeviceSummary] = []
    @Published var cameraTestMessage: String?

    // MARK: - Updates

    @Published private(set) var updateCheckState: UpdateCheckState = .idle

    // MARK: - Services

    let voice = VoiceController()
    let latency = LatencyTracker()
    let overlay = OverlayController()
    let camera = CameraCaptureService()
    let hotkeyManager = HotkeyManager()
    let registry = ProviderRegistry()

    private(set) lazy var input: InputController = InputController(
        overlay: overlay,
        actionSpeedProvider: { [weak self] in self?.settings.actionSpeed ?? .fast }
    )

    private(set) lazy var toolCore: MacToolCore = MacToolCore(
        overlay: overlay,
        input: input,
        camera: camera,
        settingsProvider: { [weak self] in self?.settings ?? .default },
        onPhotoCaptured: { [weak self] photo in self?.handlePhotoCaptured(photo) }
    )

    private(set) lazy var settingsController: SettingsWindowController = SettingsWindowController(model: self)

    private let store: SettingsStore
    private let catalog = ModelCatalogService()
    private let updateChecker = UpdateChecker()
    private let confirmationController = ConfirmationDialogController()

    private var cancellables = Set<AnyCancellable>()
    private var runTask: Task<Void, Never>?
    private var streamFlushTask: Task<Void, Never>?
    private var streamBuffer = ""
    private var pendingLatencyFlush = false
    /// Opt-in timing trace (`GLIDEPATH_TRACE=1`) written to stderr for latency profiling.
    private let traceEnabled = ProcessInfo.processInfo.environment["GLIDEPATH_TRACE"] == "1"
    private var traceStart: UInt64 = 0
    private var confirmationContinuation: CheckedContinuation<ConfirmationDecision, Never>?
    private var toolItemIDs: [String: UUID] = [:]
    private var saveTask: Task<Void, Never>?
    private var eagerInstruction: String?
    private var eagerStartedAt: Date?
    private var pendingVoiceInstruction: String?
    private var autoListenTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var startTaskID: UUID?
    private var speechRestartTask: Task<Void, Never>?
    private var disconnectAttempts = 0
    private var isShuttingDown = false

    private static let collapsedDefaultsKey = "barCollapsed"
    private static let cornerDefaultsKey = "barCorner"
    private static let eagerFinalMatchWindow: TimeInterval = 6.0
    private static let speechReconnectingMessage = "Speech service ended the session — reconnecting…"
    private static let microphoneRetryingMessage = "Microphone unavailable — retrying automatically…"

    // MARK: - Continuous voice state

    /// Continuous voice setting is on and the bar is in Voice mode (ignoring mute/error state).
    var isContinuousVoiceMode: Bool {
        settings.stt.continuousVoice && inputMode == .voice
    }

    /// Continuous voice is allowed to auto-listen/auto-rearm right now.
    var isHandsFreeArmed: Bool {
        isContinuousVoiceMode && !isHandsFreePaused && !isHandsFreeBlocked && !isShuttingDown
    }

    /// Listening as part of hands-free continuous mode (including while a task is running).
    var isHandsFreeListening: Bool {
        isHandsFreeArmed && voice.isListening
    }

    var isHandsFreePausedForDisplay: Bool {
        isContinuousVoiceMode && isHandsFreePaused
    }

    var isHandsFreeBlockedForDisplay: Bool {
        isContinuousVoiceMode && isHandsFreeBlocked
    }

    /// Continuous voice is waiting on an automatic reconnect after the provider closed the session.
    var isHandsFreeReconnecting: Bool {
        isHandsFreeArmed && autoListenTask != nil
    }

    // MARK: - Init

    init(store: SettingsStore = SettingsStore(fileURL: SettingsStore.defaultFileURL())) {
        self.store = store
        var loaded = store.load()
        if let selected = loaded.selectedProviderID, loaded.providers.contains(where: { $0.id == selected }) {
            // keep
        } else {
            loaded.selectedProviderID = loaded.providers.first?.id
        }
        self.settings = loaded
        let defaults = UserDefaults.standard
        self.isBarCollapsed = defaults.bool(forKey: Self.collapsedDefaultsKey)
        if let raw = defaults.string(forKey: Self.cornerDefaultsKey), let corner = BarCorner(rawValue: raw) {
            self.dockCorner = corner
        } else {
            self.dockCorner = .center
        }
        self.cameraDevices = CameraCaptureService.availableCameras()
        configureBindings()
    }

    private func configureBindings() {
        hotkeyManager.onMainHotkey = { [weak self] in
            self?.handleMainHotkey()
        }
        hotkeyManager.onToggleMode = { [weak self] in
            self?.toggleInputMode()
        }
        hotkeyManager.onDoubleEscape = { [weak self] in
            self?.handleDoubleEscape()
        }
        voice.onCommit = { [weak self] text in
            self?.handleVoiceCommit(text)
        }
        voice.onEagerStart = { [weak self] text in
            self?.handleVoiceEagerStart(text)
        }
        voice.onFailure = { [weak self] message, kind in
            self?.handleVoiceFailure(message, kind: kind)
        }
        voice.onReady = { [weak self] in
            self?.handleVoiceReady()
        }
        voice.onDisconnect = { [weak self] in
            self?.handleVoiceDisconnect()
        }
        voice.$phase
            .sink { [weak self] phase in
                guard let self else { return }
                let active = phase == .listening || phase == .starting
                self.hotkeyManager.setToggleModeHotkeyEnabled(active)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.overlay.refreshScreens()
                self?.refreshCameras()
            }
            .store(in: &cancellables)
    }

    /// Called once at launch after the app is running.
    func start() {
        isShuttingDown = false
        hotkeyManager.install()
        applyHotkey()
        refreshPermissions()
        refreshCameras()
        // Hidden by default: no floating window sits on top of your apps. Press the main hotkey (⌃Space) to
        // summon the centered pill, or launch with --show-bar / --settings.
        let arguments = ProcessInfo.processInfo.arguments
        isBarVisible = arguments.contains("--show-bar") || arguments.contains("--settings")
        ensureHandsFreeListening()
        // Warm the screenshot pipeline and the installed-app catalog off the critical path so the first task's
        // capture and first focus_app lookup are as fast as later ones.
        Task { [weak self] in
            guard let self else { return }
            await self.toolCore.prewarm()
            try? await Task.sleep(nanoseconds: 350_000_000)
            _ = InputController.installedApplications()
        }
    }

    func shutdown() {
        isShuttingDown = true
        autoListenTask?.cancel()
        autoListenTask = nil
        speechRestartTask?.cancel()
        speechRestartTask = nil
        startTask?.cancel()
        startTask = nil
        startTaskID = nil
        if voice.isListening || voice.phase != .idle { voice.stop() }
        if let continuation = confirmationContinuation {
            confirmationContinuation = nil
            continuation.resume(returning: .stop)
        }
        pendingConfirmation = nil
        runTask?.cancel()
        overlay.clearAll()
        camera.releaseWarmSession()
        hotkeyManager.uninstall()
        flushSettings()
    }

    var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }

    // MARK: - Settings persistence

    private func settingsDidChange(from old: AppSettings) {
        if old.hotkey != settings.hotkey {
            applyHotkey()
        }
        if old.camera.keepWarm && !settings.camera.keepWarm {
            camera.releaseWarmSession()
        }
        handleSpeechSettingsChange(from: old)
        scheduleSave()
    }

    private func handleSpeechSettingsChange(from old: AppSettings) {
        let continuousChanged = old.stt.continuousVoice != settings.stt.continuousVoice
        let providerChanged = old.stt.providerID != settings.stt.providerID
        let sessionFieldsChanged = Self.speechSessionSettingsChanged(from: old.stt, to: settings.stt)

        if continuousChanged {
            cancelSpeechRestart()
            if settings.stt.continuousVoice {
                isHandsFreePaused = false
                isHandsFreeBlocked = false
                disconnectAttempts = 0
                ensureHandsFreeListening()
            } else {
                cancelAutoListen()
                if voice.isListening || voice.phase != .idle || startTask != nil { stopListening() }
            }
        }

        guard sessionFieldsChanged else { return }
        if providerChanged {
            // The provider picker is a deliberate switch: reconnect immediately.
            restartHandsFreeSessionImmediately()
        } else {
            // Model, language, endpoint and keyterms fields update on every keystroke. Let typing settle
            // briefly, then reconnect once with the finished settings (if hands-free voice is active).
            isHandsFreeBlocked = false
            disconnectAttempts = 0
            scheduleSpeechSessionRestart()
        }
    }

    /// Session-level speech settings. Timing sliders/eager toggle apply on the next session or reconnect.
    static func speechSessionSettingsChanged(from old: STTConfig, to new: STTConfig) -> Bool {
        old.providerID != new.providerID
            || old.model != new.model
            || old.language != new.language
            || old.endpointOverride != new.endpointOverride
            || old.keyterms != new.keyterms
    }

    private func cancelSpeechRestart() {
        speechRestartTask?.cancel()
        speechRestartTask = nil
    }

    private func restartHandsFreeSessionImmediately() {
        cancelSpeechRestart()
        isHandsFreeBlocked = false
        disconnectAttempts = 0
        cancelAutoListen()
        if voice.isListening || voice.phase != .idle || startTask != nil {
            stopListening()
        }
        ensureHandsFreeListening()
    }

    private func scheduleSpeechSessionRestart() {
        cancelSpeechRestart()
        guard settings.stt.continuousVoice, inputMode == .voice, !isHandsFreePaused, !isShuttingDown else { return }
        speechRestartTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard !Task.isCancelled, let self, !self.isShuttingDown else { return }
            self.speechRestartTask = nil
            guard self.isHandsFreeArmed else { return }
            self.cancelAutoListen()
            if self.voice.isListening || self.voice.phase != .idle || self.startTask != nil {
                self.stopListening()
            }
            self.ensureHandsFreeListening()
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        let snapshot = settings
        let store = self.store
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            do {
                try store.save(snapshot)
            } catch {
                self?.setStatus("Couldn't save settings: \(error.localizedDescription)", error: true)
            }
        }
    }

    func flushSettings() {
        saveTask?.cancel()
        saveTask = nil
        try? store.save(settings)
    }

    func resetSettings() {
        guard let provider = settings.selectedProvider else {
            settings = AppSettings.default
            return
        }
        var fresh = AppSettings.default
        fresh.selectedProviderID = provider.id
        fresh.stt = settings.stt
        fresh.camera = settings.camera
        fresh.hotkey = settings.hotkey
        settings = fresh
        setStatus("Action settings reset to defaults. Saved API keys were kept.", error: false)
    }

    private func applyHotkey() {
        let ok = hotkeyManager.updateMainHotkey(settings.hotkey)
        hotkeyRegistered = ok
        trace("register hotkey \(settings.hotkey.displayString): \(ok)")
        if !ok {
            setStatus("Couldn't register \(settings.hotkey.displayString) — another app may be using it. Pick a different shortcut in Settings → General.", error: true)
        }
    }

    // MARK: - Status helpers

    func setStatus(_ message: String?, error: Bool = false) {
        statusMessage = message
        statusIsError = error
    }

    func dismissStatus() {
        statusMessage = nil
        statusIsError = false
    }

    // MARK: - Providers & API keys

    var activeProvider: ProviderConfig? { settings.selectedProvider }

    var activeProviderID: String? { settings.selectedProvider?.id }

    var activeModel: String {
        guard let provider = settings.selectedProvider else { return "" }
        return settings.selectedModel(for: provider)
    }

    func provider(id: String) -> ProviderConfig? {
        settings.providers.first { $0.id == id }
    }

    private func providerIndex(id: String) -> Int? {
        settings.providers.firstIndex { $0.id == id }
    }

    func updateProvider(_ id: String, _ mutate: (inout ProviderConfig) -> Void) {
        guard let index = providerIndex(id: id) else { return }
        var config = settings.providers[index]
        mutate(&config)
        guard config != settings.providers[index] else { return }
        settings.providers[index] = config
    }

    func providerBinding<Value>(
        _ providerID: String,
        _ keyPath: WritableKeyPath<ProviderConfig, Value>,
        default fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: { [weak self] in self?.provider(id: providerID)?[keyPath: keyPath] ?? fallback },
            set: { [weak self] newValue in
                self?.updateProvider(providerID) { $0[keyPath: keyPath] = newValue }
            }
        )
    }

    func selectProvider(_ id: String) {
        guard settings.providers.contains(where: { $0.id == id }) else { return }
        if settings.selectedProviderID != id {
            settings.selectedProviderID = id
        }
    }

    /// Switches the active provider. If the provider has no model chosen yet (and no default), nudge the user to pick one.
    func makeActive(providerID: String) {
        guard let provider = provider(id: providerID) else { return }
        selectProvider(providerID)
        if settings.selectedModel(for: provider).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setStatus("Choose a model for \(provider.name).", error: false)
        }
    }

    func selectModel(_ modelID: String, for providerID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = providerIndex(id: providerID) else { return }
        if !settings.providers[index].models.contains(trimmed) {
            settings.providers[index].models.append(trimmed)
        }
        if settings.selectedModels[providerID] != trimmed {
            settings.setSelectedModel(trimmed, for: providerID)
        }
    }

    func addManualModel(_ modelID: String, providerID: String) {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        selectModel(trimmed, for: providerID)
        modelFetchStates[providerID] = nil
    }

    @discardableResult
    func addCustomProvider() -> String {
        let config = ProviderPresetCatalog.makeCustomConfig()
        settings.providers.append(config)
        settings.selectedProviderID = config.id
        return config.id
    }

    func removeProvider(id: String) {
        guard let index = providerIndex(id: id), !settings.providers[index].isBuiltIn else { return }
        settings.providers.remove(at: index)
        settings.selectedModels[id] = nil
        fetchedModels[id] = nil
        modelFetchStates[id] = nil
        SecretStore.delete(account: Self.providerKeyAccount(id))
        if settings.selectedProviderID == id {
            settings.selectedProviderID = settings.providers.first?.id ?? ProviderPresetCatalog.kiloID
        }
    }

    func resetProviderToPreset(id: String) {
        guard let index = providerIndex(id: id), let preset = ProviderPresetCatalog.preset(for: id) else { return }
        let fresh = preset.makeConfig()
        let previousModels = settings.providers[index].models
        var updated = fresh
        // Keep user-added model IDs, but restore default URL and protocol.
        let fetchedIDs = Set(fetchedModels[id]?.map(\.id) ?? [])
        for model in previousModels where !fetchedIDs.contains(model) && !updated.models.contains(model) {
            updated.models.append(model)
        }
        settings.providers[index] = updated
        setStatus("Restored \(updated.name) to its default endpoints.", error: false)
    }

    func pickerItems(for provider: ProviderConfig) -> [ModelPickerItem] {
        ModelPickerCatalog.items(
            provider: provider,
            fetched: fetchedModels[provider.id] ?? [],
            activeModel: settings.selectedModel(for: provider)
        )
    }

    func refreshModels(providerID: String) async {
        guard let index = providerIndex(id: providerID) else { return }
        let config = settings.providers[index]
        guard config.supportsModelFetch else {
            modelFetchStates[providerID] = .failed("This provider doesn't support automatic model lists. Type a model ID instead.")
            return
        }
        let key = apiKey(forProviderID: providerID)
        if config.requiresAPIKey && key.isEmpty {
            modelFetchStates[providerID] = .failed("Add an API key first, then refresh models.")
            return
        }
        modelFetchStates[providerID] = .loading
        do {
            let fetched = try await catalog.fetchModels(config: config, apiKey: key.isEmpty ? nil : key)
            guard let currentIndex = providerIndex(id: providerID) else { return }
            let updated = ModelCatalogService.applying(models: fetched, to: settings.providers[currentIndex])
            settings.providers[currentIndex] = updated
            fetchedModels[providerID] = fetched
            modelFetchStates[providerID] = .loaded(fetched.count)
        } catch is CancellationError {
            modelFetchStates[providerID] = .idle
        } catch {
            guard providerIndex(id: providerID) != nil else { return }
            modelFetchStates[providerID] = .failed(Self.describe(error))
        }
    }

    func fetchState(for providerID: String) -> ModelFetchState {
        modelFetchStates[providerID] ?? .idle
    }

    // MARK: - API keys

    private static func providerKeyAccount(_ providerID: String) -> String { "provider.\(providerID)" }
    private static func sttKeyAccount(_ providerID: String) -> String { "stt.\(providerID)" }

    func apiKey(forProviderID id: String) -> String {
        SecretStore.read(account: Self.providerKeyAccount(id))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func apiKey(for provider: ProviderConfig) -> String {
        apiKey(forProviderID: provider.id)
    }

    func hasAPIKey(forProviderID id: String) -> Bool {
        !apiKey(forProviderID: id).isEmpty
    }

    /// Saves (or deletes, when empty) an API key. Returns an error message on failure, nil on success.
    @discardableResult
    func saveAPIKey(_ key: String, providerID: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            SecretStore.delete(account: Self.providerKeyAccount(providerID))
            return nil
        }
        do {
            try SecretStore.write(trimmed, account: Self.providerKeyAccount(providerID))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func removeAPIKey(providerID: String) {
        SecretStore.delete(account: Self.providerKeyAccount(providerID))
    }

    func sttAPIKey(forProviderID id: String) -> String {
        SecretStore.read(account: Self.sttKeyAccount(id))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func hasSTTAPIKey(forProviderID id: String) -> Bool {
        !sttAPIKey(forProviderID: id).isEmpty
    }

    @discardableResult
    func saveSTTAPIKey(_ key: String, providerID: String) -> String? {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            SecretStore.delete(account: Self.sttKeyAccount(providerID))
            return nil
        }
        do {
            try SecretStore.write(trimmed, account: Self.sttKeyAccount(providerID))
            if providerID == settings.stt.providerID { handleSTTCredentialChange() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func removeSTTAPIKey(providerID: String) {
        SecretStore.delete(account: Self.sttKeyAccount(providerID))
        if providerID == settings.stt.providerID { handleSTTCredentialChange() }
    }

    /// A saved or removed speech key is not a settings.json change, so update continuous listening explicitly.
    private func handleSTTCredentialChange() {
        cancelSpeechRestart()
        isHandsFreeBlocked = false
        disconnectAttempts = 0
        cancelAutoListen()
        if voice.isListening || voice.phase != .idle || startTask != nil { stopListening() }
        ensureHandsFreeListening()
    }

    // MARK: - Speech settings

    func selectSTTProvider(_ id: String) {
        guard settings.stt.providerID != id else { return }
        let preset = STTPresetCatalog.preset(for: id)
        // Mutate one copy and assign once so settingsDidChange performs a single provider switch with the
        // final model/endpoint values instead of restarting once per field.
        var next = settings.stt
        next.providerID = id
        if !preset.modelOptions.contains(next.model) {
            next.model = ""
        }
        if preset.kind == .appleOnDevice {
            next.endpointOverride = ""
        }
        settings.stt = next
        // settingsDidChange → handleSpeechSettingsChange restarts or stops listening for the new provider.
    }

    // MARK: - Permissions & camera settings helpers

    func refreshPermissions() {
        applyPermissions(PermissionService.snapshot())
    }

    /// Refreshes TCC status off the main thread so starting a task never waits on permission IPC.
    private func refreshPermissionsInBackground() {
        Task.detached(priority: .utility) { [weak self] in
            let snapshot = PermissionService.snapshot()
            await MainActor.run { [weak self] in
                self?.applyPermissions(snapshot)
            }
        }
    }

    private func applyPermissions(_ snapshot: PermissionSnapshot) {
        let previousMicrophone = permissions.microphone
        let changed = snapshot != permissions
        permissions = snapshot
        if changed {
            hotkeyManager.refreshEscapeTap()
            // If mic access was just granted in System Settings after a mic-denied block, resume hands-free.
            if previousMicrophone != .granted, snapshot.microphone == .granted, isHandsFreeBlocked {
                isHandsFreeBlocked = false
                disconnectAttempts = 0
                ensureHandsFreeListening()
            }
        }
    }

    func requestAccessibility() {
        PermissionService.requestAccessibility()
        refreshPermissions()
    }

    func requestScreenRecording() {
        _ = PermissionService.requestScreenRecording()
        refreshPermissions()
    }

    func requestMicrophone() async {
        let granted = await PermissionService.requestMicrophone()
        refreshPermissions()
        if granted {
            isHandsFreeBlocked = false
            disconnectAttempts = 0
            cancelAutoListen()
            ensureHandsFreeListening()
        } else {
            if settings.stt.continuousVoice {
                isHandsFreeBlocked = true
            }
            cancelAutoListen()
            setStatus(VoiceControllerError.microphoneDenied.errorDescription ?? "Microphone access is denied.", error: true)
            isBarVisible = true
            return
        }
        if !voice.isListening && startTask == nil && autoListenTask == nil {
            setStatus("Microphone permission updated. Click Talk to speak.", error: false)
        }
    }

    func requestCamera() async {
        _ = await PermissionService.requestCamera()
        refreshPermissions()
    }

    func refreshCameras() {
        cameraDevices = CameraCaptureService.availableCameras()
    }

    func cameraBinding<Value>(_ keyPath: WritableKeyPath<CameraSettings, Value>, default fallback: Value) -> Binding<Value> {
        Binding(
            get: { [weak self] in self?.settings.camera[keyPath: keyPath] ?? fallback },
            set: { [weak self] newValue in self?.settings.camera[keyPath: keyPath] = newValue }
        )
    }

    func testCameraPhoto() async {
        cameraTestMessage = "Requesting camera…"
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var authorized = status == .authorized
        if status == .notDetermined {
            authorized = await PermissionService.requestCamera()
            refreshPermissions()
        }
        guard authorized else {
            cameraTestMessage = "Camera access is not granted. Use “Grant Camera Access” above, then try again."
            return
        }
        cameraTestMessage = "Capturing test photo…"
        do {
            let photo = try await camera.captureJPEG(
                deviceUniqueID: settings.camera.deviceUniqueID,
                quality: min(1.0, max(0.4, settings.camera.jpegQuality)),
                keepWarm: false
            )
            cameraTestMessage = "Captured \(photo.width)×\(photo.height) from \(photo.deviceName). Test photos stay on this Mac and are never sent to the model or saved."
        } catch {
            cameraTestMessage = "Camera test failed: \(error.localizedDescription)"
        }
    }

    private func handlePhotoCaptured(_ photo: CameraPhoto) {
        appendActivity(ActivityItem(
            id: UUID(),
            kind: .photo,
            title: "Camera photo captured",
            detail: "\(photo.deviceName) · \(photo.width)×\(photo.height) · attached to the conversation"
        ))
        isBarVisible = true
    }

    // MARK: - Bar state

    func showBar() {
        isBarVisible = true
    }

    func hideBar() {
        if isRunning { return }
        isBarVisible = false
    }

    /// Collapse the compact bar back to the small pill. `.center` keeps it at the Skydive-style top-center
    /// spot; `.topLeft` / `.topRight` dock it in a corner.
    func collapseBar(to corner: BarCorner) {
        isBarCollapsed = true
        dockCorner = corner
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Self.collapsedDefaultsKey)
        defaults.set(corner.rawValue, forKey: Self.cornerDefaultsKey)
    }

    /// Expand the small pill into the compact input capsule, always at top-center. In Typing mode the input
    /// field is focused immediately so you can click the pill once and start typing without a second click.
    func expandBar() {
        let wasCollapsed = isBarCollapsed
        isBarCollapsed = false
        dockCorner = .center
        let defaults = UserDefaults.standard
        defaults.set(false, forKey: Self.collapsedDefaultsKey)
        defaults.set(BarCorner.center.rawValue, forKey: Self.cornerDefaultsKey)
        if inputMode == .typing && wasCollapsed {
            focusTypingRequest += 1
        }
    }

    func toggleInputMode() {
        inputMode = inputMode.other
        isBarVisible = true
        if inputMode == .typing {
            cancelSpeechRestart()
            cancelAutoListen()
            stopListening()
            focusTypingRequest += 1
        } else if !isRunning {
            ensureHandsFreeListening()
            if startTask != nil {
                // Auto-listen is starting; no status needed.
            } else if isHandsFreePausedForDisplay {
                setStatus("Hands-free voice is muted. Click Resume to listen again.", error: false)
            } else if isHandsFreeBlockedForDisplay {
                // Keep the existing error banner visible.
            } else {
                setStatus("Voice mode — click Talk to start listening.", error: false)
            }
        } else {
            // Switching to Voice while a task runs: rearm continuous listening for barge-in.
            ensureHandsFreeListening()
        }
    }

    // MARK: - Voice

    func toggleDictation() {
        if voice.isListening || startTask != nil {
            pauseHandsFreeListening()
        } else {
            startListening()
        }
    }

    /// Manual Talk start: clears mute and error blocks, then starts listening immediately.
    func startListening() {
        guard !voice.isListening, startTask == nil else { return }
        guard !isRunning || (settings.stt.continuousVoice && inputMode == .voice) else {
            setStatus("Glidepath is working. Stop it first or wait for it to finish.", error: false)
            return
        }
        isHandsFreePaused = false
        isHandsFreeBlocked = false
        disconnectAttempts = 0
        cancelSpeechRestart()
        cancelAutoListen()
        inputMode = .voice
        isBarVisible = true
        dismissStatus()
        beginListening()
    }

    /// Mute hands-free listening. A running task keeps going; auto-listen stays off until the user resumes.
    func pauseHandsFreeListening() {
        if settings.stt.continuousVoice {
            isHandsFreePaused = true
        }
        cancelSpeechRestart()
        cancelAutoListen()
        stopListening()
    }

    private func beginListening() {
        guard !voice.isListening, startTask == nil else { return }
        let config = settings.stt
        let key = sttAPIKey(forProviderID: config.providerID)
        eagerInstruction = nil
        eagerStartedAt = nil
        let id = UUID()
        startTaskID = id
        startTask = Task { [weak self] in
            guard let self else { return }
            await self.voice.start(config: config, apiKey: key.isEmpty ? nil : key)
            if self.startTaskID == id {
                self.startTask = nil
                self.startTaskID = nil
            }
        }
    }

    func stopListening() {
        cancelSpeechRestart()
        cancelAutoListen()
        startTask?.cancel()
        startTask = nil
        startTaskID = nil
        eagerInstruction = nil
        eagerStartedAt = nil
        pendingVoiceInstruction = nil
        if voice.isListening || voice.phase != .idle {
            voice.stop()
        }
    }

    private func cancelAutoListen() {
        autoListenTask?.cancel()
        autoListenTask = nil
    }

    /// Auto-listen when continuous voice is armed, without ever triggering the first-run microphone prompt.
    private func ensureHandsFreeListening() {
        guard isHandsFreeArmed, !isShuttingDown, autoListenTask == nil, startTask == nil, !voice.isListening else { return }
        let mic = PermissionService.snapshot().microphone
        if permissions.microphone != mic {
            refreshPermissions()
            guard isHandsFreeArmed, autoListenTask == nil, startTask == nil, !voice.isListening else { return }
        }
        switch mic {
        case .granted:
            beginListening()
        case .notDetermined:
            // Wait for the first manual Talk press so launch never surprises the user with a TCC prompt.
            break
        case .denied, .restricted:
            isHandsFreeBlocked = true
            cancelAutoListen()
            setStatus(VoiceControllerError.microphoneDenied.errorDescription ?? "Microphone access is denied.", error: true)
            isBarVisible = true
        @unknown default:
            break
        }
    }

    private func handleVoiceCommit(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if isHandsFreeArmed {
            // Continuous session stays open across turns. Ignore the final for an utterance that already eager-started.
            if consumeMatchingEagerFinal(cleaned) { return }
            if isRunning {
                // Barge-in: swap to the new instruction as soon as the cancelled run unwinds in finishRun.
                pendingVoiceInstruction = cleaned
                isBarVisible = true
                stopTask(clearPendingInstruction: false)
                return
            }
            startTask(cleaned, keepListening: true)
            return
        }

        // One-shot mode: stop listening on commit, as before.
        if consumeMatchingEagerFinal(cleaned) {
            stopListening()
            return
        }
        stopListening()
        if isRunning {
            draftText = cleaned
            isBarVisible = true
            setStatus("Still working — your instruction is in the input box. Send it when this task finishes.", error: false)
            return
        }
        startTask(cleaned)
    }

    private func handleVoiceEagerStart(_ text: String) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        expireStaleEagerInstruction()
        guard settings.stt.eagerStart, !isRunning, eagerInstruction == nil, !cleaned.isEmpty else { return }
        eagerInstruction = cleaned
        eagerStartedAt = Date()
        // Continuous voice keeps the session open after an eager start so the next utterance needs no button.
        startTask(cleaned, keepListening: isHandsFreeArmed)
    }

    private func expireStaleEagerInstruction() {
        guard let startedAt = eagerStartedAt else { return }
        if Date().timeIntervalSince(startedAt) > Self.eagerFinalMatchWindow {
            eagerInstruction = nil
            eagerStartedAt = nil
        }
    }

    private func consumeMatchingEagerFinal(_ cleaned: String) -> Bool {
        guard let eager = eagerInstruction else { return false }
        let startedAt = eagerStartedAt ?? .distantPast
        eagerInstruction = nil
        eagerStartedAt = nil
        guard Date().timeIntervalSince(startedAt) <= Self.eagerFinalMatchWindow else { return false }
        return VoiceTextMatch.isEagerContinuation(partial: eager, final: cleaned)
    }

    private func handleVoiceReady() {
        disconnectAttempts = 0
        if statusMessage == Self.speechReconnectingMessage || statusMessage == Self.microphoneRetryingMessage {
            dismissStatus()
        }
    }

    private func handleVoiceFailure(_ message: String, kind: VoiceFailureKind) {
        // Keep any committed barge-in instruction: finishRun will still start it once the old run unwinds.
        eagerInstruction = nil
        eagerStartedAt = nil
        cancelSpeechRestart()
        cancelAutoListen()
        isBarVisible = true
        if kind == .audioCapture, isHandsFreeArmed {
            scheduleMicrophoneRetry(after: message)
            return
        }
        if settings.stt.continuousVoice {
            isHandsFreeBlocked = true
        }
        setStatus(message, error: true)
    }

    /// Core Audio can fail transiently while starting the microphone (for example `mlock` failing with
    /// error 2003329396 under wired-memory pressure). Keep hands-free armed and retry with backoff instead
    /// of dropping into the blocked state, which would require a manual press even after the Mac recovers.
    private func scheduleMicrophoneRetry(after message: String) {
        disconnectAttempts += 1
        guard disconnectAttempts <= 4 else {
            isHandsFreeBlocked = true
            cancelAutoListen()
            setStatus("\(message) Click Talk to try again.", error: true)
            return
        }
        let seconds = 1 << (disconnectAttempts - 1) // 1, 2, 4, 8 seconds
        setStatus(Self.microphoneRetryingMessage, error: false)
        autoListenTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled, let self, !self.isShuttingDown else { return }
            self.autoListenTask = nil
            guard self.isHandsFreeArmed else { return }
            self.ensureHandsFreeListening()
        }
    }

    /// The provider closed an otherwise healthy session (for example Google Live's 10-minute cap).
    /// Continuous voice reconnects with backoff; one-shot listening surfaces the old "try again" message.
    private func handleVoiceDisconnect() {
        eagerInstruction = nil
        eagerStartedAt = nil
        guard !isShuttingDown else { return }
        guard isHandsFreeArmed else {
            setStatus(
                VoiceControllerError.streamEnded.errorDescription ?? "The speech service closed the connection. Try listening again.",
                error: true
            )
            isBarVisible = true
            return
        }

        disconnectAttempts += 1
        guard disconnectAttempts <= 4 else {
            isHandsFreeBlocked = true
            cancelAutoListen()
            setStatus(
                "The speech service closed the connection repeatedly. Click Talk to try again.",
                error: true
            )
            isBarVisible = true
            return
        }

        let seconds = 1 << (disconnectAttempts - 1) // 1, 2, 4, 8 seconds
        cancelAutoListen()
        setStatus(Self.speechReconnectingMessage, error: false)
        isBarVisible = true
        autoListenTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
            guard !Task.isCancelled, let self, !self.isShuttingDown else { return }
            self.autoListenTask = nil
            guard self.isHandsFreeArmed else { return }
            self.ensureHandsFreeListening()
        }
    }

    // MARK: - Hotkeys

    /// Skydive-style summon: the main hotkey (default ⌃Space) shows a small pill centered on screen and
    /// pressing it again hides it. Clicking the pill expands the compact bar.
    func handleMainHotkey() {
        trace("main hotkey pressed")
        guard pendingConfirmation == nil else { return }
        toggleBar()
    }

    func toggleBar() {
        if isBarVisible {
            trace("toggleBar -> hidden")
            isBarVisible = false
            return
        }
        trace("toggleBar -> shown (centered pill)")
        isBarCollapsed = true
        dockCorner = .center
        isBarVisible = true
    }

    func handleDoubleEscape() {
        if isRunning || pendingConfirmation != nil {
            // Esc Esc is the full stop: mute hands-free too so it does not quietly rearm afterwards.
            if settings.stt.continuousVoice && inputMode == .voice {
                isHandsFreePaused = true
            }
            cancelSpeechRestart()
            stopListening()
            stopTask()
            overlay.clearAll()
            setStatus("Stopped.", error: false)
            isBarVisible = true
            return
        }
        if isBarVisible {
            // Hide the floating pill/bar entirely; the menu bar icon remains.
            isBarVisible = false
            return
        }
        // Bar hidden and no task: Esc Esc still mutes hands-free / stops one-shot listening.
        if voice.isListening || startTask != nil || autoListenTask != nil {
            if settings.stt.continuousVoice && inputMode == .voice {
                isHandsFreePaused = true
            }
            cancelSpeechRestart()
            stopListening()
        }
    }

    // MARK: - Running tasks

    func submitTypedInstruction() {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        draftText = ""
        stopListening()
        startTask(text)
    }

    func startTask(_ instruction: String, keepListening: Bool = false) {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if isRunning {
            draftText = text
            return
        }
        if !keepListening {
            stopListening()
        }
        overlay.clearAll()
        overlay.hideCursor()
        dismissStatus()
        resetPendingStream()
        currentInstruction = text
        streamedText = ""
        finalText = ""
        activityLog = []
        toolItemIDs = [:]
        pendingConfirmation = nil
        isRunning = true
        toolCore.setInstruction(text)
        traceStart = DispatchTime.now().uptimeNanoseconds
        trace("task start: \(text)")
        latency.beginRun(providerName: activeProvider?.name ?? "", model: activeModel)
        publishLatency()
        if !isBarVisible {
            // A task started by voice while the bar was hidden: surface the small centered pill for progress.
            isBarCollapsed = true
            dockCorner = .center
            isBarVisible = true
        } else if !isBarCollapsed {
            // Skydive-style: once the instruction is sent the top item folds back into the small pill —
            // progress and the reply appear in the separate textbox underneath.
            isBarCollapsed = true
        }
        refreshPermissionsInBackground()

        let config = AgentLoopConfiguration(settings: settings)
        let registry = self.registry

        runTask = Task { [weak self] in
            guard let self else { return }
            let loop = AgentLoop(registry: registry, configuration: config)
            let executor = MacToolExecutor(core: self.toolCore)
            let result = await loop.run(
                instruction: text,
                modelResolver: { [weak self] in
                    guard let self else { throw AgentRunError.appUnavailable }
                    return try await self.resolveActiveModel()
                },
                executor: executor,
                confirmationHandler: { [weak self] request in
                    guard let self else { return .deny(reason: "Glidepath is unavailable.") }
                    return await self.presentConfirmation(request)
                },
                onEvent: { [weak self] event in
                    await self?.handle(event)
                }
            )
            self.finishRun(result)
        }
    }

    func stopTask(clearPendingInstruction: Bool = true) {
        guard isRunning else { return }
        if clearPendingInstruction {
            // An explicit stop also drops the eager-start bookkeeping: a later provider final for the
            // cancelled utterance must not be swallowed as the eager continuation.
            pendingVoiceInstruction = nil
            eagerInstruction = nil
            eagerStartedAt = nil
        }
        if confirmationContinuation != nil {
            resolveConfirmation(.stop)
        }
        runTask?.cancel()
    }

    private func resolveActiveModel() throws -> ResolvedModel {
        guard let provider = settings.selectedProvider else {
            throw AgentRunError.noProvider
        }
        let model = settings.selectedModel(for: provider).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey(for: provider)
        if provider.requiresAPIKey && key.isEmpty {
            throw AgentRunError.missingAPIKey(provider.name)
        }
        return ResolvedModel(provider: provider, model: model, apiKey: key.isEmpty ? nil : key)
    }

    private func finishRun(_ result: AgentRunResult) {
        trace("finishRun status=\(result.status) steps=\(result.steps)")
        runTask = nil
        isRunning = false
        overlay.hideCursor()
        if !settings.camera.keepWarm {
            camera.releaseWarmSession()
        }
        if let continuation = confirmationContinuation {
            confirmationContinuation = nil
            pendingConfirmation = nil
            confirmationController.dismiss()
            continuation.resume(returning: .stop)
        }
        // Publish any text buffered by the throttle before the final state transition.
        flushPendingStream()
        latency.finish()
        publishLatency()
        switch result.status {
        case .completed:
            if finalText.isEmpty { finalText = result.finalText }
            if streamedText == finalText { streamedText = "" }
        case .cancelled:
            resetPendingStream()
            streamedText = ""
        case .failed(let message):
            resetPendingStream()
            streamedText = ""
            if statusMessage == nil {
                setStatus(message, error: true)
            }
        case .maxStepsReached:
            resetPendingStream()
            streamedText = ""
        }

        // A barge-in instruction queued while the old task was running starts now, after that task is fully done.
        let pending = pendingVoiceInstruction
        pendingVoiceInstruction = nil
        if let pending, !pending.isEmpty {
            startTask(pending, keepListening: true)
        }
        // In continuous mode, keep/rearm listening for the next instruction (unless muted, blocked or typing).
        ensureHandsFreeListening()
    }

    /// Streamed deltas arrive several times per token burst; applying each one straight to `@Published`
    /// state re-renders the SwiftUI bar and reflows the text view repeatedly. Append to a small buffer and
    /// publish at most every 50 ms, while always publishing the first token immediately and flushing at step
    /// boundaries, completion, cancellation and failure.
    private static let streamFlushIntervalNs: UInt64 = 50_000_000

    private func publishLatency() {
        latencySnapshot = latency.snapshot
    }

    private func resetPendingStream() {
        streamFlushTask?.cancel()
        streamFlushTask = nil
        streamBuffer = ""
        pendingLatencyFlush = false
    }

    /// Cancels any scheduled flush and applies the buffer right away (first token, step end, end of run).
    private func publishStreamNow() {
        streamFlushTask?.cancel()
        streamFlushTask = nil
        if !streamBuffer.isEmpty {
            streamedText += streamBuffer
            streamBuffer = ""
        }
        pendingLatencyFlush = false
        latencySnapshot = latency.snapshot
    }

    private func flushPendingStream() {
        if !streamBuffer.isEmpty {
            streamedText += streamBuffer
            streamBuffer = ""
        }
        if pendingLatencyFlush {
            pendingLatencyFlush = false
            latencySnapshot = latency.snapshot
        }
    }

    private func scheduleStreamFlush() {
        guard streamFlushTask == nil else { return }
        streamFlushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.streamFlushIntervalNs)
            guard !Task.isCancelled, let self else { return }
            self.streamFlushTask = nil
            self.flushPendingStream()
        }
    }

    private func trace(_ message: @autoclosure () -> String) {
        guard traceEnabled else { return }
        let now = DispatchTime.now().uptimeNanoseconds
        let elapsed = traceStart == 0 ? 0.0 : Double(now &- traceStart) / 1_000_000
        let line = String(format: "[glidepath %7.1f ms] %@\n", elapsed, message())
        FileHandle.standardError.write(Data(line.utf8))
    }

    private func handle(_ event: AgentEvent) {
        switch event {
        case .runStarted:
            trace("runStarted")

        case .stepStarted(let step, let providerName, let model):
            trace("step \(step) started (\(providerName) / \(model))")
            resetPendingStream()
            latency.beginStep(step: step, providerName: providerName, model: model)
            publishLatency()

        case .assistantTextDelta(let delta):
            let firstToken = latency.noteTextDelta()
            if firstToken { trace("first token") }
            streamBuffer += delta
            if firstToken || streamedText.isEmpty {
                publishStreamNow()
            } else {
                pendingLatencyFlush = true
                scheduleStreamFlush()
            }

        case .assistantMessage(let text, let toolCalls):
            trace("assistantMessage (\(text.count) chars, \(toolCalls.count) tool calls)")
            resetPendingStream()
            latency.endStep()
            publishLatency()
            if toolCalls.isEmpty {
                streamedText = text
            } else {
                // Narration before tool calls is kept as a compact activity note.
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    appendActivity(ActivityItem(id: UUID(), kind: .info, title: trimmed, detail: nil))
                }
                streamedText = ""
            }

        case .toolExecutionStarted(let call):
            trace("tool \(call.name) started \(call.arguments.prefix(120))")
            latency.beginTool()
            let id = UUID()
            toolItemIDs[call.id] = id
            appendActivity(ActivityItem(
                id: id,
                kind: .tool,
                title: ToolCallSummary.describe(call),
                detail: nil,
                isFinished: false
            ))

        case .toolExecutionFinished(let call, let result):
            trace("tool \(call.name) finished (isError=\(result.isError), images=\(result.images.count))")
            latency.endTool()
            publishLatency()
            let detail = ToolCallSummary.shortResult(result)
            if let id = toolItemIDs.removeValue(forKey: call.id),
               let index = activityLog.firstIndex(where: { $0.id == id }) {
                activityLog[index].detail = detail
                activityLog[index].isError = result.isError
                activityLog[index].isFinished = true
            } else {
                appendActivity(ActivityItem(
                    id: UUID(),
                    kind: .tool,
                    title: ToolCallSummary.describe(call),
                    detail: detail,
                    isError: result.isError,
                    isFinished: true
                ))
            }
            if !result.images.isEmpty {
                let label = result.images.count == 1 ? "1 image" : "\(result.images.count) images"
                appendActivity(ActivityItem(
                    id: UUID(),
                    kind: .info,
                    title: "Attached \(label) to the conversation",
                    detail: nil
                ))
            }

        case .confirmationRequested(let request):
            pendingConfirmation = request

        case .confirmationResolved(_, let decision):
            pendingConfirmation = nil
            let description: String
            switch decision {
            case .approve: description = "approved"
            case .deny: description = "declined"
            case .stop: description = "stopped"
            }
            appendActivity(ActivityItem(
                id: UUID(),
                kind: .confirmation,
                title: "You \(description) the action",
                detail: nil,
                isError: false
            ))

        case .contextAttached(let attached):
            let dims = attached.images.first.flatMap { image in
                image.width.flatMap { w in image.height.map { "\(w)x\($0)" } }
            } ?? "-"
            trace("contextAttached (\(attached.images.count) images, \(dims))")

        case .completed(let text):
            trace("completed")
            resetPendingStream()
            finalText = text
            streamedText = ""
            latency.finish()
            publishLatency()

        case .cancelled:
            trace("cancelled")
            resetPendingStream()
            streamedText = ""
            latency.finish()
            publishLatency()

        case .failed(let message):
            trace("failed: \(message)")
            resetPendingStream()
            streamedText = ""
            latency.finish()
            publishLatency()
            setStatus(message, error: true)
        }
    }

    private func appendActivity(_ item: ActivityItem) {
        activityLog.append(item)
        if activityLog.count > 40 {
            activityLog.removeFirst(activityLog.count - 40)
        }
    }

    func clearConversation() {
        guard !isRunning else { return }
        resetPendingStream()
        finalText = ""
        streamedText = ""
        activityLog = []
        toolItemIDs = [:]
        dismissStatus()
        latencySnapshot = LatencySnapshot()
    }

    // MARK: - Confirmations

    @MainActor
    private func presentConfirmation(_ request: ConfirmationRequest) async -> ConfirmationDecision {
        await withCheckedContinuation { (continuation: CheckedContinuation<ConfirmationDecision, Never>) in
            confirmationContinuation = continuation
            pendingConfirmation = request
            confirmationController.show(request: request) { [weak self] decision in
                self?.resolveConfirmation(decision, requestID: request.id)
            }
        }
    }

    func resolveConfirmation(_ decision: ConfirmationDecision, requestID: UUID? = nil) {
        if let requestID, pendingConfirmation?.id != requestID { return }
        guard let continuation = confirmationContinuation else { return }
        confirmationContinuation = nil
        pendingConfirmation = nil
        confirmationController.dismiss()
        continuation.resume(returning: decision)
    }

    // MARK: - Updates

    @discardableResult
    func checkForUpdates() async -> UpdateCheckState {
        guard !updateCheckState.isChecking else { return updateCheckState }
        updateCheckState = .checking
        do {
            let (status, _) = try await updateChecker.checkForUpdates(currentVersion: appVersion)
            switch status {
            case .upToDate(let current, let latest):
                updateCheckState = .upToDate(current: current, latest: latest)
            case .updateAvailable(let current, let latest, let releaseURL, let downloadURL):
                updateCheckState = .updateAvailable(current: current, latest: latest, releaseURL: releaseURL, downloadURL: downloadURL)
            }
        } catch {
            updateCheckState = .failed(Self.describe(error))
        }
        return updateCheckState
    }

    func openUpdateReleasePage() {
        guard case .updateAvailable(_, _, let releaseURL, _) = updateCheckState else { return }
        openURL(releaseURL)
    }

    func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    // MARK: - Settings window

    func openSettings(tab: SettingsTab? = nil) {
        if let tab { settingsTab = tab }
        settingsController.show()
    }

    // MARK: - Helpers

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription, !message.isEmpty {
            return message
        }
        let message = error.localizedDescription
        return message.isEmpty ? "Something went wrong." : message
    }
}
