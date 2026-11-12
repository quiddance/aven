// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Aven",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AvenKit", targets: ["AvenKit"]),
        .library(name: "AvenUI", type: .dynamic, targets: ["AvenUI"]),
        .executable(name: "AvenPreview", targets: ["AvenPreview"]),
    ],
    targets: [
        .target(name: "AvenBridge", path: "chromium/bridge", publicHeadersPath: "include"),
        .systemLibrary(name: "CSQLite"),
        .target(name: "AvenKit", dependencies: ["AvenBridge", "CSQLite"], resources: [.copy("Resources")]),
        .target(name: "AvenUI", dependencies: ["AvenKit", "AvenBridge"]),
        .executableTarget(name: "AvenPreview", dependencies: ["AvenUI"]),
        .testTarget(name: "AvenKitTests", dependencies: ["AvenKit"]),
        .testTarget(name: "AvenUITests", dependencies: ["AvenUI"]),
    ],
    swiftLanguageModes: [.v5]
)
