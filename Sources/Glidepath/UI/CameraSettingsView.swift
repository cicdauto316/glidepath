import SwiftUI
import GlidepathCore

struct CameraSettingsView: View {
    @ObservedObject var model: AppModel

    private var deviceBinding: Binding<String?> {
        Binding(
            get: { model.settings.camera.deviceUniqueID },
            set: { model.settings.camera.deviceUniqueID = $0 }
        )
    }

    private var keepWarmBinding: Binding<Bool> {
        Binding(
            get: { model.settings.camera.keepWarm },
            set: { model.settings.camera.keepWarm = $0 }
        )
    }

    private var qualityBinding: Binding<Double> {
        Binding(
            get: { model.settings.camera.jpegQuality },
            set: { model.settings.camera.jpegQuality = min(1.0, max(0.4, $0)) }
        )
    }

    var body: some View {
        SettingsPage(
            title: "Camera",
            subtitle: "The camera is private by default. Glidepath only takes a photo when your instruction explicitly asks for one — for example “take a photo of the desk with the webcam” — and only saves it to disk when you ask it to save the photo."
        ) {
            SettingsCard(title: "Camera Device", systemImage: "camera.fill") {
                LabeledField(
                    "Device",
                    hint: "Continuity Camera on a nearby iPhone appears here automatically when both devices are signed in to the same Apple Account with Continuity Camera enabled."
                ) {
                    HStack(spacing: 8) {
                        Picker("Camera", selection: deviceBinding) {
                            Text("Automatic (built-in → Continuity → first available)").tag(String?.none)
                            ForEach(model.cameraDevices) { device in
                                Text("\(device.name) — \(device.kindLabel)").tag(String?.some(device.id))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(maxWidth: 430, alignment: .leading)
                        Button("Refresh") {
                            model.refreshCameras()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                if let selected = model.settings.camera.deviceUniqueID, !selected.isEmpty,
                   !model.cameraDevices.contains(where: { $0.id == selected }) {
                    Label(
                        "The previously selected camera isn't connected. Glidepath falls back to the automatic order until it returns.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if model.cameraDevices.isEmpty {
                    Text("No cameras detected. Connect a webcam, or use an iPhone with Continuity Camera.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            SettingsCard(title: "Capture Behavior", systemImage: "slider.horizontal.3") {
                SettingsToggleRow(
                    title: "Keep camera warm after a photo",
                    detail: "Keeps the capture session open briefly so follow-up photos are instant. The camera indicator stays on while it is warm. When this is off, the session is released as soon as the task finishes.",
                    isOn: keepWarmBinding
                )
                LabeledField(
                    "JPEG quality: \(Int((model.settings.camera.jpegQuality * 100).rounded()))%",
                    hint: "Higher quality sends sharper photos to the model at the cost of larger requests."
                ) {
                    Slider(value: qualityBinding, in: 0.4...1.0, step: 0.05)
                        .frame(maxWidth: 360)
                }
                Text("Photos are attached to the model conversation with EXIF orientation normalized. When you ask Glidepath to save a photo, JPEGs are written to ~/Pictures/Glidepath/Glidepath-<timestamp>.jpg.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            SettingsCard(title: "Test Camera", systemImage: "camera.aperture") {
                HStack(spacing: 10) {
                    Button("Take Test Photo") {
                        Task { await model.testCameraPhoto() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)

                    Button("Request Camera Access") {
                        Task { await model.requestCamera() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.permissions.camera.isGranted)

                    Spacer(minLength: 0)
                }
                if let message = model.cameraTestMessage {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Test photos are never sent to a model and never saved to disk.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            SettingsCard(title: "When the camera is used", systemImage: "hand.raised.fill") {
                VStack(alignment: .leading, spacing: 6) {
                    cameraBullet("The model can only call take_photo when your current instruction explicitly mentions a camera or webcam and asks for a photo.")
                    cameraBullet("“Take a screenshot” or “take a photo of the screen” never opens the camera.")
                    cameraBullet("Photos live only in the model conversation context — at most \(model.settings.maxImagesInContext) image(s) are kept in context, newest first.")
                    cameraBullet("Saving to ~/Pictures/Glidepath/ happens only when you explicitly ask to save the photo.")
                }
            }
        }
    }

    private func cameraBullet(_ text: String) -> some View {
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
