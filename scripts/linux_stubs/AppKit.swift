// Minimal Linux stand-in for the AppKit surface used by Glidepath's macOS sources.
// Verification only (scripts/check_linux.sh); never shipped. Not every API matches the real SDK exactly,
// but the shapes and main-actor isolation are close enough to catch our own type errors.
@_exported import Foundation
@_exported import CoreGraphics

/// Linux has no Objective-C runtime; stand-in for @objc selectors (AppDelegate using #selector is not Linux-typechecked).
public struct Selector: Equatable {
    public let name: String
    public init(_ name: String) { self.name = name }
}

// MARK: - Geometry aliases

public typealias NSPoint = CGPoint
public typealias NSSize = CGSize
public typealias NSRect = CGRect

// MARK: - Responder / View

@MainActor
open class NSResponder: NSObject {
    public override init() { super.init() }
    public required init?(coder: NSCoder) { super.init() }
    open var acceptsFirstResponder: Bool { false }
}

@MainActor
open class NSView: NSResponder {
    public struct AutoresizingMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let width = AutoresizingMask(rawValue: 1 << 0)
        public static let height = AutoresizingMask(rawValue: 1 << 1)
    }

    open var frame: NSRect
    open var bounds: NSRect { NSRect(origin: .zero, size: frame.size) }
    open var autoresizingMask: AutoresizingMask = []
    open var wantsLayer: Bool = false
    open var needsDisplay: Bool = false
    open var translatesAutoresizingMaskIntoConstraints: Bool = true
    open var window: NSWindow? { nil }
    open var fittingSize: NSSize { NSSize(width: 100, height: 100) }
    open var isFlipped: Bool { false }
    open var mouseDownCanMoveWindow: Bool { true }
    open var layer: AnyObject?

    public init(frame frameRect: NSRect) {
        self.frame = frameRect
        super.init()
    }
    public override convenience init() {
        self.init(frame: .zero)
    }
    public required init?(coder: NSCoder) {
        self.frame = .zero
        super.init(coder: coder)
    }
    open func layoutSubtreeIfNeeded() {}
    open func draw(_ dirtyRect: NSRect) {}
    open func hitTest(_ point: NSPoint) -> NSView? { self }
    open func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    open func mouseDown(with event: NSEvent) {}
    open func addSubview(_ view: NSView) {}
    open func removeFromSuperview() {}
}

@MainActor
open class NSControl: NSView {}
@MainActor
open class NSTextField: NSControl {}

@MainActor
open class NSVisualEffectView: NSView {
    public enum Material {
        case hudWindow, popover, sidebar, underWindowBackground, windowBackground, contentBackground
    }
    public enum BlendingMode {
        case behindWindow, withinWindow
    }
    public enum State {
        case active, inactive, followWindowActiveState
    }
    open var material: Material = .hudWindow
    open var blendingMode: BlendingMode = .behindWindow
    open var state: State = .active
    open var isEmphasized: Bool = false
}

@MainActor
open class NSWindow: NSResponder {
    public struct StyleMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let borderless = StyleMask(rawValue: 1 << 0)
        public static let titled = StyleMask(rawValue: 1 << 1)
        public static let closable = StyleMask(rawValue: 1 << 2)
        public static let miniaturizable = StyleMask(rawValue: 1 << 3)
        public static let resizable = StyleMask(rawValue: 1 << 4)
        public static let nonactivatingPanel = StyleMask(rawValue: 1 << 5)
    }
    public enum BackingStoreType {
        case retained, nonretained, buffered
    }
    public struct Level: RawRepresentable, Equatable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let normal = Level(rawValue: 0)
        public static let floating = Level(rawValue: 3)
        public static let statusBar = Level(rawValue: 25)
        public static let popUpMenu = Level(rawValue: 101)
    }
    public struct CollectionBehavior: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let canJoinAllSpaces = CollectionBehavior(rawValue: 1 << 0)
        public static let fullScreenAuxiliary = CollectionBehavior(rawValue: 1 << 1)
        public static let ignoresCycle = CollectionBehavior(rawValue: 1 << 2)
        public static let stationary = CollectionBehavior(rawValue: 1 << 3)
    }
    public enum AnimationBehavior {
        case `default`, none, utilityWindow, alertPanel
    }
    public enum TitleVisibility {
        case visible, hidden
    }
    public enum TabbingMode {
        case automatic, preferred, disallowed
    }

    open var level: Level = .normal
    open var collectionBehavior: CollectionBehavior = []
    open var isOpaque: Bool = false
    open var backgroundColor: NSColor = .white
    open var hasShadow: Bool = true
    open var hidesOnDeactivate: Bool = false
    open var isMovable: Bool = true
    open var isMovableByWindowBackground: Bool = false
    open var isReleasedWhenClosed: Bool = true
    open var animationBehavior: AnimationBehavior = .default
    open var titleVisibility: TitleVisibility = .visible
    open var titlebarAppearsTransparent: Bool = false
    open var acceptsMouseMovedEvents: Bool = false
    open var ignoresMouseEvents: Bool = false
    open var delegate: NSWindowDelegate?
    open var contentView: NSView?
    open var frame: NSRect = .zero
    open var screen: NSScreen? { NSScreen.main }
    open var minSize: NSSize = .zero
    open var title: String = ""
    open var tabbingMode: TabbingMode = .automatic
    open var isVisible: Bool = false
    open var isKeyWindow: Bool = false
    open var windowNumber: Int = 1

    public init(contentRect: NSRect, styleMask style: StyleMask, backing backingStoreType: BackingStoreType, defer flag: Bool) {
        self.frame = contentRect
        super.init()
    }
    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    open func setFrame(_ frameRect: NSRect, display flag: Bool) { frame = frameRect }
    open func setFrame(_ frameRect: NSRect, display flag: Bool, animate flag2: Bool) { frame = frameRect }
    open func center() {}
    open func makeKeyAndOrderFront(_ sender: Any?) {}
    open func orderFrontRegardless() {}
    open func orderOut(_ sender: Any?) {}
    open func makeKey() {}
    open func resignKey() {}
    @discardableResult
    open func makeFirstResponder(_ responder: NSResponder?) -> Bool { true }
    open func performDrag(with event: NSEvent) {}
    @discardableResult
    open func setFrameAutosaveName(_ name: String) -> Bool { true }
    open func performClose(_ sender: Any?) {}
    open func performMiniaturize(_ sender: Any?) {}
    open func performZoom(_ sender: Any?) {}
    open func close() {}
    open var canBecomeKey: Bool { false }
    open var canBecomeMain: Bool { false }
}

@MainActor
open class NSPanel: NSWindow {
    open var isFloatingPanel: Bool = false
    open var becomesKeyOnlyIfNeeded: Bool = false
}

@MainActor
public protocol NSWindowDelegate: AnyObject {}

@MainActor
public var NSApp: NSApplication! { NSApplication.shared }

@MainActor
open class NSApplication: NSResponder {
    public enum ActivationPolicy {
        case regular, accessory, prohibited
    }
    public struct ActivationOptions: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let activateAllWindows = ActivationOptions(rawValue: 1 << 0)
        public static let activateIgnoringOtherApps = ActivationOptions(rawValue: 1 << 1)
    }
    public struct AboutPanelOptionKey: RawRepresentable, Hashable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let applicationName = AboutPanelOptionKey("applicationName")
        public static let applicationVersion = AboutPanelOptionKey("applicationVersion")
        public static let version = AboutPanelOptionKey("version")
        public static let credits = AboutPanelOptionKey("credits")
        public static let applicationIcon = AboutPanelOptionKey("applicationIcon")
    }

    public static let shared = NSApplication()
    public static let didChangeScreenParametersNotification = Notification.Name("NSApplicationDidChangeScreenParametersNotification")

    open var delegate: NSApplicationDelegate?
    open var isActive: Bool = false
    open var mainMenu: NSMenu?
    open var servicesMenu: NSMenu?
    open var windowsMenu: NSMenu?
    open var keyWindow: NSWindow? { nil }

    @discardableResult
    open func setActivationPolicy(_ activationPolicy: ActivationPolicy) -> Bool { true }
    open func run() {}
    open func activate() { isActive = true }
    open func deactivate() { isActive = false }
    open func orderFrontStandardAboutPanel(options optionsDictionary: [AboutPanelOptionKey: Any] = [:]) {}
    open func terminate(_ sender: Any?) {}
    open func hide(_ sender: Any?) {}
    open func hideOtherApplications(_ sender: Any?) {}
    open func unhideAllApplications(_ sender: Any?) {}
    open func arrangeInFront(_ sender: Any?) {}
}

@MainActor
public protocol NSApplicationDelegate: AnyObject {}

@MainActor
open class NSRunningApplication: NSObject {
    open var localizedName: String? { nil }
    open var bundleIdentifier: String? { nil }
    open var bundleURL: URL? { nil }
    open var processIdentifier: pid_t { 0 }
    open var activationPolicy: NSApplication.ActivationPolicy { .regular }
    open var isTerminated: Bool { false }
    open var isHidden: Bool { false }
    @discardableResult
    open func activate(options: NSApplication.ActivationOptions) -> Bool { true }
    @discardableResult
    open func unhide() -> Bool { true }
}

@MainActor
open class NSWorkspace {
    public final class OpenConfiguration {
        public var activates: Bool = true
        public var createsNewApplicationInstance: Bool = false
        public init() {}
    }
    public static let shared = NSWorkspace()
    open var runningApplications: [NSRunningApplication] { [] }
    open var frontmostApplication: NSRunningApplication? { nil }
    @discardableResult
    open func open(_ url: URL) -> Bool { true }
    open func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
    open func openApplication(at applicationURL: URL, configuration: OpenConfiguration, completionHandler: @escaping (NSRunningApplication?, Error?) -> Void) {}
}

public struct NSDeviceDescriptionKey: RawRepresentable, Hashable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public static let screenNumber = NSDeviceDescriptionKey("NSScreenNumber")
}

@MainActor
open class NSScreen: NSObject {
    open class var screens: [NSScreen] { [] }
    open class var main: NSScreen? { nil }
    open var frame: NSRect { NSRect(x: 0, y: 0, width: 1440, height: 900) }
    open var visibleFrame: NSRect { NSRect(x: 0, y: 0, width: 1440, height: 875) }
    open var deviceDescription: [NSDeviceDescriptionKey: Any] { [.screenNumber: NSNumber(value: 1)] }
    open var localizedName: String { "Display" }
}

// MARK: - Events / input

@MainActor
open class NSEvent: NSObject {
    public struct ModifierFlags: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let capsLock = ModifierFlags(rawValue: 1 << 0)
        public static let shift = ModifierFlags(rawValue: 1 << 1)
        public static let control = ModifierFlags(rawValue: 1 << 2)
        public static let option = ModifierFlags(rawValue: 1 << 3)
        public static let command = ModifierFlags(rawValue: 1 << 4)
        public static let function = ModifierFlags(rawValue: 1 << 5)
    }
    public struct EventTypeMask: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let leftMouseDown = EventTypeMask(rawValue: 1 << 0)
        public static let leftMouseUp = EventTypeMask(rawValue: 1 << 1)
        public static let rightMouseDown = EventTypeMask(rawValue: 1 << 2)
        public static let rightMouseUp = EventTypeMask(rawValue: 1 << 3)
        public static let otherMouseDown = EventTypeMask(rawValue: 1 << 4)
        public static let mouseMoved = EventTypeMask(rawValue: 1 << 5)
        public static let leftMouseDragged = EventTypeMask(rawValue: 1 << 6)
        public static let rightMouseDragged = EventTypeMask(rawValue: 1 << 7)
        public static let otherMouseDragged = EventTypeMask(rawValue: 1 << 8)
        public static let scrollWheel = EventTypeMask(rawValue: 1 << 9)
        public static let keyDown = EventTypeMask(rawValue: 1 << 10)
        public static let keyUp = EventTypeMask(rawValue: 1 << 11)
        public static let flagsChanged = EventTypeMask(rawValue: 1 << 12)
    }

    open var keyCode: UInt16 = 0
    open var modifierFlags: ModifierFlags = []
    open var isARepeat: Bool = false

    public class var mouseLocation: NSPoint { .zero }
    public class var pressedMouseButtons: Int { 0 }
    open class func addGlobalMonitorForEvents(matching mask: EventTypeMask, handler block: @escaping (NSEvent) -> Void) -> Any? { nil }
    open class func addLocalMonitorForEvents(matching mask: EventTypeMask, handler block: @escaping (NSEvent) -> NSEvent?) -> Any? { nil }
    open class func removeMonitor(_ eventMonitor: Any) {}
}

@MainActor
open class NSPasteboard: NSObject {
    public struct PasteboardType: RawRepresentable, Hashable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let string = PasteboardType("public.utf8-plain-text")
    }
    public static let general = NSPasteboard()
    open var pasteboardItems: [NSPasteboardItem]? { [] }
    @discardableResult
    open func clearContents() -> Int { 0 }
    @discardableResult
    open func setString(_ string: String, forType dataType: PasteboardType) -> Bool { true }
    @discardableResult
    open func writeObjects(_ objects: [Any]) -> Bool { true }
}

@MainActor
open class NSPasteboardItem: NSObject {
    open var types: [NSPasteboard.PasteboardType] { [] }
    public override init() { super.init() }
    open func data(forType type: NSPasteboard.PasteboardType) -> Data? { nil }
    @discardableResult
    open func setData(_ data: Data, forType type: NSPasteboard.PasteboardType) -> Bool { true }
}

// MARK: - Menu bar

@MainActor
open class NSMenu: NSObject {
    open var title: String = ""
    open var delegate: NSMenuDelegate?
    open var items: [NSMenuItem] = []
    public override init() { super.init() }
    public init(title: String) { self.title = title; super.init() }
    open func addItem(_ newItem: NSMenuItem) { items.append(newItem) }
}

@MainActor
open class NSMenuItem: NSObject {
    open var title: String = ""
    open var action: Selector?
    open var keyEquivalent: String = ""
    open var keyEquivalentModifierMask: NSEvent.ModifierFlags = [.command]
    open var target: AnyObject?
    open var submenu: NSMenu?
    open var isEnabled: Bool = true
    public override init() { super.init() }
    public init(title string: String, action selector: Selector?, keyEquivalent charCode: String) {
        self.title = string
        self.action = selector
        self.keyEquivalent = charCode
        super.init()
    }
    open class func separator() -> NSMenuItem { NSMenuItem(title: "", action: nil, keyEquivalent: "") }
}

@MainActor
public protocol NSMenuDelegate: AnyObject {}

@MainActor
open class NSStatusBar {
    public static let system = NSStatusBar()
    open func statusItem(withLength length: CGFloat) -> NSStatusItem { NSStatusItem() }
}

@MainActor
open class NSStatusItem {
    public static let squareLength: CGFloat = 30
    open var button: NSStatusBarButton?
    open var menu: NSMenu?
    public init() { button = NSStatusBarButton(frame: .zero) }
}

@MainActor
open class NSStatusBarButton: NSView {
    open var image: NSImage?
    open var toolTip: String?
}

// MARK: - Images & colors

open class NSImage: NSObject {
    open var isTemplate: Bool = false
    public init?(systemSymbolName name: String, accessibilityDescription: String?) { super.init() }
}

open class NSColor: NSObject {
    open var redComponent: CGFloat { 1 }
    public init(srgbRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { super.init() }
    public init(calibratedRed red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { super.init() }
    open class var white: NSColor { NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) }
    open class var black: NSColor { NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1) }
    open class var clear: NSColor { NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0) }
    open class var labelColor: NSColor { .white }
    open class var secondaryLabelColor: NSColor { .white }
    open class var windowBackgroundColor: NSColor { .white }
    open class var controlBackgroundColor: NSColor { .white }
    open class var textBackgroundColor: NSColor { .white }
    open class var underPageBackgroundColor: NSColor { .white }
    open func withAlphaComponent(_ alpha: CGFloat) -> NSColor { self }
    open func set() {}
    open func setFill() {}
    open func setStroke() {}
}

// MARK: - Drawing

open class NSBezierPath: NSObject {
    public enum LineCapStyle { case butt, round, square }
    public enum LineJoinStyle { case miter, round, bevel }
    open var lineWidth: CGFloat = 1
    open var lineCapStyle: LineCapStyle = .butt
    open var lineJoinStyle: LineJoinStyle = .miter
    public init(ovalIn rect: NSRect) { super.init() }
    public init(roundedRect rect: NSRect, xRadius: CGFloat, yRadius: CGFloat) { super.init() }
    public override init() { super.init() }
    open func move(to point: NSPoint) {}
    open func line(to point: NSPoint) {}
    open func close() {}
    open func fill() {}
    open func stroke() {}
}

open class CGContext {
    open func clear(_ rect: CGRect) {}
}

open class NSGraphicsContext: NSObject {
    open var cgContext: CGContext { CGContext() }
    open class var current: NSGraphicsContext? { nil }
    open class func saveGraphicsState() {}
    open class func restoreGraphicsState() {}
}

open class NSShadow: NSObject {
    open var shadowColor: NSColor?
    open var shadowBlurRadius: CGFloat = 0
    open var shadowOffset: NSSize = .zero
    public override init() { super.init() }
    open func set() {}
}

public struct NSFontWeight: RawRepresentable, Equatable {
    public let rawValue: CGFloat
    public init(rawValue: CGFloat) { self.rawValue = rawValue }
    public static let ultraLight = NSFontWeight(rawValue: -0.8)
    public static let light = NSFontWeight(rawValue: -0.4)
    public static let regular = NSFontWeight(rawValue: 0)
    public static let medium = NSFontWeight(rawValue: 0.23)
    public static let semibold = NSFontWeight(rawValue: 0.3)
    public static let bold = NSFontWeight(rawValue: 0.4)
    public static let heavy = NSFontWeight(rawValue: 0.56)
}

open class NSFont: NSObject {
    public typealias Weight = NSFontWeight
    open class func systemFont(ofSize fontSize: CGFloat, weight: Weight = .regular) -> NSFont { NSFont() }
    open class func systemFont(ofSize fontSize: CGFloat) -> NSFont { NSFont() }
}

public enum NSLineBreakMode: Int {
    case byWordWrapping = 0
    case byCharWrapping = 1
    case byClipping = 2
    case byTruncatingHead = 3
    case byTruncatingTail = 4
    case byTruncatingMiddle = 5
}

open class NSParagraphStyle: NSObject {
    open var lineBreakMode: NSLineBreakMode = .byWordWrapping
}

open class NSMutableParagraphStyle: NSParagraphStyle {
    public override init() { super.init() }
}

public struct NSStringDrawingOptions: OptionSet {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let usesLineFragmentOrigin = NSStringDrawingOptions(rawValue: 1 << 0)
    public static let usesFontLeading = NSStringDrawingOptions(rawValue: 1 << 1)
}

// Linux Foundation already provides NSAttributedString / NSAttributedString.Key; AppKit adds these members.
extension NSAttributedString.Key {
    public static let font = NSAttributedString.Key("NSFont")
    public static let foregroundColor = NSAttributedString.Key("NSColor")
    public static let paragraphStyle = NSAttributedString.Key("NSParagraphStyle")
}

extension NSAttributedString {
    public func boundingRect(with size: CGSize, options: NSStringDrawingOptions = []) -> CGRect {
        CGRect(x: 0, y: 0, width: 50, height: 20)
    }
    public func draw(with rect: NSRect, options: NSStringDrawingOptions = []) {}
}
