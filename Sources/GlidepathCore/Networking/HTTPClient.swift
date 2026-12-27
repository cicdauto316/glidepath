import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HTTPResponse: Equatable, Sendable {
    public var statusCode: Int
    public var headers: [String: String]
    public var body: Data

    public init(statusCode: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
    }

    public var bodyText: String {
        String(data: body, encoding: .utf8) ?? ""
    }

    public var isSuccess: Bool { (200..<300).contains(statusCode) }
}

public enum HTTPError: Error, LocalizedError, Sendable {
    case invalidRequest(String)
    case invalidResponse
    case transport(String)
    case status(code: Int, body: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidRequest(let detail): return "Invalid request: \(detail)"
        case .invalidResponse: return "The server returned an invalid response."
        case .transport(let detail): return "Network error: \(detail)"
        case .status(let code, let body):
            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { return "Server returned HTTP \(code)." }
            return "Server returned HTTP \(code): \(trimmed.prefix(600))"
        case .cancelled: return "Request cancelled."
        }
    }

    public var statusCode: Int? {
        if case .status(let code, _) = self { return code }
        return nil
    }

    public var isRetryable: Bool {
        switch self {
        case .transport:
            return true
        case .status(let code, _):
            return code == 408 || code == 409 || code == 425 || code == 429 || (500...599).contains(code)
        default:
            return false
        }
    }
}

/// A parsed Server-Sent Event.
public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String
    public var id: String?

    public init(event: String? = nil, data: String, id: String? = nil) {
        self.event = event
        self.data = data
        self.id = id
    }
}

/// Incremental, spec-compliant-enough SSE parser. Feed it one line at a time.
public struct SSEParser: Sendable {
    private var eventName: String?
    private var dataLines: [String] = []
    private var eventID: String?
    private var sawAnyField = false

    public init() {}

    public mutating func feed(line rawLine: String) -> [SSEEvent] {
        var line = rawLine
        if line.hasSuffix("\r") { line.removeLast() }
        if line.isEmpty {
            return flush()
        }
        if line.hasPrefix(":") { return [] }
        let field: String
        let value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            var remainder = line[line.index(after: colon)...]
            if remainder.hasPrefix(" ") { remainder = remainder.dropFirst() }
            value = String(remainder)
        } else {
            field = line
            value = ""
        }
        switch field {
        case "event":
            eventName = value
            sawAnyField = true
        case "data":
            dataLines.append(value)
            sawAnyField = true
        case "id":
            if !value.contains("\0") { eventID = value }
            sawAnyField = true
        case "retry":
            break
        default:
            break
        }
        return []
    }

    public mutating func finish() -> [SSEEvent] {
        flush()
    }

    private mutating func flush() -> [SSEEvent] {
        guard sawAnyField || !dataLines.isEmpty else { return [] }
        defer {
            eventName = nil
            dataLines.removeAll(keepingCapacity: true)
            eventID = nil
            sawAnyField = false
        }
        guard !dataLines.isEmpty else { return [] }
        return [SSEEvent(event: eventName, data: dataLines.joined(separator: "\n"), id: eventID)]
    }
}

/// Networking seam so providers and STT adapters can be tested against scripted transports.
public protocol HTTPClient: Sendable {
    func send(_ request: URLRequest) async throws -> HTTPResponse
    func openSSE(_ request: URLRequest) async throws -> AsyncThrowingStream<SSEEvent, Error>
}

public final class URLSessionHTTPClient: HTTPClient, @unchecked Sendable {
    public let session: URLSession

    private let sseRouter: SSESessionRouter
    private let sseSessionLock = NSLock()
    private var sseSession: URLSession?

    public init(session: URLSession? = nil) {
        self.sseRouter = SSESessionRouter()
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 300
            configuration.timeoutIntervalForResource = 3600
            configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            configuration.httpMaximumConnectionsPerHost = 8
            self.session = URLSession(configuration: configuration)
        }
    }

    deinit {
        sseSessionLock.lock()
        let active = sseSession
        sseSession = nil
        sseSessionLock.unlock()
        active?.invalidateAndCancel()
    }

    public func send(_ request: URLRequest) async throws -> HTTPResponse {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw HTTPError.invalidResponse }
            var headers: [String: String] = [:]
            for (key, value) in http.allHeaderFields {
                headers[String(describing: key)] = String(describing: value)
            }
            return HTTPResponse(statusCode: http.statusCode, headers: headers, body: data)
        } catch let error as HTTPError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw HTTPError.cancelled
        } catch {
            throw HTTPError.transport(error.localizedDescription)
        }
    }

    /// One long-lived delegate-backed session shared by every SSE stream. Reusing it keeps the connection pool
    /// (HTTP/1.1 keep-alive, HTTP/2 multiplexing) warm across agent steps, instead of paying a fresh TCP + TLS
    /// handshake for every model request.
    private func streamingSession() -> URLSession {
        sseSessionLock.lock()
        defer { sseSessionLock.unlock() }
        if let sseSession { return sseSession }
        let configuration = (session.configuration.copy() as? URLSessionConfiguration) ?? .ephemeral
        configuration.timeoutIntervalForRequest = max(configuration.timeoutIntervalForRequest, 300)
        configuration.timeoutIntervalForResource = max(configuration.timeoutIntervalForResource, 3600)
        let created = URLSession(configuration: configuration, delegate: sseRouter, delegateQueue: nil)
        sseSession = created
        return created
    }

    /// Opens a streaming SSE request and waits for the response headers before returning. Non-2xx responses
    /// are thrown as `HTTPError.status` so callers can retry them.
    public func openSSE(_ request: URLRequest) async throws -> AsyncThrowingStream<SSEEvent, Error> {
        let handle = SSEStreamHandle(request: request, router: sseRouter)
        do {
            try await handle.startAndWaitForHeaders(on: streamingSession())
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        return handle.events
    }
}

/// Routes the shared streaming session's delegate callbacks to the handler owning each data task.
private final class SSESessionRouter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var handles: [Int: SSEStreamHandle] = [:]

    func register(_ handle: SSEStreamHandle, for task: URLSessionTask) {
        lock.lock()
        handles[task.taskIdentifier] = handle
        lock.unlock()
    }

    func unregister(_ taskIdentifier: Int) {
        lock.lock()
        handles.removeValue(forKey: taskIdentifier)
        lock.unlock()
    }

    private func handle(for task: URLSessionTask) -> SSEStreamHandle? {
        lock.lock()
        defer { lock.unlock() }
        return handles[task.taskIdentifier]
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let handle = handle(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        handle.didReceive(response: response, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        handle(for: dataTask)?.didReceive(data: data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let handle = handle(for: task)
        handle?.didComplete(error: error)
        unregister(task.taskIdentifier)
    }
}

/// One SSE request running on the shared streaming session. Works with both Apple Foundation and
/// swift-corelibs-foundation (Linux), which does not provide `URLSession.AsyncBytes`.
private final class SSEStreamHandle: @unchecked Sendable {
    let events: AsyncThrowingStream<SSEEvent, Error>
    private let request: URLRequest
    private let router: SSESessionRouter
    private let continuation: AsyncThrowingStream<SSEEvent, Error>.Continuation

    private let lock = NSLock()
    private var headersContinuation: CheckedContinuation<Void, Error>?
    private var task: URLSessionDataTask?
    private var taskIdentifier: Int = 0
    private var parser = SSEParser()
    private var lineBuffer = Data()
    private var statusCode = 0
    private var errorBody = Data()
    private var completed = false
    private var cancelled = false

    init(request: URLRequest, router: SSESessionRouter) {
        self.request = request
        self.router = router
        var continuationRef: AsyncThrowingStream<SSEEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { continuation in
            continuationRef = continuation
        }
        self.continuation = continuationRef
        continuationRef.onTermination = { @Sendable [weak self] _ in
            self?.cancel()
        }
    }

    func startAndWaitForHeaders(on session: URLSession) async throws {
        let task = session.dataTask(with: request)
        let identifier = task.taskIdentifier
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let cancelledBeforeStart: Bool = lock.withLock {
                if cancelled || completed { return true }
                self.task = task
                self.taskIdentifier = identifier
                headersContinuation = continuation
                return false
            }
            if cancelledBeforeStart {
                task.cancel()
                continuation.resume(throwing: HTTPError.cancelled)
                return
            }
            router.register(self, for: task)
            task.resume()
        }
    }

    func cancel() {
        lock.lock()
        if cancelled || completed {
            lock.unlock()
            return
        }
        cancelled = true
        completed = true
        let task = self.task
        let identifier = self.taskIdentifier
        let headers = headersContinuation
        headersContinuation = nil
        lock.unlock()
        if identifier != 0 {
            router.unregister(identifier)
        }
        task?.cancel()
        headers?.resume(throwing: HTTPError.cancelled)
        continuation.finish()
    }

    private func resumeHeaders(with result: Result<Void, Error>) {
        lock.lock()
        let headers = headersContinuation
        headersContinuation = nil
        lock.unlock()
        guard let headers else { return }
        switch result {
        case .success: headers.resume()
        case .failure(let error): headers.resume(throwing: error)
        }
    }

    private func yield(_ parsed: [SSEEvent]) {
        guard !parsed.isEmpty else { return }
        lock.lock()
        let isCancelled = cancelled
        lock.unlock()
        guard !isCancelled else { return }
        for event in parsed { continuation.yield(event) }
    }

    private func feedLine(_ lineData: Data) {
        let line = String(decoding: lineData, as: UTF8.self)
        yield(parser.feed(line: line))
    }

    func didReceive(response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else {
            resumeHeaders(with: .failure(HTTPError.invalidResponse))
            completionHandler(.cancel)
            return
        }
        lock.lock()
        statusCode = http.statusCode
        let success = (200..<300).contains(http.statusCode)
        lock.unlock()
        if success {
            resumeHeaders(with: .success(()))
        }
        completionHandler(.allow)
    }

    func didReceive(data: Data) {
        lock.lock()
        let status = statusCode
        let isCancelled = cancelled
        if isCancelled {
            lock.unlock()
            return
        }
        if (200..<300).contains(status) {
            lineBuffer.append(data)
            // Extract complete lines while holding the lock; delegate callbacks are serial but cancel is not.
            var lines: [Data] = []
            var consumed = lineBuffer.startIndex
            while let newline = lineBuffer[consumed...].firstIndex(of: 0x0A) {
                lines.append(lineBuffer.subdata(in: consumed..<newline))
                consumed = lineBuffer.index(after: newline)
            }
            if consumed > lineBuffer.startIndex {
                lineBuffer.removeSubrange(lineBuffer.startIndex..<consumed)
            }
            lock.unlock()
            for lineData in lines { feedLine(lineData) }
        } else {
            if errorBody.count < 16_384 {
                errorBody.append(data.prefix(16_384 - errorBody.count))
            }
            lock.unlock()
        }
    }

    func didComplete(error: Error?) {
        lock.lock()
        if completed {
            lock.unlock()
            return
        }
        completed = true
        let status = statusCode
        let success = (200..<300).contains(status)
        let isCancelled = cancelled
        let leftover = lineBuffer
        lineBuffer = Data()
        let body = errorBody
        lock.unlock()

        if isCancelled {
            continuation.finish()
            return
        }
        if let error {
            if let urlError = error as? URLError, urlError.code == .cancelled {
                resumeHeaders(with: .failure(HTTPError.cancelled))
                continuation.finish()
                return
            }
            let wrapped = HTTPError.transport(error.localizedDescription)
            resumeHeaders(with: .failure(wrapped))
            continuation.finish(throwing: wrapped)
            return
        }
        if status == 0 {
            resumeHeaders(with: .failure(HTTPError.invalidResponse))
            continuation.finish(throwing: HTTPError.invalidResponse)
            return
        }
        if !success {
            let failure = HTTPError.status(code: status, body: String(decoding: body, as: UTF8.self))
            resumeHeaders(with: .failure(failure))
            continuation.finish(throwing: failure)
            return
        }
        if !leftover.isEmpty { feedLine(leftover) }
        yield(parser.finish())
        continuation.finish()
    }
}

public enum WebSocketMessage: Equatable, Sendable {
    case text(String)
    case data(Data)
    case closed
}

public protocol WebSocketConnection: AnyObject, Sendable {
    func send(text: String) async throws
    func send(data: Data) async throws
    func receive() async throws -> WebSocketMessage
    func cancel()
}

/// URLSessionWebSocketTask-backed connection used by streaming speech recognizers.
public final class URLSessionWebSocketConnection: WebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    public init(request: URLRequest, session: URLSession = .shared) {
        var mutable = request
        if mutable.timeoutInterval <= 0 { mutable.timeoutInterval = 86_400 }
        self.task = session.webSocketTask(with: mutable)
        self.task.resume()
    }

    public func send(text: String) async throws {
        try await task.send(.string(text))
    }

    public func send(data: Data) async throws {
        try await task.send(.data(data))
    }

    public func receive() async throws -> WebSocketMessage {
        let message: URLSessionWebSocketTask.Message
        do {
            message = try await task.receive()
        } catch let error as URLError where error.code == .cancelled {
            return .closed
        }
        switch message {
        case .string(let text): return .text(text)
        case .data(let data): return .data(data)
        @unknown default: return .closed
        }
    }

    public func cancel() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

public enum WebSocketConnectError: Error, LocalizedError {
    case invalidURL(String)
    case transport(String)
    case closed
    case server(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let value): return "Invalid WebSocket URL: \(value)"
        case .transport(let detail): return "WebSocket error: \(detail)"
        case .closed: return "The speech service closed the connection."
        case .server(let detail): return "Speech service error: \(detail)"
        }
    }
}
