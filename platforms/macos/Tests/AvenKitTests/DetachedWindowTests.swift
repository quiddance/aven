import AppKit
import XCTest
@testable import AvenKit

@MainActor
final class DetachedWindowTests: XCTestCase {
    private func fixture() -> (AvenStore, RegularWindows, AvenStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let primary = AvenStore(engine: TestEngine(), stateURL: directory.appendingPathComponent("workspace.json"))
        let group = RegularWindows(primary: primary)
        primary.navigate("https://example.test/one")
        primary.navigate("https://example.test/two")
        let child = primary.makeRegularWindowStore()
        child.configureTabWindow([], spaceID: primary.space.id)
        group.add(child)
        addTeardownBlock {
            await MainActor.run {
                group.remove(child)
                child.shutdown()
                primary.shutdown()
                try? FileManager.default.removeItem(at: directory)
            }
        }
        return (primary, group, child)
    }

    func testCaptureSwitchRevealsThePageInItsOwningWindow() throws {
        let (primary, group, child) = fixture()
        let tab = try XCTUnwrap(primary.selectedTab)
        let page = try XCTUnwrap(primary.pages[tab.id] as? TestPage)
        page.capturingCamera = true
        XCTAssertTrue(primary.moveTabToWindow(tab.id, to: child))
        group.activate(primary)
        child.librarySection = .downloads
        child.commandBarPresented = true
        primary.librarySection = .media
        let focus = child.focusBrowserRequest
        primary.selectCapture(try XCTUnwrap(primary.deviceCaptures.first))
        XCTAssertNil(child.librarySection)
        XCTAssertFalse(child.commandBarPresented)
        XCTAssertTrue(child.selectedPage === page)
        XCTAssertGreaterThan(child.focusBrowserRequest, focus)
        XCTAssertEqual(primary.librarySection, .media)
    }

    func testDetachedTabKeepsLivePageAndProfileWithoutDuplicatingSidebarMembership() throws {
        let (primary, group, child) = fixture()
        let id = try XCTUnwrap(primary.selectedTab?.id)
        let page = try XCTUnwrap(primary.pages[id])
        let original = primary.workspace
        let profile = primary.profile(forTab: id)
        XCTAssertTrue(primary.moveTabToWindow(id, to: child))
        group.activate(child)
        XCTAssertFalse(child.isPrivate)
        XCTAssertFalse(child.hasSpaceSidebar)
        XCTAssertEqual(child.space.tabs.map(\.id), [id])
        XCTAssertFalse(primary.space.tabs.contains { $0.id == id })
        XCTAssertEqual(primary.workspace.spaces.flatMap(\.tabs).map(\.id), original.spaces.flatMap(\.tabs).map(\.id))
        XCTAssertEqual(child.profile(forTab: id), profile)
        XCTAssertTrue(child.pageForDisplay(id) === page)
        XCTAssertNil(primary.pageForDisplay(id))
        XCTAssertTrue(primary.pages[id] === page)
    }

    func testDroppingBackInsertsAnOrdinaryTabAndNotifiesOnlyAfterTheLastMove() async throws {
        let (primary, group, child) = fixture()
        let ids = primary.space.tabs.map(\.id)
        XCTAssertTrue(primary.moveTabToWindow(ids[0], to: child))
        XCTAssertTrue(primary.moveTabToWindow(ids[1], to: child))
        let empty = expectation(description: "Last transferred tab closes its source window")
        child.tabWindowDidEmpty = { empty.fulfill() }
        XCTAssertTrue(child.moveTabToWindow(ids[0], to: primary))
        XCTAssertEqual(child.windowTabIDs, [ids[1]])
        XCTAssertTrue(child.moveTabToWindow(ids[1], to: primary, before: ids[0]))
        XCTAssertEqual(primary.space.tabs.map(\.id), [ids[1], ids[0]])
        XCTAssertTrue(primary.space.tabs.allSatisfy { !$0.pinned && $0.folderID == nil })
        XCTAssertEqual(child.windowTabIDs, [])
        await fulfillment(of: [empty], timeout: 1)
        _ = group
    }

    func testNewTabsBelongToTheirDetachedWindowAndStateRestoresTheirMembership() throws {
        let (primary, group, child) = fixture()
        let first = try XCTUnwrap(primary.selectedTab?.id)
        XCTAssertTrue(primary.moveTabToWindow(first, to: child))
        child.navigate("https://example.test/three")
        let second = try XCTUnwrap(child.selectedTab?.id)
        XCTAssertEqual(child.windowTabIDs, [first, second])
        XCTAssertFalse(primary.space.tabs.contains { $0.id == second })
        child.performCommand(.previousTab)
        XCTAssertEqual(child.selectedTab?.id, first)
        child.performCommand(.previousTab)
        XCTAssertEqual(child.selectedTab?.id, second, "Window-local cycling must skip tabs owned by the main window")
        child.performCommand(.pinTab)
        XCTAssertFalse(try XCTUnwrap(child.tab(second)).pinned)
        let state = child.regularWindowState(id: UUID(), frame: CGRect(x: 0, y: 0, width: 900, height: 700))
        let decoded = try JSONDecoder().decode(RegularWindowState.self, from: JSONEncoder().encode(state))
        let restored = primary.makeRegularWindowStore(restoring: decoded)
        defer { restored.shutdown() }
        XCTAssertEqual(restored.windowTabIDs, [first, second])
        XCTAssertFalse(restored.isPrivate)
        _ = group
    }

    func testCrossProfileDropKeepsTheOriginalPageProfileAndProtectedBoundaryIsRefused() throws {
        let (primary, group, child) = fixture()
        let id = try XCTUnwrap(primary.selectedTab?.id), profile = primary.profile(forTab: id)
        primary.addProfile(name: "Other")
        let other = try XCTUnwrap(primary.workspace.profiles.last?.id)
        primary.addSpace(name: "Other", profileID: other)
        let targetSpace = primary.space.id
        child.configureTabWindow([], spaceID: targetSpace)
        XCTAssertTrue(primary.moveTabToWindow(id, to: child))
        XCTAssertEqual(child.profile(forTab: id), profile)
        XCTAssertEqual(child.tab(id)?.profileID, profile)
        XCTAssertEqual(child.space.id, targetSpace)
        let privateStore = AvenStore(engine: nil, privateProfile: primary.workspace.profiles[0])
        defer { privateStore.shutdown() }
        XCTAssertFalse(child.canMoveTabToWindow(id, to: privateStore))
        primary.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password, credentialID: UUID())
        primary.selectSpace(primary.workspace.spaces[0].id)
        XCTAssertFalse(child.canMoveTabToWindow(id, to: primary))
        _ = group
    }

    func testClearAndSelectionStayInsideTheWindowAndCloseRespectsPageVeto() throws {
        let (primary, group, child) = fixture()
        let id = try XCTUnwrap(primary.selectedTab?.id)
        XCTAssertTrue(primary.moveTabToWindow(id, to: child))
        let page = try XCTUnwrap(child.pages[id] as? TestPage)
        page.allowsClose = false
        var closed: Bool?
        child.closeTabWindowTabs { closed = $0 }
        XCTAssertEqual(closed, false)
        XCTAssertNotNil(child.tab(id))
        primary.clearTabs(inSpace: primary.space.id)
        XCTAssertNotNil(child.tab(id))
        XCTAssertEqual(child.windowTabIDs, [id])
        _ = group
    }

    func testIncomingAndLocalReorderUseTheActualTabOrder() throws {
        let (primary, group, child) = fixture()
        let ids = primary.space.tabs.map(\.id)
        XCTAssertTrue(primary.moveTabToWindow(ids[0], to: child))
        child.navigate("https://example.test/third")
        let third = try XCTUnwrap(child.selectedTab?.id)
        XCTAssertTrue(primary.moveTabToWindow(ids[1], to: child, before: third))
        XCTAssertEqual(child.space.tabs.map(\.id), [ids[0], ids[1], third])
        XCTAssertTrue(child.placeTab(third, in: .tabs, before: ids[0]))
        XCTAssertEqual(child.space.tabs.map(\.id), [third, ids[0], ids[1]])
        _ = group
    }
}
