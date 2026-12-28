import XCTest

@testable import AvenCore

final class SiteCustomizationTests: XCTestCase {
    private let path = "body>main:nth-child(1):nth-last-child(1)>aside:nth-child(2):nth-last-child(1)"
    private let host = "example.test"
    private let css = "article { color: purple }"

    func testTintSurvivesRoundTripWithoutReplacingCSSOrTransparency() throws {
        let catalog = SiteStyleCatalog(styles: [host: "transparent"], cleanup: [:])
        var rule = SiteTransparencyRule(host: host, css: css)
        rule.customCSSEnabled = true
        rule.tint = SiteTint(hue: 0.5, strength: 1)
        var preferences = BrowserPreferences()
        preferences.transparentWebContent = true
        preferences.siteTransparencyRules = [rule]
        let restored = try JSONDecoder().decode(BrowserPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(restored.siteTransparencyRule(for: "blog.example.test"), rule)
        let output = try XCTUnwrap(catalog.rendererStyles(preferences: restored, isPrivate: false))
        XCTAssertTrue(output.opaqueHosts.isEmpty)
        XCTAssertEqual(output.overrides[host], "/*aven-tint:FF00FFFF*/transparent\n" + css)
        XCTAssertEqual(catalog.resolvedCSS(for: rule, transparent: false), "/*aven-tint:FF00FFFF*/" + css)
        XCTAssertNil(catalog.rendererStyles(preferences: restored, isPrivate: true))
        rule.tint = nil
        XCTAssertEqual(catalog.resolvedCSS(for: rule, transparent: false), css)
        rule.css = "/*aven-tint:FF00FFFF*/body{}"
        XCTAssertEqual(catalog.resolvedCSS(for: rule, transparent: false), "\n" + rule.css)
    }

    func testTintValidationZeroStrengthAndLegacyRules() throws {
        XCTAssertNil(SiteTint(hue: -1, strength: 0.1))
        XCTAssertNil(SiteTint(hue: 1, strength: 0.4))
        XCTAssertNil(SiteTint(hue: 0, strength: .nan))
        XCTAssertNil(SiteTint(hue: 0, strength: 0)?.directive)
        XCTAssertEqual(SiteTint(hue: 0, strength: 0.5)?.directive, "/*aven-tint:80FF0000*/")
        for extra in ["", #","tint":{"hue":0.3,"strength":2}"#, #","tint":"bad""#] {
            let data = Data(#"{"host":"example.test","enabled":true,"css":"body{}"\#(extra)}"#.utf8)
            let decoded = try JSONDecoder().decode(SiteTransparencyRule.self, from: data)
            XCTAssertNil(decoded.tint)
            XCTAssertEqual(decoded.css, "body{}")
        }
    }

    func testIndependentCSSSurvivesNormalizationAndRemainsLastInCascade() throws {
        let catalog = SiteStyleCatalog(
            styles: [host: "base"], cleanup: [host: [.init(id: "strip", css: "cleanup")]])
        for global in [false, true] {
            for background in [false, true] {
                var rule = SiteTransparencyRule(host: "WWW.example.test", enabled: background)
                    .editingCSS(transparent: global)
                rule.css = css
                rule.cleanup["strip"] = true
                let element = try XCTUnwrap(SiteElementPath(path))
                XCTAssertTrue(rule.hide(element))
                XCTAssertFalse(rule.hide(element))
                var preferences = BrowserPreferences()
                preferences.transparentWebContent = global
                preferences.siteTransparencyRules = [rule]
                let restored = try JSONDecoder().decode(
                    BrowserPreferences.self, from: JSONEncoder().encode(preferences))
                let saved = try XCTUnwrap(restored.siteTransparencyRule(for: "sub.example.test"))
                XCTAssertEqual(saved.host, host)
                XCTAssertNil(restored.siteTransparencyRule(for: "unrelatedexample.test"))
                XCTAssertEqual(saved.hiddenElements, [element])
                let rendering = try XCTUnwrap(catalog.rendererStyles(preferences: restored, isPrivate: false))
                let base = global && background ? "base\n" : ""
                XCTAssertEqual(
                    rendering.overrides[host], base + "cleanup\n\(path) { display: none !important; }\n" + css)
                XCTAssertEqual(rendering.opaqueHosts.contains(host), !(global && background))
                XCTAssertNil(catalog.rendererStyles(preferences: restored, isPrivate: true))
                var off = SiteTransparencyRule.draft(for: host, inheriting: saved)
                off.customCSSEnabled = false
                XCTAssertFalse(catalog.resolvedCSS(for: off, transparent: global).contains(css))
                off.restore(element)
                XCTAssertNil(off.hiddenElements)
                XCTAssertEqual(catalog.resolvedCSS(for: off, transparent: global), base + "cleanup")
                XCTAssertEqual(off.css, css)
            }
        }
    }

    func testNewRulesPreserveExistingBackgroundAndInheritParentChoices() {
        let catalog = SiteStyleCatalog(styles: [host: "base"], cleanup: [:])
        XCTAssertFalse(catalog.appearanceDraft(for: "unknown.test", inheriting: nil).enabled)
        XCTAssertTrue(catalog.appearanceDraft(for: "sub.example.test", inheriting: nil).enabled)
        var parent = SiteTransparencyRule(host: host, enabled: false, css: css)
        parent.customCSSEnabled = true
        let draft = catalog.appearanceDraft(for: "sub.example.test", inheriting: parent)
        XCTAssertEqual(draft.host, "sub.example.test")
        XCTAssertEqual(draft.css, css)
        XCTAssertFalse(draft.enabled)
        XCTAssertTrue(draft.appliesCustomCSS(transparent: false))
    }

    func testLegacyRulesDoNotSilentlyActivate() throws {
        for enabled in [false, true] {
            let data = Data(#"{"host":"example.test","enabled":\#(enabled),"css":"body{}"}"#.utf8)
            let rule = try JSONDecoder().decode(SiteTransparencyRule.self, from: data)
            XCTAssertNil(rule.customCSSEnabled)
            XCTAssertFalse(rule.appliesCustomCSS(transparent: false))
            XCTAssertEqual(rule.appliesCustomCSS(transparent: true), enabled)
            var edited = rule.editingCSS(transparent: false)
            XCTAssertEqual(edited.customCSSEnabled, false)
            edited.enabled = true
            XCTAssertFalse(edited.appliesCustomCSS(transparent: true))
            edited.customCSSEnabled = true
            XCTAssertTrue(edited.appliesCustomCSS(transparent: false))
        }
    }

    func testEmptyChildStillMasksAParentWhenTransparencyIsOff() throws {
        let catalog = SiteStyleCatalog(styles: [:], cleanup: [:])
        var parent = SiteTransparencyRule(host: host, css: css)
        parent.customCSSEnabled = true
        var preferences = BrowserPreferences()
        let child = SiteTransparencyRule.draft(for: "sub.example.test", inheriting: parent)
        preferences.siteTransparencyRules = [parent, child]
        let rendering = try XCTUnwrap(catalog.rendererStyles(preferences: preferences, isPrivate: false))
        XCTAssertEqual(rendering.overrides[parent.host], css)
        XCTAssertEqual(rendering.overrides[child.host], "")
    }

    func testOnlyBoundedStructuralSelectorsAreAccepted() throws {
        for invalid in [
            "body", "", "body>main", path + ",body", path + "{}", path + "\n", path + ">*",
            path + "/*", path.replacingOccurrences(of: "(1)", with: "(0)"),
            "body" + String(repeating: ">a:nth-child(1):nth-last-child(1)", count: 21),
        ] {
            XCTAssertNil(SiteElementPath(invalid))
            XCTAssertThrowsError(try JSONDecoder().decode(SiteElementPath.self, from: JSONEncoder().encode(invalid)))
        }
        var rule = SiteTransparencyRule(host: host)
        for index in 1...51 {
            let element = try XCTUnwrap(SiteElementPath("body>p:nth-child(\(index)):nth-last-child(1)"))
            XCTAssertEqual(element.label, "p")
            XCTAssertEqual(rule.hide(element), index <= 50)
        }
    }
}
