import Foundation
import XCTest

@testable import AvenKit

final class WebsiteProfileTests: XCTestCase {
    func testHostMatchingNormalizesWebAddressesOnly() throws {
        XCTAssertEqual(WebsiteProfile.host(from: " HTTPS://Example.COM.:8443/path "), "example.com")
        XCTAssertEqual(WebsiteProfile.host(from: "bücher.example"), "xn--bcher-kva.example")
        XCTAssertEqual(WebsiteProfile.host(from: "[::1]"), "[::1]")
        XCTAssertNil(WebsiteProfile.host(from: "file:///tmp/example.com"))
        XCTAssertNil(WebsiteProfile.host(from: "user@example.com"))
        XCTAssertNil(WebsiteProfile.host(of: try XCTUnwrap(URL(string: "chrome://settings"))))
    }

    @MainActor
    func testRulesPersistAndBoundTabUsesOwnProfileInAnySpace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: path)
        defer { store.shutdown() }
        let originalSpace = store.space.id
        let spaceProfile = store.space.profileID
        let work = try XCTUnwrap(store.createProfile("Work"))
        let other = try XCTUnwrap(store.createProfile("Other"))
        XCTAssertTrue(store.setWebsiteProfile(work, for: "Example.COM"))
        XCTAssertFalse(store.setWebsiteProfile(UUID(), for: "example.com"))
        XCTAssertEqual(try Workspace.load(from: path).websiteProfiles, ["example.com": work])

        store.navigate("https://example.com/path")
        let id = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertEqual(store.space.id, originalSpace)
        XCTAssertEqual(engine.createdProfiles, [work.uuidString])
        store.addSpace(name: "Other", profileID: other)
        let destination = store.space.id
        store.moveTab(id, toSpace: destination)
        XCTAssertEqual(store.selectedTab?.id, id)
        XCTAssertEqual(store.selectedProfileID, work)
        XCTAssertEqual(engine.createdProfiles, [work.uuidString])
        XCTAssertTrue(engine.closed.isEmpty)

        store.setWebsiteProfile(nil, for: "example.com")
        store.commandBarEditsCurrentTab = true
        store.navigate("https://login.example.net")
        XCTAssertEqual(store.selectedProfileID, work)
        XCTAssertEqual(engine.createdProfiles, [work.uuidString])
        store.commandBarEditsCurrentTab = false
        store.selectSpace(originalSpace)
        store.navigate("https://sub.example.com")
        XCTAssertEqual(engine.createdProfiles.last, spaceProfile.uuidString)
        XCTAssertEqual(
            try Workspace.load(from: path).spaces.first { $0.id == destination }?.tabs.first?.profileID, work)
    }

    @MainActor
    func testExtensionPagesUseSelectedTabProfileInsteadOfSpaceOrWebsiteRule() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: path)
        defer { store.shutdown() }
        let space = store.space
        let work = try XCTUnwrap(store.createProfile("Work"))
        XCTAssertTrue(store.setWebsiteProfile(work, for: "work.example"))
        let webStore = try XCTUnwrap(URL(string: ExtensionPage.webStore.rawValue))
        let webStoreHost = try XCTUnwrap(webStore.host)
        XCTAssertFalse(store.setWebsiteProfile(space.profileID, for: webStoreHost))
        // A previously saved rule cannot move an extension installation to a different profile.
        store.workspace.websiteProfiles?[webStoreHost] = space.profileID

        store.navigate("https://work.example/")
        let source = try XCTUnwrap(store.selectedTab?.id)
        for destination in [ExtensionPage.webStore, .manager, .shortcuts] {
            store.selectTab(source)
            store.showCommandBar(editCurrent: true)
            store.openExtensionPage(destination)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertEqual(store.space.id, space.id)
            XCTAssertEqual(store.selectedTab?.profileID, work)
            XCTAssertEqual(engine.createdProfiles.last, work.uuidString)
            XCTAssertEqual(store.selectedPage?.url?.absoluteString, destination.rawValue)
            XCTAssertNotEqual(store.selectedTab?.id, source)
        }
        XCTAssertEqual(store.tab(source)?.url.absoluteString, "https://work.example/")

        store.openExtensionPage(.manager, profileID: space.profileID)
        XCTAssertEqual(store.selectedTab?.profileID, space.profileID)
        XCTAssertEqual(engine.createdProfiles.last, space.profileID.uuidString)
        XCTAssertEqual(try Workspace.load(from: path).spaces.first?.tabs.last?.profileID, space.profileID)
    }

    @MainActor
    func testNativeRoutingBlocksFormAndReopensGETWithFreshIdentity() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        let windows = RegularWindows(primary: store)
        defer { withExtendedLifetime(windows) {} }
        defer { store.shutdown() }
        let source = store.space.profileID.uuidString
        let profile = try XCTUnwrap(store.createProfile("Work"))
        store.setWebsiteProfile(profile, for: "work.example")
        store.navigate("https://example.com")
        let old = try XCTUnwrap(store.selectedPage?.identifier)
        XCTAssertEqual((store.selectedPage as? TestPage)?.loadedWebLink, false)
        let destination = try XCTUnwrap(URL(string: "https://work.example/account"))

        XCTAssertTrue(store.routeWebsiteNavigation(destination, page: old, profile: source, canReopen: false))
        await drainMainQueue()
        XCTAssertEqual(store.selectedPage?.identifier, old)
        XCTAssertEqual(engine.createdProfiles, [source])

        XCTAssertTrue(store.routeWebsiteNavigation(destination, page: old, profile: source, canReopen: true))
        await drainMainQueue()
        XCTAssertEqual((store.selectedPage as? TestPage)?.loadedWebLink, true)
        let replacement = try XCTUnwrap(store.selectedPage)
        XCTAssertNotEqual(replacement.identifier, old)
        XCTAssertEqual(replacement.url, destination)
        XCTAssertEqual(engine.closed, [old])
        XCTAssertEqual(engine.createdProfiles, [source, profile.uuidString])
        let saved = try Workspace.load(from: store.workspaceURL)
        XCTAssertEqual(saved.spaces[0].tabs.first?.pendingWebNavigation, true)
        let restored = AvenStore(engine: TestEngine(), stateURL: store.workspaceURL)
        defer { restored.shutdown() }
        restored.selectTab(try XCTUnwrap(restored.selectedTab?.id))
        XCTAssertEqual((restored.selectedPage as? TestPage)?.loadedWebLink, true)
        restored.pageDidChange(try XCTUnwrap(restored.selectedPage?.identifier))
        XCTAssertNil(try Workspace.load(from: store.workspaceURL).spaces[0].tabs.first?.pendingWebNavigation)
        XCTAssertFalse(
            store.routeWebsiteNavigation(
                destination, page: replacement.identifier,
                profile: profile.uuidString, canReopen: true))
    }

    @MainActor
    func testClearingArchivedTabsRemovesOnlyTheSelectedProfilesSavedNavigation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: path)
        defer { store.shutdown() }
        let personal = store.space.profileID
        let work = try XCTUnwrap(store.createProfile("Work"))
        let url = try XCTUnwrap(URL(string: "https://example.com/closed"))
        let closed = [personal, work].map {
            ArchivedTab(tab: AvenTab(url: url, title: "Closed"), spaceID: store.space.id, profileID: $0)
        }
        store.workspace.archivedTabs = closed
        let navigation = try XCTUnwrap(
            TabNavigation(snapshot: ["urls": ["https://example.com/", url.absoluteString], "selectedIndex": 1]))
        store.workspace.tabNavigation = Dictionary(uniqueKeysWithValues: closed.map { ($0.tab.id, navigation) })
        let windows = RegularWindows(primary: store)
        let mirror = store.makeRegularWindowStore()
        windows.add(mirror)
        defer { windows.remove(mirror) }

        mirror.clearArchivedTabs(for: personal)
        let saved = try Workspace.load(from: path)
        XCTAssertEqual(saved.archivedTabs, [closed[1]])
        XCTAssertEqual(saved.tabNavigation, [closed[1].tab.id: navigation])
        XCTAssertEqual(store.workspace.tabNavigation, saved.tabNavigation)
        XCTAssertEqual(mirror.workspace.tabNavigation, saved.tabNavigation)
    }

    @MainActor
    func testAnInProfileWebNavigationKeepsItsBindingWhenTheTabMoves() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let source = store.space.profileID
        let destination = try XCTUnwrap(store.createProfile("Other"))
        store.setWebsiteProfile(source, for: "bound.example")
        store.navigate("https://example.com")
        let page = try XCTUnwrap(store.selectedPage)
        let id = try XCTUnwrap(store.selectedTab?.id)
        page.load(try XCTUnwrap(URL(string: "https://bound.example")))
        store.pageDidChange(page.identifier)
        page.load(try XCTUnwrap(URL(string: "https://login.example")))
        store.pageDidChange(page.identifier)
        store.addSpace(name: "Other", profileID: destination)
        store.moveTab(id, toSpace: store.space.id)
        XCTAssertEqual(store.selectedProfileID, source)
        XCTAssertEqual(store.selectedPage?.identifier, page.identifier)
        XCTAssertEqual(engine.createdProfiles, [source.uuidString])
    }

    @MainActor
    func testPrivateStoreDoesNotUseRegularWebsiteRules() throws {
        let profile = AvenProfile(name: "Personal")
        let store = AvenStore(engine: nil, privateProfile: profile)
        defer { store.shutdown() }
        store.workspace.websiteProfiles = ["work.example": UUID()]
        let url = try XCTUnwrap(URL(string: "https://work.example"))
        XCTAssertNil(store.websiteProfile(for: url))
        XCTAssertFalse(store.setWebsiteProfile(profile.id, for: "work.example"))
    }

    @MainActor
    private func drainMainQueue() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }
}
