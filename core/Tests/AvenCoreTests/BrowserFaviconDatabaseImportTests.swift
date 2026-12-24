import AvenCore
import Foundation
import XCTest

final class BrowserFaviconDatabaseImportTests: XCTestCase {
    private typealias Plan = BrowserFaviconDatabaseImport

    func testOnlyWebTargetsConsumeTheBudgetAndRepeatedImagesAreCharged() throws {
        let a = try XCTUnwrap(URL(string: "https://example.test/It's?one"))
        let b = try XCTUnwrap(URL(string: "https://example.test/two"))
        let c = try XCTUnwrap(URL(string: "https://example.test/three"))
        let local = URL(fileURLWithPath: "/not-read")
        let user = try XCTUnwrap(URL(string: "https://name@example.test/"))
        XCTAssertNil(Plan(format: .chromium, urls: [local, user]))
        let plan = try XCTUnwrap(Plan(format: .chromium, urls: [local, user, a, b, c]))
        var keys = [String]()
        var decoded = [Data]()
        let image = Data([9, 10])
        let result = plan.read(
            byteLimit: 4,
            candidates: { query, key in
                XCTAssertTrue(query.contains("m.page_url COLLATE BINARY = ?"))
                XCTAssertTrue(query.contains("ORDER BY ABS(b.width - 32)"))
                XCTAssertFalse(query.contains(key))
                keys.append(key)
                return [Data(), Data(repeating: 0, count: 32_769), Data([1]), Data([2])]
            },
            png: { raw in
                decoded.append(raw)
                return raw == Data([2]) ? image : nil
            })
        XCTAssertEqual(keys, [a.absoluteString, c.absoluteString])
        XCTAssertEqual(decoded, [Data([1]), Data([2]), Data([1])])
        XCTAssertEqual(result, [a: image, c: image])
    }

    func testGeckoReadsOnlyTheFirstValidIDForAnExactImportedAddress() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/Page?q=1"))
        let other = try XCTUnwrap(URL(string: "https://example.test/Page?q=2"))
        var plan = try XCTUnwrap(Plan(format: .gecko, urls: [url, other]))
        plan.addPage(id: 0, address: url.absoluteString)
        plan.addPage(id: 4, address: "https://example.test/page?q=1")
        plan.addPage(id: 5, address: url.absoluteString)
        plan.addPage(id: 6, address: url.absoluteString)
        let image = Data([42])
        let images = plan.read(
            byteLimit: 4,
            candidates: { query, key in
                XCTAssertTrue(query.contains("m.page_id = ?"))
                XCTAssertEqual(key, "5")
                return [image]
            }, png: { $0 })
        XCTAssertEqual(images, [url: image])
        XCTAssertTrue(plan.read(byteLimit: 4, candidates: { _, _ in [image] }, png: { _ in nil }).isEmpty)
    }
}
