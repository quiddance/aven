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
                "style": "mac", "draftProfile": 0, "profiles": ["Personal", "Personal"],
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

    func testDraftSelectionAndSingleUseAddForNewAndExistingHosts() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        var model = workspace()
        model.spaces[0].profileID = model.profiles[1].id
        let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: model)
        func present(_ prior: UUID?) throws -> Int {
            let data = try XCTUnwrap(
                rules.present(from: scope, current: mac, admitted: true, mac: sample, draftProfile: prior))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            return try XCTUnwrap(frame["draftProfile"] as? Int)
        }
        XCTAssertEqual(try present(nil), 1)
        XCTAssertEqual(try present(UUID()), 1)
        let requested = model.profiles[0].id
        var previous: UInt64 = 0
        for name in ["new.example", "a.example"] {
            XCTAssertEqual(try present(requested), 0)
            XCTAssertTrue(rules.isCurrent(current: mac, admitted: true, mac: sample))
            let token = try XCTUnwrap(
                rules.validate(
                    " https://\(name.uppercased())./path?q=secret ", profile: 0, revision: rules.revision,
                    current: mac, admitted: true, mac: sample))
            XCTAssertGreaterThan(token, previous)
            previous = token
            XCTAssertNil(
                rules.validate("", profile: 0, revision: rules.revision - 1, current: mac, admitted: true, mac: sample))
            let action = event(rules, "add|\(token)")
            let wrongSession = Data("1|\(window)|\(UUID())|\(rules.revision)|add|\(token)".utf8)
            XCTAssertNil(rules.resolve(wrongSession, current: mac, admitted: true, mac: sample))
            XCTAssertEqual(
                rules.resolve(action, current: mac, admitted: true, mac: sample),
                .add(host: name, expected: model.websiteProfiles?[name], requested: requested))
            XCTAssertNil(rules.resolve(action, current: mac, admitted: true, mac: sample))
        }
    }

    func testEveryCurrentEditReplacesTheTokenAndOnlyCanonicalAddIsAccepted() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        let model = workspace()
        let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: model)
        func validate(_ text: String, _ index: Int) -> UInt64? {
            rules.validate(text, profile: index, revision: rules.revision, current: mac, admitted: true, mac: sample)
        }
        func prepare() throws -> UInt64 {
            XCTAssertNotNil(rules.present(from: scope, current: mac, admitted: true, mac: sample))
            return try XCTUnwrap(validate("new.example", 0))
        }
        func add(_ value: String) -> Rules.Effect? {
            rules.resolve(event(rules, "add|\(value)"), current: mac, admitted: true, mac: sample)
        }
        for (text, index) in [
            ("", 0), ("chromewebstore.google.com", 0), ("https://user@example.com", 0), ("a.example", -1),
            ("a.example", 2), ("a.example/\0", 0), ("a.example/" + String(repeating: "x", count: 16_384), 0),
        ] {
            let token = try prepare()
            XCTAssertNil(validate(text, index))
            XCTAssertNil(add(String(token)))
        }
        let replaced = try prepare()
        let current = try XCTUnwrap(validate("new.example", 1))
        XCTAssertGreaterThan(current, replaced)
        XCTAssertNil(add(String(replaced)))
        XCTAssertNil(add(String(current)))
        let stale = try prepare()
        XCTAssertNotNil(rules.present(from: scope, current: mac, admitted: true, mac: sample))
        XCTAssertNil(add(String(stale)))
        for prefix in ["0", "+", " ", "1|"] {
            let token = try prepare()
            XCTAssertNil(add(prefix + String(token)))
        }
        let token = try prepare()
        var changed = model
        changed.websiteProfiles?["new.example"] = model.profiles[1].id
        XCTAssertNil(
            rules.resolve(
                event(rules, "add|\(token)"), current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 1, workspace: changed)))
        rules.retire()
        XCTAssertNil(validate("new.example", 1))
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
        // Exactly 1 MiB per picker with seven rows and the draft fits the aggregate budget.
        model.profiles = (0..<256).map { _ in AvenProfile(name: String(repeating: "x", count: 4032)) }
        model.profiles[0].id = id
        model.websiteProfiles = Dictionary(uniqueKeysWithValues: (0..<7).map { ("\($0).example", id) })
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

    func testAddAtRuleAndPickerCapacityAllowsOnlyReplacements() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        for count in [4096, 7] {
            var model = workspace()
            let id = model.profiles[0].id
            if count == 7 {
                // Seven rules and the draft consume exactly eight 1 MiB pickers.
                model.profiles = (0..<256).map { _ in AvenProfile(name: String(repeating: "x", count: 4032)) }
                model.profiles[0].id = id
            }
            model.websiteProfiles = Dictionary(uniqueKeysWithValues: (0..<count).map { ("\($0).example", id) })
            let sample = Rules.Mac(scope: scope, source: source, revision: 1, workspace: model)
            XCTAssertNotNil(rules.present(from: scope, current: mac, admitted: true, mac: sample))
            func validate(_ text: String) -> UInt64? {
                rules.validate(text, profile: 1, revision: rules.revision, current: mac, admitted: true, mac: sample)
            }
            XCTAssertNil(validate("new.example"))
            let token = try XCTUnwrap(validate("https://0.example/path"))
            XCTAssertEqual(
                rules.resolve(event(rules, "add|\(token)"), current: mac, admitted: true, mac: sample),
                .add(host: "0.example", expected: id, requested: model.profiles[1].id))
        }
    }

    func testAddChecksEncodedSizeIncludingNextRevision() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let rules = Rules(navigation: navigation, macSource: source)
        var model = workspace()
        let id = model.profiles[0].id
        model.websiteProfiles = ["0.example": id]
        for _ in 1...7 {
            XCTAssertNotNil(
                rules.present(
                    from: scope, current: mac, admitted: true,
                    mac: .init(scope: scope, source: source, revision: 1, workspace: model)))
        }
        // Escaping quotes grows the encoded frame independently of picker memory.
        model.profiles += (0..<127).map { _ in AvenProfile(name: String(repeating: "\"", count: 4096)) }
        let size = try XCTUnwrap(
            rules.present(
                from: scope, current: mac, admitted: true,
                mac: .init(scope: scope, source: source, revision: 2, workspace: model))
        ).count
        let remaining = (1 << 20) - size
        model.profiles[1].name +=
            String(repeating: "\"", count: remaining / 2) + String(repeating: "x", count: remaining % 2)
        let sample = Rules.Mac(scope: scope, source: source, revision: 3, workspace: model)
        XCTAssertEqual(rules.present(from: scope, current: mac, admitted: true, mac: sample)?.count, 1 << 20)
        XCTAssertEqual(rules.revision, 9)
        // Even a replacement with one-digit indices would overflow at revision 10.
        XCTAssertNil(rules.validate("0.example", profile: 1, revision: 9, current: mac, admitted: true, mac: sample))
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
        func validate() throws -> Data {
            XCTAssertNotNil(present())
            let token = try XCTUnwrap(
                rules.validate("z.example", profile: 1, revision: rules.revision, current: windows, admitted: true))
            return event(rules, "add|\(token)")
        }
        let add = try validate()
        XCTAssertEqual(
            rules.resolve(add, current: windows, admitted: true),
            .add(host: "z.example", expected: model.profiles[0].id, requested: model.profiles[1].id))
        XCTAssertEqual(owner.revision, revision)
        let revoked = try validate()
        owner.protectedAccessChanged()
        XCTAssertNil(rules.resolve(revoked, current: windows, admitted: true))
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
