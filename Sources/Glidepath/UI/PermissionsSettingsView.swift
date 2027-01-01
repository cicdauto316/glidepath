import SwiftUI
import GlidepathCore

struct PermissionsSettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsPage(
            title: "Permissions",
            subtitle: "Set up screen access and device control here. macOS asks you to approve each permission separately."
        ) {
            SettingsCard(title: "Device setup", systemImage: "desktopcomputer") {
                Label(model.permissions.screenRecording ? "Screen Recording: granted" : "Screen Recording: not granted",
                      systemImage: model.permissions.screenRecording ? "checkmark.circle.fill" : "circle")
                Text("Lets your selected model see the active display.")
                    .foregroundStyle(.secondary)
                Label(model.permissions.accessibility ? "Device control: granted" : "Device control: not granted",
                      systemImage: model.permissions.accessibility ? "checkmark.circle.fill" : "circle")
                Text("Lets Glidepath read controls, click, and type. macOS may call this Accessibility or Device Control and Data Access.")
                    .foregroundStyle(.secondary)
                if model.permissions.coreGranted {
                    Label("Ready to see and control your Mac", systemImage: "checkmark.shield")
                } else if !model.permissions.screenRecording {
                    HStack {
                        Button("Request Screen Recording") { model.requestScreenRecording() }
                            .buttonStyle(.borderedProminent)
                        Button("Open Screen Recording Settings") { PermissionService.openScreenRecordingSettings() }
                    }
                    Text("If macOS asks, quit and reopen Glidepath after granting access.")
                        .font(.caption)
                } else {
                    HStack {
                        Button("Request Device Control") { model.requestAccessibility() }
                            .buttonStyle(.borderedProminent)
                        Button("Open Privacy Settings") { PermissionService.openAccessibilitySettings() }
                    }
                }
            }
            Text("Optional access · Not needed for typed requests")
                .font(.headline)
            microphoneCard
            cameraCard
        }
    }

    private var microphoneCard: some View {
        let state = model.permissions.microphone
        let color: Color = state.isGranted ? Theme.success : (state == .notDetermined ? .secondary : Theme.danger)
        return permissionCard(
            icon: "mic.fill",
            title: "Microphone",
            statusText: state.label,
            statusColor: color,
            detail: "Used for voice input with the speech provider you choose in the Speech tab (or Apple's on-device recognizer). Audio goes only to that speech provider and is never used for spoken replies.",
            primaryTitle: state == .notDetermined ? "Request Access" : "Open System Settings",
            primaryAction: {
                if state == .notDetermined {
                    Task { await model.requestMicrophone() }
                } else {
                    PermissionService.openMicrophoneSettings()
                }
            },
            secondaryTitle: state == .notDetermined ? "Open System Settings" : nil,
            secondaryAction: { PermissionService.openMicrophoneSettings() }
        )
    }

    private var cameraCard: some View {
        let state = model.permissions.camera
        let color: Color = state.isGranted ? Theme.success : (state == .notDetermined ? .secondary : Theme.danger)
        return permissionCard(
            icon: "camera.fill",
            title: "Camera",
            statusText: state.label,
            statusColor: color,
            detail: "Camera access is requested only when your instruction explicitly asks for a webcam photo and the model calls take_photo. You can also test your camera in the Camera tab. Glidepath never opens the camera silently.",
            primaryTitle: state == .notDetermined ? "Request Access" : "Open System Settings",
            primaryAction: {
                if state == .notDetermined {
                    Task { await model.requestCamera() }
                } else {
                    PermissionService.openCameraSettings()
                }
            },
            secondaryTitle: state == .notDetermined ? "Open System Settings" : nil,
            secondaryAction: { PermissionService.openCameraSettings() }
        )
    }

    // MARK: - Card builder

    private func permissionCard(
        icon: String,
        title: String,
        statusText: String,
        statusColor: Color,
        detail: String,
        primaryTitle: String,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String?,
        secondaryAction: (() -> Void)?,
        footnote: String? = nil
    ) -> some View {
        SettingsCard {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.accent.opacity(0.13))
                        .frame(width: 32, height: 32)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                StatusChip(text: statusText, color: statusColor)
                Spacer(minLength: 8)
                Button(primaryTitle, action: primaryAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .controlSize(.regular)
                if let secondaryTitle, let secondaryAction {
                    Button(secondaryTitle, action: secondaryAction)
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                }
            }
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let footnote, !footnote.isEmpty {
                Label(footnote, systemImage: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
