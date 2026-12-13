import Foundation
import XCTest

@testable import AvenCore

final class TrafficControlTests: XCTestCase {
    func testAllMatchModesAreCaseInsensitiveAndHostRespectsLabelBoundary() throws {
        let target = UUID()
        let url = try XCTUnwrap(URL(string: "https://Sub.Example.test/Path?q=Value"))
        let cases: [(TrafficMatch, String, Bool)] = [
            (.host, " EXAMPLE.TEST ", true), (.host, "ample.test", false),
            (.contains, "PATH?Q=value", true), (.prefix, "HTTPS://SUB.EXAMPLE.TEST/", true),
            (.equals, "HTTPS://SUB.EXAMPLE.TEST/Path?q=Value", true),
            (.equals, "https://sub.example.test/", false), (.contains, "  ", false),
        ]
        for (mode, pattern, expected) in cases {
            var rule = TrafficRule(pattern: pattern, spaceID: target)
            rule.match = mode
            XCTAssertEqual(rule.matches(url), expected, "\(mode): \(pattern)")
            rule.enabled = false
            XCTAssertFalse(rule.matches(url))
        }
        XCTAssertFalse(
            TrafficRule(pattern: "example", spaceID: target).matches(try XCTUnwrap(URL(string: "file:///example"))))
    }

    func testFirstEnabledRuleOutranksGlanceChordAndFallback() throws {
        var workspace = Workspace()
        let first = workspace.spaces[0].id
        let other = AvenSpace(name: "Other", profileID: workspace.profiles[0].id)
        workspace.spaces.append(other)
        var options = BrowserPreferences()
        options.externalLinksInGlance = true
        options.defaultLinkSpaceID = other.id
        options.trafficRules = [
            TrafficRule(pattern: "example", spaceID: first),
            TrafficRule(pattern: "example", spaceID: other.id),
        ]
        workspace.preferences = options
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        func destination(_ chord: Bool) -> UUID? {
            if case .space(let id) = workspace.externalDestination(for: url, glanceChord: chord) { return id }
            return nil
        }
        XCTAssertEqual(destination(true), first)
        workspace.preferences?.trafficRules[0].enabled = false
        XCTAssertEqual(destination(true), other.id)
        workspace.preferences?.trafficRules = []
        XCTAssertNil(destination(false))
        workspace.preferences?.externalLinksInGlance = false
        XCTAssertEqual(destination(false), other.id)
        XCTAssertNil(destination(true))
        workspace.preferences?.defaultLinkSpaceID = nil
        XCTAssertEqual(destination(false), first)
    }

    func testPreviewFollowsEffectiveFallbackAndRequiresAnHTTPHost() {
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = true
        preferences.defaultLinkSpaceID = workspace.selectedSpaceID
        workspace.preferences = preferences
        var draft = TrafficRulesDraft(workspace: workspace, preferences: preferences)
        for input in ["https:", "http:missing-host", "https:///path", "file:///tmp/test", ""] {
            draft.testURL = input
            XCTAssertNil(draft.preview(in: workspace), input)
        }
        draft.testURL = "HTTPS://example.test/path"
        XCTAssertEqual(draft.preview(in: workspace), "Glance")
        draft.apply(to: &preferences)
        XCTAssertNil(preferences.defaultLinkSpaceID)
        XCTAssertTrue(preferences.externalLinksInGlance)
    }

    func testDraftFiltersMissingRulesValidatesDisabledAndReordersWithoutWriting() throws {
        var workspace = Workspace()
        let current = workspace.spaces[0].id
        var preferences = BrowserPreferences()
        preferences.trafficRules = [
            TrafficRule(pattern: "first", spaceID: current), TrafficRule(pattern: "stale", spaceID: UUID()),
            TrafficRule(pattern: "second", spaceID: current),
        ]
        workspace.preferences = preferences
        let original = workspace
        var draft = TrafficRulesDraft(workspace: workspace, preferences: preferences)
        XCTAssertEqual(draft.rules.map(\.pattern), ["first", "second"])
        draft.move(draft.rules[0].id, by: 1)
        XCTAssertEqual(draft.rules.map(\.pattern), ["second", "first"])
        draft.rules[0].enabled = false
        draft.rules[0].pattern = " \n "
        XCTAssertFalse(draft.isValid(in: workspace))
        draft.rules[0].pattern = "example"
        draft.testURL = "https://example.test/"
        draft.fallback = "current"
        XCTAssertEqual(draft.preview(in: workspace), "Current Space")
        draft.testURL = "file:///example"
        XCTAssertNil(draft.preview(in: workspace))
        XCTAssertEqual(workspace, original)
        draft.apply(to: &preferences)
        XCTAssertEqual(preferences.trafficRules, draft.rules)
        XCTAssertFalse(preferences.externalLinksInGlance)
        XCTAssertNil(preferences.defaultLinkSpaceID)
    }
}
