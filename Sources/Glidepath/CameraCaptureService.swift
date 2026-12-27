import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct CameraDeviceSummary: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let kindLabel: String
    let priority: Int
}

struct CameraPhoto: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let deviceName: String
    let pixelWidth: Int
    let pixelHeight: Int
}

enum CameraCaptureError: LocalizedError {
    case permissionDenied
    case noCamera
    case configurationFailed(String)
    case captureFailed(String)
    case encodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Camera access is not granted. Enable Camera for Glidepath in System Settings → Privacy & Security → Camera."
        case .noCamera:
            return "No camera was found. Connect a webcam or use Continuity Camera, then refresh the camera list."
        case .configurationFailed(let detail):
            return "Could not configure the camera: \(detail)"
        case .captureFailed(let detail):
            return "The camera could not capture a photo: \(detail)"
        case .encodingFailed(let detail):
            return "Could not encode the camera photo: \(detail)"
        }
    }
}

private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private let completion: (Result<AVCapturePhoto, Error>) -> Void

    init(completion: @escaping (Result<AVCapturePhoto, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            completion(.failure(error))
        } else {
            completion(.success(photo))
        }
    }
}

/// On-demand webcam / Continuity Camera capture. Nothing opens the camera unless `captureJPEG` is called
/// after an explicit user request. Sessions can optionally be kept warm for faster successive photos.
final class CameraCaptureService: @unchecked Sendable {
    private static let deviceTypes: [AVCaptureDevice.DeviceType] = [
        .builtInWideAngleCamera, .continuityCamera, .external,
    ]

    private let queue = DispatchQueue(label: "com.glidepath.camera.session")
    private var warmSession: AVCaptureSession?
    private var warmOutput: AVCapturePhotoOutput?
    private var warmDeviceID: String?
    private var activeDelegates: [UUID: PhotoCaptureDelegate] = [:]

    // MARK: - Device discovery

    static func availableCameras() -> [CameraDeviceSummary] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        var seen = Set<String>()
        var result: [CameraDeviceSummary] = []
        for device in discovery.devices where seen.insert(device.uniqueID).inserted {
            let (kind, priority) = describe(device)
            result.append(CameraDeviceSummary(id: device.uniqueID, name: device.localizedName, kindLabel: kind, priority: priority))
        }
        return result.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func describe(_ device: AVCaptureDevice) -> (String, Int) {
        switch device.deviceType {
        case .builtInWideAngleCamera: return ("Built-in", 0)
        case .continuityCamera: return ("Continuity Camera", 1)
        case .deskViewCamera: return ("Desk View", 2)
        default: return ("External", 2)
        }
    }

    private static func selectDevice(from devices: [AVCaptureDevice], uniqueID: String?) -> AVCaptureDevice? {
        if let uniqueID, !uniqueID.isEmpty, let chosen = devices.first(where: { $0.uniqueID == uniqueID }) {
            return chosen
        }
        let ordered = devices.sorted { lhs, rhs in
            let lp = describe(lhs).1
            let rp = describe(rhs).1
            if lp != rp { return lp < rp }
            return lhs.localizedName.localizedCaseInsensitiveCompare(rhs.localizedName) == .orderedAscending
        }
        return ordered.first
    }

    // MARK: - Capture

    func captureJPEG(deviceUniqueID: String?, quality: Double, keepWarm: Bool) async throws -> CameraPhoto {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CameraPhoto, Error>) in
            queue.async { [weak self] in
                guard let self else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.captureOnQueue(
                    deviceUniqueID: deviceUniqueID,
                    quality: quality,
                    keepWarm: keepWarm,
                    continuation: continuation
                )
            }
        }
    }

    /// Stops and releases any kept-warm capture session. Safe to call from any thread.
    func releaseWarmSession() {
        queue.async { [weak self] in
            self?.stopWarmSession()
        }
    }

    private func stopWarmSession() {
        if let session = warmSession, session.isRunning {
            session.stopRunning()
        }
        warmSession = nil
        warmOutput = nil
        warmDeviceID = nil
    }

    private func captureOnQueue(
        deviceUniqueID: String?,
        quality: Double,
        keepWarm: Bool,
        continuation: CheckedContinuation<CameraPhoto, Error>
    ) {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            continuation.resume(throwing: CameraCaptureError.permissionDenied)
            return
        }
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: Self.deviceTypes,
            mediaType: .video,
            position: .unspecified
        )
        guard let device = Self.selectDevice(from: discovery.devices, uniqueID: deviceUniqueID) else {
            continuation.resume(throwing: CameraCaptureError.noCamera)
            return
        }

        let canReuseWarm = keepWarm && warmSession != nil && warmDeviceID == device.uniqueID
        if warmSession != nil && !canReuseWarm {
            stopWarmSession()
        }

        let session: AVCaptureSession
        let output: AVCapturePhotoOutput
        if canReuseWarm, let existingSession = warmSession, let existingOutput = warmOutput {
            session = existingSession
            output = existingOutput
            if !session.isRunning {
                session.startRunning()
            }
            if !session.isRunning {
                stopWarmSession()
                continuation.resume(throwing: CameraCaptureError.configurationFailed("The camera session did not restart."))
                return
            }
        } else {
            session = AVCaptureSession()
            output = AVCapturePhotoOutput()
            do {
                session.beginConfiguration()
                if session.canSetSessionPreset(.photo) {
                    session.sessionPreset = .photo
                }
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else {
                    throw CameraCaptureError.configurationFailed("The camera input was rejected by the capture session.")
                }
                session.addInput(input)
                guard session.canAddOutput(output) else {
                    throw CameraCaptureError.configurationFailed("The photo output was rejected by the capture session.")
                }
                session.addOutput(output)
                session.commitConfiguration()
                session.startRunning()
                guard session.isRunning else {
                    throw CameraCaptureError.configurationFailed("The camera session did not start.")
                }
                // Give auto-exposure a moment to settle before grabbing a still.
                Thread.sleep(forTimeInterval: 0.16)
            } catch {
                if session.isRunning { session.stopRunning() }
                stopWarmSession()
                continuation.resume(throwing: error)
                return
            }
            if keepWarm {
                warmSession = session
                warmOutput = output
                warmDeviceID = device.uniqueID
            }
        }

        let settings: AVCapturePhotoSettings
        if output.availablePhotoCodecTypes.contains(.jpeg) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        } else {
            settings = AVCapturePhotoSettings()
        }
        if output.maxPhotoQualityPrioritization.rawValue >= AVCapturePhotoOutput.QualityPrioritization.balanced.rawValue {
            settings.photoQualityPrioritization = .balanced
        }

        let token = UUID()
        let delegate = PhotoCaptureDelegate { [weak self] result in
            guard let self else {
                continuation.resume(throwing: CameraCaptureError.captureFailed("Camera service was released."))
                return
            }
            self.queue.async {
                self.activeDelegates.removeValue(forKey: token)
                self.finishCapture(
                    result: result,
                    session: session,
                    keepWarm: keepWarm,
                    quality: quality,
                    deviceName: device.localizedName,
                    continuation: continuation
                )
            }
        }
        activeDelegates[token] = delegate
        output.capturePhoto(with: settings, delegate: delegate)
    }

    private func finishCapture(
        result: Result<AVCapturePhoto, Error>,
        session: AVCaptureSession,
        keepWarm: Bool,
        quality: Double,
        deviceName: String,
        continuation: CheckedContinuation<CameraPhoto, Error>
    ) {
        let isWarmSession = (warmSession === session)
        switch result {
        case .failure(let error):
            if !keepWarm || !isWarmSession {
                if session.isRunning { session.stopRunning() }
                if isWarmSession { stopWarmSession() }
            }
            continuation.resume(throwing: CameraCaptureError.captureFailed(error.localizedDescription))
        case .success(let photo):
            guard let rawData = photo.fileDataRepresentation() else {
                if !keepWarm || !isWarmSession {
                    if session.isRunning { session.stopRunning() }
                    if isWarmSession { stopWarmSession() }
                }
                continuation.resume(throwing: CameraCaptureError.encodingFailed("The camera returned no encoded photo data."))
                return
            }
            guard let normalized = Self.normalizedJPEG(data: rawData, quality: quality) else {
                if !keepWarm || !isWarmSession {
                    if session.isRunning { session.stopRunning() }
                    if isWarmSession { stopWarmSession() }
                }
                continuation.resume(throwing: CameraCaptureError.encodingFailed("The photo could not be decoded or re-encoded as JPEG."))
                return
            }
            if !keepWarm || !isWarmSession {
                if session.isRunning { session.stopRunning() }
            } else if !session.isRunning {
                stopWarmSession()
            }
            continuation.resume(returning: CameraPhoto(
                data: normalized.data,
                width: normalized.width,
                height: normalized.height,
                deviceName: deviceName,
                pixelWidth: normalized.width,
                pixelHeight: normalized.height
            ))
        }
    }

    /// Decodes the camera photo (applying EXIF orientation) and re-encodes it as JPEG at the configured quality.
    private static func normalizedJPEG(data: Data, quality: Double) -> (data: Data, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let sourceWidth = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let sourceHeight = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let maxPixel = max(sourceWidth, sourceHeight, 1)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let compression = min(1.0, max(0.3, quality))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: compression] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (output as Data, image.width, image.height)
    }
}

/// Saves a webcam photo to ~/Pictures/Glidepath only after explicit user consent.
enum PhotoFileSaver {
    static func saveJPEG(_ data: Data, date: Date = Date()) throws -> URL {
        let fileManager = FileManager.default
        let pictures = fileManager.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Pictures", isDirectory: true)
        let folder = pictures.appendingPathComponent("Glidepath", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = "Glidepath-\(formatter.string(from: date))"
        var url = folder.appendingPathComponent("\(base).jpg")
        var suffix = 2
        while fileManager.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base)-\(suffix).jpg")
            suffix += 1
        }
        try data.write(to: url, options: .atomic)
        return url
    }
}
