import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import GlidepathCore

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Value
    init(_ value: Value) { storage = value }
    var value: Value {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
    func mutate<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&storage)
    }
}

enum ScriptedSSEError: Error, LocalizedError {
    case boom
    var errorDescription: String? { "Scripted SSE failure" }
}

final class MockHTTPClient: HTTPClient, @unchecked Sendable {
    typealias SendHandler = @Sendable (URLRequest) async throws -> HTTPResponse
    typealias SSEHandler = @Sendable (URLRequest) async throws -> [SSEEvent]

    private let sendHandler: SendHandler?
    private let sseHandler: SSEHandler?
    private let recordedRequests = LockedBox<[URLRequest]>([])

    init(
        send: SendHandler? = nil,
        sse: SSEHandler? = nil
    ) {
        self.sendHandler = send
        self.sseHandler = sse
    }

    var requests: [URLRequest] { recordedRequests.value }

    func send(_ request: URLRequest) async throws -> HTTPResponse {
        recordedRequests.mutate { $0.append(request) }
        guard let sendHandler else {
            throw HTTPError.transport("No send handler configured")
        }
        return try await sendHandler(request)
    }

    func openSSE(_ request: URLRequest) async throws -> AsyncThrowingStream<SSEEvent, Error> {
        recordedRequests.mutate { $0.append(request) }
        guard let sseHandler else {
            throw HTTPError.transport("No SSE handler configured")
        }
        let events = try await sseHandler(request)
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
}

enum TestSSE {
    static func events(fromJSONStrings strings: [String]) -> [SSEEvent] {
        strings.map { SSEEvent(data: $0) }
    }

    /// Encodes an OpenAI-style chat completion chunk.
    static func chatChunk(_ delta: [String: JSONValue], finishReason: String? = nil) -> String {
        var first: [String: JSONValue] = ["delta": .object(delta)]
        if let finishReason { first["finish_reason"] = .string(finishReason) }
        return JSONValue.object([
            "id": "chatcmpl-test",
            "object": "chat.completion.chunk",
            "choices": [.object(first)],
        ]).jsonString()
    }

    static func data(_ object: [String: JSONValue]) -> SSEEvent {
        SSEEvent(data: JSONValue.object(object).jsonString())
    }
}

final class MockWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var queue: [WebSocketMessage] = []
    private var waiters: [CheckedContinuation<WebSocketMessage, Error>] = []
    private var sentTextStorage: [String] = []
    private var sentDataStorage: [Data] = []
    private var cancelled = false
    private(set) var cancelCount = 0

    var sentTexts: [String] {
        lock.lock()
        defer { lock.unlock() }
        return sentTextStorage
    }

    var sentData: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return sentDataStorage
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func enqueue(_ message: WebSocketMessage) {
        lock.lock()
        if let waiter = waiters.first {
            waiters.removeFirst()
            lock.unlock()
            waiter.resume(returning: message)
            return
        }
        queue.append(message)
        lock.unlock()
    }

    func enqueue(text: String) { enqueue(.text(text)) }

    func send(text: String) async throws {
        lock.lock()
        sentTextStorage.append(text)
        lock.unlock()
    }

    func send(data: Data) async throws {
        lock.lock()
        sentDataStorage.append(data)
        lock.unlock()
    }

    func receive() async throws -> WebSocketMessage {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WebSocketMessage, Error>) in
            lock.lock()
            if !queue.isEmpty {
                let message = queue.removeFirst()
                lock.unlock()
                continuation.resume(returning: message)
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        cancelCount += 1
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending { waiter.resume(returning: .closed) }
    }
}

final class MockWebSocketConnector: WebSocketConnector, @unchecked Sendable {
    let connection: MockWebSocketConnection
    private let lock = NSLock()
    private var requestsStorage: [URLRequest] = []

    init(connection: MockWebSocketConnection = MockWebSocketConnection()) {
        self.connection = connection
    }

    var requests: [URLRequest] {
        lock.lock()
        defer { lock.unlock() }
        return requestsStorage
    }

    func connect(_ request: URLRequest) async throws -> any WebSocketConnection {
        lock.lock()
        requestsStorage.append(request)
        lock.unlock()
        return connection
    }
}

/// Collects events from an async sequence until it finishes.
func collectEvents<S: AsyncSequence>(_ sequence: S, timeoutSeconds: Double = 5) async throws -> [S.Element] where S: Sendable, S.Element: Sendable {
    try await withThrowingTaskGroup(of: [S.Element].self) { group in
        group.addTask {
            var result: [S.Element] = []
            for try await event in sequence { result.append(event) }
            return result
        }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            throw ScriptedSSEError.boom
        }
        let first = try await group.next()!
        group.cancelAll()
        return first
    }
}

/// Polls an async condition without blocking the cooperative pool.
func eventually(timeoutSeconds: Double = 2, _ condition: @escaping @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}

func makeOpenAIStream(from strings: [String], includeDone: Bool = true) -> [SSEEvent] {
    var events = TestSSE.events(fromJSONStrings: strings)
    if includeDone { events.append(SSEEvent(data: "[DONE]")) }
    return events
}

func sampleImage(colorByte: UInt8 = 1, source: ImageSource = .screen, width: Int = 1280, height: Int = 800) -> ImageAttachment {
    ImageAttachment(
        mimeType: "image/jpeg",
        data: Data([0xFF, 0xD8, colorByte, 0xFF, 0xD9]),
        width: width,
        height: height,
        source: source
    )
}
