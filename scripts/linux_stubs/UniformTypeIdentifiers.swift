@_exported import Foundation
public struct UTType: Equatable, Hashable, Sendable {
    public let identifier: String
    public init(_ identifier: String) { self.identifier = identifier }
    public static let jpeg = UTType("public.jpeg")
    public static let png = UTType("public.png")
    public static let image = UTType("public.image")
    public static let data = UTType("public.data")
}
