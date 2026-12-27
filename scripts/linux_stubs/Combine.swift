// Minimal Linux stand-in for the Combine surface used by Glidepath's controller/view-model types.
// Verification only (scripts/check_linux.sh); never shipped. Type-level behaviour is simplified.
@_exported import Foundation

public protocol Cancellable {
    func cancel()
}

public final class AnyCancellable: Cancellable, Hashable {
    private let cancelBody: () -> Void
    public init(_ cancel: @escaping () -> Void) { self.cancelBody = cancel }
    public init() { self.cancelBody = {} }
    public func cancel() { cancelBody() }
    public static func == (lhs: AnyCancellable, rhs: AnyCancellable) -> Bool { lhs === rhs }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

public extension Cancellable {
    func store(in set: inout Set<AnyCancellable>) {
        set.insert(AnyCancellable { self.cancel() })
    }
}

public protocol Publisher {
    associatedtype Output
    associatedtype Failure: Error
    func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable
}

public extension Publisher {
    func sink(receiveValue: @escaping (Output) -> Void) -> AnyCancellable { _sink(receiveValue) }
    func sink(receiveCompletion: @escaping (Subscribers.Completion<Failure>) -> Void, receiveValue: @escaping (Output) -> Void) -> AnyCancellable { _sink(receiveValue) }
    func removeDuplicates() -> Publishers.RemoveDuplicates<Self> where Output: Equatable { Publishers.RemoveDuplicates(upstream: self) }
    func dropFirst() -> Publishers.DropFirst<Self> { Publishers.DropFirst(upstream: self) }
    func dropFirst(_ count: Int) -> Publishers.DropFirst<Self> { Publishers.DropFirst(upstream: self) }
    func filter(_ isIncluded: @escaping (Output) -> Bool) -> Publishers.Filter<Self> { Publishers.Filter(upstream: self, isIncluded: isIncluded) }
    func eraseToAnyPublisher() -> AnyPublisher<Output, Failure> { AnyPublisher() }
}

public enum Subscribers {
    public enum Completion<Failure: Error> {
        case finished
        case failure(Failure)
    }
}

public struct AnyPublisher<Output, Failure: Error>: Publisher {
    public init() {}
    public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { AnyCancellable() }
}

public enum Publishers {
    public struct RemoveDuplicates<Upstream: Publisher>: Publisher where Upstream.Output: Equatable {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        let upstream: Upstream
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { upstream._sink(receiveValue) }
    }

    public struct DropFirst<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        let upstream: Upstream
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { upstream._sink(receiveValue) }
    }

    public struct Filter<Upstream: Publisher>: Publisher {
        public typealias Output = Upstream.Output
        public typealias Failure = Upstream.Failure
        let upstream: Upstream
        let isIncluded: (Output) -> Bool
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { upstream._sink(receiveValue) }
    }

    public struct NotificationCenterPublisher: Publisher {
        public typealias Output = Notification
        public typealias Failure = Never
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { AnyCancellable() }
    }

    public struct TimerPublisher: Publisher {
        public typealias Output = Date
        public typealias Failure = Never
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { AnyCancellable() }
        public func autoconnect() -> TimerPublisher { self }
    }
}

public extension NotificationCenter {
    func publisher(for name: Notification.Name, object: AnyObject? = nil) -> Publishers.NotificationCenterPublisher {
        Publishers.NotificationCenterPublisher()
    }
}

public extension Timer {
    static func publish(every interval: TimeInterval, tolerance: TimeInterval? = nil, on runLoop: RunLoop, in mode: RunLoop.Mode, options: Int? = nil) -> Publishers.TimerPublisher {
        Publishers.TimerPublisher()
    }
}

public protocol ObservableObject: AnyObject {}

@propertyWrapper
public struct Published<Value> {
    public var wrappedValue: Value

    public init(wrappedValue: Value) { self.wrappedValue = wrappedValue }
    public init(initialValue: Value) { self.wrappedValue = initialValue }

    public var projectedValue: Published<Value>.Publisher { Publisher() }

    public struct Publisher: Combine.Publisher {
        public typealias Output = Value
        public typealias Failure = Never
        public func _sink(_ receiveValue: @escaping (Output) -> Void) -> AnyCancellable { AnyCancellable() }
    }
}
