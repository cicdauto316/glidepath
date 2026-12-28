import Foundation

public enum ActionSpeed: String, Codable, CaseIterable, Sendable {
    case deliberate
    case balanced
    case fast

    public var displayName: String {
        switch self {
        case .deliberate: return "Deliberate"
        case .balanced: return "Balanced"
        case .fast: return "Fast"
        }
    }

    /// Cursor travel time in milliseconds for a typical 600 px move.
    public var cursorMoveDurationMs: Int {
        switch self {
        case .deliberate: return 420
        case .balanced: return 180
        case .fast: return 45
        }
    }

    /// Pause after synthetic input before taking the next screenshot.
    public var postActionSettleMs: Int {
        switch self {
        case .deliberate: return 220
        case .balanced: return 110
        case .fast: return 30
        }
    }

    /// Delay between mouse down and mouse up.
    public var clickDwellMs: Int {
        switch self {
        case .deliberate: return 70
        case .balanced: return 25
        case .fast: return 8
        }
    }

    /// Strings at least this long are inserted via paste when possible.
    public var pasteThresholdCharacters: Int {
        switch self {
        case .deliberate: return 24
        case .balanced: return 12
        case .fast: return 1
        }
    }

    public var scrollStepLines: Int {
        switch self {
        case .deliberate: return 2
        case .balanced: return 4
        case .fast: return 8
        }
    }

    /// Time between consecutive settle-check frames after a screen-changing action.
    public var settleQuietMs: Int {
        switch self {
        case .deliberate: return 150
        case .balanced: return 90
        case .fast: return 40
        }
    }

    /// Pause between repeated clicks of a double- or triple-click.
    public var multiClickIntervalMs: Int {
        switch self {
        case .deliberate: return 110
        case .balanced: return 70
        case .fast: return 40
        }
    }

    /// Key-down to key-up dwell in milliseconds.
    public var keyDwellMs: Int {
        switch self {
        case .deliberate: return 24
        case .balanced: return 14
        case .fast: return 8
        }
    }

    /// Wait after ⌘V before restoring the previous clipboard contents.
    public var pasteboardRestoreMs: Int {
        switch self {
        case .deliberate: return 320
        case .balanced: return 220
        case .fast: return 140
        }
    }

    /// Pause between scroll-wheel chunks (there is no trailing pause after the last chunk).
    public var scrollChunkDelayMs: Int {
        switch self {
        case .deliberate: return 22
        case .balanced: return 14
        case .fast: return 8
        }
    }

    /// Pause after each chunk of directly synthesized Unicode text.
    public var directTypeChunkDelayMs: Int {
        switch self {
        case .deliberate: return 16
        case .balanced: return 10
        case .fast: return 6
        }
    }

    /// Press-to-release duration for drags when the tool does not pass `duration_ms`.
    public var dragDurationMs: Int {
        switch self {
        case .deliberate: return 420
        case .balanced: return 260
        case .fast: return 150
        }
    }

    /// Longest edge, in pixels, of the screenshot sent to the model. Smaller images upload and prefill
    /// markedly faster (fewer vision tokens) while coordinates still map exactly through the capture geometry.
    /// Zero keeps the display's native resolution.
    public var screenshotMaxEdge: Int {
        switch self {
        case .deliberate: return 0
        case .balanced: return 1600
        case .fast: return 1280
        }
    }
}

public struct HotkeyConfig: Codable, Equatable, Sendable {
    /// macOS virtual key code. Default 49 is Space.
    public var keyCode: UInt32
    /// Allowed: control, option, command, shift.
    public var modifiers: [String]

    public init(keyCode: UInt32 = 49, modifiers: [String] = ["control"]) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let `default` = HotkeyConfig()

    public var displayString: String {
        var result = ""
        if modifiers.contains("control") { result += "⌃" }
        if modifiers.contains("option") { result += "⌥" }
        if modifiers.contains("shift") { result += "⇧" }
        if modifiers.contains("command") { result += "⌘" }
        result += HotkeyConfig.keyName(for: keyCode)
        return result
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 53: return "Esc"
        case 50: return "`"
        case 0: return "A"
        case 1: return "S"
        case 2: return "D"
        case 3: return "F"
        case 4: return "H"
        case 5: return "G"
        case 11: return "B"
        case 12: return "Q"
        case 13: return "W"
        case 14: return "E"
        case 15: return "R"
        case 17: return "T"
        case 31: return "O"
        case 32: return "U"
        case 34: return "I"
        case 35: return "P"
        case 37: return "L"
        case 38: return "J"
        case 40: return "K"
        case 45: return "N"
        case 46: return "M"
        default: return "Key\(keyCode)"
        }
    }
}

public struct CameraSettings: Codable, Equatable, Sendable {
    /// AVFoundation unique device ID. Nil means automatic (built-in, then Continuity Camera, then first available).
    public var deviceUniqueID: String?
    public var keepWarm: Bool
    public var jpegQuality: Double

    public init(deviceUniqueID: String? = nil, keepWarm: Bool = false, jpegQuality: Double = 0.9) {
        self.deviceUniqueID = deviceUniqueID
        self.keepWarm = keepWarm
        self.jpegQuality = jpegQuality
    }

    public static let `default` = CameraSettings()
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var providers: [ProviderConfig]
    public var selectedProviderID: String?
    /// Model selection per provider ID.
    public var selectedModels: [String: String]
    public var actionSpeed: ActionSpeed
    public var customInstructions: String
    public var stt: STTConfig
    public var camera: CameraSettings
    public var hotkey: HotkeyConfig
    public var showLatencyHUD: Bool
    public var maxAgentSteps: Int
    /// Maximum number of screenshots kept in the model context.
    public var maxImagesInContext: Int
    public var maxHistoryUnits: Int

    public init(
        schemaVersion: Int = 1,
        providers: [ProviderConfig] = ProviderPresetCatalog.makeDefaultConfigs(),
        selectedProviderID: String? = ProviderPresetCatalog.kiloID,
        selectedModels: [String: String] = [:],
        actionSpeed: ActionSpeed = .fast,
        customInstructions: String = "",
        stt: STTConfig = .default,
        camera: CameraSettings = .default,
        hotkey: HotkeyConfig = .default,
        showLatencyHUD: Bool = false,
        maxAgentSteps: Int = 40,
        maxImagesInContext: Int = 3,
        maxHistoryUnits: Int = 8
    ) {
        self.schemaVersion = schemaVersion
        self.providers = providers
        self.selectedProviderID = selectedProviderID
        self.selectedModels = selectedModels
        self.stt = stt
        self.customInstructions = customInstructions
        self.actionSpeed = actionSpeed
        self.camera = camera
        self.hotkey = hotkey
        self.showLatencyHUD = showLatencyHUD
        self.maxAgentSteps = maxAgentSteps
        self.maxImagesInContext = maxImagesInContext
        self.maxHistoryUnits = maxHistoryUnits
    }

    public static let `default` = AppSettings()

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, providers, selectedProviderID, selectedModels, actionSpeed, customInstructions
        case stt, camera, hotkey, showLatencyHUD, maxAgentSteps, maxImagesInContext, maxHistoryUnits
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        providers = try c.decodeIfPresent([ProviderConfig].self, forKey: .providers) ?? ProviderPresetCatalog.makeDefaultConfigs()
        selectedProviderID = try c.decodeIfPresent(String.self, forKey: .selectedProviderID) ?? ProviderPresetCatalog.kiloID
        selectedModels = try c.decodeIfPresent([String: String].self, forKey: .selectedModels) ?? [:]
        actionSpeed = try c.decodeIfPresent(ActionSpeed.self, forKey: .actionSpeed) ?? .fast
        customInstructions = try c.decodeIfPresent(String.self, forKey: .customInstructions) ?? ""
        stt = try c.decodeIfPresent(STTConfig.self, forKey: .stt) ?? .default
        camera = try c.decodeIfPresent(CameraSettings.self, forKey: .camera) ?? .default
        hotkey = try c.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? .default
        showLatencyHUD = try c.decodeIfPresent(Bool.self, forKey: .showLatencyHUD) ?? false
        maxAgentSteps = try c.decodeIfPresent(Int.self, forKey: .maxAgentSteps) ?? 40
        maxImagesInContext = try c.decodeIfPresent(Int.self, forKey: .maxImagesInContext) ?? 3
        maxHistoryUnits = try c.decodeIfPresent(Int.self, forKey: .maxHistoryUnits) ?? 8
    }

    public var selectedProvider: ProviderConfig? {
        guard let selectedProviderID else { return providers.first }
        return providers.first { $0.id == selectedProviderID } ?? providers.first
    }

    public func selectedModel(for provider: ProviderConfig) -> String {
        if let chosen = selectedModels[provider.id], !chosen.isEmpty { return chosen }
        return provider.defaultModel
    }

    public mutating func setSelectedModel(_ model: String, for providerID: String) {
        selectedModels[providerID] = model
    }

    public mutating func mergeBuiltInProviders() {
        let existingIDs = Set(providers.map(\.id))
        for preset in ProviderPresetCatalog.presets where !existingIDs.contains(preset.id) {
            providers.append(preset.makeConfig())
        }
    }
}

public enum SettingsStoreError: Error, LocalizedError {
    case cannotCreateDirectory(String)
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cannotCreateDirectory(let detail): return "Could not create settings directory: \(detail)"
        case .encodingFailed(let detail): return "Could not encode settings: \(detail)"
        }
    }
}

/// Locations of Glidepath's per-user data files. `GLIDEPATH_DATA_DIR` overrides the directory for isolated
/// demos, profiling and tests without touching the user's real settings, secrets or single-instance lock.
public enum GlidepathPaths {
    public static func dataDirectory() -> URL {
        if let override = ProcessInfo.processInfo.environment["GLIDEPATH_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Glidepath", isDirectory: true)
    }
}

/// JSON-backed settings persistence. API keys are never stored here — only non-secret configuration.
public final class SettingsStore: @unchecked Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public static func defaultFileURL() -> URL {
        GlidepathPaths.dataDirectory().appendingPathComponent("settings.json")
    }

    public func load() -> AppSettings {
        guard let data = try? Data(contentsOf: fileURL) else {
            return AppSettings.default
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            var settings = try decoder.decode(AppSettings.self, from: data)
            settings.mergeBuiltInProviders()
            return settings
        } catch {
            // Keep a copy of a corrupt file for diagnostics rather than silently overwriting the user's only copy.
            let backup = fileURL.deletingLastPathComponent().appendingPathComponent("settings.corrupt.json")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: fileURL, to: backup)
            return AppSettings.default
        }
    }

    public func save(_ settings: AppSettings) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(settings)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            throw SettingsStoreError.encodingFailed(error.localizedDescription)
        }
    }
}
