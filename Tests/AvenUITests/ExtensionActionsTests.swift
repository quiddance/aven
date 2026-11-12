import AppKit
import XCTest

@testable import AvenUI

final class ExtensionActionsTests: XCTestCase {
    func testActionSnapshotPreservesBadgeIconAndDisabledState() throws {
        let icon = NSImage(size: NSSize(width: 20, height: 20))
        let id = String(repeating: "a", count: 32)
        let item = try XCTUnwrap(
            ExtensionActionItem([
                "id": id, "name": "Example", "title": "Run Example", "icon": icon,
                "badge": "12", "enabled": false,
            ]))
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.title, "Run Example")
        XCTAssertTrue(item.icon === icon)
        XCTAssertEqual(item.badge, "12")
        XCTAssertFalse(item.enabled)
        let fallback = try XCTUnwrap(ExtensionActionItem(["id": id, "name": "Example"]))
        XCTAssertEqual(fallback.title, "Example")
        XCTAssertFalse(fallback.enabled)
        XCTAssertTrue(fallback.badge.isEmpty)
    }

    func testMalformedActionSnapshotsCannotCreateClickableTiles() {
        for id in ["", "abc", String(repeating: "q", count: 32), String(repeating: "é", count: 32)] {
            XCTAssertNil(ExtensionActionItem(["id": id, "name": "Example", "enabled": true]))
        }
        XCTAssertNil(ExtensionActionItem(["id": String(repeating: "a", count: 32), "name": ""]))
        XCTAssertNil(ExtensionActionItem(["id": String(repeating: "a", count: 32)]))
    }
}
