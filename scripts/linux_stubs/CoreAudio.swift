// Minimal Linux stand-in for the Core Audio HAL types used by Glidepath's input capture setup.
// Used ONLY by scripts/check_linux.sh to type-check macOS sources on Linux; never shipped.
@_exported import Foundation

public typealias OSStatus = Int32
public typealias AudioObjectID = UInt32
public typealias AudioDeviceID = UInt32
public typealias AudioObjectPropertySelector = UInt32
public typealias AudioObjectPropertyScope = UInt32
public typealias AudioObjectPropertyElement = UInt32

public let noErr: OSStatus = 0
public let kAudioObjectSystemObject: AudioObjectID = 1
public let kAudioObjectUnknown: AudioObjectID = 0
public let kAudioObjectPropertyScopeGlobal: AudioObjectPropertyScope = 0
public let kAudioObjectPropertyElementMain: AudioObjectPropertyElement = 0
public let kAudioHardwarePropertyDefaultInputDevice: AudioObjectPropertySelector = 0

public struct AudioObjectPropertyAddress {
    public var mSelector: AudioObjectPropertySelector
    public var mScope: AudioObjectPropertyScope
    public var mElement: AudioObjectPropertyElement

    public init(
        mSelector: AudioObjectPropertySelector,
        mScope: AudioObjectPropertyScope,
        mElement: AudioObjectPropertyElement
    ) {
        self.mSelector = mSelector
        self.mScope = mScope
        self.mElement = mElement
    }
}

public func AudioObjectGetPropertyData(
    _ inObjectID: AudioObjectID,
    _ inAddress: UnsafePointer<AudioObjectPropertyAddress>,
    _ inQualifierDataSize: UInt32,
    _ inQualifierData: UnsafeRawPointer?,
    _ ioDataSize: UnsafeMutablePointer<UInt32>,
    _ outData: UnsafeMutableRawPointer
) -> OSStatus {
    return 0
}
