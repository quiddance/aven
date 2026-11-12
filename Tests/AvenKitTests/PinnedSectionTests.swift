import Foundation
import XCTest

@testable import AvenKit

final class PinnedSectionTests: XCTestCase {
    func testLegacyOrMalformedDisclosureStateDoesNotPreventRestoringTabs() throws {
        var workspace = Workspace()
        workspace.spaces[0].tabs = [AvenTab(url: URL(string: "https://example.com")!, pinned: true)]
        workspace.spaces[0].pinsCollapsed = true
        let data = try JSONEncoder().encode(workspace)
        XCTAssertTrue(try JSONDecoder().decode(Workspace.self, from: data).spaces[0].pinsCollapsed)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var spaces = try XCTUnwrap(object["spaces"] as? [[String: Any]])
        for value in [nil, "invalid", 42] as [Any?] {
            spaces[0]["pinsCollapsed"] = value
            object["spaces"] = spaces
            let restored = try JSONDecoder().decode(
                Workspace.self, from: JSONSerialization.data(withJSONObject: object))
            XCTAssertFalse(restored.spaces[0].pinsCollapsed)
            XCTAssertEqual(restored.spaces[0].tabs, workspace.spaces[0].tabs)
            XCTAssertNoThrow(try restored.validate())
        }
    }

    @MainActor
    func testDisclosurePersistsPerSpaceAndShortcutsFollowVisibleTabs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: state)
        defer { store.shutdown() }
        let folder = AvenFolder(name: "Projects")
        var essential = AvenTab(url: URL(string: "https://example.com/essential")!, pinned: true)
        essential.essential = true
        let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
        var child = AvenTab(url: URL(string: "https://example.com/child")!, pinned: true)
        child.folderID = folder.id
        let regular = AvenTab(url: URL(string: "https://example.com/regular")!)
        store.workspace.spaces[0].tabs = [essential, pin, child, regular]
        store.workspace.spaces[0].folders = [folder]
        store.workspace.spaces[0].selectedTabID = regular.id
        let other = AvenSpace(name: "Other", profileID: store.space.profileID)
        store.workspace.spaces.append(other)
        let tabs = store.space.tabs
        let expanded = [essential.id, pin.id, child.id, regular.id]
        XCTAssertEqual(store.sidebarTabIDs, expanded)

        store.togglePinnedSection()
        XCTAssertTrue(store.space.pinsCollapsed)
        XCTAssertFalse(store.workspace.spaces[1].pinsCollapsed)
        XCTAssertEqual(store.sidebarTabIDs, [essential.id, regular.id])
        XCTAssertEqual(store.selectedTab?.id, regular.id)
        XCTAssertEqual(store.space.tabs, tabs)
        XCTAssertEqual(try Workspace.load(from: state), store.workspace)

        store.togglePinnedSection()
        XCTAssertEqual(store.sidebarTabIDs, expanded)
        store.togglePinnedSection(inSpace: other.id)
        XCTAssertFalse(store.space.pinsCollapsed)
        XCTAssertTrue(store.workspace.spaces[1].pinsCollapsed)
        let before = store.workspace
        store.togglePinnedSection(inSpace: UUID())
        XCTAssertEqual(store.workspace, before)
        XCTAssertEqual(try Workspace.load(from: state), before)
    }
}
