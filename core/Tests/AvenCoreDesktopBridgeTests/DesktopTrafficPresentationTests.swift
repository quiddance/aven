import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTrafficPresentationTests: XCTestCase {
    private typealias Traffic = DesktopTrafficPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func model() -> Workspace {
        var workspace = Workspace()
        let work = AvenProfile(name: "Work")
        workspace.profiles.append(work)
        workspace.spaces.append(AvenSpace(name: "Other", profileID: work.id))
        var first = TrafficRule(pattern: "example.com", spaceID: workspace.selectedSpaceID)
        first.match = .host
        var second = TrafficRule(pattern: "secret", spaceID: workspace.spaces[1].id)
        second.enabled = false
        var preferences = BrowserPreferences()
        preferences.trafficRules = [first, second]
        workspace.preferences = preferences
        return workspace
    }

    private func event(_ traffic: Traffic, _ suffix: String) -> Data {
        Data("1|\(window)|\(traffic.session)|\(traffic.revision)|\(suffix)".utf8)
    }

    private func frame(_ traffic: Traffic, _ sample: Traffic.Mac) throws -> NSDictionary {
        let data = try XCTUnwrap(traffic.present(from: sample.scope, current: mac, admitted: true, mac: sample))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    func testOrderedDraftBlankRuleAndSaveRequest() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let workspace = model()
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace, locked: [])
        func submit(_ suffix: String) -> Traffic.Effect? {
            let bytes = event(traffic, suffix)
            let result = traffic.resolve(bytes, current: mac, admitted: true, mac: sample)
            XCTAssertNil(traffic.resolve(bytes, current: mac, admitted: true, mac: sample))
            return result
        }
        let first = try frame(traffic, sample)
        XCTAssertEqual(
            first,
            [
                "version": 1, "window": window.uuidString, "session": traffic.session.uuidString, "revision": 1,
                "style": "mac", "spaces": ["Personal", "Other"], "fallback": 0, "canAdd": true, "canSave": true,
                "rules": [
                    ["enabled": true, "match": "Host", "pattern": "example.com", "space": 0],
                    ["enabled": false, "match": "URL contains", "pattern": "secret", "space": 1],
                ],
            ])
        XCTAssertEqual(submit("down|0"), .edited)
        XCTAssertEqual(try frame(traffic, sample)["revision"] as? Int, 2)
        XCTAssertEqual(submit("fallback|3"), .edited)
        XCTAssertEqual(try frame(traffic, sample)["fallback"] as? Int, 3)
        XCTAssertEqual(submit("add|1"), .edited)
        let invalid = try frame(traffic, sample)
        XCTAssertEqual(invalid["canSave"] as? Bool, false)
        let rows = try XCTUnwrap(invalid["rules"] as? [NSDictionary])
        XCTAssertEqual(rows.first?["pattern"] as? String, "secret")
        XCTAssertEqual(try XCTUnwrap(rows.last), ["enabled": true, "match": "URL contains", "pattern": "", "space": 0])
        XCTAssertNil(submit("save|1"))
        XCTAssertEqual(try frame(traffic, sample)["canSave"] as? Bool, false)
        XCTAssertEqual(submit("up|2"), .edited)
        _ = try frame(traffic, sample)
        XCTAssertEqual(submit("remove|1"), .edited)
        XCTAssertEqual(try frame(traffic, sample)["canSave"] as? Bool, true)
        var expected = try XCTUnwrap(workspace.preferences)
        expected.trafficRules.reverse()
        expected.externalLinksInGlance = false
        expected.defaultLinkSpaceID = workspace.spaces[1].id
        XCTAssertEqual(submit("save|1"), .save(expected))
    }

    func testCommittedPatternsUseOneRevisionAndUpdatePreviewAndSave() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let workspace = model()
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace, locked: [])
        _ = try frame(traffic, sample)
        let revision = traffic.revision
        func edit(_ text: String, row: Int = 0) -> (canSave: Bool, canAdd: Bool)? {
            traffic.editPattern(text, row: row, revision: revision, current: mac, admitted: true, mac: sample)
        }
        let save = event(traffic, "save|1")
        XCTAssertEqual(edit("")?.canSave, false)
        XCTAssertEqual(edit("    ", row: 1)?.canAdd, true)
        XCTAssertEqual(edit("new.example")?.canSave, false)
        XCTAssertEqual(edit("disabled", row: 1)?.canSave, true)
        XCTAssertEqual(traffic.revision, revision)
        XCTAssertEqual(
            traffic.preview("https://new.example", revision: revision, current: mac, admitted: true, mac: sample),
            "Personal")
        XCTAssertEqual(
            traffic.preview("https://example.com", revision: revision, current: mac, admitted: true, mac: sample),
            "Glance")
        var expected = try XCTUnwrap(workspace.preferences)
        expected.trafficRules[0].pattern = "new.example"
        expected.trafficRules[1].pattern = "disabled"
        XCTAssertEqual(traffic.resolve(save, current: mac, admitted: true, mac: sample), .save(expected))
        XCTAssertNil(edit("after"))
        XCTAssertNil(traffic.resolve(save, current: mac, admitted: true, mac: sample))
    }

    func testRejectedPatternsBlockOldPreviewAndSaveUntilEachRowIsCorrected() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: model(), locked: [])
        func edit(_ text: String, _ row: Int) -> (canSave: Bool, canAdd: Bool)? {
            traffic.editPattern(text, row: row, revision: traffic.revision, current: mac, admitted: true, mac: sample)
        }
        func preview() -> String? {
            traffic.preview(
                "https://example.com", revision: traffic.revision, current: mac, admitted: true, mac: sample)
        }
        _ = try frame(traffic, sample)
        let stale = traffic.revision
        _ = try frame(traffic, sample)
        XCTAssertNil(
            traffic.editPattern("invalid\n", row: 0, revision: stale, current: mac, admitted: true, mac: sample))
        XCTAssertEqual(preview(), "Personal")
        let limit = String(repeating: "é", count: 2048)
        XCTAssertNil(edit(limit + "x", 1))
        XCTAssertNil(edit("bad\n", 0))
        XCTAssertNil(preview())
        XCTAssertEqual(edit(limit, 1)?.canSave, false)
        XCTAssertNil(preview())
        XCTAssertEqual(edit("example.com", 0)?.canSave, true)
        XCTAssertEqual(preview(), "Personal")
        XCTAssertNil(edit("bad\0", 1))
        let save = event(traffic, "save|1")
        for action in ["save|1", "remove|0", "add|1", "enabled|0:0", "fallback|2", "cancel|01", "other|cancel|1"] {
            XCTAssertNil(traffic.resolve(event(traffic, action), current: mac, admitted: true, mac: sample))
            XCTAssertTrue(traffic.isCurrent(current: mac, admitted: true, mac: sample))
        }
        XCTAssertEqual(edit("corrected", 1)?.canSave, true)
        var expected = try XCTUnwrap(sample.workspace.preferences)
        expected.trafficRules[1].pattern = "corrected"
        XCTAssertEqual(traffic.resolve(save, current: mac, admitted: true, mac: sample), .save(expected))
        XCTAssertNil(traffic.resolve(save, current: mac, admitted: true, mac: sample))
        _ = try frame(traffic, sample)
        XCTAssertNil(edit("out of range", -1))
        XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample))
        _ = try frame(traffic, sample)
        XCTAssertNil(edit("out of range", 2))
        XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample))
        let cancel = event(traffic, "cancel|1")
        XCTAssertEqual(traffic.resolve(cancel, current: mac, admitted: true, mac: sample), .cancel)
        XCTAssertNil(traffic.resolve(cancel, current: mac, admitted: true, mac: sample))
    }

    func testPreviewUsesDraftPriorityAndFallbackWithoutConsumingEdits() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        var workspace = model()
        workspace.preferences?.trafficRules[1].enabled = true
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace, locked: [])
        func preview(_ text: String, revision: UInt64? = nil) -> String? {
            traffic.preview(text, revision: revision ?? traffic.revision, current: mac, admitted: true, mac: sample)
        }
        let both = "https://sub.example.com/secret"
        let other = "https://unmatched.example/"
        XCTAssertNil(preview(both))
        _ = try frame(traffic, sample)
        let first = traffic.revision
        XCTAssertEqual(preview(both), "Personal")
        XCTAssertEqual(preview(other), "Glance")
        XCTAssertEqual(traffic.resolve(event(traffic, "down|0"), current: mac, admitted: true, mac: sample), .edited)
        XCTAssertNil(preview(both))
        _ = try frame(traffic, sample)
        XCTAssertNil(preview(both, revision: first))
        XCTAssertEqual(preview(both), "Other")
        XCTAssertEqual(
            traffic.resolve(event(traffic, "fallback|2"), current: mac, admitted: true, mac: sample), .edited)
        let next = try frame(traffic, sample)
        XCTAssertFalse(next.description.contains("sub.example.com"))
        XCTAssertEqual(preview(other), "Personal")
        XCTAssertEqual(preview(both), "Other")
        XCTAssertEqual(traffic.resolve(event(traffic, "add|1"), current: mac, admitted: true, mac: sample), .edited)
        XCTAssertEqual(try frame(traffic, sample)["canSave"] as? Bool, false)
        XCTAssertEqual(preview(both), "Other")
        XCTAssertEqual(traffic.resolve(event(traffic, "cancel|1"), current: mac, admitted: true, mac: sample), .cancel)
        XCTAssertNil(preview(both))
    }

    func testPreviewRejectsInvalidURLsStaleObservationsAndDenial() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let workspace = model()
        let scope = navigation.snapshot.scope
        let sample = Traffic.Mac(scope: scope, source: source, revision: 1, workspace: workspace, locked: [])
        _ = try frame(traffic, sample)
        let prefix = "https://example.com/"
        let limit = prefix + String(repeating: "x", count: 16_384 - prefix.utf8.count)
        for text in ["", "https:", "http:missing-host", "file:///example", "https:///path", limit + "x"] {
            XCTAssertNil(traffic.preview(text, revision: traffic.revision, current: mac, admitted: true, mac: sample))
        }
        for stale in [
            Traffic.Mac(scope: scope, source: UUID(), revision: 1, workspace: workspace, locked: []),
            Traffic.Mac(scope: scope, source: source, revision: 2, workspace: workspace, locked: []),
        ] {
            XCTAssertNil(traffic.preview(prefix, revision: traffic.revision, current: mac, admitted: true, mac: stale))
        }
        XCTAssertEqual(
            traffic.preview(limit, revision: traffic.revision, current: mac, admitted: true, mac: sample), "Personal")
        XCTAssertNil(traffic.preview(prefix, revision: traffic.revision, current: mac, admitted: false, mac: sample))
        XCTAssertNil(traffic.preview(prefix, revision: traffic.revision, current: mac, admitted: true, mac: sample))
    }

    func testEnabledUsesCurrentOrderForPreviewAndSave() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: model(), locked: [])
        func preview() -> String? {
            traffic.preview(
                "https://example.com/secret", revision: traffic.revision, current: mac, admitted: true, mac: sample)
        }
        func submit(_ bytes: Data) -> Traffic.Effect? {
            traffic.resolve(bytes, current: mac, admitted: true, mac: sample)
        }
        _ = try frame(traffic, sample)
        let stale = event(traffic, "enabled|0:1")
        XCTAssertEqual(submit(event(traffic, "down|0")), .edited)
        _ = try frame(traffic, sample)
        XCTAssertNil(submit(stale))
        XCTAssertEqual(preview(), "Personal")
        let enable = event(traffic, "enabled|0:1")
        XCTAssertEqual(submit(enable), .edited)
        XCTAssertNil(submit(enable))
        XCTAssertNil(preview())
        let rows = try XCTUnwrap(frame(traffic, sample)["rules"] as? [NSDictionary])
        XCTAssertEqual(rows.map { $0["enabled"] as? Bool }, [true, true])
        XCTAssertEqual(preview(), "Other")
        XCTAssertEqual(submit(event(traffic, "enabled|1:0")), .edited)
        _ = try frame(traffic, sample)
        var expected = try XCTUnwrap(sample.workspace.preferences)
        expected.trafficRules.reverse()
        expected.trafficRules[0].enabled = true
        expected.trafficRules[1].enabled = false
        XCTAssertEqual(
            traffic.preview(
                "https://example.com/", revision: traffic.revision, current: mac, admitted: true, mac: sample),
            "Glance")
        XCTAssertEqual(submit(event(traffic, "save|1")), .save(expected))
    }

    func testDisabledBlankStillBlocksSaveAndCancelDiscardsIt() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: model(), locked: [])
        func submit(_ action: String) -> Traffic.Effect? {
            traffic.resolve(event(traffic, action), current: mac, admitted: true, mac: sample)
        }
        _ = try frame(traffic, sample)
        XCTAssertEqual(
            traffic.editPattern("", row: 0, revision: traffic.revision, current: mac, admitted: true, mac: sample)?
                .canSave, false)
        XCTAssertEqual(submit("enabled|0:0"), .edited)
        XCTAssertEqual(try frame(traffic, sample)["canSave"] as? Bool, false)
        XCTAssertEqual(
            traffic.preview(
                "https://example.com", revision: traffic.revision, current: mac, admitted: true, mac: sample),
            "Glance")
        XCTAssertNil(submit("save|1"))
        _ = try frame(traffic, sample)
        XCTAssertEqual(submit("cancel|1"), .cancel)
        XCTAssertNil(traffic.present(from: sample.scope, current: mac, admitted: true, mac: sample))
    }

    func testRulePickersFollowVisibleIdentitiesAndPreserveDraftOrder() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        var workspace = model()
        workspace.spaces[1].name = workspace.spaces[0].name
        let target = workspace.spaces[1].id
        let hiddenProfile = AvenProfile(name: "Hidden")
        workspace.profiles.append(hiddenProfile)
        var hidden = AvenSpace(name: "Hidden", profileID: hiddenProfile.id)
        hidden.protection = .init(method: .password)
        workspace.spaces.insert(hidden, at: 1)
        let sample = Traffic.Mac(
            scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace, locked: [hidden.id])
        func edit(_ action: String) throws {
            XCTAssertEqual(try frame(traffic, sample)["spaces"] as? [String], ["Personal", "Personal"])
            let bytes = event(traffic, action)
            XCTAssertEqual(traffic.resolve(bytes, current: mac, admitted: true, mac: sample), .edited)
            XCTAssertNil(traffic.resolve(bytes, current: mac, admitted: true, mac: sample))
        }
        try edit("down|0")
        for (index, match) in TrafficMatch.allCases.enumerated() where match != .host {
            try edit("match|1:\(index)")
            let rows = try XCTUnwrap(frame(traffic, sample)["rules"] as? [NSDictionary])
            XCTAssertEqual(rows[1]["match"] as? String, match.rawValue)
        }
        try edit("space|1:1")
        try edit("match|0:0")
        _ = try frame(traffic, sample)
        var expected = try XCTUnwrap(workspace.preferences)
        expected.trafficRules.reverse()
        expected.trafficRules[0].match = .host
        expected.trafficRules[1].match = .equals
        expected.trafficRules[1].spaceID = target
        XCTAssertEqual(
            traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample), .save(expected))
    }

    func testDestinationIndexIsInvalidatedByAccessChangesAndDraftTargetLock() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        var workspace = model()
        workspace.preferences?.trafficRules.removeLast()
        workspace.spaces[1].protection = .init(method: .password)
        func sample(_ locked: Bool) -> Traffic.Mac {
            .init(
                scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace,
                locked: locked ? [workspace.spaces[1].id] : [])
        }
        _ = try frame(traffic, sample(false))
        XCTAssertNil(traffic.resolve(event(traffic, "space|0:1"), current: mac, admitted: true, mac: sample(true)))
        _ = try frame(traffic, sample(false))
        XCTAssertEqual(
            traffic.resolve(event(traffic, "space|0:1"), current: mac, admitted: true, mac: sample(false)), .edited)
        _ = try frame(traffic, sample(false))
        XCTAssertNil(traffic.resolve(event(traffic, "match|0:1"), current: mac, admitted: true, mac: sample(true)))
        XCTAssertNotNil(try frame(traffic, sample(false))["unavailable"])
    }

    func testDestinationLockBetweenEditAndNextFrameWithdrawsDraft() throws {
        let navigation = navigation(mac)
        var workspace = model()
        workspace.preferences?.trafficRules.removeLast()
        workspace.spaces[1].protection = .init(method: .password)
        func sample(_ locked: Bool) -> Traffic.Mac {
            .init(
                scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace,
                locked: locked ? [workspace.spaces[1].id] : [])
        }
        for observation in ["replay", "preview", "pattern", "freshness"] {
            let traffic = Traffic(navigation: navigation, macSource: source)
            _ = try frame(traffic, sample(false))
            let edit = event(traffic, "space|0:1")
            XCTAssertEqual(traffic.resolve(edit, current: mac, admitted: true, mac: sample(false)), .edited)
            switch observation {
            case "replay":
                XCTAssertNil(traffic.resolve(edit, current: mac, admitted: true, mac: sample(true)))
            case "pattern":
                XCTAssertNil(
                    traffic.editPattern(
                        "x", row: 0, revision: traffic.revision, current: mac, admitted: true, mac: sample(true)))
            case "preview":
                XCTAssertNil(
                    traffic.preview(
                        "https://example.com", revision: traffic.revision - 1, current: mac, admitted: true,
                        mac: sample(true)))
            default:
                XCTAssertFalse(traffic.isCurrent(current: mac, admitted: true, mac: sample(true)))
            }
            let hidden = try frame(traffic, sample(false))
            XCTAssertNotNil(hidden["unavailable"])
            XCTAssertNil(
                traffic.preview(
                    "https://example.com", revision: traffic.revision, current: mac, admitted: true, mac: sample(false))
            )
            XCTAssertEqual(hidden["rules"] as? [NSDictionary], [])
            XCTAssertEqual(hidden["spaces"] as? [String], [])
            XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample(false)))
        }
    }

    func testProtectedRulesAndUnsavedFallbackStayWithdrawnAfterUnlock() throws {
        for saved in [true, false] {
            let navigation = navigation(mac)
            let traffic = Traffic(navigation: navigation, macSource: source)
            var workspace = model()
            workspace.spaces[1].protection = .init(method: .password)
            if !saved { workspace.preferences?.trafficRules.removeLast() }
            func sample(_ locked: Bool) -> Traffic.Mac {
                .init(
                    scope: navigation.snapshot.scope, source: source, revision: 1, workspace: workspace,
                    locked: locked ? [workspace.spaces[1].id] : [])
            }
            XCTAssertEqual(try frame(traffic, sample(false))["spaces"] as? [String], ["Personal", "Other"])
            if !saved {
                XCTAssertEqual(
                    traffic.resolve(event(traffic, "fallback|3"), current: mac, admitted: true, mac: sample(false)),
                    .edited)
                _ = try frame(traffic, sample(false))
            }
            XCTAssertNil(
                traffic.preview(
                    "https://unmatched.example/", revision: traffic.revision, current: mac, admitted: true,
                    mac: sample(true)))
            XCTAssertFalse(traffic.isCurrent(current: mac, admitted: true, mac: sample(true)))
            XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample(false)))
            for action in ["remove|0", "fallback|1", "save|1", "add|1", "cancel|1"] {
                let hidden = try frame(traffic, sample(false))
                XCTAssertNotNil(hidden["unavailable"])
                XCTAssertEqual(hidden["rules"] as? [NSDictionary], [])
                XCTAssertEqual(hidden["spaces"] as? [String], [])
                XCTAssertEqual(hidden["fallback"] as? Int, 0)
                XCTAssertEqual(hidden["canAdd"] as? Bool, false)
                XCTAssertEqual(hidden["canSave"] as? Bool, false)
                let effect = traffic.resolve(event(traffic, action), current: mac, admitted: true, mac: sample(false))
                XCTAssertEqual(effect, action == "cancel|1" ? .cancel : nil)
            }
            XCTAssertNil(
                traffic.present(from: navigation.snapshot.scope, current: mac, admitted: true, mac: sample(false)))
        }
    }

    func testScopeAndCanonicalSingleUseRequests() throws {
        let navigation = navigation(mac)
        let traffic = Traffic(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        var workspace = model()
        func sample() -> Traffic.Mac {
            .init(scope: scope, source: source, revision: 1, workspace: workspace, locked: [])
        }
        for action in [
            "down|1", "up|0", "up|-1", "down|00", "remove|+1", "remove|2", "add|0", "add|1|",
            "fallback|0", "fallback|4", "fallback|-1", "save|01", "cancel|1\n", "other|1",
            "match|0", "match|0:0", "match|0:4", "match|2:1", "match|0:01", "match|0:-1", "match|0:1:",
            "space|00:1", "space|0:+1", "space|-1:0", "space|0:0", "space|0:2", "space|1:", "space|0:1|",
            "enabled|0:1", "enabled|1:0", "enabled|0:2", "enabled|1:-1", "enabled|0:00", "enabled|1:+1",
            "enabled|01:1", "enabled|-1:0", "enabled|2:0", "enabled|0", "enabled|:1", "enabled|0:0:",
            "enabled|0:0|", "enabled|1:true", "fallback|1:2", "remove|0:1",
        ] {
            _ = try frame(traffic, sample())
            XCTAssertNil(traffic.resolve(event(traffic, action), current: mac, admitted: true, mac: sample()))
            XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample()))
        }
        _ = try frame(traffic, sample())
        let stale = event(traffic, "remove|0")
        _ = try frame(traffic, sample())
        XCTAssertNil(traffic.resolve(stale, current: mac, admitted: true, mac: sample()))
        XCTAssertTrue(traffic.isCurrent(current: mac, admitted: true, mac: sample()))
        _ = try frame(traffic, sample())
        workspace.preferences?.trafficRules.reverse()
        XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: mac, admitted: true, mac: sample()))
        workspace.preferences?.trafficRules.reverse()
        XCTAssertNotNil(try frame(traffic, sample())["unavailable"])
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(traffic.resolve(event(traffic, "cancel|1"), current: mac, admitted: true, mac: sample()))
    }

    func testLockDuringDenialRetiresTheSheetEvenAfterUnlock() throws {
        for stage in ["check", "resolve", "between"] {
            let navigation = navigation(mac)
            let traffic = Traffic(navigation: navigation, macSource: source)
            let scope = navigation.snapshot.scope
            var workspace = model()
            workspace.spaces[1].protection = .init(method: .password)
            workspace.preferences?.trafficRules.removeLast()
            func sample(_ locked: Bool) -> Traffic.Mac {
                .init(
                    scope: scope, source: source, revision: 1, workspace: workspace,
                    locked: locked ? [workspace.spaces[1].id] : [])
            }
            _ = try frame(traffic, sample(false))
            XCTAssertEqual(
                traffic.resolve(event(traffic, "fallback|3"), current: mac, admitted: true, mac: sample(false)),
                .edited)
            if stage != "between" { _ = try frame(traffic, sample(false)) }
            let save = event(traffic, "save|1")
            if stage != "resolve" {
                XCTAssertFalse(traffic.isCurrent(current: mac, admitted: false, mac: sample(true)))
            } else {
                XCTAssertNil(traffic.resolve(save, current: mac, admitted: false, mac: sample(true)))
            }
            XCTAssertNil(traffic.resolve(save, current: mac, admitted: true, mac: sample(false)))
            XCTAssertNil(traffic.present(from: scope, current: mac, admitted: true, mac: sample(false)))
        }
    }

    func testMissingTargetsAndOversizedLabelsFailClosed() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        var workspace = model()
        func present() -> Data? {
            let traffic = Traffic(navigation: navigation, macSource: source)
            return traffic.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 1, workspace: workspace, locked: []))
        }
        workspace.spaces.removeLast()
        XCTAssertNil(present())
        workspace = model()
        workspace.preferences?.defaultLinkSpaceID = UUID()
        XCTAssertNil(present())
        workspace = model()
        for invalid in [" ", "a\n", String(repeating: "é", count: 2049)] {
            workspace.spaces[0].name = invalid
            XCTAssertNil(present())
        }
        workspace = model()
        workspace.preferences?.trafficRules[0].pattern = " "
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(frame["canSave"] as? Bool, false)
        workspace.preferences?.trafficRules[0].pattern = "a\0"
        XCTAssertNil(present())
        workspace.preferences?.trafficRules[0].pattern = String(repeating: "x", count: 4097)
        XCTAssertNil(present())
    }

    func testAddRequiresAnAccessibleDestinationAndRoomForTheNewRule() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        var workspace = Workspace()
        let selected = workspace.selectedSpaceID
        func check(_ locked: Set<UUID> = []) throws {
            let traffic = Traffic(navigation: navigation, macSource: source)
            let sample = Traffic.Mac(scope: scope, source: source, revision: 1, workspace: workspace, locked: locked)
            let json = try frame(traffic, sample)
            XCTAssertEqual(json["canAdd"] as? Bool, false)
            XCTAssertNil(traffic.resolve(event(traffic, "add|1"), current: mac, admitted: true, mac: sample))
        }
        try check([selected])
        var preferences = BrowserPreferences()
        preferences.trafficRules = (0..<4096).map { _ in TrafficRule(pattern: "x", spaceID: selected) }
        workspace.preferences = preferences
        try check()
        preferences.trafficRules = (0..<256).map { _ in TrafficRule(pattern: "x", spaceID: selected) }
        preferences.trafficRules[0].match = .host
        let profile = workspace.profiles[0].id
        workspace.spaces += (1...10).map { _ in AvenSpace(name: "Other", profileID: profile) }
        workspace.preferences = preferences
        let sizing = Traffic(navigation: navigation, macSource: source)
        let data = try XCTUnwrap(
            sizing.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 1, workspace: workspace, locked: [])))
        var remaining = (1 << 20) - data.count - 1
        for index in preferences.trafficRules.indices {
            let bytes = min(4095, remaining)
            preferences.trafficRules[index].pattern += String(repeating: "x", count: bytes)
            remaining -= bytes
        }
        XCTAssertEqual(remaining, 0)
        workspace.preferences = preferences
        try check()
        let traffic = Traffic(navigation: navigation, macSource: source)
        let sample = Traffic.Mac(scope: scope, source: source, revision: 1, workspace: workspace, locked: [])
        for action in ["match|0:2", "space|0:10"] {
            _ = try frame(traffic, sample)
            XCTAssertNil(traffic.resolve(event(traffic, action), current: mac, admitted: true, mac: sample))
        }
        _ = try frame(traffic, sample)
        XCTAssertEqual(traffic.resolve(event(traffic, "space|0:1"), current: mac, admitted: true, mac: sample), .edited)
        // The exact-size frame fits at revision 9 but needs an extra byte at 10.
        while traffic.revision < 9 { _ = try frame(traffic, sample) }
        func edit(_ value: String) -> Bool? {
            traffic.editPattern(value, row: 255, revision: 9, current: mac, admitted: true, mac: sample)?.canAdd
        }
        XCTAssertNil(edit("xx"))
        XCTAssertNil(edit("x"))
        let reduced = traffic.editPattern("x", row: 0, revision: 9, current: mac, admitted: true, mac: sample)
        XCTAssertEqual(reduced?.canSave, false)
        XCTAssertEqual(edit("x"), true)
        XCTAssertEqual(try frame(traffic, sample)["canSave"] as? Bool, true)
    }

    func testDestinationPickerBudgetIncludesFallbackAndPreflightsAdd() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        var workspace = Workspace()
        let selected = workspace.selectedSpaceID
        let profile = workspace.profiles[0].id
        // 256 options at 4096 bytes each, including overhead. Reserve 160 bytes
        // from the first option for the two extra fallback choices.
        workspace.spaces[0].name = String(repeating: "a", count: 4032 - 160)
        workspace.spaces += (1..<256).map { _ in
            AvenSpace(name: String(repeating: "x", count: 4032), profileID: profile)
        }
        var preferences = BrowserPreferences()
        preferences.trafficRules = (0..<7).map { _ in TrafficRule(pattern: "x", spaceID: selected) }
        workspace.preferences = preferences
        func sample() -> Traffic.Mac {
            .init(scope: scope, source: source, revision: 1, workspace: workspace, locked: [])
        }
        let traffic = Traffic(navigation: navigation, macSource: source)
        XCTAssertEqual(try frame(traffic, sample())["canAdd"] as? Bool, false)
        XCTAssertNil(traffic.resolve(event(traffic, "add|1"), current: mac, admitted: true, mac: sample()))
        _ = try frame(traffic, sample())
        XCTAssertEqual(
            traffic.resolve(event(traffic, "remove|0"), current: mac, admitted: true, mac: sample()), .edited)
        XCTAssertEqual(try frame(traffic, sample())["canAdd"] as? Bool, true)
        workspace.preferences?.trafficRules.append(TrafficRule(pattern: "x", spaceID: selected))
        func present() -> Data? {
            Traffic(navigation: navigation, macSource: source).present(
                from: scope, current: mac, admitted: true, mac: sample())
        }
        XCTAssertNil(present())
        workspace.preferences?.trafficRules = []
        workspace.spaces[0].name += "x"
        XCTAssertNil(present())
    }

    func testWindowsSaveUsesCurrentWorkspaceWithoutWriting() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let navigation = navigation(windows)
        let traffic = Traffic(navigation: navigation, owner: owner)
        func present() -> Data? {
            traffic.present(from: navigation.snapshot.scope, current: windows, admitted: true)
        }
        let data = try XCTUnwrap(present())
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(json["style"] as? String, "windows")
        XCTAssertEqual(
            traffic.editPattern("updated", row: 1, revision: traffic.revision, current: windows, admitted: true)?
                .canSave, true)
        XCTAssertEqual(traffic.resolve(event(traffic, "enabled|1:1"), current: windows, admitted: true), .edited)
        XCTAssertNotNil(present())
        XCTAssertEqual(
            traffic.preview(
                "https://example.test/updated", revision: traffic.revision, current: windows, admitted: true),
            "Other")
        XCTAssertEqual(traffic.resolve(event(traffic, "match|1:2"), current: windows, admitted: true), .edited)
        XCTAssertNotNil(present())
        XCTAssertEqual(traffic.resolve(event(traffic, "space|1:0"), current: windows, admitted: true), .edited)
        XCTAssertNotNil(present())
        XCTAssertEqual(traffic.resolve(event(traffic, "fallback|1"), current: windows, admitted: true), .edited)
        XCTAssertNotNil(present())
        let url = "https://unmatched.example/"
        XCTAssertEqual(
            traffic.preview(url, revision: traffic.revision, current: windows, admitted: true), "Current Space")
        owner.protectedAccessChanged()
        XCTAssertNil(traffic.preview(url, revision: traffic.revision, current: windows, admitted: true))
        XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true))
        XCTAssertNotNil(present())
        owner.protectedAccessChanged()
        XCTAssertNil(traffic.resolve(event(traffic, "enabled|1:0"), current: windows, admitted: true))
        XCTAssertNotNil(present())
        var expected = try XCTUnwrap(workspace.preferences)
        expected.trafficRules[1].enabled = true
        expected.externalLinksInGlance = false
        expected.trafficRules[1].pattern = "updated"
        expected.trafficRules[1].match = .prefix
        expected.trafficRules[1].spaceID = workspace.selectedSpaceID
        XCTAssertEqual(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true), .save(expected))
        XCTAssertEqual(owner.rawSnapshot?.preferences, workspace.preferences)
        XCTAssertNotNil(present())
        owner.visitSnapshot { _ in
            XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true))
        }
    }
}
