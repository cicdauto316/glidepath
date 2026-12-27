// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [
    .library(name: "GlidepathCore", targets: ["GlidepathCore"]),
]

var targets: [Target] = [
    .target(
        name: "GlidepathCore",
        path: "Sources/GlidepathCore",
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
    .testTarget(
        name: "GlidepathCoreTests",
        dependencies: ["GlidepathCore"],
        path: "Tests/GlidepathCoreTests",
        swiftSettings: [.swiftLanguageMode(.v5)]
    ),
]

#if os(macOS)
products.append(.executable(name: "Glidepath", targets: ["Glidepath"]))
targets.append(
    .executableTarget(
        name: "Glidepath",
        dependencies: ["GlidepathCore"],
        path: "Sources/Glidepath",
        swiftSettings: [.swiftLanguageMode(.v5)]
    )
)
#endif

let package = Package(
    name: "Glidepath",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets
)
