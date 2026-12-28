import Foundation

public enum AgentToolName {
    public static let takeScreenshot = "take_screenshot"
    public static let movePointer = "move_pointer"
    public static let click = "click"
    public static let drag = "drag"
    public static let scroll = "scroll"
    public static let pressKey = "press_key"
    public static let typeText = "type_text"
    public static let focusApp = "focus_app"
    public static let runCommand = "run_command"
    public static let checkCommand = "check_command"
    public static let listApps = "list_apps"
    public static let readUI = "read_ui"
    public static let annotate = "annotate"
    public static let clearAnnotations = "clear_annotations"
    public static let takePhoto = "take_photo"
    public static let wait = "wait"
    public static let requestConfirmation = "request_confirmation"
}

public enum AgentToolCatalog {
    private static let modifierEnum = ["cmd", "shift", "option", "ctrl"]

    public static let tools: [ToolDefinition] = [
        ToolDefinition(
            name: AgentToolName.takeScreenshot,
            description: "Capture a fresh screenshot of the active display. A screenshot is normally supplied automatically after every action; use this only when you need to look again without acting.",
            parameters: JSONSchema.object(properties: [
                "note": JSONSchema.string(description: "Optional short reason for taking the screenshot."),
            ])
        ),
        ToolDefinition(
            name: AgentToolName.movePointer,
            description: "Move the pointer to a position without clicking. Use for hover states. Coordinates are pixels in the latest screenshot, origin at its top-left.",
            parameters: JSONSchema.object(properties: [
                "x": JSONSchema.integer(description: "X pixel in the latest screenshot."),
                "y": JSONSchema.integer(description: "Y pixel in the latest screenshot."),
            ], required: ["x", "y"])
        ),
        ToolDefinition(
            name: AgentToolName.click,
            description: "Click at a position in the latest screenshot (origin top-left). Use clicks=2 for a double-click and button=\"right\" for a context menu. For a single left click, omit button and clicks. The click is refused with a fresh screenshot if the frontmost app, focused window or display changed since that screenshot, or if the point is covered by Glidepath's own controls.",
            parameters: JSONSchema.object(properties: [
                "x": JSONSchema.integer(description: "X pixel in the latest screenshot."),
                "y": JSONSchema.integer(description: "Y pixel in the latest screenshot."),
                "button": JSONSchema.string(description: "Mouse button. Default left.", enumValues: ["left", "right", "middle"]),
                "clicks": JSONSchema.integer(description: "Number of clicks, 1-3. Default 1.", minimum: 1, maximum: 3),
                "modifiers": JSONSchema.stringArray(description: "Modifier keys held during the click.", enumValues: modifierEnum),
            ], required: ["x", "y"])
        ),
        ToolDefinition(
            name: AgentToolName.drag,
            description: "Press and drag from one point to another in the latest screenshot. Useful for sliders, selecting text, resizing windows and moving files.",
            parameters: JSONSchema.object(properties: [
                "from_x": JSONSchema.integer(description: "Start X pixel."),
                "from_y": JSONSchema.integer(description: "Start Y pixel."),
                "to_x": JSONSchema.integer(description: "End X pixel."),
                "to_y": JSONSchema.integer(description: "End Y pixel."),
                "duration_ms": JSONSchema.integer(description: "Optional drag duration in milliseconds; default adapts to action speed.", minimum: 0, maximum: 3000),
                "button": JSONSchema.string(description: "Mouse button. Default left.", enumValues: ["left", "right", "middle"]),
                "modifiers": JSONSchema.stringArray(description: "Modifier keys held during the drag.", enumValues: modifierEnum),
            ], required: ["from_x", "from_y", "to_x", "to_y"])
        ),
        ToolDefinition(
            name: AgentToolName.scroll,
            description: "Scroll in the frontmost window. Positive direction semantics are abstracted: direction=\"down\" reveals content further down the page (like scrolling down with a trackpad). With x/y omitted, Glidepath scrolls at the center of the frontmost window or the last pointer position.",
            parameters: JSONSchema.object(properties: [
                "direction": JSONSchema.string(description: "Direction to scroll.", enumValues: ["up", "down", "left", "right"]),
                "amount": JSONSchema.integer(description: "Number of wheel lines, 1-40. Default 5.", minimum: 1, maximum: 40),
                "x": JSONSchema.integer(description: "Optional X pixel in the latest screenshot to move the pointer over before scrolling."),
                "y": JSONSchema.integer(description: "Optional Y pixel in the latest screenshot to move the pointer over before scrolling."),
            ], required: ["direction"])
        ),
        ToolDefinition(
            name: AgentToolName.pressKey,
            description: "Press a key or keyboard shortcut in the focused app. Named keys: return, enter, escape, tab, space, delete (backspace), forward_delete, up, down, left, right, home, end, page_up, page_down, f1-f12, or a single character like \"a\". Examples: key=\"a\" modifiers=[\"cmd\"] selects all; key=\"return\" submits; key=\"tab\" moves focus.",
            parameters: JSONSchema.object(properties: [
                "key": JSONSchema.string(description: "Key name or single character."),
                "modifiers": JSONSchema.stringArray(description: "Modifier keys held with the key.", enumValues: modifierEnum),
            ], required: ["key"])
        ),
        ToolDefinition(
            name: AgentToolName.typeText,
            description: "Type text into the currently focused text field. Text is inserted efficiently (usually via paste) and the previous clipboard is restored. This does not press Return; use press_key with key=\"return\" afterward when needed. Refused with a fresh screenshot if the frontmost app or its focused window changed since the latest screenshot.",
            parameters: JSONSchema.object(properties: [
                "text": JSONSchema.string(description: "The exact text to type."),
            ], required: ["text"])
        ),
        ToolDefinition(
            name: AgentToolName.focusApp,
            description: "Bring an application to the foreground, launching it if needed. Accepts an app's name, a partial name (e.g. \"Chrome\" → Google Chrome, \"Pages\" → Pages Creator Studio), or a bundle identifier (e.g. \"com.apple.Pages\"). Searches running apps and all installed apps under /Applications and /System/Applications. Reports an error if the app did not actually reach the front, so check the attached screenshot.",
            parameters: JSONSchema.object(properties: [
                "app": JSONSchema.string(description: "Application name or bundle identifier."),
            ], required: ["app"])
        ),
        ToolDefinition(
            name: AgentToolName.runCommand,
            description: "Run a shell command with zsh and return its exit code, stdout and stderr. Much faster and more reliable than clicking for tasks a shell does well: opening or launching apps (open -a \"Google Chrome\"), opening a URL (open \"https://example.com\"), listing files, git, checking running processes, reading defaults, etc. The command runs non-interactively and cannot show GUI dialogs; a foreground command waits (with a timeout) and gets a fresh screenshot afterward. Set background=true for servers, long-running jobs or anything that should keep running while you continue; it returns a job id immediately and you can read its output or stop it with check_command. Prefer focus_app to switch to an app that is already open. Never use sudo or destructive commands without user confirmation.",
            parameters: JSONSchema.object(properties: [
                "command": JSONSchema.string(description: "Shell command to run with zsh -lc."),
                "timeout_ms": JSONSchema.integer(description: "Optional timeout in milliseconds for foreground commands, 500-60000. Default 15000.", minimum: 500, maximum: 60000),
                "background": JSONSchema.boolean(description: "Run detached and return a job id immediately. Default false.", default: false),
            ], required: ["command"])
        ),
        ToolDefinition(
            name: AgentToolName.checkCommand,
            description: "Check a background shell command started with run_command(background=true), or list all background commands. Returns whether it is still running, its exit code once finished, and the latest output. Set stop=true to terminate a running command.",
            parameters: JSONSchema.object(properties: [
                "id": JSONSchema.string(description: "Job id returned by run_command. Omit to list all background jobs."),
                "stop": JSONSchema.boolean(description: "Terminate the job instead of only checking it.", default: false),
            ])
        ),
        ToolDefinition(
            name: AgentToolName.listApps,
            description: "List running applications with their bundle identifiers and which one is frontmost. Does not change the screen.",
            parameters: JSONSchema.object()
        ),
        ToolDefinition(
            name: AgentToolName.readUI,
            description: "Read the accessibility tree of the frontmost application as text (roles, labels, values, and frames). Useful for exact control labels or text that is hard to read in the screenshot. This can be slow on huge windows; use it selectively.",
            parameters: JSONSchema.object(properties: [
                "filter": JSONSchema.string(description: "Optional case-insensitive substring; only lines containing it are returned."),
                "max_elements": JSONSchema.integer(description: "Maximum number of elements to return, 10-150. Default 80.", minimum: 10, maximum: 150),
            ])
        ),
        ToolDefinition(
            name: AgentToolName.annotate,
            description: "Draw a temporary annotation on top of the user's screen to point something out or explain. Coordinates are pixels in the latest screenshot (top-left origin). Use circle/rectangle with x,y,width,height; arrow with from_x,from_y,to_x,to_y; text with x,y,text; pointer with x,y; freehand with points=[[x,y],...]. Annotations stay until cleared, so call clear_annotations when they are no longer useful.",
            parameters: JSONSchema.object(properties: [
                "kind": JSONSchema.string(description: "Annotation shape.", enumValues: ["circle", "rectangle", "arrow", "text", "pointer", "freehand"]),
                "x": JSONSchema.integer(description: "X pixel for circle/rectangle/text/pointer."),
                "y": JSONSchema.integer(description: "Y pixel for circle/rectangle/text/pointer."),
                "width": JSONSchema.integer(description: "Width in pixels for circle/rectangle."),
                "height": JSONSchema.integer(description: "Height in pixels for circle/rectangle."),
                "from_x": JSONSchema.integer(description: "Arrow start X."),
                "from_y": JSONSchema.integer(description: "Arrow start Y."),
                "to_x": JSONSchema.integer(description: "Arrow end X."),
                "to_y": JSONSchema.integer(description: "Arrow end Y."),
                "text": JSONSchema.string(description: "Text to show for a text annotation."),
                "label": JSONSchema.string(description: "Optional short label shown near a circle, rectangle, arrow or pointer."),
                "color": JSONSchema.string(description: "Annotation color. Default orange.", enumValues: ["orange", "red", "yellow", "green", "blue", "white"]),
                "points": JSONSchema.array(items: JSONSchema.array(items: JSONSchema.integer()), description: "Polyline points [[x,y],...] for freehand."),
            ], required: ["kind"])
        ),
        ToolDefinition(
            name: AgentToolName.clearAnnotations,
            description: "Remove all annotations Glidepath has drawn on the user's screen.",
            parameters: JSONSchema.object()
        ),
        ToolDefinition(
            name: AgentToolName.takePhoto,
            description: "Take a photo with the user's webcam or Continuity Camera. Call this whenever the user asks you to take a photo, look at something physical, or show what is in front of the camera. The captured photo is attached to the next message so you can see and discuss it. Only use when the user asks for a camera photo; never use it for screenshots.",
            parameters: JSONSchema.object(properties: [
                "reason": JSONSchema.string(description: "Brief reason for taking the photo."),
                "save": JSONSchema.boolean(description: "True only when the user asked to save the photo to disk.", default: false),
            ], required: ["reason"])
        ),
        ToolDefinition(
            name: AgentToolName.wait,
            description: "Wait briefly for something to load or animate. Prefer this only when the screen is clearly still changing or an app needs a moment.",
            parameters: JSONSchema.object(properties: [
                "milliseconds": JSONSchema.integer(description: "Wait time in milliseconds, 50-5000.", minimum: 50, maximum: 5000),
            ], required: ["milliseconds"])
        ),
        ToolDefinition(
            name: AgentToolName.requestConfirmation,
            description: "Ask the user to approve a consequential action before doing it. You MUST call this first, and wait for approval, before: sending or posting a message/email/comment, submitting a form that shares information, making a purchase or payment, deleting files or data, changing account/security/privacy settings, installing software, or anything irreversible or legally binding. Do not call it for ordinary navigation, opening apps, searching, or harmless edits the user directly requested.",
            parameters: JSONSchema.object(properties: [
                "action": JSONSchema.string(description: "One-line description of the action you want to take."),
                "details": JSONSchema.string(description: "Optional extra detail about what will happen or what will be sent."),
            ], required: ["action"])
        ),
    ]

    public static let toolsByName: [String: ToolDefinition] = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })

    public static func tool(named name: String) -> ToolDefinition? { toolsByName[name] }
}

public enum ToolToolError: Error, LocalizedError, Equatable {
    case unknownTool(String)
    case invalidArguments(String)

    public var errorDescription: String? {
        switch self {
        case .unknownTool(let name): return "Unknown tool: \(name)"
        case .invalidArguments(let detail): return "Invalid tool arguments: \(detail)"
        }
    }
}

/// Result of executing a single tool request on the Mac.
public struct ToolExecutionResult: Equatable, Sendable {
    public var toolCallID: String
    public var output: String
    public var isError: Bool
    /// Attachments produced by the tool (for example a webcam photo).
    public var images: [ImageAttachment]
    /// Whether the tool changed on-screen state, so a fresh screenshot should be sent next.
    public var screenChanged: Bool

    public init(
        toolCallID: String,
        output: String,
        isError: Bool = false,
        images: [ImageAttachment] = [],
        screenChanged: Bool = false
    ) {
        self.toolCallID = toolCallID
        self.output = output
        self.isError = isError
        self.images = images
        self.screenChanged = screenChanged
    }
}

/// Extra context sent back to the model after a batch of tool calls.
public struct TurnContext: Equatable, Sendable {
    public var text: String?
    public var images: [ImageAttachment]

    public init(text: String? = nil, images: [ImageAttachment] = []) {
        self.text = text
        self.images = images
    }
}

/// The seam between GlidepathCore's agent loop and the Mac's accessibility, capture, input, overlay and camera services.
public protocol AgentToolExecutor: Sendable {
    /// Execute one tool call. Implementations should convert expected failures into ToolExecutionResult(isError: true)
    /// rather than throwing, but throwing is handled by the loop as an error tool result.
    func execute(_ call: ToolCall) async throws -> ToolExecutionResult

    /// Capture fresh context after tool calls. `includeScreenshot` is true when the screen changed (or when
    /// `forceScreenshot` is true), so the executor can capture and attach the latest screen state.
    func captureContext(includeScreenshot: Bool, forceScreenshot: Bool) async throws -> TurnContext?

    /// Capture the initial screen context for a new task.
    func captureInitialContext() async throws -> TurnContext?
}

public extension AgentToolExecutor {
    func captureInitialContext() async throws -> TurnContext? {
        try await captureContext(includeScreenshot: true, forceScreenshot: true)
    }
}
