// Minimal Linux stand-in for the Audio Queue input APIs used by Glidepath's microphone capture.
// Used ONLY by scripts/check_linux.sh to type-check macOS sources on Linux; never shipped.
@_exported import CoreAudio
@_exported import Foundation

public typealias AudioFormatID = UInt32
public typealias AudioFormatFlags = UInt32
public let kAudioFormatLinearPCM: AudioFormatID = 0x6C70636D
public let kLinearPCMFormatFlagIsSignedInteger: AudioFormatFlags = 1 << 2
public let kLinearPCMFormatFlagIsPacked: AudioFormatFlags = 1 << 3

public struct AudioStreamBasicDescription {
    public var mSampleRate: Float64
    public var mFormatID: AudioFormatID
    public var mFormatFlags: AudioFormatFlags
    public var mBytesPerPacket: UInt32
    public var mFramesPerPacket: UInt32
    public var mBytesPerFrame: UInt32
    public var mChannelsPerFrame: UInt32
    public var mBitsPerChannel: UInt32
    public var mReserved: UInt32

    public init(
        mSampleRate: Float64 = 0,
        mFormatID: AudioFormatID = 0,
        mFormatFlags: AudioFormatFlags = 0,
        mBytesPerPacket: UInt32 = 0,
        mFramesPerPacket: UInt32 = 0,
        mBytesPerFrame: UInt32 = 0,
        mChannelsPerFrame: UInt32 = 0,
        mBitsPerChannel: UInt32 = 0,
        mReserved: UInt32 = 0
    ) {
        self.mSampleRate = mSampleRate
        self.mFormatID = mFormatID
        self.mFormatFlags = mFormatFlags
        self.mBytesPerPacket = mBytesPerPacket
        self.mFramesPerPacket = mFramesPerPacket
        self.mBytesPerFrame = mBytesPerFrame
        self.mChannelsPerFrame = mChannelsPerFrame
        self.mBitsPerChannel = mBitsPerChannel
        self.mReserved = mReserved
    }
}

public struct AudioTimeStamp {}
public struct AudioStreamPacketDescription {}

public struct AudioQueueBuffer {
    public var mAudioDataBytesCapacity: UInt32 = 0
    public var mAudioData: UnsafeMutableRawPointer = UnsafeMutableRawPointer(bitPattern: 1)!
    public var mAudioDataByteSize: UInt32 = 0
    public var mUserData: UnsafeMutableRawPointer?
    public var mPacketDescriptionCapacity: UInt32 = 0
    public var mPacketDescriptions: UnsafeMutablePointer<AudioStreamPacketDescription>?
    public var mPacketDescriptionCount: UInt32 = 0
}

public typealias AudioQueueRef = OpaquePointer
public typealias AudioQueueBufferRef = UnsafeMutablePointer<AudioQueueBuffer>
public typealias AudioQueueInputCallback = (
    UnsafeMutableRawPointer?,
    AudioQueueRef,
    AudioQueueBufferRef,
    UnsafePointer<AudioTimeStamp>,
    UInt32,
    UnsafePointer<AudioStreamPacketDescription>?
) -> Void

public func AudioQueueNewInput(
    _ inFormat: UnsafePointer<AudioStreamBasicDescription>,
    _ inCallbackProc: AudioQueueInputCallback,
    _ inUserData: UnsafeMutableRawPointer?,
    _ inCallbackRunLoop: AnyObject?,
    _ inCallbackRunLoopMode: AnyObject?,
    _ inFlags: UInt32,
    _ outAQ: UnsafeMutablePointer<AudioQueueRef?>
) -> OSStatus {
    outAQ.pointee = nil
    return 0
}

public func AudioQueueAllocateBuffer(
    _ inAQ: AudioQueueRef,
    _ inBufferByteSize: UInt32,
    _ outBuffer: UnsafeMutablePointer<AudioQueueBufferRef?>
) -> OSStatus {
    outBuffer.pointee = nil
    return 0
}

public func AudioQueueEnqueueBuffer(
    _ inAQ: AudioQueueRef,
    _ inBuffer: AudioQueueBufferRef,
    _ inNumPacketDescs: UInt32,
    _ inPacketDescs: UnsafePointer<AudioStreamPacketDescription>?
) -> OSStatus {
    return 0
}

public func AudioQueueStart(_ inAQ: AudioQueueRef, _ inStartTime: UnsafePointer<AudioTimeStamp>?) -> OSStatus {
    return 0
}

public func AudioQueueStop(_ inAQ: AudioQueueRef, _ inImmediate: Bool) -> OSStatus {
    return 0
}

public func AudioQueueDispose(_ inAQ: AudioQueueRef, _ inImmediate: Bool) -> OSStatus {
    return 0
}
