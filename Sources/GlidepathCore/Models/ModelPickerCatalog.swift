import Foundation

/// One row in the searchable model picker, combining a fetched catalog entry with capability badges.
public struct ModelPickerItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let capability: String?
    public let detail: String?
    public let isConfirmed: Bool
    public let isIncompatible: Bool
    public let isManual: Bool

    public init(
        id: String,
        name: String,
        capability: String? = nil,
        detail: String? = nil,
        isConfirmed: Bool = false,
        isIncompatible: Bool = false,
        isManual: Bool = false
    ) {
        self.id = id
        self.name = name
        self.capability = capability
        self.detail = detail
        self.isConfirmed = isConfirmed
        self.isIncompatible = isIncompatible
        self.isManual = isManual
    }
}

/// Pure builder for the provider model picker. The same logic backs both the floating bar popover and
/// Settings → Providers, so keeping it here lets the behavior (manual IDs surviving refreshes, capability
/// badges, active-model handling) be unit-tested without a Mac.
public enum ModelPickerCatalog {
    public static func items(provider: ProviderConfig, fetched: [ModelInfo], activeModel: String) -> [ModelPickerItem] {
        var items: [ModelPickerItem] = []
        var seen = Set<String>()
        let active = activeModel.trimmingCharacters(in: .whitespacesAndNewlines)

        func makeItem(from info: ModelInfo, isManual: Bool) -> ModelPickerItem {
            var capability: String?
            if info.supportsVision == true && info.supportsTools == true {
                capability = "Vision + tools"
            } else if info.supportsVision == true {
                capability = "Vision"
            } else if info.supportsTools == true {
                capability = "Tools"
            }
            return ModelPickerItem(
                id: info.id,
                name: info.displayName == info.id ? "" : info.displayName,
                capability: capability,
                detail: info.contextLengthLabel,
                isConfirmed: info.isConfirmedComputerUseCapable,
                isIncompatible: info.isKnownIncompatible,
                isManual: isManual
            )
        }

        // Keep an active model visible even if it is not present in the fetched catalog or manual list.
        if !active.isEmpty, !provider.models.contains(active), !fetched.contains(where: { $0.id == active }) {
            seen.insert(active)
            items.append(makeItem(from: ModelInfo(id: active), isManual: true))
        }
        for info in fetched where seen.insert(info.id).inserted {
            items.append(makeItem(from: info, isManual: false))
        }
        for id in provider.models where !id.isEmpty && seen.insert(id).inserted {
            items.append(makeItem(from: ModelInfo(id: id), isManual: true))
        }
        return items
    }
}
