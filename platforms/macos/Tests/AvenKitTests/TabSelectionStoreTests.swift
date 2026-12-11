import AppKit
import AvenCore
import XCTest
@testable import AvenKit

final class TabSelectionStoreTests: XCTestCase {
    @MainActor
    func testModifiedSelectionDoesNotActivateOrLoadOtherTabsAndIsNotSaved() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.space.tabs.map(\.id), active = store.selectedTab?.id
        let original = store.workspace
        let saved = try Data(contentsOf: store.workspaceURL)
        store.selectSidebarTab(ids[2], range: true)
        XCTAssertEqual(store.selectedSidebarTabIDs, Array(ids[0...2]))
        XCTAssertEqual(store.selectedTab?.id, active)
        XCTAssertEqual(store.pages.count, 1)
        store.selectSidebarTab(ids[1], individual: true)
        XCTAssertEqual(store.selectedSidebarTabIDs, [ids[0], ids[2]])
        XCTAssertEqual(store.workspace, original)
        XCTAssertEqual(try Data(contentsOf: store.workspaceURL), saved)
        store.selectTab(ids[3])
        XCTAssertTrue(store.selectedSidebarTabIDs.isEmpty)
    }

    @MainActor
    func testBulkCloseVetoKeepsAllItemsThenClosesTabsAndResetsLivePins() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.space.tabs.map(\.id)
        store.placeTab(ids[1], in: .pins)
        store.selectTab(ids[1])
        store.selectTab(ids[0])
        store.selectSidebarTab(ids[1], individual: true)
        let veto = try XCTUnwrap(store.pages[ids[1]] as? TestPage)
        veto.allowsClose = false
        let before = store.workspace
        store.closeSidebarTabs(store.selectedSidebarTabIDs)
        XCTAssertEqual(store.workspace, before)
        XCTAssertEqual(store.selectedSidebarTabIDs.count, 2)
        veto.allowsClose = true
        store.performCommand(.closeTab)
        XCTAssertNil(store.tab(ids[0]))
        XCTAssertTrue(try XCTUnwrap(store.tab(ids[1])).pinned)
        XCTAssertNil(store.pages[ids[1]])
        XCTAssertTrue(store.selectedSidebarTabIDs.isEmpty)
        try store.workspace.validate()
    }

    @MainActor
    func testMixedSelectionMovesTogetherAndRemovesAnUnloadedPinOnBulkClose() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.space.tabs.map(\.id)
        store.placeTab(ids[1], in: .pins)
        store.selectSidebarTab(ids[1], individual: true)
        let group = store.selectedSidebarTabIDs
        store.placeSidebarTabs(group, in: .essentials, inSpace: store.space.id)
        XCTAssertEqual(store.space.tabs.filter(\.isEssential).map(\.id), group)
        XCTAssertTrue(store.selectedSidebarTabIDs.isEmpty)
        store.closeSidebarTabs([ids[1], ids[2]])
        XCTAssertNil(store.tab(ids[1]))
        XCTAssertNil(store.tab(ids[2]))
        XCTAssertNotNil(store.tab(ids[0]))
        try store.workspace.validate()
    }

    @MainActor
    func testCrossProfileMoveWaitsForAllApprovalsAndRejectsAChangedDestination() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = Array(store.space.tabs.prefix(2).map(\.id))
        store.selectTab(ids[1]); store.selectTab(ids[0])
        let profile = AvenProfile(name: "Destination")
        store.workspace.profiles.append(profile)
        let destination = AvenSpace(name: "Destination", profileID: profile.id)
        store.workspace.spaces.append(destination)
        let page = try XCTUnwrap(store.pages[ids[1]] as? TestPage)
        page.allowsClose = false
        store.placeSidebarTabs(ids, in: .pins, inSpace: destination.id)
        XCTAssertTrue(ids.allSatisfy { store.tab($0) != nil })
        XCTAssertTrue(store.workspace.spaces[1].tabs.isEmpty)
        var pending: (@Sendable (Bool) -> Void)?
        page.closeRequest = { pending = $0 }
        store.placeSidebarTabs(ids, in: .pins, inSpace: destination.id)
        XCTAssertNotNil(pending)
        store.workspace.spaces[1].profileID = store.space.profileID
        pending?(true)
        XCTAssertTrue(store.workspace.spaces[1].tabs.isEmpty)
        XCTAssertTrue(ids.allSatisfy { store.tab($0) != nil })
        page.closeRequest = nil; page.allowsClose = true
        store.placeSidebarTabs(ids, in: .pins, inSpace: destination.id)
        XCTAssertEqual(store.workspace.spaces[1].tabs.map(\.id), ids)
        try store.workspace.validate()
    }

    @MainActor
    func testCommandWClosesSelectedUnloadedPinsWhenNoPageIsActive() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.space.tabs.map(\.id)
        store.placeTab(ids[1], in: .pins); store.placeTab(ids[2], in: .pins)
        store.workspace.spaces[0].selectedTabID = nil
        store.selectSidebarTab(ids[1], individual: true); store.selectSidebarTab(ids[2], individual: true)
        var closedWindow = false
        store.closeSelectedTab { closedWindow = true }
        XCTAssertFalse(closedWindow)
        XCTAssertNil(store.tab(ids[1])); XCTAssertNil(store.tab(ids[2]))
        try store.workspace.validate()
    }

    @MainActor
    func testSpaceSwitchAndRemovalClearOrPruneWindowLocalSelection() throws {
        let (store, directory) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        let ids = store.space.tabs.map(\.id)
        store.selectSidebarTab(ids[2], range: true)
        store.workspace.spaces[0].tabs.removeAll { $0.id == ids[1] }
        XCTAssertEqual(store.selectedSidebarTabIDs, [ids[0], ids[2]])
        store.addSpace(name: "Next", profileID: store.space.profileID)
        XCTAssertTrue(store.selectedSidebarTabIDs.isEmpty)
    }

    @MainActor
    private func fixture() throws -> (AvenStore, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.spaces[0].tabs = (0..<4).map {
            AvenTab(url: URL(string: "https://example.test/\($0)")!, title: "Tab \($0)")
        }
        workspace.spaces[0].selectedTabID = workspace.spaces[0].tabs[0].id
        try workspace.save(to: path)
        return (AvenStore(engine: TestEngine(), stateURL: path), directory)
    }
}
