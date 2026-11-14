import AvenKit
import XCTest
@testable import AvenUI

final class TabRowMotionTests: XCTestCase {
    func testFollowersFillOnlyTheirOwnStackAndKeepTheirRelativeOrder() {
        let a = UUID(), b = UUID(), c = UUID(), other = UUID()
        let order = TabStackOrder(items: [.tab(a), .tab(b), .tab(c)])
        XCTAssertNil(order.distance(after: b, to: .tab(a)))
        XCTAssertNil(order.distance(after: b, to: .tab(b)))
        XCTAssertEqual(order.distance(after: b, to: .tab(c)), 0)
        XCTAssertEqual(order.distance(after: a, to: .tab(b)), 0)
        XCTAssertEqual(order.distance(after: a, to: .tab(c)), 1)
        XCTAssertNil(order.distance(after: other, to: .tab(c)))
    }

    func testExpandedFolderRowsAndSectionControlsFollowAPin() {
        var space = AvenSpace(name: "Test", profileID: UUID())
        let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
        let folder = AvenFolder(name: "Folder")
        var child = AvenTab(url: URL(string: "https://example.com/child")!, pinned: true); child.folderID = folder.id
        let regular = AvenTab(url: URL(string: "https://example.com/tab")!)
        space.tabs = [pin, regular, child]; space.folders = [folder]
        let order = TabStackOrder(space: space, manager: false)
        XCTAssertEqual(
            order.items,
            [.tab(pin.id), .pinsEnd, .folder(folder.id), .tab(child.id), .divider, .newTab, .tab(regular.id)])
        XCTAssertEqual(order.distance(after: pin.id, to: .folder(folder.id)), 1)
        XCTAssertEqual(order.distance(after: child.id, to: .tab(regular.id)), 2)
        space.folders[0].collapsed = true
        XCTAssertFalse(TabStackOrder(space: space, manager: true).items.contains(.tab(child.id)))
        space.pinsCollapsed = true
        XCTAssertEqual(TabStackOrder(space: space, manager: false).items, [.divider, .newTab, .tab(regular.id)])
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.tab(pin.id)))
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.folder(folder.id)))
    }
}
