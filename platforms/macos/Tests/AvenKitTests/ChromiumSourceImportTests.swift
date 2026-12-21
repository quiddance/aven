import AvenCore
import Foundation
import XCTest

@testable import AvenKit

final class ChromiumSourceImportTests: XCTestCase {
    private let storeID = String(repeating: "a", count: 32)
    private let vendorID = String(repeating: "b", count: 32)

    private func scratch() throws -> URL {
        let base =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let root = base.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func profile(_ directory: URL, label: String) throws {
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("Network"), withIntermediateDirectories: true)
        let bookmarks: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "type": "folder", "name": "Saved",
                    "children": [
                        ["type": "url", "name": label, "url": "https://example.test/"]
                    ],
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: bookmarks).write(to: directory.appendingPathComponent("Bookmarks"))
        for name in ["History", "Login Data", "Login Data For Account", "Network/Cookies", "Favicons"] {
            try Data("owned fixture: preview must not read credential values".utf8).write(
                to: directory.appendingPathComponent(name))
        }
        let preferences: [String: Any] = [
            "extensions": [
                "settings": [
                    storeID: [
                        "location": 1, "from_webstore": true,
                        "manifest": [
                            "name": "Store extension", "update_url": "https://clients2.google.com/service/update2/crx",
                        ],
                    ],
                    vendorID: [
                        "location": 1, "from_webstore": true,
                        "manifest": [
                            "name": "Vendor extension", "update_url": "https://extensions.example.test/update",
                        ],
                    ],
                ]
            ]
        ]
        try JSONSerialization.data(withJSONObject: preferences).write(
            to: directory.appendingPathComponent("Secure Preferences"))
    }

    @MainActor
    func testChromiumBrandsDiscoverAllCategoriesAndImportIntoSeparateProfiles() async throws {
        for (kind, path, service) in [
            (LocalBrowserImport.Source.chrome, "Google/Chrome", "Chrome Safe Storage"),
            (.opera, "com.operasoftware.Opera", "Opera Safe Storage"),
            (.vivaldi, "Vivaldi", "Vivaldi Safe Storage"),
            (.brave, "BraveSoftware/Brave-Browser", "Brave Safe Storage"),
        ] {
            let root = try scratch()
            defer { try? FileManager.default.removeItem(at: root) }
            let sourceRoot = root.appendingPathComponent("Application Support/\(path)")
            try profile(sourceRoot.appendingPathComponent("Default"), label: "First")
            try profile(sourceRoot.appendingPathComponent("Profile 2"), label: "Second")
            try profile(sourceRoot.appendingPathComponent("Guest Profile"), label: "Guest")
            let file = sourceRoot.appendingPathComponent("Default/Login Data"), before = try Data(contentsOf: file)
            let plan = LocalBrowserImport(source: kind, library: root, includeProfileData: true)
            XCTAssertEqual(plan.categories, [.bookmarks, .history, .passwords, .cookies, .extensions], kind.rawValue)
            XCTAssertEqual(plan.defaultCategories, [.bookmarks, .history])
            XCTAssertEqual(plan.credentialKeychainService, service)
            let chromium = try XCTUnwrap(plan.chrome)
            XCTAssertEqual(chromium.profiles.map(\.id), ["Default", "Profile 2"])
            XCTAssertTrue(chromium.profiles.allSatisfy { $0.favicons != nil })
            XCTAssertEqual(chromium.profiles.first?.files[.passwords]?.count, 2)
            let preview = plan.preview()
            XCTAssertEqual(preview.bookmarks?.pins, 2)
            XCTAssertEqual(preview.profiles[.passwords]?.count, 2)
            XCTAssertEqual(preview.extensions.filter { $0.unavailableReason == nil }.count, 2)
            XCTAssertEqual(preview.extensions.filter { $0.unavailableReason != nil }.count, 2)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(
                LocalBrowserImport(source: kind, library: root, includeProfileData: false).categories, [.bookmarks])
            let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
            defer { store.shutdown() }
            store.updateProfilePreferences(store.space.profileID) { $0.searchEngine = .google }
            store.updatePreferences { $0.contentBlocking.blockAds = false }
            let preferences = store.preferences
            let original = store.workspace
            let report = await store.importArc(chromium, categories: [.bookmarks])
            XCTAssertFalse(report.hasFailures)
            XCTAssertEqual(report.source, kind.rawValue)
            XCTAssertEqual(report.profilesCreated, 2)
            XCTAssertEqual(store.preferences, preferences)
            XCTAssertEqual(store.profilePreferences(store.space.profileID).searchEngine, .google)
            XCTAssertEqual(Array(store.workspace.spaces.prefix(original.spaces.count)), original.spaces)
            let added = Array(store.workspace.spaces.dropFirst(original.spaces.count))
            XCTAssertEqual(Set(added.map(\.profileID)).count, 2)
            XCTAssertEqual(added.flatMap(\.tabs).map(\.title), ["First", "Second"])
            XCTAssertTrue(store.pages.isEmpty)
        }
    }

    @MainActor
    func testBraveUsesDiskSpellingForIntermediateAndBrowserDirectories() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Application Support")
        let directory = support.appendingPathComponent("bravesoftware/brave-browser/Default")
        try profile(directory, label: "From Brave")
        let plan = LocalBrowserImport(source: .brave, library: root, includeProfileData: true)
        guard FileManager.default.fileExists(atPath: support.appendingPathComponent("BraveSoftware/Brave-Browser").path)
        else {
            // Case-sensitive volumes must not pick up an unrelated lower-case directory.
            XCTAssertTrue(plan.categories.isEmpty)
            return
        }
        XCTAssertEqual(plan.defaultCategories, [.bookmarks, .history])
        XCTAssertEqual(plan.preview().bookmarks?.pins, 1)
        XCTAssertEqual(
            plan.chrome?.profiles.first?.files[.history]?.first?.path, directory.appendingPathComponent("History").path)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let result = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
        XCTAssertFalse(result.hasFailures)
        XCTAssertEqual(result.profilesCreated, 1)
        XCTAssertEqual(store.workspace.spaces.last?.tabs.first?.title, "From Brave")
    }

    func testBraveDoesNotFollowLinksInEitherBrowserDirectory() throws {
        for component in ["BraveSoftware", "BraveSoftware/Brave-Browser"] {
            let root = try scratch()
            defer { try? FileManager.default.removeItem(at: root) }
            let link = root.appendingPathComponent("Application Support/\(component)")
            let outside = root.appendingPathComponent("outside")
            let relative = component == "BraveSoftware" ? "Brave-Browser/Default" : "Default"
            try profile(outside.appendingPathComponent(relative), label: "Outside")
            try FileManager.default.createDirectory(
                at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
            let plan = LocalBrowserImport(source: .brave, library: root, includeProfileData: true)
            XCTAssertTrue(plan.categories.isEmpty)
            XCTAssertEqual(plan.chrome?.profiles.count, 0)
        }
    }

    @MainActor
    func testOperaPreviewAndApplyIncludeOnlyOrdinaryBookmarkRoots() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let support = root.appendingPathComponent("Application Support")
        func folder(_ name: String, _ paths: [String]) -> [String: Any] {
            [
                "name": name, "type": "folder",
                "children": paths.map {
                    ["name": $0, "type": "url", "url": "https://example.test/\($0)"]
                },
            ]
        }
        let custom = [
            "userRoot": folder("My Bookmarks", ["one", "two"]),
            "unsorted": folder("Unsorted", ["three"]),
            "trash": folder("Trash", ["deleted"]),
            "pinboard": folder("Board", ["board"]),
            "speedDial": folder("Speed Dial", ["dial"]),
        ]
        let roots: [String: Any] = ["bookmark_bar": folder("Bar", ["one"]), "custom_root": custom]
        let data = try JSONSerialization.data(withJSONObject: ["roots": roots])
        for path in ["com.operasoftware.Opera/Default", "BraveSoftware/Brave-Browser/Default"] {
            let directory = support.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent("Bookmarks"))
        }
        let brave = LocalBrowserImport(source: .brave, library: root, includeProfileData: true)
        XCTAssertEqual(brave.preview().bookmarks?.pins, 1)
        let plan = LocalBrowserImport(source: .opera, library: root, includeProfileData: true)
        XCTAssertEqual(plan.preview().bookmarks?.pins, 3)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let result = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
        XCTAssertFalse(result.hasFailures)
        let space = try XCTUnwrap(store.workspace.spaces.last)
        XCTAssertEqual(space.tabs.map(\.title), ["one", "two", "three"])
        XCTAssertEqual(space.folders.map(\.name), ["Bar", "My Bookmarks", "Unsorted"])
        XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testOperaEmptyFoldersReportZeroButMalformedBookmarksStillFail() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Application Support/com.operasoftware.Opera")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("Bookmarks")
        let empty =
            #"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[]},"custom_root":{"userRoot":{"type":"folder","name":"Saved","children":[]}}}}"#
        try Data(empty.utf8).write(to: file)
        let plan = LocalBrowserImport(source: .opera, library: root, includeProfileData: true)
        XCTAssertEqual(plan.preview().bookmarks?.pins, 0)
        XCTAssertTrue(plan.preview().issues.isEmpty)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let opera = try XCTUnwrap(plan.chrome)
        let result = await store.importArc(opera, categories: [.bookmarks])
        XCTAssertFalse(result.hasFailures)
        XCTAssertFalse(result.hasImportedData)
        for invalid in [#"{"roots":{}}"#, #"{"roots":{"custom_root":{"userRoot":{"type":"folder","name":"Bad"}}}}"#] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertNil(plan.preview().bookmarks)
            let failed = await store.importArc(opera, categories: [.bookmarks])
            XCTAssertTrue(failed.hasFailures)
        }
    }

    func testOperaRootAndDefaultProfilesAreDiscoveredWithoutMerging() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Application Support/com.operasoftware.Opera")
        try profile(source, label: "Root profile")
        var plan = LocalBrowserImport(source: .opera, library: root, includeProfileData: true)
        XCTAssertEqual(plan.chrome?.profiles.map(\.id), ["Opera"])
        XCTAssertEqual(plan.preview().bookmarks?.pins, 1)
        try profile(source.appendingPathComponent("Default"), label: "Default profile")
        try profile(source.appendingPathComponent("Profile 2"), label: "Second profile")
        plan = LocalBrowserImport(source: .opera, library: root, includeProfileData: true)
        XCTAssertEqual(plan.chrome?.profiles.map(\.id), ["Default", "Opera", "Profile 2"])
        XCTAssertEqual(plan.preview().bookmarks?.pins, 3)
        let main = try XCTUnwrap(plan.chrome?.profiles.first { $0.id == "Opera" })
        XCTAssertEqual(main.files[.bookmarks]?.first?.deletingLastPathComponent().path, source.path)
        XCTAssertEqual(main.name, "Opera — Main profile")
    }

    func testLinkedVendorProfilesNeverExposeTheirFiles() throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside")
        try profile(outside, label: "Not an allowed profile")
        for (kind, path) in [
            (LocalBrowserImport.Source.opera, "com.operasoftware.Opera"),
            (.vivaldi, "Vivaldi"), (.brave, "BraveSoftware/Brave-Browser"),
        ] {
            let source = root.appendingPathComponent("Application Support/\(path)")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(
                at: source.appendingPathComponent("Default"), withDestinationURL: outside)
            let plan = LocalBrowserImport(source: kind, library: root, includeProfileData: true)
            XCTAssertTrue(plan.categories.isEmpty)
            XCTAssertTrue(
                plan.chrome?.profiles.allSatisfy { $0.files.isEmpty && $0.extensions.isEmpty && $0.favicons == nil }
                    == true)
        }
    }
}
