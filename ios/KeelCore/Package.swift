// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeelCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [.library(name: "KeelCore", targets: ["KeelCore"])],
    targets: [
        .target(name: "KeelCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "KeelCoreTests", dependencies: ["KeelCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
