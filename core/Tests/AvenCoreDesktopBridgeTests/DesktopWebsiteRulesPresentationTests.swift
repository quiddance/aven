import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWebsiteRulesPresentationTests: XCTestCase {
    private typealias Rules = DesktopWebsiteRulesPresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let source = UUID()
    private let window = UUID()
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)
    private let windows = Navigation.Host.windows(siteTransparency: true)

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.links), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func workspace() -> Workspace {
        var model = Workspace()
        model.profiles.append(AvenProfile(name: "Personal"))
        model.websiteProfiles = ["z.example": model.profiles[0].id, "a.example": model.profiles[1].id]
        return model
    }

    private func event(_ rules: Rules, _ suffix: String) -> Data {
        Data("1|\(window)|\(rules.session)|\(rules.revision)|\(suffix)".utf8)
    }

    func testSortedExactHostsUseProfileIdentityAndExcludeProtectedNames() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        var model = workspace()
        let hidden = AvenProfile(name: "Restricted")
        model.profiles.insert(hidden, at: 1)
        var space = AvenSpace(name: "Private", profileID: hidden.id)
        space.protection = .init(method: .password)
        model.spaces.append(space)
        let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: model)
        func present() -> Data? {
            rules.present(from: scope, current: mac, admitted: true, mac: sample)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "version": 1, "window": window.uuidString, "session": rules.session.uuidString, "revision": 1,
                "style": "mac", "profiles": ["Personal", "Personal"],
                "rules": [["host": "a.example", "selected": 1], ["host": "z.example", "selected": 0]],
            ])
        let first = model.profiles[0].id
        let last = model.profiles[2].id
        let actions: [(String, Rules.Effect)] = [
            ("remove|1", .assign(host: "z.example", expected: first, requested: nil)),
            ("profile|0:0", .assign(host: "a.example", expected: last, requested: first)),
            ("done|1", .done),
        ]
        for (suffix, effect) in actions {
            XCTAssertNotNil(present())
            let action = event(rules, suffix)
            XCTAssertEqual(rules.resolve(action, current: mac, admitted: true, mac: sample), effect)
            XCTAssertNil(rules.resolve(action, current: mac, admitted: true, mac: sample))
        }
        model.websiteProfiles?["a.example"] = hidden.id
        XCTAssertNil(
            rules.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 2, workspace: model)))
    }

    func testRejectsNoncanonicalUnchangedAndUnavailableRequests() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: workspace())
        for suffix in [
            "remove|00", "remove|+0", "remove|-1", "remove|2", "remove|0:", "remove|0|", "remove|",
            "profile|0:1", "profile|0:2", "profile|0:-1", "profile|0:00", "profile|00:0", "profile|0",
            "profile|0:0:", "profile|0:0\n", "done|0", "done|01", "add|0:0",
        ] {
            XCTAssertNotNil(rules.present(from: scope, current: mac, admitted: true, mac: sample))
            XCTAssertNil(rules.resolve(event(rules, suffix), current: mac, admitted: true, mac: sample))
            XCTAssertNil(rules.resolve(event(rules, "done|1"), current: mac, admitted: true, mac: sample))
        }
    }

    func testRefreshChecksIdentityAdmissionAndCurrentScope() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        let model = workspace()
        let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: model)
        func present() -> Data? {
            rules.present(from: scope, current: mac, admitted: true, mac: sample)
        }
        var replacement = model
        let newID = UUID()
        replacement.profiles[1].id = newID
        replacement.websiteProfiles?["a.example"] = newID
        for changed in [
            Rules.Mac(scope: scope, source: source, revision: 1, workspace: replacement),
            Rules.Mac(scope: scope, source: UUID(), revision: 1, workspace: model),
            Rules.Mac(scope: scope, source: source, revision: 2, workspace: model),
        ] {
            XCTAssertNotNil(present())
            XCTAssertFalse(rules.isCurrent(current: mac, admitted: true, mac: changed))
            XCTAssertNil(rules.resolve(event(rules, "remove|0"), current: mac, admitted: true, mac: changed))
        }
        XCTAssertNotNil(present())
        let stale = event(rules, "remove|0")
        XCTAssertNotNil(present())
        XCTAssertNil(rules.resolve(stale, current: mac, admitted: true, mac: sample))
        XCTAssertTrue(rules.isCurrent(current: mac, admitted: true, mac: sample))
        XCTAssertNil(rules.resolve(event(rules, "remove|0"), current: mac, admitted: false, mac: sample))
        XCTAssertNotNil(present())
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(rules.resolve(event(rules, "done|1"), current: mac, admitted: true, mac: sample))
        XCTAssertNil(present())
    }

    func testEmptyListAndInvalidWorkspaceClearTheFrame() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        var model = Workspace()
        func present() -> Data? {
            rules.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 1, workspace: model))
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(frame["rules"] as? [NSDictionary], [])
        for host in ["https://a.example", "EXAMPLE.org", "chromewebstore.google.com"] {
            model.websiteProfiles = [host: model.profiles[0].id]
            XCTAssertNil(present())
        }
        model.websiteProfiles = ["a.example": UUID()]
        XCTAssertNil(present())
        model.websiteProfiles = nil
        for label in [" ", "Profile\n", String(repeating: "x", count: 1 << 20)] {
            model.profiles[0].name = label
            XCTAssertNil(present())
        }
        model = Workspace()
        model.spaces[0].protection = .init(method: .password)
        XCTAssertNil(present())
    }

    func testPickerAndEncodedFrameBudgets() {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        var model = Workspace()
        func present() -> Data? {
            rules.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 1, workspace: model))
        }
        let id = model.profiles[0].id
        model.profiles[0].name = String(repeating: "é", count: 2048)
        XCTAssertNotNil(present())
        model.profiles[0].name += "x"
        XCTAssertNil(present())
        model.profiles = (0..<128).map { _ in AvenProfile(name: String(repeating: "\"", count: 4096)) }
        model.profiles[0].id = id
        XCTAssertNil(present())
        // Exactly 1 MiB per picker with eight rows fits the aggregate budget.
        model.profiles = (0..<256).map { _ in AvenProfile(name: String(repeating: "x", count: 4032)) }
        model.profiles[0].id = id
        model.websiteProfiles = Dictionary(uniqueKeysWithValues: (0..<8).map { ("\($0).example", id) })
        XCTAssertNotNil(present())
        model.websiteProfiles?["extra.example"] = id
        XCTAssertNil(present())
        model.websiteProfiles = nil
        model.profiles[0].name += "x"
        XCTAssertNil(present())
        model.profiles = [AvenProfile(id: id, name: "A")]
        model.websiteProfiles = Dictionary(uniqueKeysWithValues: (0...4096).map { ("\($0).example", id) })
        XCTAssertNil(present())
        model.websiteProfiles = nil
        model.profiles += (0..<4096).map { _ in AvenProfile(name: "P") }
        XCTAssertNil(present())
    }

    func testWindowsReadsLiveWorkspaceWithoutApplyingRequests() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        let model = workspace()
        try JSONEncoder().encode(model).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let navigation = navigation(windows)
        let rules = Rules(navigation: navigation, owner: owner)
        func present() -> Data? {
            rules.present(from: navigation.snapshot.scope, current: windows, admitted: true)
        }
        func change() -> Rules.Effect? {
            rules.resolve(event(rules, "profile|1:1"), current: windows, admitted: true)
        }
        let revision = owner.revision
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(frame["style"] as? String, "windows")
        XCTAssertEqual(
            change(), .assign(host: "z.example", expected: model.profiles[0].id, requested: model.profiles[1].id))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(owner.snapshot?.websiteProfiles, model.websiteProfiles)
        XCTAssertNotNil(present())
        owner.protectedAccessChanged()
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        owner.visitSnapshot { _ in XCTAssertNil(change()) }
        XCTAssertNotNil(present())
        try owner.mutate { $0.websiteProfiles = nil }
        XCTAssertNil(change())
        XCTAssertNotNil(present())
        rules.retire()
        XCTAssertNil(rules.resolve(event(rules, "done|1"), current: windows, admitted: true))
    }
}
