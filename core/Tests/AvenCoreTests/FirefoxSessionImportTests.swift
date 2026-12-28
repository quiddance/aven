import Foundation
import XCTest

@testable import AvenCore

final class FirefoxSessionImportTests: XCTestCase {
    private let regular = ["entries": [["url": "https://regular.example.test/"]]]

    private func data(_ windows: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["windows": windows])
    }

    func testSelectedEntryOnlyAndFirstAppearanceOrderAcrossContainersAndWindows() throws {
        let json = #"""
            {"windows":[
                {"name":" First ","groups":[{"id":"g","name":" Projects "}],"tabs":[
                    {"groupId":"g","userContextId":4,"pinned":true,"index":2,
                     "originAttributes":{"userContextId":4,"privateBrowsingId":0},
                     "entries":[{"url":"https://past.example.test/"},
                        {"url":"https://work.example.test/1","title":" Page ","userContextId":4},
                        {"url":"https://forward.example.test/"}]},
                    {"groupId":"g","entries":[{"url":"http://other.example.test/"}]},
                    {"userContextId":4,"entries":[{"url":"https://ungrouped.example.test/"}]},
                    {"groupId":"g","userContextId":4,"entries":[{},{"url":"https://work.example.test/2"}]}
                ]},
                {"tabs":[{"groupId":"g","userContextId":4,"entries":[{"url":"https://again.example.test/"}]}]}
            ]}
            """#
        let result = try FirefoxSessionImport(data: Data(json.utf8)).organization
        XCTAssertEqual(result.skipped, 0)
        XCTAssertEqual(result.spaces.map(\.profile), ["4", "0", "4", "4"])
        XCTAssertEqual(
            result.spaces.map(\.space.name), ["First · Projects", "First · Projects", "First", "Window 2 · Group 1"])
        XCTAssertEqual(result.spaces.map(\.space.tabs.count), [2, 1, 1, 1])
        let tabs = try XCTUnwrap(result.spaces.first?.space.tabs)
        XCTAssertEqual(tabs.map(\.url.absoluteString), ["https://work.example.test/1", "https://work.example.test/2"])
        XCTAssertEqual(tabs.map(\.title), ["Page", "work.example.test"])
        XCTAssertEqual(tabs.map(\.pinned), [true, false])
        XCTAssertEqual(tabs.first?.pinnedURL, tabs.first?.url)
    }

    func testPrivateOrAmbiguousIndicatorsFailClosedAtEveryLevel() throws {
        let rejected: [[String: Any]] = [
            ["isPrivate": true], ["isPrivate": 0], ["isPrivate": NSNull()],
            ["privateBrowsingId": 1], ["privateBrowsingId": false], ["originAttributes": "invalid"],
            ["originAttributes": ["privateBrowsingId": 1]], ["originAttributes": ["privateBrowsingId": "0"]],
            ["originAttributes": ["userContextId": 8]], ["userContextId": -1], ["userContextId": true],
            ["userContextId": 1_000_001], ["userContextId": NSNull()],
        ]
        for flag in rejected {
            var root = flag
            root["windows"] = [["tabs": [regular]]]
            XCTAssertThrowsError(try FirefoxSessionImport(data: JSONSerialization.data(withJSONObject: root)))
            var window = flag, tab = flag, entry = flag
            window["tabs"] = [regular, regular]
            tab["entries"] = regular["entries"]
            entry["url"] = "https://excluded.example.test/"
            let fixture = try data([window, ["tabs": [tab, ["entries": [entry]], regular] as [Any]]])
            let result = try FirefoxSessionImport(data: fixture).organization
            XCTAssertEqual(result.skipped, 4)
            XCTAssertEqual(result.spaces.flatMap(\.space.tabs).map(\.title), ["regular.example.test"])
        }
    }

    func testExcludedGroupHidesItsTabsEvenWithConflictingNamesInEitherOrder() throws {
        let json = #"""
            {"windows":[
                {"groups":[
                    {"id":"a","name":"Visible name"},{"id":"a","isPrivate":true},
                    {"id":"b","privateBrowsingId":"0"},{"id":"b","name":"Later name"},
                    {"id":"c","originAttributes":{"privateBrowsingId":1}}
                ],"tabs":[
                    {"groupId":"a","entries":[{"url":"https://hidden-a.example.test/","title":"Private"}]},
                    {"groupId":"b","entries":[{"url":"https://hidden-b.example.test/"}]},
                    {"groupId":"c","userContextId":2,"entries":[{"url":"https://hidden-c.example.test/"}]},
                    {"entries":[{"url":"https://visible.example.test/"}]}
                ]},
                {"tabs":[{"groupId":"a","entries":[{"url":"https://other.example.test/"}]}]}
            ]}
            """#
        let result = try FirefoxSessionImport(data: Data(json.utf8)).organization
        XCTAssertEqual(result.skipped, 3)
        XCTAssertEqual(result.spaces.map(\.space.name), ["Window 1", "Window 2 · Group 1"])
        XCTAssertEqual(
            result.spaces.flatMap(\.space.tabs).map(\.title), ["visible.example.test", "other.example.test"])
        XCTAssertEqual(result.profileIDs, ["0"])
    }

    func testSkipsUnsupportedTabsWithoutFallingBackToHistoryOrClosedWindows() throws {
        let json = #"""
            {"windows":[{"tabs":[
                null, {}, {"entries":[]}, {"entries":[42]},
                {"entries":[{"url":"https://earlier.example.test/"},{"url":"file:///unsupported"}],"index":2},
                {"entries":[{"url":"https://example.test/"}],"index":0},
                {"entries":[{"url":"https://example.test/"}],"index":2},
                {"entries":[{"url":"https://example.test/"}],"index":true},
                {"entries":[{"url":"https://user@example.test/"}]},
                {"entries":[{"url":"about:home"}]},
                {"entries":[{"url":"https://example.test/","userContextId":4}],"userContextId":5},
                {"entries":[{"url":"https://regular.example.test/"}],"isPrivate":false}
            ],"_closedTabs":[{"state":{"entries":[{"url":"https://closed.example.test/"}]}}]}],
            "_closedWindows":[{"tabs":[{"entries":[{"url":"https://closed.example.test/"}]}]}]}
            """#
        let result = try FirefoxSessionImport(data: Data(json.utf8)).organization
        XCTAssertEqual(result.skipped, 11)
        XCTAssertEqual(result.spaces.flatMap(\.space.tabs).map(\.title), ["regular.example.test"])
    }

    func testSkipsProtectedQueryAndFragmentButPreservesOrdinaryLinks() throws {
        let safe = "https://search.example.test/?q=work%20items#second"
        let tabs = [
            safe, "https://example.test/?access%5Ftoken=example", "https://example.test/#sessionid=example",
            "https://example.test/?X-Amz-Signature=example", "https://example.test/#/login?code=example",
        ].map {
            ["entries": [["url": $0]]]
        }
        let result = try FirefoxSessionImport(data: data([["tabs": tabs]])).organization
        XCTAssertEqual(result.skipped, 4)
        XCTAssertEqual(result.spaces.flatMap(\.space.tabs).map(\.url.absoluteString), [safe])
    }

    func testBoundedCompressedInputAndMalformedSnapshots() throws {
        let json = try data([["tabs": [regular]]])
        let length = try XCTUnwrap(UInt8(exactly: json.count))
        var compressed = Data("mozLz40\0".utf8)
        compressed.append(contentsOf: [length, 0, 0, 0, 0xf0, length - 15])
        compressed.append(json)
        let result = try FirefoxSessionImport(data: compressed).organization
        XCTAssertEqual(result.spaces.flatMap(\.space.tabs).map(\.title), ["regular.example.test"])
        XCTAssertThrowsError(try FirefoxSessionImport(data: compressed.dropLast()))
        XCTAssertThrowsError(try FirefoxSessionImport(data: Data("{}".utf8)))
        XCTAssertThrowsError(try FirefoxSessionImport(data: data([["tabs": [regular], "isPrivate": true]])))
    }

    func testLimitsApplyBeforeFilteringOrExpansion() throws {
        let entries = try XCTUnwrap(regular["entries"])
        let contexts: [[String: Any]] = (0...256).map { ["entries": entries, "userContextId": $0] }
        let tooManyTabs = Array(repeating: NSNull(), count: 10_000)
        let files = [
            try data([["tabs": contexts]]),
            try data([["tabs": tooManyTabs], ["tabs": tooManyTabs, "isPrivate": true], ["tabs": [regular]]]),
            try data(Array(repeating: ["tabs": [regular]], count: 257)),
            Data(count: BookmarkImport.maximumFileSize + 1),
            Data("mozLz40\0".utf8) + Data([1, 0, 0, 4, 0]),
        ]
        for file in files {
            XCTAssertThrowsError(try FirefoxSessionImport(data: file)) { error in
                XCTAssertEqual(error as? WorkspaceMigrationError, .oversizedFile)
            }
        }
    }
}
