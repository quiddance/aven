import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopGlancePromotionTests: XCTestCase {
    private typealias Menu = DesktopGlancePromotion
    private let window = UUID(), generation = UUID(), store = UUID(), glance = UUID(), page = UUID()
    private let url = URL(string: "https://glance.invalid/example")!

    func testMenuWithoutFixedCommandStillValidatesEveryLabelAndRecord() {
        let full = Array(repeating: "Space", count: 256)
        XCTAssertTrue(DesktopCheckedMenu.fits(full, fixed: nil, separator: false))
        XCTAssertFalse(DesktopCheckedMenu.fits(full + ["Extra"], fixed: nil, separator: false))
        XCTAssertFalse(DesktopCheckedMenu.fits(full, fixed: "New Space…", separator: true))
        XCTAssertFalse(DesktopCheckedMenu.fits(["Bad\nName", "Space"], fixed: nil, separator: false))
        XCTAssertFalse(
            DesktopCheckedMenu.fits(
                Array(repeating: String(repeating: "a", count: 256), count: 256), fixed: nil, separator: false))
    }

    private func fixture() -> Workspace {
        var model = Workspace()
        let profile = AvenProfile(name: "Other")
        model.profiles.append(profile)
        model.spaces.append(AvenSpace(name: model.spaces[0].name, profileID: profile.id))
        return model
    }

    private func mac(_ model: Workspace, revision: UInt64 = 1, grants: Set<UUID>? = nil) -> Menu.Source {
        .init(
            scope: .init(window: window, space: model.selectedSpaceID, generation: generation),
            admitted: true,
            availability: .macOS(
                source: store, revision: revision, workspace: model, isPrivate: false,
                accessible: grants ?? Set(model.profiles.map(\.id))),
            glance: glance, page: page, profile: model.spaces[0].profileID, url: url, navigation: 1, enabled: true)
    }

    private func menu(_ source: Menu.Source) -> Menu {
        Menu(scope: source.scope, macSource: store, glance: glance, page: page)
    }

    private func command(_ menu: Menu, _ action: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(action)".utf8)
    }

    func testDuplicateNamesUseDistinctTargetsAndOnlyOneProposal() throws {
        var model = fixture()
        let source = mac(model)
        let primary = menu(source)
        let data = try XCTUnwrap(primary.present(source))
        let row: [String: Any] = ["name": model.spaces[0].name, "enabled": true]
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: data) as? NSDictionary,
            [
                "version": 1, "session": primary.session.uuidString, "revision": 1, "style": "mac",
                "enabled": true, "spaces": [row, row], "current": 0,
            ])
        let action = command(primary, "primary")
        XCTAssertEqual(
            primary.resolve(action, current: source), .adopt(glance: glance, page: page, space: model.selectedSpaceID))
        XCTAssertNil(primary.resolve(command(primary, "open|1"), current: source))
        XCTAssertNil(primary.present(source))
        let list = menu(source)
        XCTAssertNotNil(list.present(source))
        XCTAssertNil(list.resolve(action, current: source))
        for bad in ["open|-1", "open|01", "open|+1", "open|2", "primary|", "open|1\n", "open|"] {
            XCTAssertNil(list.resolve(command(list, bad), current: source))
        }
        let choose = command(list, "open|1")
        let other = model.spaces[1].id
        XCTAssertEqual(list.resolve(choose, current: source), .reload(glance: glance, page: page, space: other))
        XCTAssertNil(list.resolve(choose, current: source))
        model.websiteProfiles = ["glance.invalid": source.profile]
        let bound = mac(model)
        let rerouted = menu(bound)
        XCTAssertNotNil(rerouted.present(bound))
        XCTAssertEqual(
            rerouted.resolve(command(rerouted, "open|1"), current: bound),
            .adopt(glance: glance, page: page, space: other))
    }

    func testAuthorityOrDocumentReplacementPermanentlyRevokesEarlierActions() {
        let model = fixture()
        let source = mac(model)
        var replaced = model
        replaced.spaces[1].id = UUID()
        var changes = [mac(replaced), mac(model, revision: 2), mac(model, grants: [source.profile])]
        let mutations: [(inout Menu.Source) -> Void] = [
            { $0.scope = .init(window: UUID(), space: $0.scope.space, generation: $0.scope.generation) },
            { $0.scope = .init(window: $0.scope.window, space: $0.scope.space, generation: UUID()) },
            { $0.admitted = false }, { $0.enabled = false }, { $0.page = UUID() }, { $0.glance = UUID() },
            { $0.navigation += 1 }, { $0.url = $0.url.appendingPathComponent("next") }, { $0.profile = UUID() },
        ]
        for change in mutations {
            var copy = source
            change(&copy)
            changes.append(copy)
        }
        for changed in changes {
            let opening = menu(source)
            XCTAssertNotNil(opening.present(source))
            XCTAssertNil(opening.resolve(command(opening, "open|1"), current: changed))
            XCTAssertFalse(opening.isCurrent(source))
        }
        let dismissed = menu(source)
        XCTAssertNotNil(dismissed.present(source))
        dismissed.retire()
        XCTAssertNil(dismissed.resolve(command(dismissed, "primary"), current: source))
    }

    func testProtectedPrimaryUsesCurrentAccessWithoutDisablingOtherSpaces() {
        var model = fixture()
        model.spaces[0].protection = .init(method: .password)
        let source = mac(model)
        let unlocked = menu(source)
        XCTAssertNotNil(unlocked.present(source))
        XCTAssertEqual(
            unlocked.resolve(command(unlocked, "primary"), current: source),
            .adopt(glance: glance, page: page, space: model.selectedSpaceID))
        var locked = mac(model, grants: [model.spaces[1].profileID])
        locked.profile = model.spaces[1].profileID
        let alternate = menu(locked)
        XCTAssertNotNil(alternate.present(locked))
        XCTAssertNil(alternate.resolve(command(alternate, "primary"), current: locked))
        XCTAssertEqual(
            alternate.resolve(command(alternate, "open|1"), current: locked),
            .adopt(glance: glance, page: page, space: model.spaces[1].id))
    }

    func testDisabledAndMalformedTargets() {
        var model = fixture()
        var source = mac(model, grants: [model.spaces[0].profileID])
        let denied = menu(source)
        XCTAssertNotNil(denied.present(source))
        XCTAssertNil(denied.resolve(command(denied, "open|1"), current: source))
        XCTAssertNotNil(denied.resolve(command(denied, "primary"), current: source))
        source.enabled = false
        let disabled = menu(source)
        XCTAssertNotNil(disabled.present(source))
        for action in ["primary", "open|0"] {
            XCTAssertNil(disabled.resolve(command(disabled, action), current: source))
        }
        for name in [" ", "\u{2028}", "x\n", String(repeating: "é", count: 129)] {
            model.spaces[0].name = name
            let invalid = mac(model)
            XCTAssertNil(menu(invalid).present(invalid))
        }
        model = fixture()
        model.spaces[1].id = model.spaces[0].id
        XCTAssertNil(menu(mac(model)).present(mac(model)))
        let profile = model.profiles[0].id
        model.spaces = (0..<256).map { _ in AvenSpace(name: "X", profileID: profile) }
        model.selectedSpaceID = model.spaces[0].id
        XCTAssertNotNil(menu(mac(model)).present(mac(model)))
        for index in model.spaces.indices { model.spaces[index].name = String(repeating: "X", count: 256) }
        XCTAssertNil(menu(mac(model)).present(mac(model)))
    }

    func testWindowsPreflightDoesNotTransferAndRechecksLiveSession() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let model = fixture()
        let owner = try settingsProfileFixture(model, locked: AvenProfile(name: "Locked"), file: file)
        let profile = model.spaces[0].profileID
        let legacyPage = UUID()
        let legacy = try XCTUnwrap(owner.beginGlance(from: nil, profile: profile, page: legacyPage))
        let id = try XCTUnwrap(owner.beginGlance(from: nil, profile: profile, page: page, independent: true))
        let navigation = DesktopGlances.Page(url: url, title: "Synthetic")
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: navigation))
        var source = Menu.Source(
            scope: .init(window: owner.primaryWindowID, space: model.selectedSpaceID, generation: generation),
            admitted: true, availability: .windows, glance: id, page: page, profile: profile, url: url,
            navigation: 1, enabled: true)
        XCTAssertTrue(owner.glances.update(legacy, page: legacyPage, navigation: navigation))
        var old = source
        old.page = legacyPage
        old.glance = legacy
        let unsupported = Menu(scope: old.scope, owner: owner, glance: legacy, page: legacyPage)
        XCTAssertNil(unsupported.present(old))
        XCTAssertTrue(owner.glances.discard(legacy, page: legacyPage))

        let revision = owner.revision
        func open() -> Menu {
            let opening = Menu(scope: source.scope, owner: owner, glance: id, page: page)
            XCTAssertNotNil(opening.present(source))
            return opening
        }
        let choice = Menu(scope: source.scope, owner: owner, glance: id, page: page)
        let frame = try XCTUnwrap(choice.present(source))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        let rows = try XCTUnwrap(fields["spaces"] as? [NSDictionary])
        let visible = try XCTUnwrap(owner.commandSnapshot(in: nil))
        XCTAssertEqual(rows.compactMap { $0["name"] as? String }, visible.spaces.map(\.name))
        XCTAssertEqual(rows.last?["enabled"] as? Bool, false)
        XCTAssertFalse(String(decoding: frame, as: UTF8.self).contains("Locked"))
        XCTAssertNil(choice.resolve(command(choice, "open|2"), current: source))
        XCTAssertEqual(
            choice.resolve(command(choice, "open|1"), current: source),
            .reload(glance: id, page: page, space: model.spaces[1].id))
        let primary = open()
        XCTAssertEqual(
            primary.resolve(command(primary, "primary"), current: source),
            .adopt(glance: id, page: page, space: model.selectedSpaceID))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertNil(owner.rawSnapshot?.tabLocation(id))
        let stale = open()
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: navigation))
        XCTAssertNil(stale.resolve(command(stale, "primary"), current: source))
        source.navigation += 1
        let revoked = open()
        owner.protectedAccessChanged()
        XCTAssertFalse(revoked.isCurrent(source))
        let closing = open()
        XCTAssertNotNil(owner.glances.requestClose(id, page: page))
        XCTAssertNil(closing.resolve(command(closing, "open|1"), current: source))
    }
}
