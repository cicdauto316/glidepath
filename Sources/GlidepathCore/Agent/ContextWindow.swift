import Foundation

/// Keeps model context compact without orphaning tool calls/results or losing the original task.
public enum ContextWindow {
    public struct Configuration: Equatable, Sendable {
        public var maxUnits: Int
        public var maxImages: Int
        public var maxCharacters: Int

        public init(maxUnits: Int = 8, maxImages: Int = 3, maxCharacters: Int = 140_000) {
            self.maxUnits = max(2, maxUnits)
            self.maxImages = max(0, maxImages)
            self.maxCharacters = max(200, maxCharacters)
        }
    }

    private static let unitSeparator = "\u{001E}glidepath-unit\u{001E}"

    /// Splits messages into atomic units. An assistant tool-call message and its following tool results and
    /// screenshot-context user message stay together.
    public static func units(from conversation: [ChatMessage]) -> [[ChatMessage]] {
        var result: [[ChatMessage]] = []
        var current: [ChatMessage] = []

        func close() {
            if !current.isEmpty {
                result.append(current)
                current = []
            }
        }

        for (index, message) in conversation.enumerated() {
            switch message.role {
            case .assistant:
                // A new assistant message always starts a new unit (tool batch or final reply).
                close()
                current.append(message)
            case .user:
                let previous = index > 0 ? conversation[index - 1] : nil
                if previous?.role == .tool {
                    // Screenshot/context user message directly after tool results belongs to the same step unit.
                    current.append(message)
                } else {
                    close()
                    current.append(message)
                }
            case .tool:
                // Tool results belong with the assistant tool call that precedes them.
                current.append(message)
            case .system:
                // System messages are handled separately by trim().
                continue
            }
        }
        close()
        return result
    }

    private static func estimatedSize(of messages: [ChatMessage]) -> Int {
        var size = 0
        for message in messages {
            size += 24 // per-message overhead (role, tool call ids, JSON wrapper)
            size += message.text.count
            if !message.toolCalls.isEmpty {
                size += JSONValue.array(message.toolCalls.map { call in
                    ["name": .string(call.name), "arguments": .string(call.arguments), "id": .string(call.id)]
                }).jsonString().count
            }
            for image in message.images {
                // Screenshot token cost varies, but ~4k characters is a useful budgeting proxy.
                size += 4_000
                _ = image
            }
        }
        return size
    }

    /// Returns system messages + initial task unit + most recent units within budget, pruning old images.
    public static func trim(_ messages: [ChatMessage], configuration: Configuration = Configuration()) -> [ChatMessage] {
        let system = messages.filter { $0.role == .system }
        let conversation = messages.filter { $0.role != .system }
        let allUnits = units(from: conversation)
        guard !allUnits.isEmpty else { return system }

        let firstUnit = allUnits[0]
        var selectedReversed: [[ChatMessage]] = []
        if allUnits.count > 1 {
            let remaining = Array(allUnits.dropFirst())
            let maxRecent = max(1, configuration.maxUnits - 1)
            var runningSize = estimatedSize(of: firstUnit)
            for unit in remaining.reversed() {
                if selectedReversed.count >= maxRecent { break }
                let unitSize = estimatedSize(of: unit)
                // Always keep at least the most recent unit; drop older units once the character budget is exceeded.
                if !selectedReversed.isEmpty, runningSize + unitSize > configuration.maxCharacters { break }
                selectedReversed.append(unit)
                runningSize += unitSize
            }
            selectedReversed.reverse()
        }

        let pruned = pruneImages(in: [firstUnit] + selectedReversed, keepingNewest: configuration.maxImages)
        // Flatten while keeping message boundaries. units() never starts a unit with an orphan tool message,
        // and the initial task unit always remains first.
        var flat: [ChatMessage] = []
        for unit in pruned { flat.append(contentsOf: unit) }
        return system + flat
    }

    private static func pruneImages(in units: [[ChatMessage]], keepingNewest maxImages: Int) -> [[ChatMessage]] {
        var remaining = maxImages
        var result = units
        for unitIndex in result.indices.reversed() {
            for messageIndex in result[unitIndex].indices.reversed() {
                var message = result[unitIndex][messageIndex]
                guard message.hasImages else { continue }
                var newContent: [ContentPart] = []
                for part in message.content.reversed() {
                    switch part {
                    case .image(let image):
                        if remaining > 0 {
                            remaining -= 1
                            newContent.append(.image(image))
                        } else {
                            let label: String
                            switch image.source {
                            case .screen: label = "[Earlier screenshot omitted]"
                            case .webcam: label = "[Earlier webcam photo omitted]"
                            case .user: label = "[Earlier image omitted]"
                            case .other: label = "[Earlier image omitted]"
                            }
                            newContent.append(.text(label))
                        }
                    case .text(let text):
                        newContent.append(.text(text))
                    }
                }
                message.content = newContent.reversed()
                result[unitIndex][messageIndex] = message
            }
        }
        return result
    }
}
