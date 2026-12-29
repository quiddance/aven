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

    func testOptionalListsRequireExplicitSelectionAndRoundTrip() throws {
        var policy = try JSONDecoder().decode(
            ContentBlockingPreferences.self,
            from: Data(#"{"blockAds":false,"blockTrackers":false,"germany":"true"}"#.utf8))
        XCTAssertEqual(policy.selectedLists, 0)
        policy.germany = true
        policy.italy = true
        policy.cookieBanners = true
        XCTAssertEqual(policy.selectedLists, 11)
        policy.china = true
        policy.dutch = true
        policy.portuguese = true
        policy.spanish = true
        XCTAssertEqual(policy.selectedLists, 251)
        XCTAssertFalse(policy.blockAds || policy.blockTrackers)
        policy.setProtection(false, for: "news.example")
        XCTAssertEqual(policy.engineExceptions, ["news.example": 1])
        let saved = try JSONEncoder().encode(policy)
        XCTAssertEqual(try JSONDecoder().decode(ContentBlockingPreferences.self, from: saved), policy)
        policy.useStandardProtection()
        XCTAssertEqual(policy.selectedLists, 249)
        XCTAssertFalse(policy.cookieBanners)
        XCTAssertEqual(policy.engineExceptions, ["news.example": 1])
    }
}
