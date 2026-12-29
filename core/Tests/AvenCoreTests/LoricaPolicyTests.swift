import Foundation
import XCTest

@testable import AvenCore

final class LoricaPolicyTests: XCTestCase {
    func testMigrationAndStandardKeepExplicitOverrides() throws {
        var policy = try JSONDecoder().decode(
            ContentBlockingPreferences.self,
            from: Data(#"{"blockAds":false,"blockTrackers":true}"#.utf8))
        XCTAssertTrue(policy.hideElements)
        policy.replaceException(.init(host: "site.example", allowAds: true))
        policy.setProtection(false, for: "site.example")
        XCTAssertEqual(policy.engineExceptions, ["site.example": 3])
        policy.setProtection(true, for: "site.example")
        XCTAssertEqual(policy.engineExceptions, ["site.example": 1])
        policy.hideElements = false
        let saved = try JSONEncoder().encode(policy)
        XCTAssertEqual(try JSONDecoder().decode(ContentBlockingPreferences.self, from: saved), policy)
        policy.useStandardProtection()
        XCTAssertTrue(policy.blockAds && policy.blockTrackers && policy.hideElements)
        XCTAssertEqual(policy.engineExceptions, ["site.example": 1])
        policy.setProtection(true, for: "site.example")
        XCTAssertTrue(policy.exceptions.isEmpty)
    }
}
