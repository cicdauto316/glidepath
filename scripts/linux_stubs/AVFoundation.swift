// Minimal Linux stand-in for the parts of AVFoundation used by Glidepath's audio/speech code.
// Used ONLY by scripts/check_linux.sh to type-check macOS sources on Linux; never shipped.
@_exported import Foundation

public typealias AVAudioFrameCount = UInt32
public typealias AVAudioPacketCount = UInt32
public typealias AVAudioNodeBus = Int

public enum AVAudioCommonFormat {
    case otherFormat
    case pcmFormatFloat32
    case pcmFormatFloat64
    case pcmFormatInt16
    case pcmFormatInt32
}

open class AVAudioFormat {
    public var sampleRate: Double
    public var channelCount: UInt32
    public var isInterleaved: Bool
    public init?(commonFormat format: AVAudioCommonFormat, sampleRate: Double, channels: UInt32, interleaved: Bool) {
        guard sampleRate > 0, channels > 0 else { return nil }
        self.sampleRate = sampleRate
        self.channelCount = channels
        self.isInterleaved = interleaved
    }
    public init(sampleRate: Double, channels: UInt32) {
        self.sampleRate = sampleRate
        self.channelCount = channels
        self.isInterleaved = true
    }
}

open class AVAudioBuffer {}

open class AVAudioPCMBuffer: AVAudioBuffer {
    public var frameLength: AVAudioFrameCount = 0
    public var int16ChannelData: UnsafePointer<UnsafeMutablePointer<Int16>>?
    public var floatChannelData: UnsafePointer<UnsafeMutablePointer<Float>>?
    public init?(pcmFormat format: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        super.init()
    }
}

public typealias AVAudioConverterInputBlock = (AVAudioPacketCount, UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer?

public enum AVAudioConverterInputStatus {
    case haveData
    case noDataNow
    case endOfStream
}

public enum AVAudioConverterOutputStatus {
    case haveData
    case inputRanDry
    case endOfStream
    case error
}

open class AVAudioConverter {
    public let outputFormat: AVAudioFormat
    public init?(from sourceFormat: AVAudioFormat, to destinationFormat: AVAudioFormat) {
        self.outputFormat = destinationFormat
    }
    public func convert(
        to outputBuffer: AVAudioPCMBuffer,
        error outError: UnsafeMutablePointer<NSError?>?,
        withInputFrom inputBlock: @escaping AVAudioConverterInputBlock
    ) -> AVAudioConverterOutputStatus {
        return .haveData
    }
}

public class AVAudioTime {}

public typealias AVAudioNodeTapBlock = (AVAudioPCMBuffer, AVAudioTime) -> Void

open class AVAudioInputNode {
    public func outputFormat(forBus bus: AVAudioNodeBus) -> AVAudioFormat { AVAudioFormat(sampleRate: 48000, channels: 1) }
    public func installTap(onBus bus: AVAudioNodeBus, bufferSize: AVAudioFrameCount, format: AVAudioFormat?, block tapBlock: @escaping AVAudioNodeTapBlock) {}
    public func removeTap(onBus bus: AVAudioNodeBus) {}
}

open class AVAudioEngine {
    public let inputNode = AVAudioInputNode()
    public init() {}
    public func prepare() {}
    public func start() throws {}
    public func stop() {}
}

// MARK: - Capture (camera) surface

public enum AVAuthorizationStatus: Int {
    case notDetermined = 0
    case restricted = 1
    case denied = 2
    case authorized = 3
}

public enum AVMediaType {
    case video
    case audio
}

public struct AVVideoCodecType: RawRepresentable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let jpeg = AVVideoCodecType(rawValue: "public.jpeg")
    public static let hevc = AVVideoCodecType(rawValue: "public.hevc")
}

public let AVVideoCodecKey: String = "AVVideoCodecKey"

open class AVCaptureDevice {
    public enum DeviceType: Hashable {
        case builtInWideAngleCamera
        case continuityCamera
        case external
        case deskViewCamera
    }
    public enum Position {
        case unspecified
        case builtIn
        case external
    }
    public struct DiscoverySession {
        public init(deviceTypes: [AVCaptureDevice.DeviceType], mediaType: AVMediaType, position: AVCaptureDevice.Position) {}
        public var devices: [AVCaptureDevice] { [] }
    }
    public var uniqueID: String = "camera-1"
    public var localizedName: String = "Camera"
    public var deviceType: DeviceType = .builtInWideAngleCamera
    public static func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus { .authorized }
    public static func requestAccess(for mediaType: AVMediaType, completionHandler handler: @escaping (Bool) -> Void) { handler(true) }
}

open class AVCaptureInput {
    public init() {}
}
open class AVCaptureOutput {
    public init() {}
}

open class AVCaptureDeviceInput: AVCaptureInput {
    public init(device: AVCaptureDevice) throws {}
}

open class AVCaptureSession {
    public enum Preset {
        case photo
        case high
        case medium
        case low
    }
    public var sessionPreset: Preset = .high
    public var isRunning: Bool { false }
    public init() {}
    public func canSetSessionPreset(_ preset: Preset) -> Bool { true }
    public func beginConfiguration() {}
    public func commitConfiguration() {}
    public func canAddInput(_ input: AVCaptureInput) -> Bool { true }
    public func addInput(_ input: AVCaptureInput) {}
    public func canAddOutput(_ output: AVCaptureOutput) -> Bool { true }
    public func addOutput(_ output: AVCaptureOutput) {}
    public func startRunning() {}
    public func stopRunning() {}
}

open class AVCapturePhoto {
    open func fileDataRepresentation() -> Data? { nil }
}

open class AVCapturePhotoSettings {
    public var photoQualityPrioritization: AVCapturePhotoOutput.QualityPrioritization = .balanced
    public init(format: [String: Any] = [:]) {}
}

open class AVCapturePhotoOutput: AVCaptureOutput {
    public enum QualityPrioritization: Int {
        case speed = 0
        case balanced = 1
        case quality = 2
    }
    public var availablePhotoCodecTypes: [AVVideoCodecType] { [.jpeg] }
    public var maxPhotoQualityPrioritization: QualityPrioritization { .quality }
    public func capturePhoto(with settings: AVCapturePhotoSettings, delegate: AVCapturePhotoCaptureDelegate) {}
}

public protocol AVCapturePhotoCaptureDelegate: AnyObject {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?)
}
