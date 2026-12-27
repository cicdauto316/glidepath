// Minimal Linux stand-in for the macOS 26 SpeechAnalyzer surface used by AppleSpeechSession. Verification only.
@_exported import Foundation
import AVFoundation

public protocol SpeechModule {}

public final class SpeechTranscriber: SpeechModule {
    public struct ReportingOption: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let volatileResults = ReportingOption(rawValue: 1 << 0)
        public static let fastResults = ReportingOption(rawValue: 1 << 1)
    }
    public struct TranscriptionOption: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let punctuation = TranscriptionOption(rawValue: 1 << 0)
    }
    public struct ResultAttributeOption: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let audioTimeRange = ResultAttributeOption(rawValue: 1 << 0)
    }
    public struct Result: Sendable {
        public var text: AttributedString
        public var isFinal: Bool
    }

    public static var isAvailable: Bool { true }
    public static func supportedLocale(equivalentTo locale: Locale) async -> Locale? { locale }

    private let storedResults: AsyncThrowingStream<Result, Error>

    public init(
        locale: Locale,
        transcriptionOptions: Set<TranscriptionOption> = [],
        reportingOptions: Set<ReportingOption> = [],
        attributeOptions: Set<ResultAttributeOption> = []
    ) {
        storedResults = AsyncThrowingStream { continuation in
            continuation.finish()
        }
    }

    public var results: AsyncThrowingStream<Result, Error> { storedResults }
}

public struct AssetInstallationRequest {
    public func downloadAndInstall() async throws {}
}

public enum AssetInventory {
    public static func assetInstallationRequest(supporting modules: [any SpeechModule]) async throws -> AssetInstallationRequest? { nil }
}

public struct AnalyzerInput {
    public init(buffer: AVAudioPCMBuffer) {}
}

public final class SpeechAnalyzer {
    public init(modules: [any SpeechModule]) {}
    public static func bestAvailableAudioFormat(compatibleWith modules: [any SpeechModule]) async -> AVAudioFormat? {
        AVAudioFormat(sampleRate: 48000, channels: 1)
    }
    public func start(inputSequence: AsyncStream<AnalyzerInput>) async throws {}
    public func finalizeAndFinishThroughEndOfInput() async throws {}
    public func cancelAndFinishNow() async {}
}
