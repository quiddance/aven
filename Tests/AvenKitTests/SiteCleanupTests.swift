import XCTest
@testable import AvenKit

final class SiteCleanupTests: XCTestCase {
    func testCleanupCatalogKeepsFeaturesSeparateAndMatchesSiteBoundaries() throws {
        XCTAssertGreaterThan(TransparencyCatalog.cleanup.count, 500)
        for (host, features) in TransparencyCatalog.cleanup {
            XCTAssertEqual(SiteTransparencyRule.normalizedHost(host), host)
            XCTAssertEqual(Set(features.map(\.id)).count, features.count, host)
            XCTAssertTrue(features.allSatisfy { !$0.css.isEmpty && !$0.id.lowercased().contains("transparency") }, host)
        }
        let github = TransparencyCatalog.cleanupFeatures(for: "github.com")
        XCTAssertTrue(github.contains { $0.id == "gh-no footer" && $0.title == "Hide footer" })
        let hover = try XCTUnwrap(github.first { $0.id.hasPrefix("gh-hover $") })
        XCTAssertEqual(hover.title, "Hover")
        XCTAssertEqual(hover.detail, "Make the left and right sidebars show on hover")
        XCTAssertEqual(TransparencyCatalog.cleanupFeatures(for: "www.github.com"), github)
        XCTAssertTrue(TransparencyCatalog.cleanupFeatures(for: "github.com.evil.example").isEmpty)
        XCTAssertEqual(
            TransparencyCatalog.cleanupFeatures(for: "app.notion.com"),
            TransparencyCatalog.cleanupFeatures(for: "notion.so"))
    }

    func testDefaultsMatchZenAndExplicitSwitchesOverrideThem() throws {
        let footer = try XCTUnwrap(
            TransparencyCatalog.cleanupFeatures(for: "wikipedia.org").first { $0.id == "no footer" })
        let base = try XCTUnwrap(TransparencyCatalog.css(for: "wikipedia.org"))
        var rule = SiteTransparencyRule(host: "wikipedia.org", css: "/* user CSS */")
        XCTAssertEqual(
            TransparencyCatalog.resolvedCSS(for: rule, transparent: true),
            base + "\n" + footer.css + "\n/* user CSS */")
        XCTAssertEqual(TransparencyCatalog.defaultStyles[rule.host], base + "\n" + footer.css)
        XCTAssertEqual(TransparencyCatalog.resolvedCSS(for: rule, transparent: false), "")
        rule.cleanup[footer.id] = false
        XCTAssertEqual(TransparencyCatalog.resolvedCSS(for: rule, transparent: true), base + "\n/* user CSS */")
        rule.cleanup[footer.id] = true
        XCTAssertEqual(TransparencyCatalog.resolvedCSS(for: rule, transparent: false), footer.css)
        rule.enabled = false
        XCTAssertEqual(TransparencyCatalog.resolvedCSS(for: rule, transparent: true), footer.css)
        rule.cleanup[footer.id] = false
        rule.cleanup["unknown feature"] = true
        XCTAssertEqual(TransparencyCatalog.resolvedCSS(for: rule, transparent: true), "")
    }

    func testOldRulesKeepChoicesAndInheritCleanupDefaults() throws {
        let json = #"{"siteTransparencyRules":[{"host":"github.com","enabled":false,"css":"custom"}]}"#
        let preferences = try JSONDecoder().decode(BrowserPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(
            preferences.siteTransparencyRules, [SiteTransparencyRule(host: "github.com", enabled: false, css: "custom")]
        )
        var changed = preferences
        changed.siteTransparencyRules[0].cleanup = ["gh-no footer": true, "gh-hover": false]
        XCTAssertEqual(try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(changed)), changed)
    }

    func testCleanupAppliesLivePersistsAndResetsWhileTransparencyIsOff() async throws {
        try await MainActor.run {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let url = directory.appendingPathComponent("workspace.json")
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: url)
            defer { store.shutdown() }
            let footer = try XCTUnwrap(
                TransparencyCatalog.cleanupFeatures(for: "wikipedia.org").first { $0.id == "no footer" })
            let rule = SiteTransparencyRule(host: "WWW.Wikipedia.org", cleanup: [footer.id: true])
            try store.setSiteTransparency(rule)
            XCTAssertEqual(engine.transparencyOverrides["wikipedia.org"], footer.css)
            XCTAssertTrue(engine.transparencyStyles.isEmpty)
            XCTAssertEqual(engine.opaqueStyleHosts, ["wikipedia.org"])
            XCTAssertEqual(store.siteTransparencyRule(for: "www.wikipedia.org")?.cleanup, rule.cleanup)
            XCTAssertNil(store.siteTransparencyRule(for: "wikipedia.org.evil.test"))
            let restoredEngine = TestEngine()
            let restored = AvenStore(engine: restoredEngine, stateURL: url)
            defer { restored.shutdown() }
            XCTAssertEqual(restored.preferences.siteTransparencyRules.first?.cleanup, rule.cleanup)
            XCTAssertEqual(restoredEngine.transparencyOverrides["wikipedia.org"], footer.css)
            XCTAssertEqual(restoredEngine.opaqueStyleHosts, ["wikipedia.org"])
            store.updatePreferences { $0.transparentWebContent = true }
            XCTAssertTrue(engine.opaqueStyleHosts.isEmpty)
            var opaque = rule
            opaque.enabled = false
            try store.setSiteTransparency(opaque)
            XCTAssertEqual(engine.transparencyOverrides["wikipedia.org"], footer.css)
            XCTAssertEqual(engine.opaqueStyleHosts, ["wikipedia.org"])
            store.updatePreferences { $0.transparentWebContent = false }
            var off = rule
            off.cleanup[footer.id] = false
            try store.setSiteTransparency(off)
            XCTAssertTrue(engine.transparencyOverrides.isEmpty)
            store.removeSiteTransparency("wikipedia.org")
            XCTAssertNil(store.siteTransparencyRule(for: "wikipedia.org"))
            XCTAssertTrue(engine.transparencyOverrides.isEmpty)
            XCTAssertThrowsError(
                try store.setSiteTransparency(SiteTransparencyRule(host: "wikipedia.org", cleanup: ["": true])))
        }
    }
}
