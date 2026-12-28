import SwiftUI
import GlidepathCore

struct PermissionsSettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        SettingsPage(
            title: "Permissions",
            subtitle: "Glidepath asks macOS for each permission only when it's needed, and you can grant access or open the exact System Settings pane here. Permissions are tied to the app's code signature, so an ad-hoc-signed rebuild may need them re-granted."
        ) {
            accessibilityCard
            screenRecordingCard
            microphoneCard
            cameraCard

            SettingsCard(title: "Code Signing & Privacy", systemImage: "lock.shield.fill") {
                Text("This build is ad-hoc signed rather than notarized with a Developer ID. macOS therefore ties permissions to this exact binary: after you replace Glidepath.app with a new build, previously granted permissions may show as denied until you toggle them on again. API keys live in a private 0600 file under Application Support (not the Keychain, so rebuilds never prompt), and settings.json never contains secrets.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Refresh Permissions") {
                        model.refreshPermissions()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Spacer(minLength: 0)
                    Text("Status refreshes automatically every 2 seconds while this window is open.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    // MARK: - Cards

    private var accessibilityCard: some View {
        let granted = model.permissions.accessibility
        return permissionCard(
            icon: "accessibility",
            title: "Accessibility",
            statusText: granted ? "Granted" : "Not granted",
            statusColor: granted ? Theme.success : Theme.warning,
            detail: "Lets Glidepath post synthetic clicks, drags, and keystrokes, read on-screen controls for read_ui, notice when you take over with the physical mouse or keyboard, and detect Esc Esc anywhere. Without it, Glidepath can still see screenshots but can't control your Mac.",
            primaryTitle: granted ? "Open System Settings" : "Grant Access",
            primaryAction: {
                if granted {
                    PermissionService.openAccessibilitySettings()
                } else {
                    model.requestAccessibility()
                }
            },
            secondaryTitle: granted ? nil : "Open System Settings",
            secondaryAction: { PermissionService.openAccessibilitySettings() },
            footnote: granted ? nil : "Turn Glidepath on under System Settings → Privacy & Security → Accessibility. The status here updates automatically when you come back."
        )
    }

    private var screenRecordingCard: some View {
        let granted = model.permissions.screenRecording
        return permissionCard(
            icon: "rectangle.dashed.badge.record",
            title: "Screen Recording",
            statusText: granted ? "Granted" : "Not granted",
            statusColor: granted ? Theme.success : Theme.warning,
            detail: "Lets Glidepath capture the active display with ScreenCaptureKit so the model can see what's on screen. Glidepath's own bar, annotations, and approval dialogs are excluded from every capture.",
            primaryTitle: granted ? "Open System Settings" : "Grant Access",
            primaryAction: {
                if granted {
                    PermissionService.openScreenRecordingSettings()
                } else {
                    model.requestScreenRecording()
                }
            },
            secondaryTitle: granted ? nil : "Open System Settings",
            secondaryAction: { PermissionService.openScreenRecordingSettings() },
            footnote: "After enabling Screen Recording, macOS usually asks you to quit and reopen Glidepath before captures start working."
        )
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
