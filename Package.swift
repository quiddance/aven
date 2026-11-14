// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [.library(name: "AvenCore", targets: ["AvenCore"])]
var targets: [Target] = [
    .target(name: "AvenCore"),
    .testTarget(name: "AvenCoreTests", dependencies: ["AvenCore"]),
]

#if os(macOS)
    products += [
        .library(name: "AvenBrowser", targets: ["AvenBrowser"]),
        .library(name: "AvenWebKit", targets: ["AvenWebKit"]),
        .library(name: "AvenKit", targets: ["AvenKit"]),
        .library(name: "AvenUI", type: .dynamic, targets: ["AvenUI"]),
        .executable(name: "AvenPreview", targets: ["AvenPreview"]),
    ]
    targets += [
        .target(name: "AvenWebKit", dependencies: ["AvenCore"]),
        .target(
            name: "AvenBrowser",
            dependencies: ["AvenCore", .target(name: "AvenWebKit", condition: .when(platforms: [.iOS]))]),
        .testTarget(name: "AvenWebKitTests", dependencies: ["AvenWebKit", "AvenCore"]),
        .target(name: "AvenBridge", path: "chromium/bridge", publicHeadersPath: "include"),
        .systemLibrary(name: "CSQLite"),
        .target(name: "AvenKit", dependencies: ["AvenCore", "AvenBridge", "CSQLite"], resources: [.copy("Resources")]),
        .target(name: "AvenUI", dependencies: ["AvenCore", "AvenKit", "AvenBridge", "AvenBrowser"]),
        .executableTarget(name: "AvenPreview", dependencies: ["AvenUI"]),
        .testTarget(name: "AvenKitTests", dependencies: ["AvenKit"]),
        .testTarget(name: "AvenUITests", dependencies: ["AvenUI"]),
    ]
#endif

let package = Package(
    name: "Aven",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
