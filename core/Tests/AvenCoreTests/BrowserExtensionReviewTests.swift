import Foundation
import XCTest

@testable import AvenCore

final class BrowserExtensionReviewTests: XCTestCase {
    private let id = String(repeating: "a", count: 32)

    func testStoreEligibilityAndSafeLabels() throws {
        func entry(_ name: String, location: Int = 1) -> [String: Any] {
            ["manifest": ["name": name], "location": location, "from_webstore": true]
        }
        let unavailable = String(repeating: "b", count: 32)
        let external = String(repeating: "c", count: 32)
        let metadata: [String: [String: Any]] = [
            id: entry("https://example.invalid/?hidden"),
            unavailable: entry("Unpacked", location: 4),
            external: [
                "manifest": ["name": "External", "update_url": "https://example.invalid"],
                "location": 1, "from_webstore": true,
            ],
            String(repeating: "d", count: 32): entry("Component", location: 5),
            String(repeating: "e", count: 32): ["manifest": ["theme": [:] as [String: String]]],
            "../outside": entry("Invalid"),
        ]
        let rows = ChromiumExtensionMetadata.listings(metadata)
        XCTAssertEqual(rows.map(\.id), [id, unavailable, external])
        XCTAssertEqual(rows.map(\.storeEligible), [true, false, false])
        XCTAssertEqual(rows.first?.listingName, id)
        XCTAssertEqual(rows.first?.stateKnown, false)
        XCTAssertNil(ChromiumExtensionMetadata.entries(in: Data("{".utf8)))
        XCTAssertNil(ChromiumExtensionMetadata.entries(in: Data(count: 16 * 1024 * 1024 + 1)))
    }

    func testSourceStatusPreservesMacDisabledFlag() throws {
        let cases: [([String: Any], Bool, Bool)] = [
            (["disable_reasons": []], false, true), (["disable_reasons": [1]], true, true),
            (["state": 0, "disable_reasons": 0], true, true), (["state": 1, "disable_reasons": 8], true, true),
            ([:], false, false), (["disable_reasons": ["invalid"]], true, false),
        ]
        for (fields, disabled, known) in cases {
            var item = fields
            item["manifest"] = ["name": "Fixture"]
            let listing = try XCTUnwrap(ChromiumExtensionMetadata.listings([id: item]).first)
            XCTAssertEqual(listing.disabled, disabled)
            XCTAssertEqual(listing.stateKnown, known)
        }
    }

    func testSelectionOnlyAddsReviewedStorePagesInTheirProfile() throws {
        let listed = ChromiumExtensionMetadata.listings([
            id: [
                "manifest": ["name": "Fixture"], "location": 1, "from_webstore": true,
                "disable_reasons": [8],
            ],
            String(repeating: "b", count: 32): ["manifest": ["name": "Managed"], "location": 3],
        ])
        XCTAssertEqual(listed.first?.disabled, true)
        let first = UUID(), second = UUID()
        let spaces = [AvenSpace(name: "A", profileID: first), AvenSpace(name: "B", profileID: second)]
        var review = BrowserExtensionReview()
        XCTAssertTrue(review.append(listed, to: first))
        XCTAssertFalse(review.append(listed, to: first))
        XCTAssertTrue(review.append(listed, to: second))
        XCTAssertEqual(review.applying(to: spaces), spaces)
        XCTAssertTrue(review.select([2], in: spaces))
        for invalid: [Int32] in [[-1], [4], [1], [0, 0], [0, 3]] {
            XCTAssertFalse(review.select(invalid, in: spaces))
        }
        XCTAssertNil(review.applying(to: [spaces[0]]))
        let result = try XCTUnwrap(review.applying(to: spaces))
        XCTAssertEqual(result.first, spaces.first)
        XCTAssertEqual(result.last?.tabs.map(\.url.absoluteString), ["https://chromewebstore.google.com/detail/\(id)"])
        XCTAssertEqual(result.last?.tabs.first?.pinned, false)
        XCTAssertEqual(result.last?.selectedTabID, spaces.last?.selectedTabID)
        XCTAssertTrue(review.select([0, 2], in: spaces))
        XCTAssertEqual(review.applying(to: spaces)?.map(\.tabs.count), [1, 1])
        XCTAssertTrue(review.select([], in: spaces))
        XCTAssertEqual(review.applying(to: spaces), spaces)
        XCTAssertFalse(review.append(Array(repeating: listed[0], count: 257), to: UUID()))
    }
}
