import AudioToolbox
import CoreAudio
import Foundation

enum AudioCaptureError: LocalizedError {
    case noInputDevice
    case engineStartFailed(String)

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            return "No microphone input device is available."
        case .engineStartFailed(let detail):
            return "Could not start the microphone: \(detail)"
        }
    }
}

/// Captures the default microphone with an input-only Audio Queue and delivers interleaved mono PCM16 data at
/// the requested sample rate. Unlike `AVAudioEngine`, this never activates the default output device, so a
/// microphone-only session does not spin up a speaker aggregate or need its much larger wired buffers.
final class AudioCaptureEngine: @unchecked Sendable {
    private let lock = NSLock()
    private var queue: AudioQueueRef?
    private var buffers: [AudioQueueBufferRef] = []
    private var onBuffer: (@Sendable (Data) -> Void)?

    func start(
        sampleRate: Int,
        onBuffer: @escaping @Sendable (Data) -> Void
    ) throws {
        stop()
        guard sampleRate > 0 else {
            throw AudioCaptureError.noInputDevice
        }
        guard Self.defaultInputDevice() != nil else {
            throw AudioCaptureError.noInputDevice
        }

        var format = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate),
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var newQueue: AudioQueueRef?
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let createStatus = AudioQueueNewInput(
            &format,
            Self.inputCallback,
            userData,
            nil,
            nil,
            0,
            &newQueue
        )
        guard createStatus == noErr, let newQueue else {
            throw AudioCaptureError.engineStartFailed(Self.describe(createStatus))
        }

        // 40 ms chunks at the provider's sample rate; three queued buffers keep capture smooth without the
        // large wired footprint of a full input/output aggregate.
        let framesPerBuffer = max(1, Int((Double(sampleRate) * 0.04).rounded()))
        let bufferBytes = framesPerBuffer * MemoryLayout<Int16>.size
        var allocated: [AudioQueueBufferRef] = []
        for _ in 0..<3 {
            var buffer: AudioQueueBufferRef?
            let status = AudioQueueAllocateBuffer(newQueue, UInt32(bufferBytes), &buffer)
            guard status == noErr, let buffer else {
                Self.dispose(newQueue)
                throw AudioCaptureError.engineStartFailed(Self.describe(status))
            }
            allocated.append(buffer)
        }

        lock.lock()
        self.onBuffer = onBuffer
        self.queue = newQueue
        self.buffers = allocated
        lock.unlock()

        for buffer in allocated {
            let status = AudioQueueEnqueueBuffer(newQueue, buffer, 0, nil)
            guard status == noErr else {
                stop()
                throw AudioCaptureError.engineStartFailed(Self.describe(status))
            }
        }

        let startStatus = AudioQueueStart(newQueue, nil)
        guard startStatus == noErr else {
            stop()
            throw AudioCaptureError.engineStartFailed(Self.describe(startStatus))
        }
    }

    func stop() {
        lock.lock()
        let activeQueue = queue
        queue = nil
        buffers = []
        onBuffer = nil
        lock.unlock()
        guard let activeQueue else { return }
        _ = AudioQueueStop(activeQueue, true)
        Self.dispose(activeQueue)
    }

    private func handleInput(buffer: AudioQueueBufferRef, queue: AudioQueueRef) {
        let byteCount = Int(buffer.pointee.mAudioDataByteSize)
        var chunk: Data?
        if byteCount > 0 {
            chunk = Data(bytes: buffer.pointee.mAudioData, count: byteCount)
        }
        lock.lock()
        let active = self.queue != nil
        let handler = onBuffer
        lock.unlock()
        guard active else { return }
        if let chunk, !chunk.isEmpty {
            handler?(chunk)
        }
        _ = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }

    private static let inputCallback: AudioQueueInputCallback = { userData, queue, buffer, _, _, _ in
        guard let userData else { return }
        let engine = Unmanaged<AudioCaptureEngine>.fromOpaque(userData).takeUnretainedValue()
        engine.handleInput(buffer: buffer, queue: queue)
    }

    private static func dispose(_ queue: AudioQueueRef) {
        _ = AudioQueueDispose(queue, true)
    }

    private static func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private static func describe(_ status: OSStatus) -> String {
        if status == 2003329396 { // 'what' — kAudioHardwareUnspecifiedError, commonly wired-memory mlock failure
            return "Core Audio is temporarily out of resources (error 2003329396)."
        }
        let message = NSError(domain: NSOSStatusErrorDomain, code: Int(status)).localizedDescription
        return message.isEmpty ? "Core Audio error \(status)." : message
    }
}
