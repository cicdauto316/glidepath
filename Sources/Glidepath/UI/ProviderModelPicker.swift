import SwiftUI
import GlidepathCore

/// Searchable model picker shared by the floating bar popover and Settings → Providers.
/// Supports switching providers (in the bar popover), refreshing the live catalog, capability ranking,
/// and choosing any manual model ID for providers or private fine-tunes the catalog does not list.
struct ProviderModelPicker: View {
    @ObservedObject var model: AppModel
    let providerID: String
    var showsProviderSwitcher: Bool = false
    var listMaxHeight: CGFloat = 260
    var onPick: (() -> Void)? = nil

    @State private var searchText = ""
    @State private var manualModelID = ""
    @FocusState private var searchFocused: Bool

    private var activeID: String {
        if showsProviderSwitcher, let selected = model.settings.selectedProviderID, model.provider(id: selected) != nil {
            return selected
        }
        return providerID
    }

    private var provider: ProviderConfig? { model.provider(id: activeID) }

    private var activeModel: String {
        guard let provider else { return "" }
        return model.settings.selectedModel(for: provider)
    }

    private var items: [ModelPickerItem] {
        guard let provider else { return [] }
        return model.pickerItems(for: provider)
    }

    private var filteredItems: [ModelPickerItem] {
        let tokens = searchText.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return items }
        return items.filter { item in
            let haystack = (item.id + " " + item.name + " " + (item.capability ?? "")).lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    private var fetchState: ModelFetchState { model.fetchState(for: activeID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsProviderSwitcher {
                providerRow
            }
            activeModelRow
            searchRow
            actionRow
            manualRow
            modelList
        }
        .onChange(of: activeID) { _, _ in
            searchText = ""
            manualModelID = ""
        }
    }

    // MARK: - Rows

    private var providerRow: some View {
        HStack(spacing: 8) {
            Text("Provider")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Picker("Provider", selection: Binding(
                get: { activeID },
                set: { newID in model.selectProvider(newID) }
            )) {
                ForEach(model.settings.providers) { config in
                    Text(config.name).tag(config.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var activeModelRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("ACTIVE MODEL")
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            HStack(spacing: 6) {
                Image(systemName: activeModel.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(activeModel.isEmpty ? Theme.warning : Theme.accent)
                Text(activeModel.isEmpty ? "No model selected — pick one below or type an ID" : activeModel)
                    .font(.system(size: 12.5, weight: .semibold, design: activeModel.isEmpty ? .default : .monospaced))
                    .foregroundStyle(activeModel.isEmpty ? Theme.warning : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if let provider, provider.requiresAPIKey, !model.hasAPIKey(forProviderID: provider.id) {
                Text("Add an API key for \(provider.name) in Settings → Providers before running tasks.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("Search models by name or ID", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .focused($searchFocused)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            Button {
                Task { await model.refreshModels(providerID: activeID) }
            } label: {
                HStack(spacing: 5) {
                    if fetchState.isLoading {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                            .frame(width: 11, height: 11)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(fetchState.isLoading ? "Refreshing…" : "Refresh Models")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(Theme.accent)
            .disabled(fetchState.isLoading || !(provider?.supportsModelFetch ?? false))

            if let message = fetchState.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(fetchState.isError ? Theme.danger : .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let provider, !provider.supportsModelFetch {
                Text("Manual model IDs only for this provider")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var manualRow: some View {
        HStack(spacing: 6) {
            TextField("Manual model ID (e.g. vendor/model-name)", text: $manualModelID)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.07)))
                .onSubmit { applyManualModel() }
            Button("Use") { applyManualModel() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Use this exact model ID, even if it is not in the fetched catalog")
        }
    }

    private var modelList: some View {
        Group {
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No models listed yet")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Click Refresh Models to load the catalog for \(provider?.name ?? "this provider"), or type a model ID above.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            } else if filteredItems.isEmpty {
                Text("No models match “\(searchText)”.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredItems) { item in
                            ModelPickerRow(item: item, isSelected: item.id == activeModel) {
                                model.selectModel(item.id, for: activeID)
                                onPick?()
                            }
                        }
                    }
                    .padding(3)
                }
                .frame(maxHeight: listMaxHeight)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
        }
    }

    private func applyManualModel() {
        let trimmed = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.addManualModel(trimmed, providerID: activeID)
        manualModelID = ""
        onPick?()
    }
}

private struct ModelPickerRow: View {
    let item: ModelPickerItem
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.id)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !item.name.isEmpty {
                        Text(item.name)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                Spacer(minLength: 4)
                if let capability = item.capability {
                    Text(capability)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(item.isConfirmed ? Theme.accent : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(item.isConfirmed ? Theme.accent.opacity(0.15) : Color.primary.opacity(0.07)))
                        .fixedSize()
                }
                if let detail = item.detail {
                    Text(detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isSelected ? Theme.accent : Color.primary.opacity(0.18))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.11) : (hovering ? Color.primary.opacity(0.05) : Color.clear))
            )
            .opacity(item.isIncompatible && !isSelected ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.isIncompatible
              ? "This model is not known to support vision and tools, which Glidepath needs for computer use."
              : "Use \(item.id)")
    }
}
