import Foundation

public enum SafetyDecision: Equatable, Sendable {
    case allow
    case requireConfirmation(summary: String, reason: String)
}

/// Local guardrails for actions that are very likely to be disruptive. Semantic risks (sending a message, deleting
/// data, purchases) are handled by the model calling request_confirmation, as instructed by the system prompt.
public struct SafetyPolicy: Sendable, Equatable {
    public var confirmDisruptiveShortcuts: Bool

    public init(confirmDisruptiveShortcuts: Bool = true) {
        self.confirmDisruptiveShortcuts = confirmDisruptiveShortcuts
    }

    public func assess(_ call: ToolCall) -> SafetyDecision {
        guard confirmDisruptiveShortcuts else { return .allow }
        guard call.name == AgentToolName.pressKey, let args = call.argumentObject else { return .allow }
        let key = (args["key"]?.stringValue ?? "").lowercased()
        let modifiers = Set((args["modifiers"]?.arrayValue ?? []).compactMap(\.stringValue).map { normalizeModifier($0) })
        let hasCommand = modifiers.contains("cmd")
        let hasOption = modifiers.contains("option")
        let hasShift = modifiers.contains("shift")

        if hasCommand, hasOption, key == "escape" {
            return .requireConfirmation(summary: "Open Force Quit", reason: "System-level shortcut (⌘⌥Esc)")
        }
        if hasCommand, key == "q" {
            return .requireConfirmation(summary: "Quit the active app with ⌘Q", reason: "Could discard unsaved work")
        }
        if hasCommand, hasShift, key == "delete" || key == "backspace" || key == "forward_delete" {
            return .requireConfirmation(summary: "Empty the Trash", reason: "Irreversible deletion shortcut")
        }
        if hasCommand, hasOption, key == "backspace" || key == "delete" {
            return .requireConfirmation(summary: "Force Delete with ⌘⌥⌫", reason: "Irreversible deletion shortcut")
        }
        return .allow
    }

    private func normalizeModifier(_ value: String) -> String {
        switch value.lowercased() {
        case "cmd", "command", "meta", "⌘": return "cmd"
        case "option", "alt", "opt", "⌥": return "option"
        case "shift", "⇧": return "shift"
        case "ctrl", "control", "⌃": return "ctrl"
        default: return value.lowercased()
        }
    }
}
