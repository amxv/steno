// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "steno",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "StenoCore", targets: ["StenoCore"]),
        .executable(name: "steno", targets: ["Steno"])
    ],
    targets: [
        .target(name: "StenoCore"),
        .executableTarget(name: "Steno", dependencies: ["StenoCore"],
                          swiftSettings: [.defaultIsolation(MainActor.self)]),
        .testTarget(name: "StenoCoreTests", dependencies: ["StenoCore"])
    ],
    swiftLanguageModes: [.v6]
)
