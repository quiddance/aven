import AvenCore
import Foundation
import XCTest

final class QuickViewLinkTests: XCTestCase {
    func testOnlyUnmodifiedWebLinksCanReuseAQuickView() throws {
        let source = UUID()
        let preview = AuxiliarySessionKind.quickView(source: source)
        let glance = AuxiliarySessionKind.glance(source: source)
        for address in ["https://example.test/page", "http://other.test:8080/"] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertTrue(preview.reusesNewTabLink(url, modified: false))
            XCTAssertFalse(preview.reusesNewTabLink(url, modified: true))
            XCTAssertFalse(glance.reusesNewTabLink(url, modified: false))
        }
        for address in ["https:page", "file:///tmp/example", "mailto:help@example.test", "about:blank"] {
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertFalse(preview.reusesNewTabLink(url, modified: false))
        }
    }
}
