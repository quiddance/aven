import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfilePresentationTests: XCTestCase {
    private typealias Profiles = DesktopProfilePresentation
    private typealias Navigation = DesktopSettingsNavigation
    private let window = UUID()
    private let source = UUID()
    private let workspace = Workspace()
    private let generation = UUID()
    private let windows = Navigation.Host.windows(siteTransparency: true)
    private let mac = Navigation.Host.macOS(
        account: .excluded, accountTitle: nil, profileAccessible: true, browserSource: true)

    private var selected: Profiles.Selection {
        .init(profile: workspace.profiles[0].id, generation: generation)
    }

    private func navigation(_ host: Navigation.Host) -> Navigation {
        let navigation = Navigation(window: window, host: host)
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: host, admitted: true))
        return navigation
    }

    private func observation(
        _ scope: Navigation.Scope, store: UUID? = nil, revision: UInt64 = 1, profile: UUID? = nil,
        accessible: Bool = true, selection: Profiles.Selection? = nil, engine: Profiles.Selection? = nil,
        engineRevision: UInt64 = 1, ask: Bool? = false, folder: String? = "Downloads", pages: Bool = true,
        search: Profiles.Search? = nil
    ) -> Profiles.Availability {
        let active = selection ?? selected
        return .macOS(
            .init(
                scope: scope, source: store ?? source, revision: revision, workspace: workspace,
                profile: profile ?? active.profile, accessible: accessible),
            selection: active,
            engine: .init(
                selection: engine ?? active, revision: engineRevision, ask: ask, folder: folder, pages: pages,
                search: search))
    }

    private func event(_ pane: Profiles, _ suffix: String) -> Data {
        Data("1|\(window.uuidString)|\(pane.session.uuidString)|\(pane.revision)|\(suffix)".utf8)
    }

    func testOnlyApprovedFieldsAndTypedEffects() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = observation(scope)
        func present() -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: current)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 1,
                "style": "mac", "ask": false, "folder": "Downloads", "pages": true,
            ])
        let target = Profiles.Target(selection: selected, engineRevision: 1)
        let actions: [(String, Profiles.Effect)] = [
            ("ask|1", .ask(target, true)), ("folder|choose", .chooseFolder(target)),
            ("page|privacy", .page(target, .privacy)), ("page|cookies", .page(target, .cookies)),
            ("page|passwords", .page(target, .passwords)), ("page|payments", .page(target, .payments)),
            ("page|notifications", .page(target, .notifications)), ("page|clearData", .page(target, .clearData)),
        ]
        for (suffix, effect) in actions {
            XCTAssertNotNil(present())
            let intent = event(pane, suffix)
            XCTAssertEqual(pane.resolve(intent, current: mac, admitted: true, availability: current), effect)
            XCTAssertNil(pane.resolve(intent, current: mac, admitted: true, availability: current))
        }
        for suffix in [
            "ask|0", "ask|01", "page|clearData\n", "page|settings", "page|search", "page|extensions",
            "page|chrome://settings/privacy", "folder|/tmp", "folder|choose|1", String(repeating: "x", count: 129),
        ] {
            XCTAssertNotNil(present())
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: current))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: current))
        }
    }

    func testRejectUnsafeLabelsAndUnavailableControls() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        func present(_ facts: Profiles.Availability) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: facts)
        }
        for label in [
            "", "   ", ".", "..", "/tmp/private", "C:\\files", "file:secret", "x\n", "x\u{7f}",
            String(repeating: "é", count: 128), selected.profile.uuidString,
        ] {
            XCTAssertNil(present(observation(scope, folder: label)))
        }
        XCTAssertNotNil(present(observation(scope, folder: String(repeating: "a", count: 255))))
        XCTAssertNil(present(observation(scope, ask: nil, folder: nil, pages: false)))
        let folder = observation(scope, ask: nil, folder: "Choose…", pages: false)
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(folder))) as? NSDictionary)
        XCTAssertNil(frame["ask"])
        XCTAssertNil(frame["pages"])
        XCTAssertEqual(frame["folder"] as? String, "Choose…")
        for suffix in ["ask|1", "page|privacy"] {
            XCTAssertNotNil(present(folder))
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: folder))
        }
    }

    func testStoreAndEngineMustStillMatchTheSelection() {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let current = observation(scope)
        let returned = Profiles.Selection(profile: selected.profile, generation: UUID())
        let deleted = Profiles.Selection(profile: UUID(), generation: UUID())
        let invalid = [
            observation(scope, store: UUID()), observation(scope, accessible: false),
            observation(scope, profile: UUID()), observation(scope, selection: deleted),
            observation(scope, engine: returned), observation(self.navigation(mac).snapshot.scope),
        ]
        for facts in invalid {
            XCTAssertNil(pane.present(from: scope, current: mac, admitted: true, availability: facts))
        }
        for facts in invalid + [
            observation(scope, revision: 2), observation(scope, selection: returned),
            observation(scope, engineRevision: 2), observation(scope, ask: true),
            observation(scope, folder: "Other"), observation(scope, pages: false),
        ] {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
            XCTAssertNil(pane.resolve(event(pane, "folder|choose"), current: mac, admitted: true, availability: facts))
        }
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        let action = event(pane, "ask|1")
        XCTAssertNil(pane.resolve(action, current: mac, admitted: false, availability: current))
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: current))
        XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: current))
        XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: current))
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(pane.resolve(event(pane, "ask|1"), current: mac, admitted: true, availability: current))
    }

    func testWindowsHeaderSelectionAndProtectedAccess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var seed = workspace
        let other = AvenProfile(name: "Other")
        let locked = AvenProfile(name: "Locked")
        seed.profiles.append(other)
        var owner: DesktopWorkspace? = try settingsProfileFixture(seed, locked: locked, file: file)
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: try XCTUnwrap(owner))
        func facts(_ profile: UUID) -> Profiles.Availability {
            let selection = Profiles.Selection(profile: profile, generation: UUID())
            return .windows(
                selection: selection,
                engine: .init(selection: selection, revision: 1, ask: true, folder: nil, pages: true))
        }
        let current = facts(other.id)
        func present(_ values: Profiles.Availability) -> Data? {
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: values)
        }
        func resolve(_ values: Profiles.Availability) -> Profiles.Effect? {
            pane.resolve(event(pane, "ask|0"), current: windows, admitted: true, availability: values)
        }
        XCTAssertNil(present(facts(locked.id)))
        XCTAssertNil(present(facts(UUID())))
        let before = owner?.revision
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(current))) as? NSDictionary)
        XCTAssertEqual(frame["style"] as? String, "windows")
        XCTAssertNil(frame["folder"])
        guard case .windows(let selection, _) = current else { return XCTFail() }
        XCTAssertEqual(selection.profile, other.id)
        XCTAssertEqual(resolve(current), .ask(.init(selection: selection, engineRevision: 1), false))
        XCTAssertEqual(owner?.revision, before)
        XCTAssertNotNil(present(current))
        XCTAssertNil(resolve(facts(selected.profile)))
        XCTAssertNotNil(present(current))
        XCTAssertNil(resolve(facts(other.id)))
        XCTAssertNotNil(present(current))
        owner?.protectedAccessChanged()
        XCTAssertNil(resolve(current))
        XCTAssertNotNil(present(current))
        owner?.visitSnapshot { _ in XCTAssertNil(resolve(current)) }
        XCTAssertNil(resolve(current))
        XCTAssertNotNil(present(current))
        owner = nil
        XCTAssertNil(resolve(current))
    }

    func testWindowsWorkspaceRevisionInvalidatesAction() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        let facts = Profiles.Availability.windows(
            selection: selected,
            engine: .init(selection: selected, revision: 1, ask: true, folder: nil, pages: true))
        XCTAssertNotNil(
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: facts))
        let action = event(pane, "ask|0")
        try owner.mutate { $0.sidebarPosition = .right }
        XCTAssertNil(pane.resolve(action, current: windows, admitted: true, availability: facts))
    }
}

extension DesktopProfilePresentationTests {
    func testSearchUsesPrivateOrderedKeysAndExactActions() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let first = UUID()
        let second = UUID()
        let third = UUID()
        func facts(
            _ keys: [UUID], current: UUID, suggest: Bool = false, manage: Bool = true, revision: UInt64 = 9,
            binding: Profiles.Selection? = nil
        ) -> Profiles.Availability {
            observation(
                scope, ask: nil, folder: nil, pages: false,
                search: .init(
                    selection: binding ?? selected, revision: revision,
                    providers: keys.map { .init(key: $0, name: "Same") }, selected: current,
                    suggestions: suggest, manage: manage))
        }
        let keys = [first, second, third]
        let values = facts(keys, current: first)
        func present() -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: values)
        }
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present())) as? NSDictionary)
        XCTAssertEqual(
            frame,
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 1,
                "style": "mac", "engines": ["Same", "Same", "Same"], "selected": 0, "suggestions": false,
                "manage": true,
            ])
        let target = Profiles.Target(selection: selected, engineRevision: 9)
        let actions: [(String, Profiles.Effect)] = [
            ("engine|1", .engine(target, second)), ("engine|2", .engine(target, third)),
            ("suggestions|1", .suggestions(target, true)), ("manage|open", .page(target, .search)),
        ]
        for (suffix, expected) in actions {
            XCTAssertNotNil(present())
            let action = event(pane, suffix)
            XCTAssertEqual(pane.resolve(action, current: mac, admitted: true, availability: values), expected)
            XCTAssertNil(pane.resolve(action, current: mac, admitted: true, availability: values))
        }
        for changed in [
            facts([first, UUID(), third], current: first), facts([first, third, second], current: first),
            facts(keys, current: third), facts(keys, current: first, suggest: true),
            facts(keys, current: first, manage: false), facts(keys, current: first, revision: 10),
            facts(keys, current: first, binding: .init(profile: selected.profile, generation: UUID())),
        ] {
            XCTAssertNotNil(present())
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: changed))
            XCTAssertNil(pane.resolve(event(pane, "engine|1"), current: mac, admitted: true, availability: changed))
        }
        for suffix in [
            "engine|0", "engine|01", "engine|+1", "engine|-1", "engine|3", "engine|1\n", "engine|1|1",
            "engine|999999999999999999999999999", "engine|\(second)", "suggestions|0", "suggestions|true",
            "manage|1", "page|search",
        ] {
            XCTAssertNotNil(present())
            XCTAssertNil(pane.resolve(event(pane, suffix), current: mac, admitted: true, availability: values))
        }
    }

    func testSearchRejectsInvalidAndOversizedMenus() {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let key = UUID()
        func present(_ providers: [Profiles.Provider], _ current: UUID?) -> Data? {
            pane.present(
                from: scope, current: mac, admitted: true,
                availability: observation(
                    scope,
                    search: .init(
                        selection: selected, revision: 9, providers: providers, selected: current, suggestions: nil,
                        manage: false)))
        }
        let first = Profiles.Provider(key: key, name: "First")
        XCTAssertNotNil(present([.init(key: key, name: "Docs: Reference")], key))
        XCTAssertNil(present([], key))
        XCTAssertNil(present([first], nil))
        XCTAssertNil(present([first], UUID()))
        XCTAssertNil(present([first, first], key))
        XCTAssertNil(present([first, .init(key: UUID(), name: "Other " + key.uuidString.lowercased())], key))
        XCTAssertNil(
            pane.present(
                from: scope, current: mac, admitted: true, availability: observation(scope, folder: key.uuidString)))
        for label in [
            "", "　", "Search\u{7f}", "Search\n", String(repeating: "é", count: 128),
            "https://example.test/", selected.profile.uuidString, key.uuidString,
        ] {
            XCTAssertNil(present([.init(key: key, name: label)], key))
        }
        let providers = (0..<256).map { _ in Profiles.Provider(key: UUID(), name: String(repeating: "a", count: 255)) }
        XCTAssertNotNil(present(providers, providers.last?.key))
        XCTAssertNil(present(providers + [first], key))
        let escaped = providers.map { Profiles.Provider(key: $0.key, name: String(repeating: "\"", count: 255)) }
        XCTAssertNil(present(escaped, escaped.last?.key))
        let facts = observation(
            scope,
            search: .init(
                selection: selected, revision: 9, providers: escaped, selected: escaped.last?.key, suggestions: nil,
                manage: false))
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: facts))
    }

    func testWindowsIndependentSearchCapabilities() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        let scope = navigation.snapshot.scope
        func facts(_ suggestions: Bool?, _ manage: Bool) -> Profiles.Availability {
            .windows(
                selection: selected,
                engine: .init(
                    selection: selected, revision: 7, ask: nil, folder: nil, pages: false,
                    search: .init(
                        selection: selected, revision: 9, providers: [], selected: nil, suggestions: suggestions,
                        manage: manage)))
        }
        func present(_ values: Profiles.Availability) -> Data? {
            pane.present(from: scope, current: windows, admitted: true, availability: values)
        }
        let values = facts(true, false)
        XCTAssertNil(present(facts(nil, false)))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(present(values))) as? NSDictionary)
        XCTAssertEqual(frame["suggestions"] as? Bool, true)
        for key in ["manage", "engines", "selected"] { XCTAssertNil(frame[key]) }
        let target = Profiles.Target(selection: selected, engineRevision: 9)
        XCTAssertEqual(
            pane.resolve(event(pane, "suggestions|0"), current: windows, admitted: true, availability: values),
            .suggestions(target, false))
        for suffix in ["engine|0", "manage|open"] {
            XCTAssertNotNil(present(values))
            XCTAssertNil(pane.resolve(event(pane, suffix), current: windows, admitted: true, availability: values))
        }
        let management = facts(nil, true)
        XCTAssertNotNil(present(management))
        XCTAssertEqual(
            pane.resolve(event(pane, "manage|open"), current: windows, admitted: true, availability: management),
            .page(target, .search))
    }
}

extension DesktopProfilePresentationTests {
    private func savedProviders(
        _ providers: [SearchProvider], in scope: Navigation.Scope, enabled: Bool = true,
        accessible: Bool = true, selection: Profiles.Selection? = nil, search: Profiles.Search? = nil
    ) -> Profiles.Availability {
        var snapshot = workspace
        let active = selection ?? selected
        XCTAssertTrue(snapshot.updateProfilePreferences(active.profile) { $0.searchProviders = providers })
        return .macOS(
            .init(
                scope: scope, source: source, revision: 1, workspace: snapshot,
                profile: active.profile, accessible: accessible),
            selection: active,
            engine: .init(
                selection: active, revision: 7, ask: nil, folder: nil, pages: false,
                search: search, customProviders: enabled))
    }

    func testSavedProvidersIndependentFromSearchEngines() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let first = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://one.test/?q=%s"))
        let second = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://two.test/{query}"))
        let rows = [first, second]
        let standalone = savedProviders(rows, in: scope)
        func frame(_ values: Profiles.Availability) throws -> NSDictionary {
            let data = pane.present(from: scope, current: mac, admitted: true, availability: values)
            return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? NSDictionary)
        }
        XCTAssertEqual(
            try frame(standalone),
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1,
                "revision": 1, "style": "mac",
                "customProviders": [
                    ["name": "Docs", "queryURL": "https://one.test/?q={query}"],
                    ["name": "Docs", "queryURL": "https://two.test/{query}"],
                ],
            ])
        let intent = event(pane, "removeProvider|1")
        let target = Profiles.Target(selection: selected, engineRevision: 7)
        XCTAssertEqual(
            pane.resolve(intent, current: mac, admitted: true, availability: standalone),
            .confirmRemoveProvider(target, second.id))
        XCTAssertNil(pane.resolve(intent, current: mac, admitted: true, availability: standalone))
        let empty = savedProviders([], in: scope)
        XCTAssertEqual(try frame(empty)["customProviders"] as? NSArray, [])
        XCTAssertNil(pane.resolve(event(pane, "removeProvider|0"), current: mac, admitted: true, availability: empty))

        let engine = UUID()
        let search = Profiles.Search(
            selection: selected, revision: 9,
            providers: [.init(key: engine, name: "Docs"), .init(key: UUID(), name: "Other")],
            selected: engine, suggestions: nil, manage: false)
        let disabled = savedProviders(rows, in: scope, enabled: false, search: search)
        XCTAssertNil(try frame(disabled)["customProviders"])
        XCTAssertNil(
            pane.resolve(event(pane, "removeProvider|0"), current: mac, admitted: true, availability: disabled))
        let both = savedProviders(rows, in: scope, search: search)
        XCTAssertEqual(try frame(both)["engines"] as? [String], ["Docs", "Other"])
        XCTAssertEqual(
            pane.resolve(event(pane, "removeProvider|0"), current: mac, admitted: true, availability: both),
            .confirmRemoveProvider(target, first.id))
        _ = try frame(both)
        XCTAssertEqual(
            pane.resolve(event(pane, "engine|1"), current: mac, admitted: true, availability: both),
            .engine(.init(selection: selected, engineRevision: 9), search.providers[1].key))
    }

    func testSavedProviderRejectsStaleOrForgedRemoval() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let first = try XCTUnwrap(SearchProvider(name: "Café", queryURL: "https://one.test/{query}"))
        let replacement = try XCTUnwrap(SearchProvider(name: first.name, queryURL: first.queryURL))
        let edited = try XCTUnwrap(SearchProvider(id: first.id, name: first.name, queryURL: "https://two.test/{query}"))
        let renamed = try XCTUnwrap(SearchProvider(id: first.id, name: "Cafe\u{301}", queryURL: first.queryURL))
        let rows = [first, replacement]
        let values = savedProviders(rows, in: scope)
        func present() {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
        }
        for changed in [
            savedProviders([replacement, first], in: scope), savedProviders([edited, replacement], in: scope),
            savedProviders([renamed, replacement], in: scope), savedProviders([first], in: scope),
            savedProviders(rows, in: scope, enabled: false), savedProviders(rows, in: scope, accessible: false),
            savedProviders(rows, in: scope, selection: .init(profile: selected.profile, generation: UUID())),
        ] {
            present()
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: changed))
            XCTAssertNil(
                pane.resolve(event(pane, "removeProvider|0"), current: mac, admitted: true, availability: changed))
        }
        for index in ["", "+0", "-0", "01", "-1", "2", "0|1", "0\n", first.id.uuidString, first.queryURL] {
            present()
            let forged = event(pane, "removeProvider|" + index)
            XCTAssertNil(pane.resolve(forged, current: mac, admitted: true, availability: values))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: values))
        }
        present()
        let stale = event(pane, "removeProvider|0")
        present()
        XCTAssertNil(pane.resolve(stale, current: mac, admitted: true, availability: values))
        XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: values))
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertNil(pane.resolve(event(pane, "removeProvider|0"), current: mac, admitted: true, availability: values))
    }

    func testSavedProviderBoundsAndIdentity() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        func present(_ rows: [SearchProvider]) -> Data? {
            pane.present(from: scope, current: mac, admitted: true, availability: savedProviders(rows, in: scope))
        }
        let base = "https://one.test/{query}"
        let full = base + String(repeating: "a", count: 16 * 1024 - base.utf8.count)
        let rows = try (0..<256).map { try XCTUnwrap(SearchProvider(name: "Docs \($0)", queryURL: base)) }
        XCTAssertNotNil(present(rows))
        XCTAssertNil(present(rows + [try XCTUnwrap(SearchProvider(name: "Extra", queryURL: base))]))
        XCTAssertNil(present([rows[0], rows[0]]))
        for name in ["bad\nname", String(repeating: "é", count: 128)] {
            XCTAssertNil(present([try XCTUnwrap(SearchProvider(name: name, queryURL: base))]))
        }
        XCTAssertNil(present([try XCTUnwrap(SearchProvider(name: "Docs", queryURL: full + "a"))]))
        let large = try (0..<8).map {
            try XCTUnwrap(SearchProvider(name: String(repeating: "a", count: 254) + String($0), queryURL: full))
        }
        XCTAssertNotNil(present([large[0]]))
        XCTAssertNil(present(large))
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: savedProviders(large, in: scope)))
    }

    func testWindowsCustomProviderUsesOnlySelectedAccessibleProfile() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var seed = workspace
        let other = AvenProfile(name: "Other")
        let locked = AvenProfile(name: "Locked")
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: "https://one.test/{query}"))
        seed.profiles.append(other)
        XCTAssertTrue(seed.updateProfilePreferences(other.id) { $0.searchProviders = [provider] })
        let owner = try settingsProfileFixture(
            seed, locked: locked, file: directory.appendingPathComponent("workspace.json"))
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        func facts(_ profile: UUID) -> Profiles.Availability {
            let active = Profiles.Selection(profile: profile, generation: generation)
            return .windows(
                selection: active,
                engine: .init(
                    selection: active, revision: 4, ask: nil, folder: nil, pages: false, customProviders: true))
        }
        func present(_ id: UUID) -> Data? {
            pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: facts(id))
        }
        let before = owner.revision
        XCTAssertNil(present(locked.id))
        XCTAssertNotNil(present(other.id))
        let target = Profiles.Target(selection: .init(profile: other.id, generation: generation), engineRevision: 4)
        XCTAssertEqual(
            pane.resolve(
                event(pane, "removeProvider|0"), current: windows, admitted: true, availability: facts(other.id)),
            .confirmRemoveProvider(target, provider.id))
        XCTAssertEqual(owner.revision, before)
        XCTAssertEqual(
            owner.rawSnapshot?.profiles.first { $0.id == other.id }?.preferences?.searchProviders, [provider])
        XCTAssertNotNil(present(other.id))
        owner.protectedAccessChanged()
        XCTAssertNil(
            pane.resolve(
                event(pane, "removeProvider|0"), current: windows, admitted: true, availability: facts(other.id)))
    }
}

extension DesktopProfilePresentationTests {
    func testAddProposalUsesCoreValidationAndOnlyLatestToken() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let old = try XCTUnwrap(SearchProvider(name: "Café", queryURL: "https://one.test/{query}"))
        let values = savedProviders([old], in: scope)
        func validate(_ name: String, _ address: String, revision: UInt64? = nil) throws -> (
            token: UInt64, duplicate: Bool
        ) {
            try XCTUnwrap(
                pane.validateProvider(
                    name, queryURL: address, revision: revision ?? pane.revision, current: mac, admitted: true,
                    availability: values))
        }
        let url = " https://two.test/?q=%s "
        func resolve(_ token: UInt64) -> Profiles.Effect? {
            pane.resolve(event(pane, "addProvider|\(token)"), current: mac, admitted: true, availability: values)
        }
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
        let initial = try validate("New", url)
        XCTAssertGreaterThan(initial.token, 0)
        let duplicate = try validate(" CAFE ", "")
        XCTAssertTrue(duplicate.duplicate)
        XCTAssertEqual(duplicate.token, 0)
        XCTAssertNil(resolve(initial.token))
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
        let replaced = try validate("New", url)
        XCTAssertGreaterThan(try validate("Other", url).token, replaced.token)
        XCTAssertNil(resolve(replaced.token))

        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
        let result = try validate("  Docs ", url)
        XCTAssertGreaterThan(result.token, initial.token)
        XCTAssertFalse(result.duplicate)
        XCTAssertNil(
            pane.validateProvider(
                "", queryURL: "", revision: pane.revision - 1, current: mac, admitted: true, availability: values))
        guard case .addProvider(let target, let provider) = resolve(result.token) else { return XCTFail() }
        XCTAssertEqual(target, .init(selection: selected, engineRevision: 7))
        XCTAssertNotEqual(provider.id, old.id)
        XCTAssertEqual(provider.name, "Docs")
        XCTAssertEqual(provider.queryURL, "https://two.test/?q={query}")
        XCTAssertNil(resolve(result.token))
        XCTAssertNil(
            pane.validateProvider(
                "Docs", queryURL: url, revision: pane.revision, current: mac, admitted: true, availability: values))
    }

    func testAddRejectsForgedTokensAndLostPermission() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = savedProviders([], in: scope)
        let locked = savedProviders([], in: scope, accessible: false)
        let url = "https://two.test/?q={query}"
        func validate(_ facts: Profiles.Availability) -> UInt64? {
            pane.validateProvider(
                "Docs", queryURL: url, revision: pane.revision, current: mac, admitted: true, availability: facts)?
                .token
        }
        func issue() throws -> UInt64 {
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
            let token = try XCTUnwrap(validate(values))
            XCTAssertGreaterThan(token, 0)
            return token
        }
        func resolve(_ token: String, with facts: Profiles.Availability) -> Profiles.Effect? {
            pane.resolve(event(pane, "addProvider|" + token), current: mac, admitted: true, availability: facts)
        }
        for suffix in ["0", "-1", "+1", "01", "1|1", "1\n", url, "18446744073709551616"] {
            let token = try issue()
            XCTAssertNil(resolve(suffix, with: values))
            XCTAssertNil(resolve(String(token), with: values))
        }
        let stale = try issue()
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
        XCTAssertNil(resolve(String(stale), with: values))
        let withdrawn = try issue()
        XCTAssertNil(validate(locked))
        XCTAssertNil(resolve(String(withdrawn), with: values))
        let hidden = try issue()
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: locked))
        XCTAssertNil(resolve(String(hidden), with: values))
        let provider = try XCTUnwrap(SearchProvider(name: "Docs", queryURL: url))
        for changed in [
            locked, savedProviders([provider], in: scope), observation(scope),
            savedProviders([], in: scope, selection: .init(profile: selected.profile, generation: UUID())),
        ] {
            let token = try issue()
            XCTAssertNil(resolve(String(token), with: changed))
        }
        let disabled = observation(scope)
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: disabled))
        XCTAssertNil(validate(disabled))
    }

    func testProviderDraftAndSuccessorFrameLimits() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let base = "https://one.test/{query}"
        let full = base + String(repeating: "a", count: 16 * 1024 - base.utf8.count)
        let title = String(repeating: "é", count: 127) + "x"
        func validate(_ name: String, _ address: String, saved: [SearchProvider] = []) throws -> UInt64 {
            let values = savedProviders(saved, in: scope)
            XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: values))
            return try XCTUnwrap(
                pane.validateProvider(
                    name, queryURL: address, revision: pane.revision, current: mac, admitted: true, availability: values
                )
            ).token
        }
        XCTAssertGreaterThan(try validate(title, full), 0)
        XCTAssertEqual(try validate(title + "x", base), 0)
        XCTAssertEqual(try validate("  ", base), 0)
        XCTAssertEqual(try validate("Docs\n", base), 0)
        for address in [
            "https://test/#q=%s", "ftp://test/%s", "https://%s.test", "https://u:p@test/%s", base + "\0", full + "a",
            String(full.dropLast(2)) + "%s",
        ] {
            XCTAssertEqual(try validate("Docs", address), 0)
        }
        let rows = try (0..<256).map { try XCTUnwrap(SearchProvider(name: "Docs \($0)", queryURL: base)) }
        XCTAssertGreaterThan(try validate(title, base, saved: Array(rows.dropLast())), 0)
        XCTAssertEqual(try validate(title, base, saved: rows), 0)
        let large = try (0..<7).map { try XCTUnwrap(SearchProvider(name: "Docs \($0)", queryURL: full)) }
        XCTAssertGreaterThan(try validate(title, base, saved: large), 0)
        XCTAssertEqual(try validate(title, full, saved: large), 0)
    }

    func testWindowsAddProposalNeverMutatesWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        let facts = Profiles.Availability.windows(
            selection: selected,
            engine: .init(selection: selected, revision: 2, ask: nil, folder: nil, pages: false, customProviders: true))
        func issue() throws -> Data {
            XCTAssertNotNil(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: facts))
            let result = try XCTUnwrap(
                pane.validateProvider(
                    "Library", queryURL: "http://library.test/%s", revision: pane.revision, current: windows,
                    admitted: true, availability: facts))
            XCTAssertGreaterThan(result.token, 0)
            return event(pane, "addProvider|\(result.token)")
        }
        let before = owner.revision
        let profiles = try XCTUnwrap(owner.rawSnapshot?.profiles)
        guard
            case .addProvider(let target, let provider) = pane.resolve(
                try issue(), current: windows, admitted: true, availability: facts)
        else { return XCTFail() }
        XCTAssertEqual(target, .init(selection: selected, engineRevision: 2))
        XCTAssertEqual(provider.queryURL, "http://library.test/{query}")
        XCTAssertEqual(owner.revision, before)
        XCTAssertEqual(owner.rawSnapshot?.profiles, profiles)
        let stale = try issue()
        owner.protectedAccessChanged()
        XCTAssertNil(pane.resolve(stale, current: windows, admitted: true, availability: facts))
    }
}

extension DesktopProfilePresentationTests {
    func testResumeProviderDraftRevalidatesWithoutSendingDraftText() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let values = savedProviders([], in: scope)
        let url = "https://draft.test/?q={query}"
        func validate(_ facts: Profiles.Availability) throws -> UInt64 {
            try XCTUnwrap(
                pane.validateProvider(
                    "Private draft", queryURL: url, revision: pane.revision, current: mac, admitted: true,
                    availability: facts)
            ).token
        }
        func frame(_ facts: Profiles.Availability, reset: Bool = false) throws -> NSDictionary {
            let bytes = try XCTUnwrap(
                pane.present(
                    from: scope, current: mac, admitted: true, availability: facts,
                    resetProviderDraft: reset))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        }
        XCTAssertNil(try frame(values)["resumeProviderDraft"])
        let first = try validate(values)
        XCTAssertGreaterThan(first, 0)
        let refreshed = savedProviders(
            [], in: scope,
            search: .init(
                selection: selected, revision: 2, providers: [], selected: nil, suggestions: true, manage: false))
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: refreshed))
        XCTAssertEqual(
            try frame(refreshed),
            [
                "window": window.uuidString, "session": pane.session.uuidString, "version": 1, "revision": 2,
                "style": "mac", "customProviders": [], "suggestions": true, "resumeProviderDraft": 1,
            ])
        XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: refreshed))
        XCTAssertNil(
            pane.resolve(event(pane, "addProvider|\(first)"), current: mac, admitted: true, availability: refreshed))
        XCTAssertEqual(try frame(values)["resumeProviderDraft"] as? UInt64, 2)
        let second = try validate(values)
        XCTAssertGreaterThan(second, first)
        guard
            case .addProvider(_, let proposal) = pane.resolve(
                event(pane, "addProvider|\(second)"), current: mac, admitted: true, availability: values)
        else { return XCTFail() }
        // A refused write can resume. A successful write explicitly resets the editor.
        XCTAssertEqual(try frame(values)["resumeProviderDraft"] as? UInt64, 3)
        XCTAssertGreaterThan(try validate(values), second)
        let saved = savedProviders([proposal], in: scope)
        XCTAssertNil(try frame(saved, reset: true)["resumeProviderDraft"])
        XCTAssertEqual(try frame(saved)["resumeProviderDraft"] as? UInt64, 5)
        pane.retire()
        XCTAssertNil(try frame(saved)["resumeProviderDraft"])
    }

    func testLateProviderValidationObservesAccessEvenAfterConsumption() throws {
        let navigation = navigation(mac)
        let scope = navigation.snapshot.scope
        let active = savedProviders([], in: scope)
        let locked = savedProviders([], in: scope, accessible: false)
        for consumed in [false, true] {
            for (admitted, facts) in [(false, active), (true, locked)] {
                let pane = Profiles(navigation: navigation, macSource: source)
                func resume() throws -> UInt64? {
                    let data = try XCTUnwrap(
                        pane.present(from: scope, current: mac, admitted: true, availability: active))
                    let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
                    return frame["resumeProviderDraft"] as? UInt64
                }
                XCTAssertNil(try resume())
                XCTAssertEqual(try resume(), 1)
                let result = try XCTUnwrap(
                    pane.validateProvider(
                        "Docs", queryURL: "https://docs.test/%s", revision: 2,
                        current: mac, admitted: true, availability: active))
                XCTAssertGreaterThan(result.token, 0)
                let action = event(pane, "addProvider|\(result.token)")
                XCTAssertNil(
                    pane.validateProvider(
                        "", queryURL: "", revision: 1, current: mac, admitted: true, availability: active))
                if consumed {
                    XCTAssertNotNil(pane.resolve(action, current: mac, admitted: true, availability: active))
                }
                XCTAssertNil(
                    pane.validateProvider(
                        "", queryURL: "", revision: 1, current: mac, admitted: admitted, availability: facts))
                XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: active))
                XCTAssertNil(try resume())
            }
        }
    }

    func testProviderDraftCannotCrossWithdrawalsBetweenActions() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let active = savedProviders([], in: scope)
        let locked = savedProviders([], in: scope, accessible: false)
        let returned = savedProviders([], in: scope, selection: .init(profile: selected.profile, generation: UUID()))
        func resume(_ facts: Profiles.Availability) throws -> UInt64? {
            let bytes = try XCTUnwrap(pane.present(from: scope, current: mac, admitted: true, availability: facts))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            return frame["resumeProviderDraft"] as? UInt64
        }
        XCTAssertNil(try resume(active))
        XCTAssertNil(try resume(returned))
        XCTAssertNil(try resume(active))
        XCTAssertNil(try resume(observation(scope)))
        XCTAssertNil(try resume(active))
        XCTAssertNil(pane.present(from: scope, current: mac, admitted: true, availability: locked))
        XCTAssertNil(try resume(active))
        XCTAssertFalse(pane.isCurrent(current: mac, admitted: false, availability: active))
        XCTAssertNil(try resume(active))
        for withdrawal in [locked, returned, observation(scope)] {
            let consumed = event(pane, "addProvider|0")
            XCTAssertNil(pane.resolve(consumed, current: mac, admitted: true, availability: active))
            XCTAssertFalse(pane.isCurrent(current: mac, admitted: true, availability: withdrawal))
            XCTAssertNil(try resume(active))
            XCTAssertNil(pane.resolve(event(pane, "addProvider|0"), current: mac, admitted: true, availability: active))
            XCTAssertNil(pane.resolve(consumed, current: mac, admitted: true, availability: withdrawal))
            XCTAssertNil(try resume(active))
        }
        XCTAssertTrue(navigation.perform(.back, from: scope, current: mac, admitted: true))
        XCTAssertTrue(
            navigation.perform(.select(.profiles), from: navigation.snapshot.scope, current: mac, admitted: true))
        let newScope = navigation.snapshot.scope
        let data = try XCTUnwrap(
            pane.present(
                from: newScope, current: mac, admitted: true,
                availability: savedProviders([], in: newScope)))
        XCTAssertNil(try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)["resumeProviderDraft"])
    }

    func testProviderResetPreflightsExactSuccessorBudget() throws {
        let navigation = navigation(mac)
        let pane = Profiles(navigation: navigation, macSource: source)
        let scope = navigation.snapshot.scope
        let base = "https://one.test/{query}"
        let large = base + String(repeating: "a", count: 16 * 1024 - base.utf8.count)
        let rows = try (0..<7).map { try XCTUnwrap(SearchProvider(name: "Docs \($0)", queryURL: large)) }
        let extra = try XCTUnwrap(SearchProvider(name: "New", queryURL: base))
        let size = try XCTUnwrap(
            pane.present(
                from: scope, current: mac, admitted: true, availability: savedProviders(rows + [extra], in: scope))
        ).count
        let capacity = 128 * 1024
        let full = base + String(repeating: "a", count: capacity - size)
        let facts = savedProviders(rows, in: scope)
        XCTAssertNotNil(pane.present(from: scope, current: mac, admitted: true, availability: facts))
        func validate(_ address: String) throws -> UInt64 {
            try XCTUnwrap(
                pane.validateProvider(
                    "New", queryURL: address, revision: pane.revision, current: mac, admitted: true, availability: facts
                )
            ).token
        }
        XCTAssertEqual(try validate(full + "a"), 0)
        let token = try validate(full)
        XCTAssertGreaterThan(token, 0)
        guard
            case .addProvider(_, let provider) = pane.resolve(
                event(pane, "addProvider|\(token)"), current: mac, admitted: true, availability: facts)
        else { return XCTFail() }
        let updated = savedProviders(rows + [provider], in: scope)
        XCTAssertEqual(
            pane.present(from: scope, current: mac, admitted: true, availability: updated, resetProviderDraft: true)?
                .count, capacity)
        for revision in 4...6 {
            let data = try XCTUnwrap(pane.present(from: scope, current: mac, admitted: true, availability: updated))
            XCTAssertEqual(data.count, capacity)
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            XCTAssertEqual(frame["revision"] as? Int, revision)
            XCTAssertNil(frame["resumeProviderDraft"])
            XCTAssertTrue(pane.isCurrent(current: mac, admitted: true, availability: updated))
        }
        XCTAssertEqual(
            pane.resolve(event(pane, "removeProvider|7"), current: mac, admitted: true, availability: updated),
            .confirmRemoveProvider(.init(selection: selected, engineRevision: 7), provider.id))
    }

    func testProviderDraftWindowsAccessRevision() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        defer { withExtendedLifetime(owner) {} }
        let navigation = navigation(windows)
        let pane = Profiles(navigation: navigation, owner: owner)
        let facts = Profiles.Availability.windows(
            selection: selected,
            engine: .init(selection: selected, revision: 2, ask: nil, folder: nil, pages: false, customProviders: true))
        func resume() throws -> UInt64? {
            let data = try XCTUnwrap(
                pane.present(from: navigation.snapshot.scope, current: windows, admitted: true, availability: facts))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
            return frame["resumeProviderDraft"] as? UInt64
        }
        XCTAssertNil(try resume())
        try owner.mutate { $0.sidebarPosition = .right }
        XCTAssertEqual(try resume(), 1)
        owner.protectedAccessChanged()
        XCTAssertNil(try resume())
    }
}
