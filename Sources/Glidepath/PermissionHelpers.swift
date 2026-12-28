import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation

enum PermissionState: String, Equatable, Sendable {
    case granted
    case denied
    case notDetermined
    case restricted

    var label: String {
        switch self {
        case .granted: return "Granted"
        case .denied: return "Denied"
        case .notDetermined: return "Not requested"
        case .restricted: return "Restricted"
        }
    }

    var isGranted: Bool { self == .granted }

    init(authorizationStatus: AVAuthorizationStatus) {
        switch authorizationStatus {
        case .authorized: self = .granted
        case .denied: self = .denied
        case .restricted: self = .restricted
        case .notDetermined: self = .notDetermined
        @unknown default: self = .denied
        }
    }
}

struct PermissionSnapshot: Equatable, Sendable {
    var accessibility: Bool = false
    var screenRecording: Bool = false
    var microphone: PermissionState = .notDetermined
    var camera: PermissionState = .notDetermined

    var allGranted: Bool {
        accessibility && screenRecording && microphone.isGranted && camera.isGranted
    }

    var coreGranted: Bool { accessibility && screenRecording }
}

/// TCC permission checks and requests. Prompts are always user-initiated from the UI.
@MainActor
enum PermissionService {
    nonisolated static func snapshot() -> PermissionSnapshot {
        var snapshot = PermissionSnapshot()
        snapshot.accessibility = AXIsProcessTrusted()
        snapshot.screenRecording = CGPreflightScreenCaptureAccess()
        snapshot.microphone = PermissionState(authorizationStatus: AVCaptureDevice.authorizationStatus(for: .audio))
        snapshot.camera = PermissionState(authorizationStatus: AVCaptureDevice.authorizationStatus(for: .video))
        return snapshot
    }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @discardableResult
    static func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    static func requestMicrophone() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    static func requestCamera() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    static func openSystemSettings(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    static func openAccessibilitySettings() { openSystemSettings("Privacy_Accessibility") }
    static func openScreenRecordingSettings() { openSystemSettings("Privacy_ScreenCapture") }
    static func openMicrophoneSettings() { openSystemSettings("Privacy_Microphone") }
    static func openCameraSettings() { openSystemSettings("Privacy_Camera") }
}
