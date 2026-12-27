// Minimal Linux stand-in for the Carbon hot-key surface used by HotkeyManager. Verification only.
@_exported import Foundation
@_exported import CoreGraphics

public typealias OSType = UInt32
public typealias OSStatus = Int32
public typealias FourCharCode = UInt32
public typealias DescType = UInt32
public typealias EventParamName = UInt32
public typealias EventParamType = UInt32
public typealias EventHandlerCallRef = OpaquePointer
public typealias EventRef = OpaquePointer
public typealias EventTargetRef = OpaquePointer
public typealias EventHotKeyRef = OpaquePointer
public typealias EventHandlerRef = OpaquePointer

public let noErr: OSStatus = 0
public let eventNotHandledErr: OSStatus = -9874

public struct EventHotKeyID {
    public var signature: OSType
    public var id: UInt32
    public init() {
        signature = 0
        id = 0
    }
    public init(signature: OSType, id: UInt32) {
        self.signature = signature
        self.id = id
    }
}

public struct EventTypeSpec {
    public var eventClass: OSType
    public var eventKind: UInt32
    public init(eventClass: OSType, eventKind: UInt32) {
        self.eventClass = eventClass
        self.eventKind = eventKind
    }
}

public typealias EventHandlerUPP = @convention(c) (EventHandlerCallRef?, EventRef?, UnsafeMutableRawPointer?) -> OSStatus

public let kEventClassKeyboard: UInt32 = 0x6B657962
public let kEventHotKeyPressed: UInt32 = 5
public let kEventParamDirectObject: UInt32 = 0x2D2D2D2D
public let typeEventHotKeyID: UInt32 = 0x686B6964

public func GetApplicationEventTarget() -> EventTargetRef? { nil }
public func InstallEventHandler(
    _ inTarget: EventTargetRef?,
    _ inHandler: EventHandlerUPP,
    _ inNumTypes: Int,
    _ inList: UnsafePointer<EventTypeSpec>?,
    _ inUserData: UnsafeMutableRawPointer?,
    _ outRef: UnsafeMutablePointer<EventHandlerRef?>?
) -> OSStatus { noErr }
@discardableResult
public func RemoveEventHandler(_ inHandler: EventHandlerRef) -> OSStatus { noErr }
public func GetEventParameter(
    _ inEvent: EventRef?,
    _ inName: EventParamName,
    _ inDesiredType: EventParamType,
    _ outActualType: UnsafeMutablePointer<EventParamType>?,
    _ inBufferSize: Int,
    _ outActualSize: UnsafeMutablePointer<Int>?,
    _ outData: UnsafeMutableRawPointer?
) -> OSStatus { noErr }
public func RegisterEventHotKey(
    _ inHotKeyCode: UInt32,
    _ inHotKeyModifiers: UInt32,
    _ inHotKeyID: EventHotKeyID,
    _ inTarget: EventTargetRef?,
    _ inOptions: UInt32,
    _ outRef: UnsafeMutablePointer<EventHotKeyRef?>?
) -> OSStatus { noErr }
@discardableResult
public func UnregisterEventHotKey(_ inHotKey: EventHotKeyRef) -> OSStatus { noErr }

public let kVK_ANSI_D: Int = 0x02
public let kVK_Escape: Int = 0x35
public let cmdKey: Int = 0x0100
public let shiftKey: Int = 0x0200
public let optionKey: Int = 0x0800
public let controlKey: Int = 0x1000
