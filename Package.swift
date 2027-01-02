// swift-tools-version: 6.0
import PackageDescription
import Foundation
#if os(macOS)
    import CryptoKit
#endif

var packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/quiddance/lorica", revision: "71de132b7e341b83863f408aa8bfa204ae17d4da")
]

var products: [Product] = [.library(name: "AvenCore", targets: ["AvenCore"])]
var targets: [Target] = [
    .target(
        name: "AvenCore", dependencies: [.product(name: "LoricaPreferences", package: "lorica")],
        path: "core/Sources/AvenCore"),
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
            name: "AvenDownloadRepositoryTests",
            dependencies: ["AvenCore", "AvenDownloadRepository", "AvenSystemSQLite"],
            path: "core/Tests/AvenDownloadRepositoryTests"),
    ]
}

#if compiler(>=6.3)
    products.append(.library(name: "AvenCoreDesktopBridge", type: .dynamic, targets: ["AvenCoreDesktopBridge"]))
    targets.append(
        .target(
            name: "AvenCoreDesktopBridge", dependencies: ["AvenCore"],
            path: "core/Sources/AvenCoreDesktopBridge"))
    targets.append(
        .testTarget(
            name: "AvenCoreDesktopBridgeTests", dependencies: ["AvenCoreDesktopBridge", "AvenCore"],
            path: "core/Tests/AvenCoreDesktopBridgeTests"))
    if downloadsEnabled {
        if let test = targets.first(where: { $0.name == "AvenDownloadRepositoryTests" }) {
            test.dependencies.append("AvenDownloadRepositoryBridge")
        }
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
    let mobile = "platforms/ios"
    products += [
        .library(name: "AvenBrowser", targets: ["AvenBrowser"]),
        .library(name: "AvenWebKit", targets: ["AvenWebKit"]),
    ]
    targets += [
        .target(name: "AvenWebKit", dependencies: ["AvenCore"], path: "\(mobile)/Sources/AvenWebKit"),
        .target(
            name: "AvenBrowser",
            dependencies: ["AvenCore", .target(name: "AvenWebKit", condition: .when(platforms: [.iOS]))],
            path: "\(mobile)/Sources/AvenBrowser"),
        .testTarget(
            name: "AvenWebKitTests", dependencies: ["AvenWebKit", "AvenCore"],
            path: "\(mobile)/Tests/AvenWebKitTests"),
        .testTarget(
            name: "AvenBrowserTests", dependencies: ["AvenBrowser", "AvenCore"],
            path: "\(mobile)/Tests/AvenBrowserTests"),
    ]
    let macOS = "platforms/macos"
    targets.append(.systemLibrary(name: "AvenPairingInput", path: "core/Sources/AvenPairingInput"))
    targets.append(.systemLibrary(name: "AvenMediaScan", path: "core/Sources/AvenMediaScan"))
    var uiDependencies: [Target.Dependency] = ["AvenCore", "AvenKit", "AvenBridge", "AvenPairingInput"]
    var uiLinker: [LinkerSetting] = []
    var canvasLinker: [LinkerSetting] = []
    var uiFlags: [SwiftSetting] = []
    var loricaFlags: [SwiftSetting] = []
    var moduleFlags: [SwiftSetting] = []
    if let bundle = ProcessInfo.processInfo.environment["AVEN_MODULES_PATH"] {
        precondition(bundle.hasPrefix("/"), "AVEN_MODULES_PATH must point to an absolute Eidos build directory")
        for file in ["libEidosHost.a", "EidosHost.swiftmodule", "eidos_ui.h", "module.modulemap"] {
            precondition(FileManager.default.fileExists(atPath: "\(bundle)/\(file)"), "Missing module input: \(file)")
        }
        targets.append(.systemLibrary(name: "AvenModuleABI", path: "core/Sources/AvenModuleABI"))
        uiDependencies.append("AvenModuleABI")
        moduleFlags = [.define("AVEN_MODULES"), .unsafeFlags(["-I\(bundle)"])]
        if ProcessInfo.processInfo.environment["AVEN_TEST_EXAMPLE_MODULES"] == "1" {
            moduleFlags.append(.define("AVEN_EXAMPLE_MODULES"))
        }
        uiFlags += moduleFlags
        uiLinker.append(.unsafeFlags(["-L\(bundle)", "-lEidosHost"]))
    }
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    let sdk = ProcessInfo.processInfo.environment["AVEN_FOLIO_SDK"].map { URL(fileURLWithPath: $0) }
    let dependencies = sdk ?? root.deletingLastPathComponent()
    let siblingCanvas = dependencies.appendingPathComponent("aven-canvas")
    let hasCanvas = FileManager.default.fileExists(
        atPath: siblingCanvas.appendingPathComponent("render/src/folio.rs").path)
    let canvasPath = ProcessInfo.processInfo.environment["AVEN_CANVAS_PATH"] ?? (hasCanvas ? siblingCanvas.path : nil)
    if sdk != nil {
        precondition(
            hasCanvas && canvasPath == siblingCanvas.path && moduleFlags.isEmpty
                && ProcessInfo.processInfo.environment["AVEN_TESSERA_PATH"] == nil,
            "Use tools/folio_build.py to build the local-only Folio editor")
    }
    // All built-in surfaces share one Eidos runtime. External module bundles own theirs.
    let host = (sdk ?? root.appendingPathComponent(".local")).appendingPathComponent("folio-eidos/host").path
    let eidosManifest = dependencies.appendingPathComponent("eidos/crates/eidos/Cargo.toml")
    let eidosAvailable =
        moduleFlags.isEmpty
        && FileManager.default.fileExists(atPath: eidosManifest.path)
        && FileManager.default.fileExists(atPath: "\(host)/libEidosHost.a")
    if eidosAvailable {
        uiFlags.append(.unsafeFlags(["-I" + host]))
        uiLinker.append(.unsafeFlags(["-Xlinker", "\(host)/libEidosHost.a"]))
        if let digest = ProcessInfo.processInfo.environment["AVEN_EIDOS_ARCHIVE_DIGEST"] {
            uiFlags.append(.define("AVEN_EIDOS_ARCHIVE_" + digest))
        }
        if FileManager.default.fileExists(atPath: "\(host)/lorica-v1") {
            targets.append(.systemLibrary(name: "CAvenLorica", path: "\(macOS)/Sources/CAvenLorica"))
            uiDependencies.append("CAvenLorica")
            loricaFlags = [.define("AVEN_LORICA")]
            uiFlags += loricaFlags
        }
    }
    if let canvas = canvasPath {
        precondition(canvas.hasPrefix("/"), "Use an absolute canvas path")
        targets.append(.systemLibrary(name: "CAvenFolio", path: "\(macOS)/Sources/CAvenFolio"))
        uiDependencies.append("CAvenFolio")
        let canvasHost = URL(fileURLWithPath: canvas).deletingLastPathComponent()
            .appendingPathComponent("eidos/crates/eidos-canvas/apple")
        packageDependencies.append(.package(name: "EidosCanvas", path: canvasHost.path))
        uiDependencies.append(.product(name: "EidosCanvas", package: "EidosCanvas"))
        uiFlags.append(.define("AVEN_FOLIO"))
        if eidosAvailable {
            uiFlags.append(.define("AVEN_FOLIO_EIDOS"))
        } else if sdk != nil {
            fatalError("Missing the pinned Eidos host. Run tools/folio_build.py.")
        }
        let fileSupport = FileManager.default.fileExists(atPath: "\(canvas)/render/src/export/mod.rs")
        if fileSupport {
            uiFlags.append(.define("AVEN_FOLIO_FILES"))
            if let digest = ProcessInfo.processInfo.environment["AVEN_FOLIO_ARCHIVE_DIGEST"] {
                uiFlags.append(.define("AVEN_FOLIO_ARCHIVE_" + digest))
            }
        }
        let archive = fileSupport ? "libaven_folio.a" : "libcanvas_render_native.a"
        canvasLinker = [
            .unsafeFlags(["-Xlinker", "\(canvas)/target/release/\(archive)"]),
            .linkedFramework("Metal"), .linkedFramework("QuartzCore"), .linkedFramework("CoreText"),
        ]
    }
    let environment = ProcessInfo.processInfo.environment
    let distribution = environment["AVEN_FOLIO_DISTRIBUTION"] == "1"
    let preview = environment["AVEN_FOLIO_SHARING"] == "1"
    let folioSharing = preview || distribution
    var sharingFlags: [SwiftSetting] = []
    var kitDependencies: [Target.Dependency] = []
    if folioSharing {
        guard let adapter = environment["AVEN_FOLIO_OWNER_PATH"], adapter.hasPrefix("/") else {
            fatalError("Provide the absolute path to the Aven Folio owner adapter")
        }
        precondition(canvasPath != nil && environment["AVEN_TESSERA_PATH"] != nil && moduleFlags.isEmpty)
        packageDependencies.append(.package(name: "AvenFolioOwner", path: adapter))
        let ownerKit = Target.Dependency.product(name: "CAvenFolioOwner", package: "AvenFolioOwner")
        uiDependencies.append(ownerKit)
        kitDependencies.append(ownerKit)
        let variant = distribution ? "distribution" : "preview"
        let archive = "\(adapter)/target/\(variant)/release/libaven_folio_owner.a"
        let symbol: String
        if distribution {
            let incompatible = [
                "AVEN_MODULES_PATH", "AVEN_PAIRING_PREVIEW", "AVEN_SYNC_PREVIEW", "AVEN_FOLIO_SHARING",
                "TESSERA_DEV_CA", "TESSERA_DEV_PORT", "TESSERA_DEV_PAIR_LAB",
            ]
            precondition(
                incompatible.allSatisfy { environment[$0] == nil },
                "Folio distribution cannot include service bundles or preview configuration")
            sharingFlags = [.define("AVEN_FOLIO_SHARING"), .define("AVEN_FOLIO_DISTRIBUTION")]
            guard let origin = environment["TESSERA_PROVIDER"], environment["AVEN_FOLIO_VIEWER_ORIGIN"] == nil
            else { fatalError("Specify TESSERA_PROVIDER alone for Folio distribution") }
            let contract = Data(origin.utf8)
            let marker = SHA256.hash(data: contract).map { String(format: "%02x", $0) }.joined()
            symbol = "_aven_folio_config_" + marker
        } else {
            sharingFlags = [
                .define("AVEN_FOLIO_SHARING", .when(configuration: .debug)), .define("AVEN_FOLIO_OWNER_PREVIEW"),
            ]
            symbol = "_aven_folio_preview_v1"
        }
        let bytes = try Data(contentsOf: URL(fileURLWithPath: archive), options: .mappedIfSafe)
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        sharingFlags.append(.define("AVEN_FOLIO_OWNER_" + digest))
        canvasLinker.append(.unsafeFlags(["-Xlinker", "-u", "-Xlinker", symbol, "-Xlinker", archive]))
        uiFlags += sharingFlags
    }
    let hostFlags = uiFlags
    if let sdk = ProcessInfo.processInfo.environment["AVEN_TESSERA_PATH"] {
        precondition(
            folioSharing || ProcessInfo.processInfo.environment["AVEN_MODULES_PATH"] != nil,
            "Build identity with tools/build_modules.py --bundle modules/identity or an external Eidos bundle")
        precondition(sdk.hasPrefix("/"), "Use an absolute Tessera checkout path")
        packageDependencies.append(.package(name: "Tessera", path: sdk))
        uiDependencies.append(.product(name: "CTessera", package: "Tessera"))
        if !folioSharing {
            uiLinker.append(.unsafeFlags(["-L", "\(sdk)/target/release", "-ltessera"]))
            uiFlags.append(.define("AVEN_TESSERA"))
        }
    }
    packageDependencies.append(.package(path: dependencies.appendingPathComponent("custos").path))
    products += [
        .library(name: "AvenKit", targets: ["AvenKit"]),
        .library(name: "AvenUI", type: .dynamic, targets: ["AvenUI"]),
        .executable(name: "AvenPreview", targets: ["AvenPreview"]),
        .executable(name: "CustosGuardian", targets: ["CustosGuardian"]),
    ]
    targets += [
        .target(name: "AvenBridge", path: "\(macOS)/chromium/bridge", publicHeadersPath: "include"),
        .systemLibrary(name: "CSQLite", path: "\(macOS)/Sources/CSQLite"),
        .target(
            name: "AvenKit",
            dependencies: [
                "AvenCore", "AvenWebKit", "AvenBridge", "AvenMediaScan", "CSQLite",
                .product(name: "CustosMac", package: "custos"),
            ] + kitDependencies + (canvasPath == nil ? [] : ["CAvenFolio"]), path: "\(macOS)/Sources/AvenKit",
            resources: [.copy("Resources")], swiftSettings: sharingFlags + loricaFlags, linkerSettings: canvasLinker),
        .target(
            name: "AvenUI", dependencies: uiDependencies, path: "\(macOS)/Sources/AvenUI",
            swiftSettings: uiFlags, linkerSettings: uiLinker),
        .executableTarget(
            name: "AvenPreview", dependencies: ["AvenUI"], path: "\(macOS)/Sources/AvenPreview",
            swiftSettings: hostFlags),
        .executableTarget(
            name: "CustosGuardian", dependencies: [.product(name: "CustosMac", package: "custos")],
            path: "\(macOS)/Sources/CustosGuardian"),
        .testTarget(
            name: "AvenKitTests", dependencies: ["AvenKit"], path: "\(macOS)/Tests/AvenKitTests",
            swiftSettings: sharingFlags),
        .testTarget(
            name: "AvenUITests", dependencies: ["AvenUI"], path: "\(macOS)/Tests/AvenUITests",
            swiftSettings: hostFlags),
    ]
#endif

let package = Package(
    name: "Aven",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    dependencies: packageDependencies,
    targets: targets,
    swiftLanguageModes: [.v5]
)
