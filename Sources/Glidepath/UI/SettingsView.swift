import AppKit
import Combine
import SwiftUI
import GlidepathCore

func providerIconName(_ provider: ProviderConfig) -> String {
    if !provider.isBuiltIn { return "wrench.and.screwdriver.fill" }
    if !provider.requiresAPIKey { return "desktopcomputer" }
    if provider.id == ProviderPresetCatalog.kiloID { return "bolt.fill" }
    return "cloud.fill"
}

// MARK: - Settings shell

struct SettingsView: View {
    @ObservedObject var model: AppModel
    private let permissionTimer = Timer.publish(every: 5.0, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 920, minHeight: 600)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(Theme.accent)
        .onAppear {
            model.refreshPermissions()
            model.refreshCameras()
        }
        .onReceive(permissionTimer) { _ in
            guard model.settingsTab == .permissions || model.settingsTab == .camera else { return }
            model.refreshPermissions()
        }
        .onChange(of: model.settingsTab) { _, tab in
            if tab == .permissions || tab == .camera {
                model.refreshPermissions()
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                BrandMark(size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Glidepath")
                        .font(.system(size: 15, weight: .bold))
                    Text("Settings")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ForEach(SettingsTab.allCases) { tab in
                SettingsSidebarRow(
                    tab: tab,
                    isSelected: model.settingsTab == tab,
                    action: { model.settingsTab = tab }
                )
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text("Version \(model.appVersion)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text("Speech is input-only.\nNo text-to-speech, ever.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
        }
        .frame(width: 192)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.55))
    }

    @ViewBuilder
    private var detail: some View {
        switch model.settingsTab {
        case .providers:
            ProvidersSettingsView(model: model)
        case .speech:
            SpeechSettingsView(model: model)
        case .camera:
            CameraSettingsView(model: model)
        case .general:
            GeneralSettingsView(model: model)
        case .permissions:
            PermissionsSettingsView(model: model)
        }
    }
}

private struct SettingsSidebarRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: tab.iconName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.accent : .secondary)
                    .frame(width: 18)
                Text(tab.title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.16) : (hovering ? Color.primary.opacity(0.05) : Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .onHover { hovering = $0 }
    }
}

// MARK: - Reusable page / card building blocks

struct SettingsPage<Content: View>: View {
    let title: String
    let subtitle: String
    private let content: () -> Content

    init(title: String, subtitle: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingsCard<Content: View>: View {
    let title: String?
    let systemImage: String?
    private let content: () -> Content

    init(title: String? = nil, systemImage: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 6) {
                    if let systemImage {
                        Image(systemName: systemImage)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                    }
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct LabeledField<Content: View>: View {
    let label: String
    let hint: String?
    private let content: () -> Content

    init(_ label: String, hint: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.hint = hint
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Monospaced multi-line editor with rounded chrome that matches macOS text fields in both appearances.
struct SettingsCodeEditor: View {
    @Binding var text: String
    var placeholder: String = ""
    var height: CGFloat = 68

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
            if text.isEmpty && !placeholder.isEmpty {
                Text(placeholder)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(.system(size: 11.5, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
        }
        .frame(height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
    }
}

/// Title + explanatory text with a trailing switch, used across Speech, Camera, and General tabs.
struct SettingsToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(title: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        self._isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Providers & Models

struct ProvidersSettingsView: View {
    @ObservedObject var model: AppModel
    @State private var selectedProviderID = ""

    private var selectedID: String {
        if !selectedProviderID.isEmpty, model.provider(id: selectedProviderID) != nil {
            return selectedProviderID
        }
        if let active = model.settings.selectedProviderID, model.provider(id: active) != nil {
            return active
        }
        return model.settings.providers.first?.id ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Providers & Models")
                    .font(.system(size: 22, weight: .bold))
                Text("Every provider has its own searchable model picker, Refresh Models button, and manual model ID field. The active provider and model are switched here (or from the menu bar icon’s Provider & Model…) — changes apply on the very next step, even while a task is running.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            HStack(alignment: .top, spacing: 16) {
                providerList
                    .frame(width: 246)
                ScrollView(.vertical) {
                    if model.provider(id: selectedID) != nil {
                        ProviderDetailView(model: model, providerID: selectedID)
                            .id(selectedID)
                            .padding(.bottom, 28)
                            .padding(.trailing, 6)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var providerList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(model.settings.providers) { provider in
                        Button {
                            selectedProviderID = provider.id
                        } label: {
                            providerRow(provider)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 430)

            Button {
                let id = model.addCustomProvider()
                selectedProviderID = id
            } label: {
                Label("Add Custom Provider", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Text("Custom providers can target any OpenAI Chat Completions, OpenAI Responses, or Anthropic Messages endpoint with custom headers and extra body fields.")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func providerRow(_ provider: ProviderConfig) -> some View {
        let isActive = model.settings.selectedProviderID == provider.id
        let isSelected = selectedID == provider.id
        let modelName = model.settings.selectedModel(for: provider)
        return HStack(spacing: 8) {
            Image(systemName: providerIconName(provider))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isActive ? Theme.accent : .secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(provider.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if isActive {
                        Text("ACTIVE")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Theme.accent.opacity(0.16)))
                    }
                    Spacer(minLength: 0)
                }
                Text(modelName.isEmpty ? "No model selected" : modelName)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(modelName.isEmpty ? Theme.warning : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.09) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent.opacity(0.5) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}

struct ProviderDetailView: View {
    @ObservedObject var model: AppModel
    let providerID: String

    @State private var apiKeyDraft = ""
    @State private var keyMessage: String?
    @State private var keyMessageIsError = false
    @State private var headersText = ""
    @State private var extraBodyText = ""
    @State private var configMessage: String?
    @State private var configMessageIsError = false
    @State private var confirmRemove = false

    var body: some View {
        if let provider = model.provider(id: providerID) {
            VStack(alignment: .leading, spacing: 14) {
                header(provider)
                apiKeyCard(provider)
                modelCard(provider)
                connectionCard(provider)
                if !provider.isBuiltIn {
                    removalCard(provider)
                }
            }
            .onAppear {
                loadDrafts(from: provider)
            }
        }
    }

    private func loadDrafts(from provider: ProviderConfig) {
        headersText = provider.customHeaders
            .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
            .map { "\($0.key): \($0.value)" }
            .joined(separator: "\n")
        if provider.extraBody.isEmpty {
            extraBodyText = ""
        } else {
            extraBodyText = JSONValue.object(provider.extraBody).jsonString(pretty: true)
        }
        keyMessage = nil
        configMessage = nil
    }

    // MARK: Header

    private func header(_ provider: ProviderConfig) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.accent.opacity(0.13))
                    .frame(width: 36, height: 36)
                Image(systemName: providerIconName(provider))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(provider.name)
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1)
                    Text(provider.isBuiltIn ? "Built-in" : "Custom")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(provider.isBuiltIn ? Color.secondary : Theme.accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(provider.isBuiltIn ? Color.primary.opacity(0.07) : Theme.accent.opacity(0.14)))
                }
                Text("\(provider.api.displayName) · \(provider.baseURL)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if model.settings.selectedProviderID == provider.id {
                StatusChip(text: "Active provider", color: Theme.accent)
            } else {
                Button {
                    model.makeActive(providerID: providerID)
                } label: {
                    Label("Make Active", systemImage: "checkmark.circle")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
        }
    }

    // MARK: API key

    private func apiKeyCard(_ provider: ProviderConfig) -> some View {
        SettingsCard(title: "API Key", systemImage: "key.fill") {
            if !provider.requiresAPIKey {
                Text(provider.isBuiltIn
                     ? "\(provider.name) doesn't require an API key, so no key field is shown. If your server uses one, add a custom provider with the same base URL and enable “Requires an API key” under Connection."
                     : "\(provider.name) doesn't require an API key. If your server does, enable “Requires an API key” under Connection below, then save a key here.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    SecureField("Paste API key", text: $apiKeyDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .onSubmit { saveKey() }
                    Button("Save Key") { saveKey() }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasAPIKey(forProviderID: providerID) {
                        Button("Remove") { removeKey() }
                            .buttonStyle(.bordered)
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if model.hasAPIKey(forProviderID: providerID) {
                        Label("A key is saved in a private 0600 file in Application Support — never in settings.json or logs, and never in the Keychain (no approval dialogs).", systemImage: "checkmark.shield.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.success)
                    } else {
                        Label("No key saved yet. Keys are stored in a private 0600 file in Application Support.", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.warning)
                    }
                    Spacer(minLength: 4)
                    if let console = ProviderPresetCatalog.preset(for: providerID)?.consoleURL,
                       let url = URL(string: console) {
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

    private func saveKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            keyMessage = "Paste a key first."
            keyMessageIsError = true
            return
        }
        if let error = model.saveAPIKey(trimmed, providerID: providerID) {
            keyMessage = "Couldn't save the key: \(error)"
            keyMessageIsError = true
        } else {
            apiKeyDraft = ""
            keyMessage = "Saved the key privately for this user."
            keyMessageIsError = false
        }
    }

    private func removeKey() {
        model.removeAPIKey(providerID: providerID)
        apiKeyDraft = ""
        keyMessage = "Key removed."
        keyMessageIsError = false
    }

    // MARK: Model

    private func modelCard(_ provider: ProviderConfig) -> some View {
        SettingsCard(title: "Model", systemImage: "sparkles") {
            ProviderModelPicker(
                model: model,
                providerID: providerID,
                showsProviderSwitcher: false,
                listMaxHeight: 300
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Models with vision and tool calling are ranked first. Grayed rows are known to lack one of them. Selecting a model here updates the active model immediately; manual IDs stay in the list even after a refresh.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Connection

    private func endpointBinding() -> Binding<String> {
        Binding(
            get: { model.provider(id: providerID)?.endpointOverride ?? "" },
            set: { newValue in
                model.updateProvider(providerID) { config in
                    config.endpointOverride = newValue.isEmpty ? nil : newValue
                }
            }
        )
    }

    private func connectionCard(_ provider: ProviderConfig) -> some View {
        SettingsCard(title: "Connection", systemImage: "network") {
            VStack(alignment: .leading, spacing: 12) {
                if provider.isBuiltIn {
                    builtInConnectionFields(provider)
                } else {
                    customConnectionFields(provider)
                }
                if let configMessage {
                    Text(configMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(configMessageIsError ? Theme.danger : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder
    private func builtInConnectionFields(_ provider: ProviderConfig) -> some View {
        LabeledField("Base URL", hint: "Normally ends in /v1 (or the provider's API root). The protocol's chat path is appended automatically.") {
            TextField("Base URL", text: model.providerBinding(providerID, \.baseURL, default: ""))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        LabeledField("Endpoint override (optional)", hint: "Full URL for chat requests. Leave empty to use Base URL + protocol path.") {
            TextField("https://…/chat/completions", text: endpointBinding())
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        HStack(spacing: 8) {
            Text("Protocol: \(provider.api.displayName) · Path: \(provider.api.defaultChatPath)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("Restore Defaults") {
                model.resetProviderToPreset(id: providerID)
                configMessage = "Restored the default endpoint and protocol. Your key and custom model IDs were kept."
                configMessageIsError = false
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        if let notes = provider.notes, !notes.isEmpty {
            Text(notes)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func customConnectionFields(_ provider: ProviderConfig) -> some View {
        LabeledField("Display name") {
            TextField("Provider name", text: model.providerBinding(providerID, \.name, default: ""))
                .textFieldStyle(.roundedBorder)
        }
        LabeledField("Protocol", hint: "Chat Completions appends /chat/completions, Responses appends /responses, and Anthropic Messages appends /v1/messages (a /v1 already in the base URL isn't duplicated).") {
            Picker("Protocol", selection: model.providerBinding(providerID, \.api, default: .openAIChatCompletions)) {
                ForEach(ProviderProtocol.allCases, id: \.self) { proto in
                    Text(proto.displayName).tag(proto)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: 300, alignment: .leading)
        }
        LabeledField("Base URL", hint: "Example: https://api.example.com/v1 (or https://api.anthropic.com for Anthropic Messages).") {
            TextField("https://api.example.com/v1", text: model.providerBinding(providerID, \.baseURL, default: ""))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        LabeledField("Endpoint override (optional)", hint: "Exact URL used for chat requests, ignoring the protocol path.") {
            TextField("Leave empty unless the endpoint is non-standard", text: endpointBinding())
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        HStack(alignment: .top, spacing: 22) {
            Toggle("Requires an API key", isOn: model.providerBinding(providerID, \.requiresAPIKey, default: true))
                .toggleStyle(.checkbox)
            Toggle("Supports model fetching (GET /models)", isOn: model.providerBinding(providerID, \.supportsModelFetch, default: true))
                .toggleStyle(.checkbox)
        }
        .font(.system(size: 12))
        LabeledField("Custom headers", hint: "One per line as Name: value. Sent with every chat and model-list request. Stored in settings.json, so don't put secrets here — use the API key field for those.") {
            SettingsCodeEditor(text: $headersText, placeholder: "HTTP-Referer: https://example.com\nX-Title: Glidepath", height: 62)
        }
        LabeledField("Extra JSON body fields (optional)", hint: "A JSON object merged into every chat request body, e.g. {\"provider\": {\"order\": [\"openai\"]}}.") {
            SettingsCodeEditor(text: $extraBodyText, placeholder: "{\n  \"example\": true\n}", height: 62)
        }
        HStack(spacing: 8) {
            Button("Apply Headers & Body") { applyCustomFields() }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.small)
            Spacer(minLength: 0)
        }
        Text("Provider ID: \(provider.id)")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(.tertiary)
    }

    private func applyCustomFields() {
        do {
            let headers = try CustomProviderFieldParser.parseHeaders(headersText)
            let extra = try CustomProviderFieldParser.parseExtraBody(extraBodyText)
            model.updateProvider(providerID) { config in
                config.customHeaders = headers
                config.extraBody = extra
            }
            configMessage = "Saved \(headers.count) header\(headers.count == 1 ? "" : "s") and \(extra.count) extra body field\(extra.count == 1 ? "" : "s")."
            configMessageIsError = false
        } catch {
            configMessage = error.localizedDescription
            configMessageIsError = true
        }
    }

    // MARK: Removal

    private func removalCard(_ provider: ProviderConfig) -> some View {
        SettingsCard(title: "Remove Custom Provider", systemImage: "trash") {
            HStack(alignment: .center, spacing: 10) {
                Text("Deletes this provider, its saved key, and its model selections from Glidepath.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Remove Provider…", role: .destructive) {
                    confirmRemove = true
                }
                .buttonStyle(.bordered)
            }
        }
        .confirmationDialog(
            "Remove \(provider.name)?",
            isPresented: $confirmRemove,
            titleVisibility: .visible
        ) {
            Button("Remove Provider", role: .destructive) {
                model.removeProvider(id: providerID)
                model.setStatus("Removed custom provider “\(provider.name)” from Glidepath.", error: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its saved API key will be deleted. This can't be undone.")
        }
    }
}
