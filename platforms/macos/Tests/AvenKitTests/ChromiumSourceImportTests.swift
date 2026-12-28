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
            // Only an explicit selection can authorize the differently spelled directory.
            XCTAssertTrue(plan.categories.isEmpty)
            let selected = try XCTUnwrap(
                LocalBrowserImport.discover(
                    source: .brave, includeProfileData: true, diaExport: nil,
                    selectedFolder: directory.deletingLastPathComponent(), requiresSelection: true, library: root))
            XCTAssertEqual(selected.preview().bookmarks?.pins, 1)
            XCTAssertEqual(
                selected.chrome?.profiles.first?.files[.history]?.first?.path,
                directory.appendingPathComponent("History").path)
            return
        }
        let suggested = try XCTUnwrap(
            LocalBrowserImport.discover(
                source: .brave, includeProfileData: true, diaExport: nil,
                selectedFolder: support.appendingPathComponent("BraveSoftware/Brave-Browser"),
                requiresSelection: true, library: root))
        XCTAssertEqual(suggested.preview().bookmarks?.pins, 1)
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

    @MainActor
    func testChromiumProfileAndFileSpellingFollowsTheVolume() async throws {
        let manager = FileManager.default
        for kind in [LocalBrowserImport.Source.brave, .chrome, .vivaldi, .opera, .arc, .dia] {
            let root = try scratch()
            defer { try? manager.removeItem(at: root) }
            let path = try XCTUnwrap(kind.chromium?.directory)
            let data = root.appendingPathComponent("Application Support/\(path)")
            for name in ["default", "pRoFile 2"] {
                let directory = data.appendingPathComponent(name)
                try profile(directory, label: name)
                for file in [
                    "Bookmarks", "History", "Login Data", "Login Data For Account", "Network/Cookies",
                    "Network", "Favicons", "Secure Preferences",
                ] {
                    let url = directory.appendingPathComponent(file)
                    try manager.moveItem(
                        at: url,
                        to: url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent.lowercased()))
                }
            }
            let plan = LocalBrowserImport(source: kind, library: root, includeProfileData: true)
            guard manager.fileExists(atPath: data.appendingPathComponent("Default").path) else {
                XCTAssertTrue(plan.categories.isEmpty)
                continue
            }
            let chromium = try XCTUnwrap(plan.arc ?? plan.chrome)
            XCTAssertEqual(chromium.profiles.map(\.id), ["Default", "Profile 2"])
            XCTAssertEqual(plan.preview().bookmarks?.pins, 2)
            for item in chromium.profiles {
                XCTAssertEqual(item.files[.passwords]?.count, 2)
                XCTAssertEqual(item.files[.history]?.first?.lastPathComponent, "history")
                XCTAssertEqual(item.files[.cookies]?.first?.deletingLastPathComponent().lastPathComponent, "network")
                XCTAssertEqual(item.extensions.count, 2)
                XCTAssertNotNil(item.favicons)
            }
            let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
            defer { store.shutdown() }
            let report = await store.importArc(chromium, categories: [.bookmarks])
            XCTAssertFalse(report.hasFailures)
            XCTAssertEqual(report.profilesCreated, 2)
            XCTAssertEqual(store.workspace.spaces.suffix(2).flatMap(\.tabs).map(\.title), ["default", "pRoFile 2"])
        }
    }

    func testFolderSelectionIsScopedToTheSelectedBrowserAndNeverFallsBack() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let manager = FileManager.default
        let root = library.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser")
        let folder = root.appendingPathComponent("Default")
        try profile(folder, label: "Brave")
        let other = library.appendingPathComponent("Application Support/Google/Chrome")
        try profile(other.appendingPathComponent("Default"), label: "Chrome")
        let alias = library.appendingPathComponent("Alias")
        try manager.createSymbolicLink(at: alias, withDestinationURL: root)
        func plan(_ selection: URL?, protected: Bool = true) -> LocalBrowserImport? {
            LocalBrowserImport.discover(
                source: .brave, includeProfileData: true, diaExport: nil, selectedFolder: selection,
                requiresSelection: protected, library: library)
        }
        XCTAssertNil(plan(nil))
        XCTAssertEqual(plan(folder)?.preview().bookmarks?.pins, 1)
        for wrong in [library, root.deletingLastPathComponent(), other, other.appendingPathComponent("Default"), alias]
        {
            XCTAssertNil(plan(wrong))
            XCTAssertNil(plan(wrong, protected: false))
        }
        XCTAssertEqual(plan(nil, protected: false)?.preview().bookmarks?.pins, 1)
        let selected = try XCTUnwrap(plan(root))
        XCTAssertEqual(selected.preview().bookmarks?.pins, 1)
        XCTAssertEqual(selected.defaultCategories, [.bookmarks, .history])
        XCTAssertNil(selected.discoveryIssue)
        try manager.removeItem(at: root)
        try manager.createSymbolicLink(at: root, withDestinationURL: other)
        XCTAssertEqual(plan(root)?.discoveryIssue, .linked)
    }

    func testFolderPickerUsesTheNarrowestCommonBrowserRoot() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        for (source, path) in [
            (LocalBrowserImport.Source.brave, "Application Support/BraveSoftware/Brave-Browser"),
            (.chrome, "Application Support/Google/Chrome"), (.arc, "Application Support/Arc"),
            (.dia, "Application Support/Dia/User Data"), (.opera, "Application Support/com.operasoftware.Opera"),
            (.vivaldi, "Application Support/Vivaldi"), (.firefox, "Application Support/Firefox"),
            (.zen, "Application Support/zen"), (.safari, "Safari"),
        ] {
            XCTAssertEqual(source.dataFolderPath, path)
            XCTAssertNil(
                LocalBrowserImport.discover(
                    source: source, includeProfileData: true, diaExport: nil, selectedFolder: nil,
                    requiresSelection: true, library: library))
        }
    }

    func testCaseSensitiveSiblingsNeverOverrideTheStandardProfileOrFile() throws {
        let library = try scratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        let data = library.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser")
        let folder = data.appendingPathComponent("Default")
        try profile(folder, label: "Standard")
        if !manager.fileExists(atPath: data.appendingPathComponent("default").path) {
            try profile(data.appendingPathComponent("default"), label: "Other")
            try Data().write(to: folder.appendingPathComponent("bookmarks"))
            try manager.removeItem(at: folder.appendingPathComponent("History"))
            try Data([1]).write(to: folder.appendingPathComponent("history"))
        }
        let plan = LocalBrowserImport(source: .brave, library: library, includeProfileData: true)
        XCTAssertEqual(plan.chrome?.profiles.map(\.id), ["Default"])
        XCTAssertEqual(plan.preview().bookmarks?.pins, 1)
        XCTAssertEqual(
            plan.categories.contains(.history),
            manager.fileExists(atPath: folder.appendingPathComponent("History").path))
    }

    func testUnreadableLayoutOrExportWithoutOtherCategoriesHasARecoveryReason() throws {
        let library = try scratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        for (source, path) in [
            (LocalBrowserImport.Source.arc, "Arc/StorableSidebar.json"),
            (.zen, "zen/Profiles/test/zen-sessions.jsonlz4"), (.dia, "export.md"),
        ] {
            let file = library.appendingPathComponent("Application Support/\(path)")
            try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("invalid".utf8).write(to: file)
            let plan = LocalBrowserImport(
                source: source, library: library, includeProfileData: true, diaExport: source == .dia ? file : nil)
            XCTAssertEqual(plan.discoveryIssue, source == .dia ? .unreadableExport : .unreadable)
        }
    }

    func testProfileLimitRejectsTheWholeScan() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let data = library.appendingPathComponent("Application Support/Google/Chrome")
        try profile(data.appendingPathComponent("Default"), label: "First")
        for index in 1...256 {
            try FileManager.default.createDirectory(
                at: data.appendingPathComponent("Profile \(index)"), withIntermediateDirectories: false)
        }
        let plan = LocalBrowserImport(source: .chrome, library: library, includeProfileData: true)
        XCTAssertTrue(plan.categories.isEmpty)
        XCTAssertEqual(plan.discoveryIssue, .tooManyProfiles)
    }

    func testEmptyDiscoveryDistinguishesMissingUnsupportedEmptyAndBlockedSources() throws {
        let library = try scratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        func discover(_ source: LocalBrowserImport.Source = .brave) -> BrowserImportIssue? {
            LocalBrowserImport(source: source, library: library, includeProfileData: true).discoveryIssue
        }
        for kind in [LocalBrowserImport.Source.brave, .chrome, .opera, .vivaldi, .arc, .dia, .safari, .firefox, .zen] {
            XCTAssertEqual(discover(kind), .missingFolder, kind.rawValue)
        }
        let data = library.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser")
        try profile(data.appendingPathComponent("Guest Profile"), label: "Excluded")
        try profile(data.appendingPathComponent("Work"), label: "Unsupported")
        XCTAssertEqual(discover(), .unsupportedLayout)
        let folder = data.appendingPathComponent("Default")
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        XCTAssertEqual(discover(), .noData)
        let file = folder.appendingPathComponent("Bookmarks")
        try Data().write(to: file)
        XCTAssertEqual(discover(), .noData)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 16 * 1024 * 1024 + 1)
        try handle.close()
        XCTAssertEqual(discover(), .oversized)
        try Data([1]).write(to: file)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        if !manager.isReadableFile(atPath: file.path) {
            XCTAssertEqual(discover(), .accessDenied)
        }
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertNil(discover())
    }

    func testLowercaseLinksNeverExposeFilesAndPartialSuccessStillEnablesReview() throws {
        let library = try scratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        let profile = library.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser/Default")
        try manager.createDirectory(at: profile, withIntermediateDirectories: true)
        let outside = library.appendingPathComponent("outside")
        try self.profile(outside, label: "Outside")
        for path in ["bookmarks", "network", "secure preferences"] {
            try manager.createSymbolicLink(
                at: profile.appendingPathComponent(path), withDestinationURL: outside.appendingPathComponent(path))
        }
        func plan() -> LocalBrowserImport {
            LocalBrowserImport(source: .brave, library: library, includeProfileData: true)
        }
        XCTAssertTrue(plan().categories.isEmpty)
        if manager.fileExists(atPath: profile.appendingPathComponent("Bookmarks").path) {
            XCTAssertEqual(plan().discoveryIssue, .linked)
        }
        try Data([1]).write(to: profile.appendingPathComponent("History"))
        XCTAssertEqual(plan().categories, [.history])
        XCTAssertNil(plan().discoveryIssue)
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
            XCTAssertEqual(plan.discoveryIssue, .linked)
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
        XCTAssertEqual(plan.preview().bookmarks?.pins, 4)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let result = await store.importArc(try XCTUnwrap(plan.chrome), categories: [.bookmarks])
        XCTAssertFalse(result.hasFailures)
        let space = try XCTUnwrap(store.workspace.spaces.last)
        XCTAssertEqual(space.tabs.map(\.title), ["one", "one", "two", "three"])
        XCTAssertEqual(space.folders.map(\.name), ["Bar", "My Bookmarks", "Unsorted"])
        XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    func testBraveEmptyPreviewAndRetryKeepPlacementsAndReportDuplicatesSeparately() async throws {
        let root = try scratch()
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser/Default")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("Bookmarks")
        try Data(#"{"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[]}}}"#.utf8).write(to: file)
        let plan = LocalBrowserImport(source: .brave, library: root, includeProfileData: false)
        XCTAssertEqual(plan.preview().bookmarks?.pins, 0)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("aven/workspace.json"))
        defer { store.shutdown() }
        let before = store.workspace
        let brave = try XCTUnwrap(plan.chrome)
        let empty = await store.importArc(brave, categories: [.bookmarks])
        XCTAssertFalse(empty.hasFailures)
        XCTAssertEqual(empty.profilesCreated, 0)
        XCTAssertEqual(before, store.workspace)
        let data = Data(
            #"""
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"url","name":"First","url":"https://example.test/"},
              {"type":"url","name":"Repeat","url":"https://example.test/"},
              {"type":"url","name":"Skipped","url":"file:///local"},
              {"type":"folder","name":"Nested","children":[
                {"type":"url","name":"Second","url":"https://example.test/"}]}]}}}
            """#.utf8)
        try data.write(to: file)
        XCTAssertEqual(plan.preview().bookmarks?.pins, 2)
        let report = await store.importArc(brave, categories: [.bookmarks])
        let row = try XCTUnwrap(report.profiles.first?.rows.first)
        guard case .imported(2, skipped: 1) = row.outcome else { return XCTFail("Incorrect import totals") }
        XCTAssertEqual(row.detail, "1 duplicate")
        XCTAssertEqual(store.workspace.spaces.last?.tabs.map(\.title), ["First", "Second"])
        XCTAssertEqual(store.workspace.selectedSpaceID, before.selectedSpaceID)
        XCTAssertEqual(try Data(contentsOf: file), data)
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
        let before = store.workspace
        let opera = try XCTUnwrap(plan.chrome)
        let result = await store.importArc(opera, categories: [.bookmarks])
        XCTAssertFalse(result.hasFailures)
        XCTAssertFalse(result.hasImportedData)
        XCTAssertEqual(store.workspace, before)
        for invalid in [#"{"roots":{}}"#, #"{"roots":{"custom_root":{"userRoot":{"type":"folder","name":"Bad"}}}}"#] {
            try Data(invalid.utf8).write(to: file)
            XCTAssertNil(plan.preview().bookmarks)
            let failed = await store.importArc(opera, categories: [.bookmarks])
            XCTAssertTrue(failed.hasFailures)
            XCTAssertEqual(store.workspace, before)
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

extension ChromiumSourceImportTests {
    func testMovedChromiumRootsAndIndividualProfilesWithoutDefaultLocation() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        let root = library.appendingPathComponent("Moved")
        let selected = root.appendingPathComponent("Profile 7")
        try profile(root.appendingPathComponent("Default"), label: "Other")
        try profile(selected, label: "Selected")
        for source in [LocalBrowserImport.Source.chrome, .arc, .dia, .brave, .vivaldi, .opera] {
            func plan(_ folder: URL, protected: Bool) throws -> LocalBrowserImport {
                try XCTUnwrap(
                    LocalBrowserImport.discover(
                        source: source, includeProfileData: true, diaExport: nil, selectedFolder: folder,
                        requiresSelection: protected, library: library))
            }
            let all = try plan(root, protected: true)
            XCTAssertEqual((all.arc ?? all.chrome)?.profiles.count, 2, source.rawValue)
            for protected in [false, true] {
                let one = try plan(selected, protected: protected)
                let profiles = try XCTUnwrap((one.arc ?? one.chrome)?.profiles)
                XCTAssertEqual(profiles.count, 1, source.rawValue)
                XCTAssertEqual(
                    profiles.first?.files[.bookmarks]?.first?.deletingLastPathComponent().path, selected.path)
                XCTAssertEqual(one.preview().bookmarks?.pins, 1)
                XCTAssertEqual(one.credentialKeychainService, source.chromium?.keychain)
                XCTAssertEqual(one.defaultCategories, [.bookmarks, .history])
            }
        }
    }

    func testAlternateSelectionRejectsUnrelatedDirectoriesAndLinksEvenWithReadableDefault() throws {
        let library = try scratch()
        let manager = FileManager.default
        defer { try? manager.removeItem(at: library) }
        let original = library.appendingPathComponent(LocalBrowserImport.Source.brave.dataFolderPath + "/Default")
        try profile(original, label: "Original")
        let moved = library.appendingPathComponent("Moved")
        try manager.createDirectory(at: moved, withIntermediateDirectories: true)
        let link = library.appendingPathComponent("Link")
        try manager.createSymbolicLink(at: link, withDestinationURL: moved)
        try profile(moved.appendingPathComponent("Guest Profile"), label: "Guest")
        try profile(moved.appendingPathComponent("System Profile"), label: "System")
        try manager.createSymbolicLink(at: moved.appendingPathComponent("Default"), withDestinationURL: original)
        try Data("not a database".utf8).write(to: moved.appendingPathComponent("History"))
        for folder in [
            moved, moved.appendingPathComponent("Guest Profile"), moved.appendingPathComponent("System Profile"),
            moved.appendingPathComponent("Default"), moved.appendingPathComponent("History"),
            link, link.appendingPathComponent("Default"), library.appendingPathComponent("Gone"),
        ] {
            XCTAssertNil(
                LocalBrowserImport.discover(
                    source: .brave, includeProfileData: true, diaExport: nil, selectedFolder: folder,
                    requiresSelection: false, library: library))
        }
    }
}

extension ChromiumSourceImportTests {
    func testChoosingNetworkOrAChildOfAReservedProfileNeverOffersCookies() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        for name in ["Guest Profile/Network", "SYSTEM PROFILE/Nested", "Default/Network"] {
            let folder = library.appendingPathComponent("Moved/" + name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("Cookies"))
            XCTAssertNil(
                LocalBrowserImport.discover(
                    source: .brave, includeProfileData: true, diaExport: nil, selectedFolder: folder,
                    requiresSelection: true, library: library))
        }
    }

    func testMovedProfileReadFailureCanRetryWithoutFallingBack() throws {
        let library = try scratch()
        defer { try? FileManager.default.removeItem(at: library) }
        try profile(
            library.appendingPathComponent("Application Support/BraveSoftware/Brave-Browser/Default"), label: "Original"
        )
        let folder = library.appendingPathComponent("Moved")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Bookmarks")
        try Data().write(to: file)
        let handle = try FileHandle(forWritingTo: file)
        try handle.truncate(atOffset: 16 * 1024 * 1024 + 1)
        try handle.close()
        func plan() -> LocalBrowserImport? {
            LocalBrowserImport.discover(
                source: .brave, includeProfileData: true, diaExport: nil, selectedFolder: folder,
                requiresSelection: false, library: library)
        }
        XCTAssertEqual(plan()?.discoveryIssue, .oversized)
        XCTAssertEqual(plan()?.categories, [])
        try profile(folder, label: "Recovered")
        XCTAssertEqual(plan()?.preview().bookmarks?.pins, 1)
        XCTAssertEqual(plan()?.chrome?.profiles.first?.files[.bookmarks]?.first?.path, file.path)
    }
}
