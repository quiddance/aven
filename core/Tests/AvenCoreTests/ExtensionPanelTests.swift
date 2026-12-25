import Foundation
import XCTest
@testable import AvenCore

final class ExtensionPanelTests: XCTestCase {
    func testToolbarToggleRequiresTheSameOwner() {
        typealias Target = ExtensionPanelTarget<Int>
        let space = UUID()
        let tab = UUID()
        let profile = UUID()
        let target = Target(space: space, profile: profile, tab: tab, page: 1)
        XCTAssertEqual(target.toggle("a", current: target, openTarget: nil, openID: nil), .present)
        XCTAssertEqual(target.toggle("a", current: target, openTarget: target, openID: "a"), .dismiss)
        XCTAssertEqual(target.toggle("a", current: target, openTarget: target, openID: "b"), .present)
        for other in [
            Target(space: UUID(), profile: profile, tab: tab, page: 1),
            Target(space: space, profile: UUID(), tab: tab, page: 1),
            Target(space: space, profile: profile, tab: UUID(), page: 1),
            Target(space: space, profile: profile, tab: tab, page: 2),
        ] {
            XCTAssertEqual(target.toggle("a", current: other, openTarget: other, openID: "a"), .discard)
            XCTAssertEqual(target.toggle("a", current: target, openTarget: other, openID: "a"), .present)
        }
        XCTAssertEqual(target.toggle("a", current: nil, openTarget: target, openID: "a"), .discard)
    }
}
