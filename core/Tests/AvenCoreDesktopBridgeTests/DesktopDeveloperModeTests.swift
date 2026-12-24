import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopDeveloperModeTests: XCTestCase {
    func testLoopbackDefaultsAndExplicitOverrides() throws {
        for url in [
            "http://localhost:5173/", "https://api.localhost./", "http://127.0.0.2/", "http://[::1]/",
            "https://[0:0:0:0:0:0:0:0001]:443/path?query#section",
        ] {
            XCTAssertTrue(DeveloperMode.isLocalDevelopmentURL(try XCTUnwrap(URL(string: url))), url)
            XCTAssertEqual(desktopDeveloperMode(url, -1), 1, url)
            XCTAssertEqual(desktopDeveloperMode(url, 0), 0, url)
        }
        for url in [
            "https://localhost.example/", "http://192.168.1.1/", "http://127.1.2.3.test/", "http://[::11]/",
            "https://example.test/path?localhost#127.0.0.1", "http://[::ffff:127.0.0.1]/",
        ] {
            XCTAssertFalse(DeveloperMode.isLocalDevelopmentURL(try XCTUnwrap(URL(string: url))), url)
            XCTAssertEqual(desktopDeveloperMode(url, -1), 0, url)
            XCTAssertEqual(desktopDeveloperMode(url, 1), 1, url)
        }
        for url in ["", "file:///localhost", "chrome://settings", "https://user:pass@localhost/"] {
            XCTAssertEqual(desktopDeveloperMode(url, 1), -1)
        }
        XCTAssertEqual(desktopDeveloperMode("http://localhost/", 2), -1)
        XCTAssertEqual(desktopDeveloperMode(nil, 1), -1)
    }

    func testSourceDoesNotInheritOpenerWebsiteProfileExemption() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        let address = "https://assigned.test/inspect"
        var opener = AvenTab(url: try XCTUnwrap(URL(string: address)))
        opener.keepsSourceProfile = true
        var workspace = Workspace()
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        workspace.websiteProfiles = ["assigned.test": other.id]
        workspace.spaces[0].tabs = [opener]
        workspace.spaces[0].selectedTabID = opener.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let profile = workspace.spaces[0].profileID
        XCTAssertEqual(owner.checkNavigationProfile(url: address, contextProfile: profile, tab: opener.id), .allowed)
        let before = try Data(contentsOf: path)
        XCTAssertThrowsError(
            try owner.adoptRendererTab(
                in: nil, expectedSpace: workspace.spaces[0].id, opener: opener.id, sourceProfile: profile,
                page: UUID(), address: "view-source:" + address, title: "", presentation: .foreground))
        XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, opener.id)
        XCTAssertEqual(owner.snapshot?.spaces[0].tabs.map(\.id), [opener.id])
        XCTAssertEqual(try Data(contentsOf: path), before)
    }

    func testSplitActionRequiresExactSelectedPaneAndPreservesOwnerForSource() throws {
        var workspace = Workspace()
        let left = AvenTab(url: try XCTUnwrap(URL(string: "https://left.test/")))
        let address = "http://localhost:8080/path?a=b#here"
        let right = AvenTab(url: try XCTUnwrap(URL(string: address)))
        let split = AvenSplit(tabIDs: [left.id, right.id], layout: .sideBySide, anchor: left.id)
        workspace.spaces[0].tabs = [left, right]
        workspace.spaces[0].splits = [split]
        workspace.spaces[0].selectedTabID = right.id
        for command in ["developerMode", "viewSource"] {
            func allowed(_ id: UUID, flags: Int32 = 24) -> Bool {
                let intent = desktopShortcutIntent(
                    in: workspace, command: command, selected: id.uuidString, flags: flags, library: -1,
                    isPrivate: false)
                defer { disposeString(intent) }
                return intent != nil
            }
            XCTAssertFalse(allowed(left.id))
            XCTAssertTrue(allowed(right.id))
            XCTAssertFalse(allowed(right.id, flags: 8))
            XCTAssertFalse(allowed(right.id, flags: 25))
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let profile = workspace.spaces[0].profileID
        let sourceURL = "view-source:" + address
        func open(_ sourceProfile: UUID) throws -> UUID {
            try owner.adoptRendererTab(
                in: nil, expectedSpace: workspace.spaces[0].id, opener: right.id, sourceProfile: sourceProfile,
                page: UUID(), address: sourceURL, title: "", presentation: .foreground)
        }
        XCTAssertThrowsError(try open(UUID()))
        let source = try open(profile)
        let result = try XCTUnwrap(owner.snapshot)
        XCTAssertEqual(result.spaces[0].selectedTabID, source)
        XCTAssertEqual(result.spaces[0].tabs.last?.url.absoluteString, sourceURL)
        XCTAssertEqual(result.profile(forTab: source), profile)
        XCTAssertEqual(result.spaces[0].splits, [split])
        XCTAssertNil(desktopNavigation(sourceURL, searchEngine: .duckDuckGo))
    }
}
