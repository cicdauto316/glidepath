import Foundation

/// Human-readable one-liners for tool calls shown in the floating bar's activity feed.
/// Lives in GlidepathCore so the formatting is unit-tested on Linux alongside the agent loop.
public enum ToolCallSummary {
    public static func describe(_ call: ToolCall) -> String {
        let args = call.argumentObject ?? [:]
        func num(_ key: String) -> String {
            guard let value = args[key]?.doubleValue else { return "?" }
            return String(Int(value.rounded()))
        }
        func text(_ key: String, limit: Int = 42) -> String {
            let raw = args[key]?.stringValue ?? ""
            let cleaned = raw.replacingOccurrences(of: "\n", with: " ")
            return cleaned.count > limit ? String(cleaned.prefix(limit)) + "…" : cleaned
        }
        switch call.name {
        case AgentToolName.takeScreenshot:
            let note = text("note")
            return note.isEmpty ? "Take a screenshot" : "Take a screenshot — \(note)"
        case AgentToolName.movePointer:
            return "Move pointer to (\(num("x")), \(num("y")))"
        case AgentToolName.click:
            let button = (args["button"]?.stringValue ?? "left").lowercased()
            let clicks = args["clicks"]?.intValue ?? 1
            let prefix = clicks > 1 ? "\(clicks)× " : ""
            return "\(prefix)\(button.capitalized) click at (\(num("x")), \(num("y")))"
        case AgentToolName.drag:
            return "Drag (\(num("from_x")), \(num("from_y"))) → (\(num("to_x")), \(num("to_y")))"
        case AgentToolName.scroll:
            let direction = (args["direction"]?.stringValue ?? "down").lowercased()
            let amount = args["amount"]?.intValue ?? 5
            return "Scroll \(direction) \(amount)"
        case AgentToolName.pressKey:
            let key = args["key"]?.stringValue ?? "?"
            let mods = args["modifiers"]?.arrayValue?.compactMap(\.stringValue) ?? []
            return mods.isEmpty ? "Press \(key)" : "Press \(mods.joined(separator: "+"))+\(key)"
        case AgentToolName.typeText:
            return "Type “\(text("text"))”"
        case AgentToolName.focusApp:
            return "Focus \(text("app"))"
        case AgentToolName.listApps:
            return "List running apps"
        case AgentToolName.readUI:
            let filter = text("filter")
            return filter.isEmpty ? "Read on-screen controls" : "Read on-screen controls — “\(filter)”"
        case AgentToolName.annotate:
            let kind = args["kind"]?.stringValue ?? "annotation"
            let label = text("label")
            return label.isEmpty ? "Annotate: \(kind)" : "Annotate: \(kind) — “\(label)”"
        case AgentToolName.clearAnnotations:
            return "Clear annotations"
        case AgentToolName.takePhoto:
            let reason = text("reason")
            return reason.isEmpty ? "Take a camera photo" : "Take a camera photo — \(reason)"
        case AgentToolName.wait:
            return "Wait \(args["milliseconds"]?.intValue ?? 500) ms"
        case AgentToolName.requestConfirmation:
            return "Ask for approval: \(text("action"))"
        default:
            return call.name.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    public static func shortResult(_ result: ToolExecutionResult) -> String {
        let text = result.output
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return result.isError ? "Failed" : "Done" }
        return text.count > 180 ? String(text.prefix(180)) + "…" : text
    }
}
