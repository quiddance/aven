import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceProfileMenuTests: XCTestCase {
    private typealias Menu = DesktopSpaceProfileMenu
    private let store = UUID()
    private let workspace: Workspace = {
        var model = Workspace()
        model.profiles[0].name = "Work"
        let other = AvenProfile(name: "Work")
        model.profiles.append(other)
        model.spaces.append(AvenSpace(name: "Inactive", profileID: other.id))
        return model
    }()

    private func scope(_ index: Int = 1) -> Menu.Scope {
        .init(window: UUID(), space: workspace.spaces[index].id, generation: UUID())
    }

    private func mac(
        _ scope: Menu.Scope, _ sample: Workspace? = nil, grants: Set<UUID>? = nil,
        revision: UInt64 = 1, admitted: Bool = true, isPrivate: Bool = false, source: UUID? = nil
    ) -> Menu.Source {
        let model = sample ?? workspace
        return .init(
            scope: scope, admitted: admitted,
            availability: .macOS(
                source: source ?? store, revision: revision, workspace: model, isPrivate: isPrivate,
                accessible: grants ?? Set(model.profiles.map(\.id))))
    }

    private func action(_ menu: Menu, _ suffix: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(suffix)".utf8)
    }

    private func check(_ menu: Menu, _ current: Menu.Source, selected: Int, labels: [String] = ["Work", "Work"]) throws
    {
        let data = try XCTUnwrap(menu.present(current))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": menu.session.uuidString, "revision": 1,
                "enabled": !labels.isEmpty, "profiles": labels, "selected": selected,
            ])
        XCTAssertTrue(menu.isCurrent(current))
    }

    func testCheckedChoiceAddressesTheOpeningSpaceAndConsumesOnce() throws {
        for index in 0...1 {
            let target = scope(index)
            let current = mac(target)
            let menu = Menu(scope: target, macSource: store)
            try check(menu, current, selected: index)
            let other = 1 - index
            for invalid in ["assign|00", "assign|+1", "assign|-1", "assign|2", "assign|0\n", "new|1"] {
                XCTAssertNil(menu.resolve(action(menu, invalid), current: current))
            }
            let assign = action(menu, "assign|\(other)")
            XCTAssertEqual(
                menu.resolve(assign, current: current),
                .assign(space: target.space, profile: workspace.profiles[other].id))
            XCTAssertNil(menu.resolve(assign, current: current))
            XCTAssertNil(menu.present(current))

            let same = Menu(scope: target, macSource: store)
            try check(same, current, selected: index)
            XCTAssertNil(same.resolve(assign, current: current))
            XCTAssertNil(same.resolve(action(same, "assign|\(index)"), current: current))
            XCTAssertNil(same.resolve(action(same, "new"), current: current))

            let fresh = Menu(scope: target, macSource: store)
            try check(fresh, current, selected: index)
            XCTAssertEqual(fresh.resolve(action(fresh, "new"), current: current), .newProfile(space: target.space))
            XCTAssertNil(fresh.resolve(action(fresh, "new"), current: current))
        }
    }

    func testProtectedAndDeniedProfilesNeverReachTheMenu() throws {
        var sample = workspace
        sample.spaces[0].protection = .init(method: .password)
        sample.profiles[0].name = "Secret"
        sample.profiles.append(AvenProfile(name: "Denied"))
        let target = scope()
        let only = mac(target, sample, grants: Set(workspace.profiles.map(\.id)))
        try check(Menu(scope: target, macSource: store), only, selected: 0, labels: ["Work"])
        let locked = scope(0)
        let menu = Menu(scope: locked, macSource: store)
        let current = mac(locked, sample)
        try check(menu, current, selected: 0, labels: [])
        XCTAssertNil(menu.resolve(action(menu, "new"), current: current))
        XCTAssertNil(menu.resolve(action(menu, "assign|0"), current: current))
        XCTAssertFalse(menu.isCurrent(mac(locked)))
    }

    func testStaleEventsObserveRevocationAndDismissalIsTerminal() throws {
        let target = scope()
        let current = mac(target)
        var reordered = workspace
        reordered.profiles.swapAt(0, 1)
        var assigned = workspace
        assigned.spaces[1].profileID = workspace.profiles[0].id
        var duplicate = workspace
        duplicate.profiles.append(workspace.profiles[0])
        var ambiguous = workspace
        ambiguous.spaces.append(workspace.spaces[1])
        var missing = workspace
        missing.spaces.removeLast()
        var protected = workspace
        protected.spaces[1].protection = .init(method: .password)
        for changed in [
            mac(target, reordered), mac(target, assigned), mac(target, duplicate), mac(target, ambiguous),
            mac(target, missing), mac(target, protected), mac(target, grants: [workspace.profiles[1].id]),
            mac(target, grants: []), mac(target, revision: 2), mac(target, admitted: false),
            mac(target, isPrivate: true), mac(target, source: UUID()), mac(scope()),
            mac(.init(window: target.window, space: target.space, generation: UUID())),
            mac(.init(window: target.window, space: workspace.spaces[0].id, generation: target.generation)),
        ] {
            let menu = Menu(scope: target, macSource: store)
            try check(menu, current, selected: 1)
            XCTAssertNil(menu.resolve(Data(), current: changed))
            XCTAssertNil(menu.resolve(action(menu, "new"), current: current))
            XCTAssertNil(menu.present(current))
        }
        let menu = Menu(scope: target, macSource: store)
        try check(menu, current, selected: 1)
        menu.retire()
        XCTAssertNil(menu.resolve(action(menu, "new"), current: current))
        XCTAssertNil(menu.present(current))
    }

    func testNativeRecordAndByteLimits() {
        let target = scope(0)
        func present(_ labels: [String]) -> Data? {
            var sample = workspace
            sample.profiles = [workspace.profiles[0]]
            sample.profiles[0].name = labels[0]
            sample.profiles += labels.dropFirst().map { AvenProfile(name: $0) }
            return Menu(scope: target, macSource: store).present(mac(target, sample))
        }
        for invalid in ["", " ", "a\u{2028}b", "a\u{2029}b", "a\u{85}b", String(repeating: "é", count: 129)] {
            XCTAssertNil(present([invalid]))
        }
        XCTAssertNotNil(present(Array(repeating: "A", count: 254)))
        XCTAssertNil(present(Array(repeating: "A", count: 255)))
        let full = String(repeating: "\"", count: 256)
        var exact = Array(repeating: full, count: 235) + Array(repeating: "A", count: 18)
        exact.append(String(repeating: "A", count: 212))
        XCTAssertNotNil(present(exact))
        exact[253] += "A"
        XCTAssertNil(present(exact))
    }

    func testWindowsLiveWindowAndAccessRevisions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let owner = try settingsProfileFixture(workspace, locked: AvenProfile(name: "Secret"), file: file)
        let before = owner.rawSnapshot
        func open(_ window: UUID, _ space: UUID) -> (Menu, Menu.Source) {
            let target = Menu.Scope(window: window, space: space, generation: UUID())
            return (Menu(scope: target, owner: owner), .init(scope: target, admitted: true, availability: .windows))
        }
        let locked = try XCTUnwrap(before?.spaces.first { $0.protection != nil })
        let (disabled, unavailable) = open(owner.primaryWindowID, locked.id)
        try check(disabled, unavailable, selected: 0, labels: [])
        let target = workspace.spaces[1].id
        let (menu, current) = open(owner.primaryWindowID, target)
        try check(menu, current, selected: 1)
        XCTAssertEqual(
            menu.resolve(action(menu, "assign|0"), current: current),
            .assign(space: target, profile: workspace.profiles[0].id))
        XCTAssertEqual(owner.rawSnapshot, before)
        var child = owner.openRegularWindow(from: nil)
        let (other, childSource) = open(try XCTUnwrap(child?.id), target)
        try check(other, childSource, selected: 1)
        child = nil
        XCTAssertNil(other.resolve(action(other, "new"), current: childSource))
        let (stale, source) = open(owner.primaryWindowID, target)
        try check(stale, source, selected: 1)
        owner.protectedAccessChanged()
        XCTAssertNil(stale.resolve(action(stale, "new"), current: source))
    }
}
