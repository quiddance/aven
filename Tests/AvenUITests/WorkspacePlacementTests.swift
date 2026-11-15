import AvenBrowser
import AvenCore
import XCTest

final class WorkspacePlacementTests: XCTestCase {
    func testAStaleOrDifferentSectionAnchorDoesNotBecomeAnAppend() throws {
        var workspace = Workspace()
        let id = workspace.selectedSpaceID
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let moving = AvenTab(url: url)
        let anchor = AvenTab(url: url)
        workspace.spaces[0].tabs = [moving, anchor]
        let intent = WorkspacePlacement(space: id, placement: .tabs, before: anchor.id)
        XCTAssertTrue(intent.isAvailable(for: moving.id, in: workspace))
        workspace.spaces[0].tabs[1].pinned = true
        XCTAssertFalse(intent.isAvailable(for: moving.id, in: workspace))
        workspace.spaces[0].tabs.removeLast()
        XCTAssertFalse(intent.isAvailable(for: moving.id, in: workspace))
    }

    func testSourcePlacementUsesSpaceAndSectionWithoutTrackingUnrelatedOrder() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let moving = AvenTab(url: url)
        let neighbor = AvenTab(url: url)
        let space = workspace.selectedSpaceID
        workspace.spaces[0].tabs = [moving, neighbor]
        let original = WorkspacePlacement(space: space, placement: .tabs)
        XCTAssertEqual(WorkspacePlacement.source(of: moving.id, in: workspace), original)
        workspace.spaces[0].tabs.swapAt(0, 1)
        XCTAssertEqual(WorkspacePlacement.source(of: moving.id, in: workspace), original)
        workspace.spaces[0].tabs[1].pinned = true
        XCTAssertEqual(WorkspacePlacement.source(of: moving.id, in: workspace), .init(space: space, placement: .pins))
        workspace.spaces[0].tabs.removeLast()
        XCTAssertNil(WorkspacePlacement.source(of: moving.id, in: workspace))
    }

    func testMoveUpAndDownPreserveTheEssentialsSection() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        let items = (0..<3).map { _ in AvenTab(url: url, pinned: true) }
        workspace.spaces[0].tabs = items.map {
            var tab = $0
            tab.essential = true
            return tab
        }
        let space = workspace.spaces[0]
        let earlier = try XCTUnwrap(WorkspacePlacement.reorder(space.tabs[1], by: -1, in: space))
        XCTAssertEqual(earlier.placement, .essentials)
        XCTAssertEqual(earlier.before, items[0].id)
        let later = try XCTUnwrap(WorkspacePlacement.reorder(space.tabs[1], by: 1, in: space))
        XCTAssertEqual(later.placement, .essentials)
        XCTAssertNil(later.before)
        XCTAssertTrue(later.isAvailable(for: items[1].id, in: workspace))
    }
}
