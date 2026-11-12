import AvenBridge
import Foundation
import XCTest

@testable import AvenUI

final class ConnectionSecurityTests: XCTestCase {
    func testAddressWarningUsesTransportAndActualSecurityState() {
        for security in [AVConnectionSecurity.unknown, .secure, .warning, .dangerous] {
            XCTAssertTrue(security.isInsecure(for: URL(string: "http://example.com")))
            XCTAssertTrue(security.isInsecure(for: URL(string: "http://localhost:8080")))
            for address in ["about:blank", "chrome://settings", "file:///tmp/page.html", "spotify://track/1"] {
                XCTAssertFalse(security.isInsecure(for: URL(string: address)))
            }
            XCTAssertFalse(security.isInsecure(for: nil))
        }
        let https = URL(string: "https://example.com")
        XCTAssertFalse(AVConnectionSecurity.unknown.isInsecure(for: https))
        XCTAssertFalse(AVConnectionSecurity.secure.isInsecure(for: https))
        XCTAssertTrue(AVConnectionSecurity.warning.isInsecure(for: https))
        XCTAssertTrue(AVConnectionSecurity.dangerous.isInsecure(for: https))
    }
}
