import AvenCore
import Foundation
@testable import AvenWebKit
import WebKit
import XCTest

final class WebKitBlockingRulesTests: XCTestCase {
    func testHostOnlyRuleMatchesAuthorityAndSubdomainsWithoutMatchingPathsOrSiblingHosts() throws {
        let rule = try XCTUnwrap(WebKitBlockingRules.convert("||tracker.example^$script").first)
        let expression = try NSRegularExpression(
            pattern: rule.trigger.urlFilter, options: rule.trigger.caseSensitive == true ? [] : [.caseInsensitive])
        let hits = ["https://tracker.example/a", "http://sub.tracker.example:8080/a"]
        let misses = [
            "https://nottracker.example/a", "https://tracker.example.net/a",
            "https://clean.example/tracker.example/a", "https://clean.example/?host=tracker.example/",
            "https://tracker.example@clean.example/a",
        ]
        for address in hits { XCTAssertTrue(matches(expression, address), address) }
        for address in misses { XCTAssertFalse(matches(expression, address), address) }
    }

    func testExactSiteExceptionsExcludeSubdomainsCredentialsDecoysAndOtherSchemes() throws {
        let host = try XCTUnwrap(SiteBlockingException.normalizedHost("HTTPS://BÜCHER.DE.:8443/path"))
        let expression = try NSRegularExpression(pattern: WebKitBlockingRules.exactHost(host))
        XCTAssertTrue(matches(expression, "https://xn--bcher-kva.de:8443/first"))
        XCTAssertTrue(matches(expression, "http://xn--bcher-kva.de./first"))
        XCTAssertFalse(matches(expression, "https://sub.xn--bcher-kva.de:8443/first"))
        XCTAssertFalse(matches(expression, "https://xn--bcher-kva.de@other.example/"))
        XCTAssertFalse(matches(expression, "https://other.example/?host=xn--bcher-kva.de/"))
        XCTAssertFalse(matches(expression, "ftp://xn--bcher-kva.de/"))
    }

    func testHostPathFiltersAcceptPortsAndFullyQualifiedHosts() throws {
        let patterns = [
            (
                "||example.com/counter.js", "http://cdn.example.com.:8080/counter.js",
                "http://example.com.evil/counter.js"
            ),
            (
                "||example.com:8080/counter.js", "http://example.com.:8080/counter.js",
                "http://example.com:8081/counter.js"
            ),
        ]
        for (rule, hit, miss) in patterns {
            let expression = try NSRegularExpression(
                pattern: XCTUnwrap(WebKitBlockingRules.convert(Substring(rule)).first).trigger.urlFilter)
            XCTAssertTrue(matches(expression, hit), rule)
            XCTAssertFalse(matches(expression, miss), rule)
        }
    }

    func testScopedFiltersUseFrameOriginsAndTransportTypes() throws {
        let positive = try XCTUnwrap(WebKitBlockingRules.convert("/metric.js$xmlhttprequest,domain=example.com").first)
        let negative = try XCTUnwrap(WebKitBlockingRules.convert("/metric.js$ping,domain=~example.com").first)
        XCTAssertEqual(positive.trigger.resourceTypes, ["fetch"])
        XCTAssertEqual(negative.trigger.resourceTypes, ["ping"])
        let include = try XCTUnwrap(positive.trigger.ifFrameURL?.first)
        XCTAssertEqual(negative.trigger.unlessFrameURL, [include])
        XCTAssertNil(positive.trigger.ifTopURL)
        XCTAssertTrue(matches(try NSRegularExpression(pattern: include), "http://sub.example.com.:8080/test"))
        XCTAssertFalse(matches(try NSRegularExpression(pattern: include), "http://clean.example/host/example.com/"))
        XCTAssertTrue(WebKitBlockingRules.convert("/frame.js$subdocument,domain=example.com").isEmpty)
    }

    func testDocumentTypesRemainUnfilteredAndAllowRulesRepeatOnlyWithinTheirCategory() throws {
        let source = """
            ||ad.example^
            ||another.example^$script
            @@||ad.example/useful.js$script
            ||ad.example^$document
            ||ad.example^$removeparam=key
            example.com##.sponsored
            """
        let translated = WebKitBlockingRules.translate(source)
        XCTAssertEqual(translated.blocks.count, 2)
        XCTAssertTrue(translated.blocks[0].trigger.resourceTypes?.contains("document") == true)
        XCTAssertEqual(translated.exceptions.count, 1)
        var preferences = ContentBlockingPreferences()
        preferences.replaceException(SiteBlockingException(host: "one.example", allowAds: true))
        let ads = WebKitBlockingRules.Category.easylist.allowedHosts(in: preferences)
        let trackers = WebKitBlockingRules.Category.easyprivacy.allowedHosts(in: preferences)
        XCTAssertEqual(ads, ["one.example"])
        XCTAssertTrue(trackers.isEmpty)
        let lists = translated.chunks(allowing: ads, chunkSize: 1)
        XCTAssertEqual(lists.count, 2)
        for list in lists {
            XCTAssertEqual(list.last?.trigger.ifTopURL, [WebKitBlockingRules.exactHost("one.example")])
            XCTAssertEqual(list.dropLast().last?.trigger.loadContexts, ["top-frame"])
            XCTAssertEqual(list.dropLast().last?.action.type, "ignore-previous-rules")
        }
        XCTAssertTrue(translated.chunks(allowing: trackers).last?.last?.trigger.ifTopURL == nil)
    }

    func testBundledSourcesTranslateBeyondFixtureRules() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appending(path: "chromium/adblock/lists")
        for category in WebKitBlockingRules.Category.allCases {
            let text = try String(
                contentsOf: directory.appending(path: "\(category.rawValue).txt"), encoding: .utf8)
            let translated = WebKitBlockingRules.translate(text)
            XCTAssertGreaterThan(translated.blocks.count, 45_000)
            XCTAssertGreaterThan(translated.exceptions.count, 300)
            print(
                "\(category.rawValue): \(translated.blocks.count) block rules, \(translated.exceptions.count) exceptions"
            )
        }
    }

    @MainActor
    func testWebKitLoadsFrameScopedRulesAndTopHostExceptions() async throws {
        guard let port = ProcessInfo.processInfo.environment["AVEN_PRIVACY_FRAME_FIXTURE_PORT"].flatMap(UInt16.init)
        else { throw XCTSkip("Set AVEN_PRIVACY_FRAME_FIXTURE_PORT to the running loopback fixture port.") }
        let source = """
            /positive-signal.js$script,domain=127.0.0.1
            /negative-signal.js$script,domain=~127.0.0.1
            ||localhost:\(port)/qualified-signal.js$script
            """
        let translated = WebKitBlockingRules.translate(source)
        try await checkFrameRules(
            translated, port: port, allowed: [], expected: "loaded blocked blocked | blocked loaded loaded")
        try await checkFrameRules(
            translated, port: port, allowed: ["localhost"], expected: "loaded loaded loaded | loaded loaded loaded")
    }

    @MainActor
    private func checkFrameRules(
        _ translation: WebKitBlockingRules.Translation, port: UInt16, allowed: [String], expected: String
    ) async throws {
        let rules = try XCTUnwrap(translation.chunks(allowing: allowed).first)
        let encoded = String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
        let driver = WebKitDriver(isPrivate: true)
        let ruleStore = try XCTUnwrap(WKContentRuleListStore.default())
        let identifier = "AvenTests.\(UUID())"
        let compiled = try await ruleStore.compileContentRuleList(
            forIdentifier: identifier, encodedContentRuleList: encoded)
        driver.applyContentRules([try XCTUnwrap(compiled)])
        var created: WebKitPage?
        driver.createPage(UUID(), profile: UUID()) { page, failure in
            XCTAssertNil(failure)
            created = page
        }
        let page = try XCTUnwrap(created)
        let url = try XCTUnwrap(URL(string: "http://localhost:\(port)/frames"))
        XCTAssertTrue(page.load(url))
        let result = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "title == %@", expected), object: page.view)
        await fulfillment(of: [result], timeout: 10)
        XCTAssertEqual(page.view.title, expected)
        try await ruleStore.removeContentRuleList(forIdentifier: identifier)
    }

    private func matches(_ expression: NSRegularExpression, _ string: String) -> Bool {
        expression.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)) != nil
    }
}
