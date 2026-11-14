// swift-tools-version: 6.0
import PackageDescription
import Foundation

var products: [Product] = [.library(name: "AvenCore", targets: ["AvenCore"])]
var targets: [Target] = [
    .target(name: "AvenCore", path: "core/Sources/AvenCore"),
    .testTarget(name: "AvenCoreTests", dependencies: ["AvenCore"], path: "core/Tests/AvenCoreTests"),
]

let downloadsEnabled = ProcessInfo.processInfo.environment["AVEN_ENABLE_DOWNLOAD_REPOSITORY"] == "1"
if downloadsEnabled {
    targets += [
        .systemLibrary(name: "AvenSystemSQLite", path: "core/Sources/AvenSystemSQLite"),
        .target(
            name: "AvenDownloadRepository", dependencies: ["AvenCore", "AvenSystemSQLite"],
            path: "core/Sources/AvenDownloadRepository",
            linkerSettings: [
                .linkedLibrary("winsqlite3", .when(platforms: [.windows])),
                .linkedLibrary("sqlite3", .when(platforms: [.linux, .macOS])),
            ]),
        .testTarget(
            name: "AvenDownloadRepositoryTests", dependencies: ["AvenCore", "AvenDownloadRepository"],
            path: "core/Tests/AvenDownloadRepositoryTests"),
    ]
}

#if compiler(>=6.3)
    products.append(.library(name: "AvenCoreDesktopBridge", type: .dynamic, targets: ["AvenCoreDesktopBridge"]))
    targets.append(
        .target(
            name: "AvenCoreDesktopBridge", dependencies: ["AvenCore"],
            path: "core/Sources/AvenCoreDesktopBridge"))
    if downloadsEnabled {
        products.append(
            .library(
                name: "AvenDownloadRepositoryBridge", type: .dynamic, targets: ["AvenDownloadRepositoryBridge"]))
        targets += [
            .systemLibrary(name: "AvenDownloadRepositoryABI", path: "core/Sources/AvenDownloadRepositoryABI"),
            .target(
                name: "AvenDownloadRepositoryBridge",
                dependencies: ["AvenCore", "AvenDownloadRepository", "AvenDownloadRepositoryABI"],
                path: "core/Sources/AvenDownloadRepositoryBridge"),
        ]
    }
#endif

#if os(macOS)
    let macOS = "platforms/macos"
    products += [
        .library(name: "AvenKit", targets: ["AvenKit"]),
        .library(name: "AvenUI", type: .dynamic, targets: ["AvenUI"]),
        .executable(name: "AvenPreview", targets: ["AvenPreview"]),
    ]
    targets += [
        .target(name: "AvenBridge", path: "\(macOS)/chromium/bridge", publicHeadersPath: "include"),
        .systemLibrary(name: "CSQLite", path: "\(macOS)/Sources/CSQLite"),
        .target(
            name: "AvenKit", dependencies: ["AvenCore", "AvenBridge", "CSQLite"], path: "\(macOS)/Sources/AvenKit",
            resources: [.copy("Resources")]),
        .target(name: "AvenUI", dependencies: ["AvenCore", "AvenKit", "AvenBridge"], path: "\(macOS)/Sources/AvenUI"),
        .executableTarget(name: "AvenPreview", dependencies: ["AvenUI"], path: "\(macOS)/Sources/AvenPreview"),
        .testTarget(name: "AvenKitTests", dependencies: ["AvenKit"], path: "\(macOS)/Tests/AvenKitTests"),
        .testTarget(name: "AvenUITests", dependencies: ["AvenUI"], path: "\(macOS)/Tests/AvenUITests"),
    ]
#endif

let package = Package(
    name: "Aven",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)
