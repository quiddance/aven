import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWebsiteProfileMenuTests: XCTestCase {
    private typealias Menu = DesktopWebsiteProfileMenu
    private let store = UUID()
    private let host = "news.invalid"
    private let window = UUID()
    private let generation = UUID()
    private let tab = UUID()

    private func fixture() throws -> Workspace {
        var model = Workspace()
        model.profiles[0].name = "Work"
        model.profiles.append(AvenProfile(name: "Work"))
        var space = AvenSpace(name: "Inactive", profileID: model.profiles[0].id)
        var page = AvenTab(id: tab, url: try XCTUnwrap(URL(string: "https://saved.invalid/")), pinned: true)
        page.url = try XCTUnwrap(URL(string: "https://NEWS.invalid./page?q=1"))
        space.tabs = [page]
        model.spaces.append(space)
        model.websiteProfiles = [host: model.profiles[1].id]
        return model
    }

    private func mac(_ model: Workspace, revision: UInt64 = 1, grants: Set<UUID>? = nil) -> Menu.Source {
        .init(
            scope: .init(window: window, space: model.spaces[1].id, generation: generation),
            admitted: true,
            availability: .macOS(
                source: store, revision: revision, workspace: model,
                isPrivate: false, accessible: grants ?? Set(model.profiles.map(\.id))))
    }

    private func check(_ menu: Menu, _ context: Menu.Source, _ selected: Int, labels: [String] = ["Work", "Work"])
        throws
    {
        let frame = try XCTUnwrap(menu.present(context))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": menu.session.uuidString, "revision": 1,
                "profiles": labels, "selected": selected, "enabled": !labels.isEmpty,
            ])
        XCTAssertTrue(menu.isCurrent(context))
    }

    private func action(_ menu: Menu, _ index: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|choose|\(index)".utf8)
    }

    func testRuleAndEffectiveProfileAreIndependent() throws {
        var model = try fixture()
        let source = mac(model)
        let scope = source.scope
        let menu = Menu(scope: scope, macSource: store, tab: tab)
        try check(menu, source, 2)
        for bad in ["-1", "01", "+1", "3", "1\n", "1|0"] {
            XCTAssertNil(menu.resolve(action(menu, bad), current: source))
        }
        let change = action(menu, "1")
        XCTAssertEqual(
            menu.resolve(change, current: source),
            .choose(
                space: scope.space, tab: tab, host: host, expected: model.profiles[1].id, profile: model.profiles[0].id)
        )
        XCTAssertNil(menu.resolve(change, current: source))
        XCTAssertNil(menu.present(source))
        let remove = Menu(scope: scope, macSource: store, tab: tab)
        try check(remove, source, 2)
        XCTAssertNil(remove.resolve(change, current: source))
        XCTAssertEqual(
            remove.resolve(action(remove, "0"), current: source),
            .choose(space: scope.space, tab: tab, host: host, expected: model.profiles[1].id, profile: nil))

        model.websiteProfiles = nil
        model.spaces[1].tabs[0].pinned = false
        model.spaces[1].tabs[0].pinnedURL = nil
        model.spaces[1].tabs[0].profileID = model.profiles[1].id
        let ordinary = mac(model)
        let add = Menu(scope: scope, macSource: store, tab: tab)
        try check(add, ordinary, 0)
        XCTAssertEqual(
            add.resolve(action(add, "2"), current: ordinary),
            .choose(space: scope.space, tab: tab, host: host, expected: nil, profile: model.profiles[1].id))
        let same = Menu(scope: scope, macSource: store, tab: tab)
        try check(same, ordinary, 0)
        XCTAssertNil(same.resolve(action(same, "0"), current: ordinary))
        XCTAssertNil(same.resolve(action(same, "2"), current: ordinary))
    }

    func testReplacementOrLossOfAuthorityEvenOnStaleCallback() throws {
        let model = try fixture()
        let source = mac(model)
        var changed = [
            mac(model, revision: 2), mac(model, grants: [model.profiles[0].id]),
            mac(model, grants: [model.profiles[1].id]),
        ]
        var replacement = source
        replacement.scope = .init(window: window, space: source.scope.space, generation: UUID())
        changed.append(replacement)
        var denied = source
        denied.admitted = false
        changed.append(denied)
        let address = try XCTUnwrap(URL(string: "https://news.invalid/another"))
        let edits: [(inout Workspace) -> Void] = [
            { $0.websiteProfiles = nil },
            { $0.spaces[1].tabs[0].url = address },
            { $0.spaces[1].tabs[0].profileID = $0.profiles[1].id },
            { $0.spaces[1].tabs[0].pendingWebNavigation = true },
            { $0.spaces[1].tabs.removeAll() },
            { $0.spaces[1].protection = .init(method: .password) },
            { $0.profiles.swapAt(0, 1) },
            { $0.profiles[1].name = "Changed" },
            { $0.profiles.append($0.profiles[1]) },
        ]
        for edit in edits {
            var copy = model
            edit(&copy)
            changed.append(mac(copy))
        }
        for invalid in changed {
            let menu = Menu(scope: source.scope, macSource: store, tab: tab)
            try check(menu, source, 2)
            XCTAssertNil(menu.resolve(Data(), current: invalid))
            XCTAssertNil(menu.resolve(action(menu, "0"), current: source))
            XCTAssertNil(menu.present(source))
        }
    }

    func testMacLiveItemIsDisabledAndWebStoreUnavailable() throws {
        var model = try fixture()
        let scope = mac(model).scope
        let live = Menu(scope: scope, macSource: store, tab: tab)
        let address = model.spaces[1].tabs[0].url
        model.spaces[1].tabs[0].liveItem = .init(key: "live", url: address, title: "Managed")
        try check(live, mac(model), 0, labels: [])
        XCTAssertNil(live.resolve(action(live, "1"), current: mac(model)))
        model.spaces[1].tabs[0].liveItem = nil
        for url in ["https://chromewebstore.google.com/detail", "about:blank"] {
            model.spaces[1].tabs[0].url = try XCTUnwrap(URL(string: url))
            XCTAssertNil(Menu(scope: scope, macSource: store, tab: tab).present(mac(model)))
        }
    }

    func testMenuRecordAndByteLimits() throws {
        let model = try fixture()
        func present(_ labels: [String]) -> Data? {
            var sample = model
            sample.websiteProfiles = nil
            sample.profiles = [model.profiles[0]]
            sample.profiles[0].name = labels[0]
            sample.profiles += labels.dropFirst().map { AvenProfile(name: $0) }
            let source = mac(sample)
            return Menu(scope: source.scope, macSource: store, tab: tab).present(source)
        }
        XCTAssertNotNil(present(Array(repeating: "A", count: 255)))
        XCTAssertNil(present(Array(repeating: "A", count: 256)))
        XCTAssertNil(present(["a\u{2029}b"]))
        var labels = Array(repeating: String(repeating: "\"", count: 256), count: 235)
        labels += Array(repeating: "A", count: 19)
        labels.append(String(repeating: "A", count: 210))
        XCTAssertNotNil(present(labels))
        labels[254] += "A"
        XCTAssertNil(present(labels))
    }

    func testWindowsRequiresSettledWebPageAndCurrentAccess() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var model = try fixture()
        var pending = model.spaces[1].tabs[0]
        pending.id = UUID()
        pending.pendingWebNavigation = true
        model.spaces[1].tabs.append(pending)
        let owner = try settingsProfileFixture(model, locked: AvenProfile(name: "Secret"), file: file)
        let before = owner.rawSnapshot
        let scope = Menu.Scope(window: owner.primaryWindowID, space: model.spaces[1].id, generation: generation)
        let current = Menu.Source(scope: scope, admitted: true, availability: .windows)
        XCTAssertNil(Menu(scope: scope, owner: owner, tab: pending.id).present(current))
        let menu = Menu(scope: scope, owner: owner, tab: tab)
        try check(menu, current, 2)
        XCTAssertEqual(
            menu.resolve(action(menu, "0"), current: current),
            .choose(space: scope.space, tab: tab, host: host, expected: model.profiles[1].id, profile: nil))
        XCTAssertEqual(owner.rawSnapshot, before)
        let stale = Menu(scope: scope, owner: owner, tab: tab)
        try check(stale, current, 2)
        owner.protectedAccessChanged()
        XCTAssertNil(stale.resolve(action(stale, "1"), current: current))
    }
}
