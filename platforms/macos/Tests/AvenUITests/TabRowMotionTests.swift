import AvenKit
import XCTest
@testable import AvenUI

final class TabRowMotionTests: XCTestCase {
    func testFolderRowsAndSectionControlsKeepTheirOrder() {
        var space = AvenSpace(name: "Test", profileID: UUID())
        let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
        let folder = AvenFolder(name: "Folder")
        var child = AvenTab(url: URL(string: "https://example.com/child")!, pinned: true); child.folderID = folder.id
        let regular = AvenTab(url: URL(string: "https://example.com/tab")!)
        space.tabs = [pin, regular, child]; space.folders = [folder]
        let order = TabStackOrder(space: space, manager: false)
        XCTAssertEqual(
            order.items,
            [.tab(pin.id), .folder(folder.id), .tab(child.id), .pinsEnd, .divider, .newTab, .tab(regular.id)])
        space.folders[0].collapsed = true
        XCTAssertFalse(TabStackOrder(space: space, manager: true).items.contains(.tab(child.id)))
        space.pinsCollapsed = true
        XCTAssertEqual(TabStackOrder(space: space, manager: false).items, [.divider, .newTab, .tab(regular.id)])
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.tab(pin.id)))
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.folder(folder.id)))
    }
}
