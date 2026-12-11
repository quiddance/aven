import Foundation
import XCTest
@testable import AvenKit

final class WorkspaceTests: XCTestCase {
    func testWorkspaceMigrationAndExportStripURLCredentials() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("workspace.json")
        let export = directory.appendingPathComponent("export.json")
        let url = try XCTUnwrap(URL(string: "https://fixture-user:fixture-secret@example.test/page?keep=1"))
        let expected = try XCTUnwrap(URL(string: "https://example.test/page?keep=1"))
        let viewSource = try XCTUnwrap(URL(string: "view-source:" + url.absoluteString))
        var workspace = Workspace()
        var pin = AvenTab(url: url, title: "Fixture", pinned: true)
        pin.customTitleURL = viewSource
        workspace.spaces[0].tabs = [pin]
        workspace.archivedTabs = [
            ArchivedTab(
                tab: AvenTab(url: viewSource), spaceID: workspace.selectedSpaceID,
                profileID: workspace.profiles[0].id)
        ]
        workspace.glances = [GlanceRecord(url: url, title: "Fixture", profileID: workspace.profiles[0].id)]
        try JSONEncoder().encode(workspace).write(to: path)
        let migrated = try Workspace.load(from: path, migrateURLCredentials: true)
        XCTAssertEqual(migrated.spaces[0].tabs[0].url, expected)
        XCTAssertEqual(migrated.spaces[0].tabs[0].pinnedURL, expected)
        XCTAssertEqual(migrated.archivedTabs?.first?.tab.url.absoluteString, "view-source:" + expected.absoluteString)
        XCTAssertEqual(migrated.glances?.first?.url, expected)
        try workspace.export(to: export)
        for file in [path, export] {
            let contents = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(contents.contains("fixture-secret"))
            XCTAssertFalse(contents.contains("fixture-user"))
        }
        XCTAssertEqual(NavigationInput.resolve(url.absoluteString), .page(url))
        XCTAssertNil(
            NavigationInput.resolve("fixture-user:fixture-secret@example.test", applicationForURL: { _ in nil }))

        try JSONEncoder().encode(workspace).write(to: path)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
        let readOnly = try Workspace.load(from: path, migrateURLCredentials: true)
        XCTAssertEqual(readOnly.spaces[0].tabs[0].url, expected)
    }

    func testPinUsesTheCurrentPageTitleOnlyWhenAwayAndKeepsCustomNames() {
        var tab = AvenTab(url: URL(string: "https://EXAMPLE.com:443")!, title: "Saved page", pinned: true)
        tab.url = URL(string: "https://example.com/")!
        tab.title = "Loaded title"
        XCTAssertFalse(tab.isAwayFromPinnedURL)
        XCTAssertEqual(tab.displayTitle, "Saved page")
        for address in ["https://example.com/settings", "https://example.com/?tab=2", "https://example.com/#section"] {
            tab.url = URL(string: address)!
            tab.title = "Settings"
            XCTAssertTrue(tab.isAwayFromPinnedURL)
            XCTAssertEqual(tab.displayTitle, "Settings")
        }
        tab.customTitle = "My app"
        XCTAssertEqual(tab.displayTitle, "My app")
        XCTAssertEqual(tab.pinnedTitle, "Saved page")
        XCTAssertEqual(tab.pinnedURL?.absoluteString, "https://EXAMPLE.com:443")
        tab.pinned = false
        XCTAssertFalse(tab.isAwayFromPinnedURL)
    }

    func testLegacyRegularTabNameAppliesOnlyToItsSavedPage() throws {
        let originalURL = try XCTUnwrap(URL(string: "https://example.com/"))
        var saved = AvenTab(url: originalURL, title: "Example")
        saved.customTitle = "My example"
        let data = try JSONEncoder().encode(saved)
        var restored = try JSONDecoder().decode(AvenTab.self, from: data)
        XCTAssertNil(restored.customTitleURL)
        XCTAssertEqual(restored.displayTitle, "My example")

        restored.url = try XCTUnwrap(URL(string: "https://example.com/new"))
        restored.title = "New page"
        XCTAssertEqual(restored.displayTitle, "New page")
        XCTAssertEqual(restored.customTitleURL, originalURL)
        let updatedData = try JSONEncoder().encode(restored)
        restored = try JSONDecoder().decode(AvenTab.self, from: updatedData)
        restored.url = originalURL
        XCTAssertEqual(restored.displayTitle, "My example")
    }

    func testBackgroundPreferencesCannotPreventValidTabsFromRestoring() throws {
        var workspace = Workspace()
        workspace.spaces[0].tabs.append(AvenTab(url: URL(string: "https://example.com")!))
        let data = try JSONEncoder().encode(workspace)
        XCTAssertNil(try JSONDecoder().decode(Workspace.self, from: data).backgroundOpacity)
        for invalid in ["invalid" as Any, -0.1, 1.1, ["unexpected": true]] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            object["backgroundOpacity"] = invalid
            let restored = try JSONDecoder().decode(
                Workspace.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertNil(restored.backgroundOpacity)
            XCTAssertEqual(restored.spaces, workspace.spaces)
            XCTAssertNoThrow(try restored.validate())
        }
        for invalid in [-0.1, 1.1, Double.nan, .infinity] {
            workspace.backgroundOpacity = invalid
            XCTAssertThrowsError(try workspace.validate())
        }
    }

    func testNavigationDistinguishesAddressesFromSearchWithoutExecutingSchemes() {
        let pages = [
            (" example.com/docs ", "https://example.com/docs"),
            ("example.com:8443/a", "https://example.com:8443/a"),
            ("123.example.com", "https://123.example.com"),
            ("LOCALHOST:8080/a", "http://LOCALHOST:8080/a"),
            ("localhost.example.com", "https://localhost.example.com"),
            ("127.0.0.1:8080/", "http://127.0.0.1:8080/"),
            ("[::1]:8080/a", "http://[::1]:8080/a"),
            ("chrome://settings/content/protectedContent", "chrome://settings/content/protectedContent"),
            ("devtools://devtools/bundled/inspector.html", "devtools://devtools/bundled/inspector.html"),
            ("file:///tmp/aven.html", "file:///tmp/aven.html"),
            ("view-source:https://example.com", "view-source:https://example.com"),
            ("about:blank", "about:blank"),
        ]
        for (input, address) in pages {
            XCTAssertEqual(
                NavigationInput.resolve(input, applicationForURL: { _ in nil }), .page(URL(string: address)!), input)
            XCTAssertTrue(NavigationInput.isAllowed(URL(string: address)!))
        }
        for query in [
            "hello", "a question & answer", "site:example.com query", "site:example.com", "why foo.bar fails",
            "user@example.com", "meaning: words", "/", "?search", "#fragment", ":",
        ] {
            guard case .search(let url) = NavigationInput.resolve(query, applicationForURL: { _ in nil }) else {
                XCTFail("Expected a search: \(query)"); continue
            }
            XCTAssertEqual(url.host, "duckduckgo.com")
            XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, query)
        }
        for address in [
            "javascript:alert(1)", "data:text/html,<script>alert(1)</script>", "view-source:javascript:alert(1)",
            "chrome://", "http://", "",
        ] {
            XCTAssertNil(
                NavigationInput.resolve(
                    address,
                    applicationForURL: { _ in
                        XCTFail("Unsafe or invalid URL reached system handlers");
                        return URL(fileURLWithPath: "/Applications/Example.app")
                    }), address)
        }
    }

    func testApplicationSchemesUseTheRegisteredHandlerAndNeverBecomeSavedPages() {
        let app = URL(fileURLWithPath: "/Applications/Spotify.app")
        for address in ["spotify://", "spotify:track:123", "mailto:hello@example.com"] {
            XCTAssertEqual(
                NavigationInput.resolve(address, applicationForURL: { _ in app }),
                .application(URL(string: address)!, handler: app))
            XCTAssertFalse(NavigationInput.isAllowed(URL(string: address)!))
        }
        XCTAssertNil(NavigationInput.resolve("not-installed://item", applicationForURL: { _ in nil }))
    }

    func testWorkspaceRoundTripKeepsProfilesSpacesAndPinDestination() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let work = AvenProfile(name: "Work")
        workspace.profiles.append(work)
        workspace.spaces.append(AvenSpace(name: "Work", profileID: work.id))
        let tab = AvenTab(url: URL(string: "https://example.com")!, pinned: true)
        workspace.spaces[0].themeColor = "#6276B8"
        workspace.spaces[0].tabs.append(tab)
        workspace.spaces[0].selectedTabID = tab.id
        try workspace.save(to: url)
        XCTAssertEqual(try Workspace.load(from: url), workspace)
        XCTAssertEqual(workspace.spaces[0].tabs[0].pinnedURL, tab.url)
        XCTAssertNotEqual(workspace.spaces[0].profileID, workspace.spaces[1].profileID)
        workspace.spaces[0].themeColor = "#INVALID"
        XCTAssertThrowsError(try workspace.validate())
    }

    func testInvalidReferencesAndCorruptStateAreRejectedWithoutOverwritingData() throws {
        var workspace = Workspace()
        workspace.spaces[0].profileID = UUID()
        XCTAssertThrowsError(try workspace.validate())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = Data("invalid saved state".utf8)
        try data.write(to: url)
        XCTAssertThrowsError(try Workspace.load(from: url))
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testDuplicatePageIdentityAcrossSpacesIsInvalid() {
        var workspace = Workspace()
        let tab = AvenTab(url: URL(string: "https://example.com")!)
        workspace.spaces[0].tabs = [tab]
        var other = AvenSpace(name: "Other", profileID: workspace.profiles[0].id)
        other.tabs = [tab]
        workspace.spaces.append(other)
        XCTAssertThrowsError(try workspace.validate())
    }

    func testOlderWorkspacesLoadWithoutFoldersAndRejectDanglingFolderReferences() throws {
        let workspace = Workspace()
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workspace)) as! [String: Any]
        var spaces = json["spaces"] as! [[String: Any]]
        spaces[0].removeValue(forKey: "folders")
        json["spaces"] = spaces
        var restored = try JSONDecoder().decode(Workspace.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(restored, workspace)
        var tab = AvenTab(url: URL(string: "https://example.com")!, pinned: true)
        tab.folderID = UUID()
        restored.spaces[0].tabs = [tab]
        XCTAssertThrowsError(try restored.validate())
        var folder = AvenFolder(name: "Dev")
        folder.id = tab.folderID!
        restored.spaces[0].folders = [folder]
        XCTAssertNoThrow(try restored.validate())
        restored.spaces[0].tabs[0].pinned = false
        XCTAssertThrowsError(try restored.validate())
    }

    func testLegacyActiveSplitMigratesToSavedGroup() throws {
        let id = UUID(), profile = UUID(), first = UUID(), second = UUID()
        let data = Data(
            """
            {"id":"\(id)","name":"Space","symbol":"circle","profileID":"\(profile)",
             "tabs":[{"id":"\(first)","title":"One","url":"https://example.com/1","pinned":false},
                     {"id":"\(second)","title":"Two","url":"https://example.com/2","pinned":false}],
             "selectedTabID":"\(second)","splitTabIDs":["\(first)","\(second)"],"splitLayout":"stacked"}
            """.utf8)
        let space = try JSONDecoder().decode(AvenSpace.self, from: data)
        XCTAssertEqual(space.activeSplit?.tabIDs, [first, second])
        XCTAssertEqual(space.activeSplit?.anchor, first)
        XCTAssertEqual(space.activeSplit?.layout, .stacked)
        XCTAssertEqual(try JSONDecoder().decode(AvenSpace.self, from: JSONEncoder().encode(space)), space)
    }

    func testLegacyFolderIconsAndOptionalPinFieldsMigrateAndInvalidSplitsAreRejected() throws {
        var workspace = Workspace()
        workspace.spaces[0].folders = [AvenFolder(name: "Dev")]
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workspace)) as! [String: Any]
        var spaces = object["spaces"] as! [[String: Any]]
        var folders = spaces[0]["folders"] as! [[String: Any]]
        folders[0].removeValue(forKey: "icon")
        spaces[0]["folders"] = folders; object["spaces"] = spaces
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(restored.spaces[0].folders[0].icon, "📁")
        let missing = UUID()
        workspace.spaces[0].splits = [AvenSplit(tabIDs: [missing, UUID()], layout: .sideBySide, anchor: missing)]
        XCTAssertThrowsError(try workspace.validate())
        workspace.spaces[0].splits = []
        var tab = AvenTab(url: URL(string: "https://example.com")!)
        tab.essential = true
        workspace.spaces[0].tabs = [tab]
        XCTAssertThrowsError(try workspace.validate())
    }
}
