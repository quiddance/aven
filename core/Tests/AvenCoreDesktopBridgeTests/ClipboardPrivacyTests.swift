import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopClipboardPrivacyTests: XCTestCase {
    func testClipboardPolicyUsesSharedRulesAndFailsClosed() {
        func lifetime(_ text: String) -> Double {
            text.withCString { desktopClipboardTemporaryLifetime($0, UInt64(text.utf8.count)) }
        }
        XCTAssertEqual(desktopClipboardTemporaryLifetime(nil, 0), 120)
        XCTAssertEqual(lifetime("person@example.test"), 120)
        XCTAssertEqual(lifetime("Ordinary copied paragraph"), 0)
        XCTAssertEqual(lifetime(String(repeating: "a", count: 262_145)), 120)
        let invalid: [CChar] = [-1]
        XCTAssertEqual(invalid.withUnsafeBufferPointer { desktopClipboardTemporaryLifetime($0.baseAddress, 1) }, 120)
        let short: [CChar] = [65]
        XCTAssertEqual(
            short.withUnsafeBufferPointer { desktopClipboardTemporaryLifetime($0.baseAddress, UInt64.max) }, 120)
    }
}
