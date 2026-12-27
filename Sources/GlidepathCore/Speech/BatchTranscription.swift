import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Converts little-endian signed 16-bit PCM (the format Glidepath captures at 16 kHz mono) into WAV for the
/// batch speech endpoints (Groq Whisper and custom OpenAI-compatible servers), and offers simple level helpers.
public enum PCM16Audio {
    public static func makeWAV(pcm16: Data, sampleRate: Int, channels: Int = 1) -> Data {
        let bitsPerSample = 16
        let byteRate = sampleRate * channels * bitsPerSample / 8
        let blockAlign = channels * bitsPerSample / 8
        var data = Data()
        data.reserveCapacity(44 + pcm16.count)
        data.appendASCII("RIFF")
        data.appendUInt32LE(UInt32(36 + pcm16.count))
        data.appendASCII("WAVE")
        data.appendASCII("fmt ")
        data.appendUInt32LE(16)
        data.appendUInt16LE(1) // PCM
        data.appendUInt16LE(UInt16(channels))
        data.appendUInt32LE(UInt32(sampleRate))
        data.appendUInt32LE(UInt32(byteRate))
        data.appendUInt16LE(UInt16(blockAlign))
        data.appendUInt16LE(UInt16(bitsPerSample))
        data.appendASCII("data")
        data.appendUInt32LE(UInt32(pcm16.count))
        data.append(pcm16)
        return data
    }

    /// Root-mean-square level in the range 0...1.
    public static func rms(_ pcm16: Data) -> Double {
        let sampleCount = pcm16.count / 2
        guard sampleCount > 0 else { return 0 }
        return pcm16.withUnsafeBytes { raw -> Double in
            let bytes = raw.bindMemory(to: UInt8.self)
            var sum = 0.0
            var index = 0
            for _ in 0..<sampleCount {
                let bits = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                let value = Double(Int16(bitPattern: bits)) / 32768.0
                sum += value * value
                index += 2
            }
            return sqrt(sum / Double(sampleCount))
        }
    }

    public static func peak(_ pcm16: Data) -> Double {
        let sampleCount = pcm16.count / 2
        guard sampleCount > 0 else { return 0 }
        return pcm16.withUnsafeBytes { raw -> Double in
            let bytes = raw.bindMemory(to: UInt8.self)
            var maximum = 0
            var index = 0
            for _ in 0..<sampleCount {
                let bits = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                let magnitude = abs(Int(Int16(bitPattern: bits)))
                if magnitude > maximum { maximum = magnitude }
                index += 2
            }
            return Double(maximum) / 32768.0
        }
    }

    public static func durationMilliseconds(byteCount: Int, sampleRate: Int, channels: Int = 1) -> Int {
        guard sampleRate > 0, channels > 0 else { return 0 }
        let frames = byteCount / (2 * channels)
        return Int((Double(frames) / Double(sampleRate) * 1000.0).rounded())
    }

    /// Downmixes an interleaved Float32 buffer (from AVAudioConverter/AVAudioPCMBuffer) to mono PCM16.
    public static func pcm16(fromInterleavedFloat32 samples: UnsafePointer<Float>, frameCount: Int, channels: Int) -> Data {
        guard frameCount > 0, channels > 0 else { return Data() }
        var data = Data(count: frameCount * 2)
        data.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for frame in 0..<frameCount {
                var sum: Float = 0
                for channel in 0..<channels {
                    sum += samples[frame * channels + channel]
                }
                let mono = max(-1.0, min(1.0, sum / Float(channels)))
                let scaled = mono < 0 ? mono * 32768.0 : mono * 32767.0
                let value = UInt16(bitPattern: Int16(max(-32768, min(32767, scaled.rounded()))))
                bytes[frame * 2] = UInt8(value & 0xFF)
                bytes[frame * 2 + 1] = UInt8((value >> 8) & 0xFF)
            }
        }
        return data
    }
}

private extension Data {
    mutating func appendASCII(_ string: String) {
        append(contentsOf: string.utf8)
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}

/// Uploads a VAD-delimited utterance as WAV to an OpenAI-compatible `POST /audio/transcriptions` endpoint.
/// Used for Groq Whisper and custom HTTP speech providers. Input only — no text-to-speech.
public struct BatchTranscriptionService: Sendable {
    private let http: HTTPClient

    public init(http: HTTPClient = URLSessionHTTPClient()) {
        self.http = http
    }

    public func transcribe(pcm16: Data, sampleRate: Int, config: STTConfig, apiKey: String?) async throws -> String {
        let request = try Self.makeRequest(pcm16: pcm16, sampleRate: sampleRate, config: config, apiKey: apiKey)
        let response = try await http.send(request)
        guard response.isSuccess else {
            throw HTTPError.status(code: response.statusCode, body: response.bodyText)
        }
        return try Self.parseResponse(response.body)
    }

    public static func makeRequest(
        pcm16: Data,
        sampleRate: Int,
        config: STTConfig,
        apiKey: String?,
        boundary: String = "GlidepathBoundary-\(UUID().uuidString)"
    ) throws -> URLRequest {
        let preset = STTPresetCatalog.preset(for: config.providerID)
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if preset.requiresAPIKey && key.isEmpty {
            throw STTError.missingAPIKey(preset.name)
        }
        let base = config.effectiveBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty, let baseURL = URL(string: base), let scheme = baseURL.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw STTError.invalidEndpoint(config.effectiveBaseURL)
        }
        let url: URL
        if baseURL.path.lowercased().hasSuffix("/audio/transcriptions") {
            url = baseURL
        } else {
            url = baseURL.appendingGlidepathPath("audio/transcriptions")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = multipartBody(
            boundary: boundary,
            model: config.effectiveModel,
            language: config.language,
            wavData: PCM16Audio.makeWAV(pcm16: pcm16, sampleRate: sampleRate)
        )
        return request
    }

    public static func multipartBody(boundary: String, model: String, language: String, wavData: Data) -> Data {
        var body = Data()
        func append(_ string: String) {
            body.append(contentsOf: string.utf8)
        }
        func field(name: String, value: String) {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            append(value)
            append("\r\n")
        }
        field(name: "model", value: model)
        let trimmedLanguage = language.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLanguage.isEmpty && trimmedLanguage.lowercased() != "auto" {
            field(name: "language", value: trimmedLanguage)
        }
        field(name: "response_format", value: "json")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"utterance.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(wavData)
        append("\r\n")
        append("--\(boundary)--\r\n")
        return body
    }

    public static func parseResponse(_ data: Data) throws -> String {
        if let value = try? JSONDecoder().decode(JSONValue.self, from: data) {
            if let text = value["text"]?.stringValue {
                return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let error = value["error"] {
                let message = error["message"]?.stringValue ?? error.stringValue ?? "Transcription failed."
                throw STTError.server(message)
            }
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { throw STTError.invalidResponse("The transcription response was empty.") }
        return raw
    }
}
