import Foundation
import XCTest

@testable import AvenKit

final class SharedEssentialStoreTests: XCTestCase {
    @MainActor
    func testGlobalShortcutsOpenInCurrentSpaceDespiteWebsiteProfileAndPersist() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: path)
        defer { store.shutdown() }
        let personal = store.space
        let work = try XCTUnwrap(store.createProfile("Work"))
        store.navigate("https://example.test/mail")
        let source = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(source, in: .essentials))
        XCTAssertTrue(store.setWebsiteProfile(personal.profileID, for: "example.test"))
        XCTAssertFalse(store.preferences.shareEssentials)
        store.setSharedEssentials(true)
        store.addSpace(name: "Work", profileID: work)
        let destination = store.space.id
        let workTab = try XCTUnwrap(store.space.tabs.first(where: \.isSharedEssential))
        XCTAssertNotEqual(source, workTab.id)
        store.selectTab(workTab.id)
        XCTAssertEqual(engine.createdProfiles.last, work.uuidString)
        XCTAssertEqual(store.selectedProfileID, work)
        XCTAssertFalse(
            store.routeWebsiteNavigation(
                workTab.url, page: workTab.id.uuidString, profile: work.uuidString, canReopen: true))
        store.assignWebsiteProfile(work, toTab: workTab.id)
        XCTAssertEqual(store.websiteProfile(for: workTab.url), personal.profileID)
        store.renameTab(workTab.id, name: "Inbox")
        let saved = try Workspace.load(from: path)
        XCTAssertTrue(saved.sharesEssentials)
        XCTAssertEqual(saved.spaces[0].tabs.first(where: \.isSharedEssential)?.customTitle, "Inbox")
        store.selectSpace(personal.id)
        XCTAssertEqual(store.profile(forTab: source), personal.profileID)
        XCTAssertEqual(store.profile(forTab: workTab.id), work)
        store.setSharedEssentials(false)
        XCTAssertFalse(try Workspace.load(from: path).sharesEssentials)
        XCTAssertTrue(store.space.tabs.contains { $0.id == source && $0.isEssential })
        store.selectSpace(destination)
        XCTAssertFalse(store.space.tabs.contains(where: \.isEssential))
        XCTAssertNotNil(store.pages[workTab.id])
    }

    @MainActor
    func testPrivateWindowCannotShare() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"),
            privateProfile: AvenProfile(name: "Private"))
        defer { store.shutdown() }
        XCTAssertFalse(store.canToggleSharedEssentials)
        store.setSharedEssentials(true)
        XCTAssertFalse(store.preferences.shareEssentials)
    }

    @MainActor
    func testSettingsUsesOpeningWindowAndRejectsClosedOrDetachedSource() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let primary = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        defer { primary.shutdown() }
        let windows = RegularWindows(primary: primary)
        let other = primary.makeRegularWindowStore()
        windows.add(other)
        other.addSpace(name: "Work", profileID: primary.space.profileID)
        other.navigate("https://example.test/work")
        let tab = try XCTUnwrap(other.selectedTab)
        XCTAssertTrue(other.placeTab(tab.id, in: .essentials))
        XCTAssertNotEqual(primary.space.id, other.space.id)
        let source = try XCTUnwrap(primary.browserSettingsSource(other.settingsWindowID))
        XCTAssertTrue(source === other)
        XCTAssertTrue(source.siteScripts === primary.siteScripts)
        source.setSharedEssentials(true)
        XCTAssertEqual(primary.space.tabs.filter(\.isSharedEssential).map(\.url), [tab.url])
        other.moveTabToNewSpace(tab.id, name: "Unexpected", profileID: other.space.profileID)
        XCTAssertEqual(primary.workspace.spaces.count, 2)
        other.windowTabIDs = []
        XCTAssertFalse(source.canToggleSharedEssentials)
        windows.remove(other)
        XCTAssertNil(primary.browserSettingsSource(other.settingsWindowID))
        other.shutdown()
    }

    @MainActor
    func testDeferredWebsiteRuleCannotOverrideNewlySharedTab() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let other = try XCTUnwrap(store.createProfile("Work"))
        store.navigate("https://example.test/mail")
        let tab = try XCTUnwrap(store.selectedTab)
        XCTAssertTrue(store.placeTab(tab.id, in: .essentials))
        let page = try XCTUnwrap(engine.page)
        var finish: (@Sendable (Bool) -> Void)?
        page.closeRequest = { finish = $0 }
        store.assignWebsiteProfile(other, toTab: tab.id)
        let approve = try XCTUnwrap(finish)
        store.setSharedEssentials(true)
        approve(true)
        XCTAssertEqual(store.selectedTab?.id, tab.id)
        XCTAssertEqual(store.profile(forTab: tab.id), store.space.profileID)
        XCTAssertTrue(store.pages[tab.id] === page)
        try store.workspace.validate()
    }
}
