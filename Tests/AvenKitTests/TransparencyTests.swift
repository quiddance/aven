import XCTest
@testable import AvenKit

final class TransparencyTests: XCTestCase {
    func testCatalogLoadsCommonSitesAndMatchesDomainBoundaries() {
        XCTAssertGreaterThan(TransparencyCatalog.styles.count, 600)
        for host in [
            "github.com", "youtube.com", "chatgpt.com", "google.com", "wikipedia.org", "discord.com", "notion.so",
        ] {
            XCTAssertFalse(TransparencyCatalog.css(for: host)?.isEmpty ?? true, host)
        }
        XCTAssertEqual(TransparencyCatalog.css(for: "www.github.com"), TransparencyCatalog.css(for: "github.com"))
        XCTAssertNil(TransparencyCatalog.css(for: "github.com.evil.example"))
        XCTAssertNil(TransparencyCatalog.css(for: "notgithub.com"))
        XCTAssertEqual(TransparencyCatalog.css(for: "app.notion.com"), TransparencyCatalog.css(for: "notion.so"))
        XCTAssertEqual(
            TransparencyCatalog.css(for: "sub.example.com", in: ["example.com": "parent", "sub.example.com": "child"]),
            "child")
    }

    func testHostInputRejectsInternalPagesAndCredentials() {
        XCTAssertEqual(SiteTransparencyRule.normalizedHost(" HTTPS://WWW.Example.com/path "), "example.com")
        XCTAssertEqual(SiteTransparencyRule.normalizedHost("localhost:8080"), "localhost")
        XCTAssertEqual(SiteTransparencyRule.normalizedHost("127.0.0.1"), "127.0.0.1")
        for input in [
            "", "chrome://settings", "file:///tmp/test", "https://user:pass@example.com", "bad host", "example..com",
            "<script>",
        ] {
            XCTAssertNil(SiteTransparencyRule.normalizedHost(input), input)
        }
    }

    func testPreferencesMigrateAndDiscardOnlyInvalidTransparencySettings() throws {
        let original = try JSONDecoder().decode(BrowserPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(original.grain, 0)
        XCTAssertFalse(original.transparentWebContent)
        XCTAssertTrue(original.siteTransparencyRules.isEmpty)
        let json =
            #"{"grain":5,"restoreSession":false,"transparentWebContent":true,"siteTransparencyRules":[{"host":"WWW.Example.COM","enabled":false,"css":""},{"host":"example.com","enabled":true,"css":"ignored duplicate"},{"host":"chrome://settings","enabled":true,"css":""}]}"#
        let settings = try JSONDecoder().decode(BrowserPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(settings.grain, 0)
        XCTAssertFalse(settings.restoreSession)
        XCTAssertTrue(settings.transparentWebContent)
        XCTAssertEqual(settings.siteTransparencyRules, [SiteTransparencyRule(host: "example.com", enabled: false)])
        XCTAssertEqual(
            try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(settings)), settings)
    }
}
