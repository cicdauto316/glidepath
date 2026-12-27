// Minimal Linux stand-in for CoreGraphics/ImageIO/CF types used by Glidepath's macOS sources.
// Verification only (scripts/check_linux.sh); never shipped. Geometry types come from Linux Foundation.
@_exported import Foundation

public typealias CFString = NSString
public typealias CFDictionary = NSDictionary
public typealias CFData = NSData
public typealias CFMutableData = NSMutableData
public typealias CFTypeRef = AnyObject
public typealias CFBoolean = NSNumber
public typealias CFArray = NSArray
public typealias CFNumber = NSNumber
public typealias CFAllocator = AnyObject
public let kCFAllocatorDefault: CFAllocator? = nil

public typealias CGDirectDisplayID = UInt32
public typealias CGWindowID = UInt32
public typealias CGWindowLevel = Int32
public typealias CGKeyCode = UInt16
public typealias CGEventMask = UInt64
public typealias CFTypeID = UInt

public func CFGetTypeID(_ value: AnyObject) -> CFTypeID { 0 }
public func CFBooleanGetTypeID() -> CFTypeID { 1 }

// MARK: - Display

public enum CGError: Int32 {
    case success = 0
    case failure = 1000
    case illegalArgument = 1001
}

public func CGMainDisplayID() -> CGDirectDisplayID { 1 }
public func CGDisplayBounds(_ display: CGDirectDisplayID) -> CGRect { CGRect(x: 0, y: 0, width: 1440, height: 900) }
@discardableResult public func CGDisplayHideCursor(_ display: CGDirectDisplayID) -> CGError { .success }
@discardableResult public func CGDisplayShowCursor(_ display: CGDirectDisplayID) -> CGError { .success }
public func CGPreflightScreenCaptureAccess() -> Bool { true }
@discardableResult public func CGRequestScreenCaptureAccess() -> Bool { true }

public enum CGWindowLevelKey: Int32 {
    case baseWindow = 0
    case normalWindow = 4
    case floatingWindow = 5
    case statusWindow = 25
    case popUpMenuWindow = 101
    case screenSaverWindow = 1000
}
public func CGWindowLevelForKey(_ key: CGWindowLevelKey) -> CGWindowLevel { key.rawValue }

// MARK: - Window list

public struct CGWindowListOption: OptionSet {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let optionOnScreenOnly = CGWindowListOption(rawValue: 1 << 0)
    public static let excludeDesktopElements = CGWindowListOption(rawValue: 1 << 4)
    public static let optionIncludingWindow = CGWindowListOption(rawValue: 1 << 3)
}
public let kCGNullWindowID: CGWindowID = 0
public let kCGWindowOwnerPID: CFString = "kCGWindowOwnerPID"
public let kCGWindowLayer: CFString = "kCGWindowLayer"
public let kCGWindowBounds: CFString = "kCGWindowBounds"
public let kCGWindowAlpha: CFString = "kCGWindowAlpha"
public func CGWindowListCopyWindowInfo(_ options: CGWindowListOption, _ relativeToWindow: CGWindowID) -> CFArray? { nil }

public extension CGRect {
    init?(dictionaryRepresentation dict: CFDictionary) {
        self.init(x: 0, y: 0, width: 10, height: 10)
    }
}

// MARK: - Events

public enum CGEventType: UInt32 {
    case null = 0
    case leftMouseDown = 1
    case leftMouseUp = 2
    case rightMouseDown = 3
    case rightMouseUp = 4
    case mouseMoved = 5
    case leftMouseDragged = 6
    case rightMouseDragged = 7
    case mouseEntered = 8
    case mouseExited = 9
    case keyDown = 10
    case keyUp = 11
    case flagsChanged = 12
    case scrollWheel = 22
    case otherMouseDown = 25
    case otherMouseUp = 26
    case otherMouseDragged = 27
    case tapDisabledByTimeout = 30
    case tapDisabledByUserInput = 31
}

public enum CGMouseButton: UInt32 {
    case left = 0
    case right = 1
    case center = 2
}

public enum CGEventField: UInt32 {
    case mouseEventClickState = 1
    case keyboardEventAutorepeat = 8
    case keyboardEventKeycode = 9
    case scrollWheelEventDeltaAxis1 = 11
    case eventTargetUnixProcessID = 52
    case eventSourceUnixProcessID = 51
    case eventSourceUserData = 42
    case eventSourceUserID = 43
    case eventSourceGroupID = 44
    case eventSourceStateID = 45
}

public struct CGEventFlags: OptionSet, Equatable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let maskAlphaShift = CGEventFlags(rawValue: 0x00010000)
    public static let maskShift = CGEventFlags(rawValue: 0x00020000)
    public static let maskControl = CGEventFlags(rawValue: 0x00040000)
    public static let maskAlternate = CGEventFlags(rawValue: 0x00080000)
    public static let maskCommand = CGEventFlags(rawValue: 0x00100000)
    public static let maskHelp = CGEventFlags(rawValue: 0x00400000)
    public static let maskSecondaryFn = CGEventFlags(rawValue: 0x00800000)
    public static let maskNumericPad = CGEventFlags(rawValue: 0x00200000)
}

public enum CGEventSourceStateID: Int32 {
    case privateState = -1
    case combinedSessionState = 0
    case hidSystemState = 1
}

public final class CGEventSource {
    public init?(stateID: CGEventSourceStateID) {}
}

public enum CGEventTapLocation: UInt32 {
    case cghidEventTap = 0
    case cgSessionEventTap = 1
    case cgAnnotatedSessionEventTap = 2
}

public enum CGEventTapPlacement: UInt32 {
    case headInsertEventTap = 0
    case tailAppendEventTap = 1
}

public struct CGEventTapOptions: OptionSet {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let defaultTap = CGEventTapOptions(rawValue: 1 << 0)
    public static let listenOnly = CGEventTapOptions(rawValue: 1 << 1)
}

public enum CGScrollEventUnit: UInt32 {
    case pixel = 0
    case line = 1
}

public final class CGEventTapProxy {}
// Linux has no C function-pointer bridging for Swift classes, so the stub uses a plain function type.
public typealias CGEventTapCallBack = (CGEventTapProxy, CGEventType, CGEvent, UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>?
public typealias UniChar = UInt16

public final class CGEvent {
    public var location: CGPoint = .zero
    public var flags: CGEventFlags = []

    public init?(source: CGEventSource?) {}
    public init?(mouseEventSource source: CGEventSource?, mouseType type: CGEventType, mouseCursorPosition position: CGPoint, mouseButton button: CGMouseButton) {}
    public init?(keyboardEventSource source: CGEventSource?, virtualKey key: CGKeyCode, keyDown: Bool) {}
    public init?(scrollWheelEvent2Source source: CGEventSource?, units: CGScrollEventUnit, wheelCount: UInt32, wheel1: Int32, wheel2: Int32, wheel3: Int32) {}

    public func getIntegerValueField(_ field: CGEventField) -> Int64 { 0 }
    public func setIntegerValueField(_ field: CGEventField, value: Int64) {}
    public func keyboardSetUnicodeString(stringLength: Int, unicodeString: UnsafePointer<UniChar>) {}
    public func post(tap: CGEventTapLocation) {}

    public static func tapCreate(
        tap: CGEventTapLocation,
        place: CGEventTapPlacement,
        options: CGEventTapOptions,
        eventsOfInterest: CGEventMask,
        callback: CGEventTapCallBack,
        userInfo: UnsafeMutableRawPointer?
    ) -> CFMachPort? { nil }
    public static func tapEnable(tap: CFMachPort, enable: Bool) {}
}

// MARK: - Run loop / mach port

public final class CFMachPort {}
public final class CFRunLoop {}
public struct CFRunLoopMode: Equatable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let commonModes = CFRunLoopMode(rawValue: "kCFRunLoopCommonModes")
    public static let `default` = CFRunLoopMode(rawValue: "kCFRunLoopDefaultMode")
}
public final class CFRunLoopSource {}
public func CFRunLoopGetMain() -> CFRunLoop { CFRunLoop() }
public func CFRunLoopAddSource(_ rl: CFRunLoop, _ source: CFRunLoopSource, _ mode: CFRunLoopMode) {}
public func CFRunLoopRemoveSource(_ rl: CFRunLoop, _ source: CFRunLoopSource, _ mode: CFRunLoopMode) {}
public func CFMachPortCreateRunLoopSource(_ allocator: CFAllocator?, _ port: CFMachPort, _ order: Int) -> CFRunLoopSource? { CFRunLoopSource() }
public func CFMachPortInvalidate(_ port: CFMachPort) {}

// MARK: - Images

public final class CGDataProvider {
    public var data: CFData? { nil }
}

public final class CGImage {
    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let dataProvider: CGDataProvider?
    public init(width: Int = 100, height: Int = 100, bytesPerRow: Int = 400, dataProvider: CGDataProvider? = nil) {
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.dataProvider = dataProvider
    }
}

public final class CGImageSource {}
public final class CGImageDestination {}

public let kCGImageDestinationLossyCompressionQuality: CFString = "kCGImageDestinationLossyCompressionQuality"
public let kCGImagePropertyPixelWidth: CFString = "PixelWidth"
public let kCGImagePropertyPixelHeight: CFString = "PixelHeight"
public let kCGImageSourceCreateThumbnailFromImageAlways: CFString = "kCGImageSourceCreateThumbnailFromImageAlways"
public let kCGImageSourceCreateThumbnailWithTransform: CFString = "kCGImageSourceCreateThumbnailWithTransform"
public let kCGImageSourceThumbnailMaxPixelSize: CFString = "kCGImageSourceThumbnailMaxPixelSize"
public let kCGImageSourceShouldCacheImmediately: CFString = "kCGImageSourceShouldCacheImmediately"

public func CGImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?) -> CGImageSource? { CGImageSource() }
public func CGImageSourceCopyPropertiesAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CFDictionary? { nil }
public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? { nil }
public func CGImageDestinationCreateWithData(_ data: CFMutableData, _ type: CFString, _ count: Int, _ options: CFDictionary?) -> CGImageDestination? { CGImageDestination() }
public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ properties: CFDictionary?) {}
public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool { true }
