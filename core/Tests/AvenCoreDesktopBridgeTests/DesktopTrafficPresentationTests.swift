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
        workspace.preferences = preferences
        let traffic = Traffic(navigation: navigation, macSource: source)
        let data = try XCTUnwrap(
            traffic.present(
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
        XCTAssertEqual(traffic.resolve(event(traffic, "fallback|1"), current: windows, admitted: true), .edited)
        XCTAssertNotNil(present())
        owner.protectedAccessChanged()
        XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true))
        XCTAssertNotNil(present())
        var expected = try XCTUnwrap(workspace.preferences)
        expected.externalLinksInGlance = false
        XCTAssertEqual(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true), .save(expected))
        XCTAssertEqual(owner.rawSnapshot?.preferences, workspace.preferences)
        XCTAssertNotNil(present())
        owner.visitSnapshot { _ in
            XCTAssertNil(traffic.resolve(event(traffic, "save|1"), current: windows, admitted: true))
        }
    }
}
