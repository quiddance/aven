import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceProtectionPolicyTests: XCTestCase {
    func testPasswordsAndPasscodesUseSharedCharacterPolicy() {
        func valid(_ value: String) -> Bool {
            value.withCString { desktopSpaceSecretIsValid($0, UInt64(value.utf8.count)) == 1 }
        }
        XCTAssertTrue(valid("123456"))
        XCTAssertTrue(valid("123456789012"))
        XCTAssertFalse(valid("12345"))
        XCTAssertFalse(valid("1234567890123"))
        XCTAssertTrue(valid("eightchars"))
        XCTAssertFalse(valid("short"))
        XCTAssertTrue(valid(String(repeating: "e\u{301}", count: 8)))
        XCTAssertFalse(valid(String(repeating: "e\u{301}", count: 7)))
        XCTAssertTrue(valid(String(repeating: "👩‍👩‍👧‍👦", count: 8)))
        XCTAssertFalse(valid(String(repeating: "👩‍👩‍👧‍👦", count: 7)))
        XCTAssertTrue(valid(String(repeating: "a", count: 1024)))
        XCTAssertFalse(valid(String(repeating: "a", count: 1025)))
    }

    func testBoundedABIRejectsMalformedAndOversizedInput() {
        XCTAssertEqual(desktopSpaceSecretIsValid(nil, 0), 0)
        let malformed: [CChar] = [-1]
        XCTAssertEqual(malformed.withUnsafeBufferPointer { desktopSpaceSecretIsValid($0.baseAddress, 1) }, 0)
        let short: [CChar] = [65]
        XCTAssertEqual(
            short.withUnsafeBufferPointer { desktopSpaceSecretIsValid($0.baseAddress, UInt64.max) }, 0)
    }

    func testPasswordRetryScheduleIsBounded() {
        for failures in 0...4 { XCTAssertEqual(desktopSpaceRetrySeconds(UInt32(failures)), 0) }
        XCTAssertEqual((5...10).map { desktopSpaceRetrySeconds(UInt32($0)) }, [30, 60, 120, 240, 480, 900])
        XCTAssertEqual(desktopSpaceRetrySeconds(UInt32.max), 900)
    }
}
