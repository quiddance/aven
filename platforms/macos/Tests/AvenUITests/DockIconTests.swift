import AppKit
import XCTest
@testable import AvenUI

final class DockIconTests: XCTestCase {
    func testSelectedIconIsAvailableToTheDockAfterQuit() {
        let domain = "dev.aven.icon-test." + UUID().uuidString
        let suite = domain as CFString
        let key = "variant" as CFString
        defer {
            CFPreferencesSetAppValue(key, nil, suite)
            CFPreferencesAppSynchronize(suite)
        }
        for name in ["cobalt", "cobalt", "midnight", "ember", "ivory"] {
            XCTAssertTrue(DockIconChoice.publish(name, domain: domain))
            XCTAssertEqual(CFPreferencesCopyAppValue(key, suite) as? String, name)
        }
    }
}
