// Minimal Linux stand-in for the Accessibility (AX) subset used by Glidepath. Verification only.
@_exported import Foundation
@_exported import CoreGraphics

public final class AXUIElement: CFTypeRef {}
public final class AXValue: CFTypeRef {}

public enum AXError: Int32 {
    case success = 0
    case failure = -25200
    case illegalArgument = -25201
    case invalidUIElement = -25202
    case apiDisabled = -25211
    case notImplemented = -25208
}

public enum AXValueType: UInt32 {
    case illegal = 0
    case cgPoint = 1
    case cgSize = 2
    case cgRect = 3
    case cfRange = 4
    case axError = 5
}

public func AXIsProcessTrusted() -> Bool { true }
public func AXIsProcessTrustedWithOptions(_ options: CFDictionary?) -> Bool { true }
public func AXUIElementCreateApplication(_ pid: pid_t) -> AXUIElement { AXUIElement() }
public func AXUIElementCopyAttributeValue(_ element: AXUIElement, _ attribute: CFString, _ value: UnsafeMutablePointer<CFTypeRef?>?) -> AXError { .success }
public func AXValueGetTypeID() -> CFTypeID { 1 }
public func AXValueGetValue(_ value: AXValue, _ type: AXValueType, _ valuePtr: UnsafeMutableRawPointer) -> Bool { true }

public struct UnmanagedCFString {
    public func takeUnretainedValue() -> CFString { "AXTrustedCheckOptionPrompt" as CFString }
}
public let kAXTrustedCheckOptionPrompt = UnmanagedCFString()

public let kAXFocusedWindowAttribute: String = "AXFocusedWindow"
public let kAXMainWindowAttribute: String = "AXMainWindow"
public let kAXTitleAttribute: String = "AXTitle"
public let kAXChildrenAttribute: String = "AXChildren"
public let kAXRoleAttribute: String = "AXRole"
public let kAXDescriptionAttribute: String = "AXDescription"
public let kAXPlaceholderValueAttribute: String = "AXPlaceholderValue"
public let kAXValueAttribute: String = "AXValue"
public let kAXEnabledAttribute: String = "AXEnabled"
public let kAXFocusedAttribute: String = "AXFocused"
public let kAXPositionAttribute: String = "AXPosition"
public let kAXSizeAttribute: String = "AXSize"
