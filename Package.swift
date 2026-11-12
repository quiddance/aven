// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [.library(name: "AvenCore", targets: ["AvenCore"])]
var targets: [Target] = [
    .target(name: "AvenCore"),
    .testTarget(name: "AvenCoreTests", dependencies: ["AvenCore"]),
]

#if os(macOS)
    products += [
        .library(name: "AvenKit", targets: ["AvenKit"]),
        .library(name: "AvenUI", type: .dynamic, targets: ["AvenUI"]),
        .executable(name: "AvenPreview", targets: ["AvenPreview"]),
    ]
    targets += [
        .target(name: "AvenBridge", path: "chromium/bridge", publicHeadersPath: "include"),
        .systemLibrary(name: "CSQLite"),
        .target(name: "AvenKit", dependencies: ["AvenCore", "AvenBridge", "CSQLite"], resources: [.copy("Resources")]),
        .target(name: "AvenUI", dependencies: ["AvenCore", "AvenKit", "AvenBridge"]),
        .executableTarget(name: "AvenPreview", dependencies: ["AvenUI"]),
        .testTarget(name: "AvenKitTests", dependencies: ["AvenKit"]),
        .testTarget(name: "AvenUITests", dependencies: ["AvenUI"]),
    ]
#endif

let package = Package(
    name: "Aven",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
