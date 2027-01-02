import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabMenuTests: XCTestCase {
    private typealias Menu = DesktopTabMenu
    private let store = UUID(), window = UUID(), selected = UUID(), tab = UUID()

    private func model() -> Workspace {
        var workspace = Workspace()
        let url = URL(string: "https://example.invalid/secret")!
        workspace.spaces[0].tabs = [selected, tab].map { AvenTab(id: $0, url: url, title: "Same") }
        workspace.spaces[0].selectedTabID = selected
        return workspace
    }

    private func mac(_ model: Workspace, presentation: UUID = UUID(), show: Bool = true) -> Menu.Source {
        let scope = Menu.Scope(window: window, space: model.selectedSpaceID, generation: presentation)
        return .init(
            workspace: .init(
                scope: scope, admitted: true,
                availability: .macOS(
                    source: store, revision: 1, workspace: model, isPrivate: false,
                    accessible: Set(model.profiles.map(\.id)))),
            host: .macOS(showWindow: show))
    }

    private func menu(_ source: Menu.Source) -> Menu {
        Menu(scope: source.workspace.scope, macSource: store, tab: tab)
    }

    private func action(_ menu: Menu, _ suffix: String) -> Data {
        Data("1|\(menu.session.uuidString)|\(menu.revision)|\(suffix)".utf8)
    }

    private func check(_ menu: Menu, _ source: Menu.Source, duplicate: Bool = true, window: String = "enabled") throws {
        let frame = try XCTUnwrap(menu.present(source))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? NSDictionary)
        let scope = source.workspace.scope
        XCTAssertEqual(
            fields,
            [
                "version": 1, "session": menu.session.uuidString, "revision": 1,
                "window": scope.window.uuidString, "space": scope.space.uuidString,
                "presentation": scope.generation.uuidString, "tab": tab.uuidString,
                "duplicate": duplicate, "newWindow": window,
            ])
    }

    func testMacBackgroundTargetIsIndependentOfSelectionAndSingleUse() throws {
        let workspace = model()
        let source = mac(workspace)
        let first = menu(source)
        try check(first, source)
        for invalid in ["duplicate|", "window\n", "duplicate|0", "Window"] {
            XCTAssertNil(first.resolve(action(first, invalid), current: source))
        }
        let request = action(first, "window")
        XCTAssertEqual(first.resolve(request, current: source), .window(space: workspace.selectedSpaceID, tab: tab))
        XCTAssertNil(first.resolve(action(first, "duplicate"), current: source))
        XCTAssertNil(first.present(source))
        let next = mac(workspace, show: false)
        let second = menu(next)
        try check(second, next, window: "hidden")
        XCTAssertNil(second.resolve(request, current: next))
        XCTAssertNil(second.resolve(action(second, "window"), current: next))
        XCTAssertEqual(
            second.resolve(action(second, "duplicate"), current: next),
            .duplicate(space: workspace.selectedSpaceID, tab: tab))
        XCTAssertEqual(workspace.spaces[0].selectedTabID, selected)
    }

    func testRejectsUnsupportedOrAmbiguousRows() {
        let changes: [(inout Workspace) -> Void] = [
            { $0.spaces[0].tabs[1].pinned = true },
            { $0.spaces[0].tabs[1].folderID = UUID() },
            { $0.spaces[0].tabs[1].pendingWebNavigation = true },
            { $0.spaces[0].setSplit([self.selected, self.tab], layout: .sideBySide) },
            { $0.spaces[0].tabs[1].url = URL(string: "about:blank")! },
            { $0.spaces[0].tabs[0].id = self.tab },
            { $0.selectedSpaceID = UUID() },
        ]
        for change in changes {
            var workspace = model()
            change(&workspace)
            let source = mac(workspace)
            XCTAssertNil(menu(source).present(source))
        }
    }

    func testRechecksRowPresentationAndDuplicateDestinationAfterDismissal() throws {
        var workspace = model()
        let profile = AvenProfile(name: "Other")
        workspace.profiles.append(profile)
        var changes = [mac(workspace)]
        let source = mac(workspace)
        let presentation = source.workspace.scope.generation
        var edited = workspace
        edited.spaces[0].tabs[1].title = "New"
        changes.append(mac(edited, presentation: presentation))
        edited = workspace
        edited.websiteProfiles = ["example.invalid": profile.id]
        changes.append(mac(edited, presentation: presentation))
        var denied = source
        denied.workspace.admitted = false
        changes.append(denied)
        changes.append(mac(workspace, presentation: presentation, show: false))
        for changed in changes {
            let current = menu(source)
            try check(current, source)
            XCTAssertNil(current.resolve(action(current, "duplicate"), current: changed))
            XCTAssertFalse(current.isCurrent(source))
        }
        let dismissed = menu(source)
        try check(dismissed, source)
        dismissed.retire()
        XCTAssertNil(dismissed.resolve(action(dismissed, "window"), current: source))
    }

    func testIdenticalSidebarRefreshRevokesPreviousMenuPresentation() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let binding = DesktopSidebarBinding(owner: owner, window: state.windowID)
        let shown = try XCTUnwrap(binding.present(state))
        let scope = Menu.Scope(window: state.windowID, space: state.spaceID, generation: shown.token)
        let opening = Menu(scope: scope, owner: owner, tab: tab)
        var source = Menu.Source(
            workspace: .init(
                scope: scope, admitted: binding.isCurrent(state, presentation: shown.token), availability: .windows),
            host: .windows(row: 4, duplicate: true, window: 5))
        try check(opening, source)
        let refreshed = try XCTUnwrap(binding.present(state))
        XCTAssertNotEqual(shown.token, refreshed.token)
        XCTAssertTrue(binding.isCurrent(state))
        XCTAssertTrue(binding.isCurrent(state, presentation: refreshed.token))
        source.workspace.admitted = binding.isCurrent(state, presentation: shown.token)
        XCTAssertFalse(source.workspace.admitted)
        XCTAssertNil(opening.resolve(action(opening, "duplicate"), current: source))
        binding.retire()
        XCTAssertFalse(binding.isCurrent(state, presentation: refreshed.token))
    }

    func testWindowsTicketIdentityAvailabilityAndNoCommit() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let revision = owner.revision
        let space = workspace.selectedSpaceID
        func open(_ host: Menu.Host) -> (Menu, Menu.Source) {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: space, generation: UUID())
            return (
                Menu(scope: scope, owner: owner, tab: tab),
                .init(workspace: .init(scope: scope, admitted: true, availability: .windows), host: host)
            )
        }
        let (missing, invalid) = open(.windows(row: 0, duplicate: true, window: 1))
        XCTAssertNil(missing.present(invalid))
        let (disabled, denied) = open(.windows(row: 3, duplicate: false, window: 0))
        try check(disabled, denied, duplicate: false, window: "disabled")
        for key in ["duplicate", "window"] {
            XCTAssertNil(disabled.resolve(action(disabled, key), current: denied))
        }
        let (copy, current) = open(.windows(row: 4, duplicate: true, window: nil))
        try check(copy, current, window: "hidden")
        XCTAssertEqual(copy.resolve(action(copy, "duplicate"), current: current), .duplicate(space: space, tab: tab))
        let active = Menu.Host.windows(row: 5, duplicate: true, window: 6)
        for changed in [
            Menu.Host.windows(row: 7, duplicate: true, window: 6),
            .windows(row: 5, duplicate: true, window: 7), .windows(row: 5, duplicate: false, window: 6),
        ] {
            let (stale, original) = open(active)
            try check(stale, original)
            var fresh = original
            fresh.host = changed
            XCTAssertNil(stale.resolve(action(stale, "window"), current: fresh))
            XCTAssertFalse(stale.isCurrent(original))
        }
        let (show, visible) = open(active)
        try check(show, visible)
        XCTAssertEqual(show.resolve(action(show, "window"), current: visible), .window(space: space, tab: tab))
        XCTAssertEqual(owner.revision, revision)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].selectedTabID, selected)
        XCTAssertEqual(owner.rawSnapshot?.spaces[0].tabs.map(\.id), [selected, tab])
        let (revoked, old) = open(active)
        try check(revoked, old)
        owner.protectedAccessChanged()
        XCTAssertNil(revoked.resolve(action(revoked, "window"), current: old))
    }
}

extension DesktopTabMenuTests {
    private func moveEvent(_ menu: Menu, _ source: Menu.Source, _ suffix: String, windows: Bool = false) throws -> Data
    {
        let bytes = try XCTUnwrap(menu.present(source, includeMove: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let child = try XCTUnwrap(frame["moveTo"] as? NSDictionary)
        let session = try XCTUnwrap(child["session"] as? String)
        XCTAssertNotEqual(session, menu.session.uuidString)
        XCTAssertEqual(session, UUID(uuidString: session)?.uuidString)
        let rows: [[String: Any]] = [["name": "Same", "enabled": !windows], ["name": "Same", "enabled": true]]
        XCTAssertEqual(
            child,
            [
                "version": 1, "session": session, "revision": 1, "current": 0,
                "spaces": rows,
            ])
        return Data("1|\(session)|1|\(suffix)".utf8)
    }

    private func destinations() -> Workspace {
        var workspace = model()
        workspace.spaces[0].name = "Same"
        workspace.spaces.append(AvenSpace(name: "Same", profileID: workspace.profiles[0].id))
        return workspace
    }

    func testMoveAndParentShareOneOpeningEvenForDeclinedMacChoice() throws {
        let workspace = destinations()
        let space = workspace.selectedSpaceID
        let cases: [(String, Menu.Effect?)] = [
            ("move|1", .move(.move(space: space, tab: tab, destination: workspace.spaces[1].id))),
            ("new", .move(.newSpace(space: space, tab: tab))), ("move|0", nil),
        ]
        var previous = Data()
        for (suffix, expected) in cases {
            let source = mac(workspace)
            let parent = menu(source)
            let choice = try moveEvent(parent, source, suffix)
            XCTAssertNil(parent.resolve(previous, current: source))
            XCTAssertNil(parent.resolve(action(parent, suffix), current: source))
            XCTAssertTrue(parent.isCurrent(source))
            XCTAssertEqual(parent.resolve(choice, current: source), expected)
            XCTAssertFalse(parent.isCurrent(source))
            XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
            XCTAssertNil(parent.resolve(choice, current: source))
            previous = choice
        }
        let source = mac(workspace)
        let parent = menu(source)
        let choice = try moveEvent(parent, source, "new")
        XCTAssertEqual(parent.resolve(action(parent, "window"), current: source), .window(space: space, tab: tab))
        XCTAssertNil(parent.resolve(choice, current: source))
    }

    func testBothOwnersMustStillAuthorizeTheSameRowAndTargets() throws {
        let workspace = destinations()
        let source = mac(workspace)
        let parent = menu(source)
        let child = try moveEvent(parent, source, "move|1")
        var replacement = workspace
        replacement.spaces[1].id = UUID()
        let changed = mac(replacement, presentation: source.workspace.scope.generation)
        XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: changed))
        XCTAssertNil(parent.resolve(child, current: source))

        let fresh = mac(workspace)
        let next = menu(fresh)
        let choice = try moveEvent(next, fresh, "new")
        var revoked = fresh
        revoked.host = .macOS(showWindow: false)
        XCTAssertNil(next.resolve(choice, current: revoked))
        XCTAssertNil(next.resolve(choice, current: fresh))
    }

    func testWindowsMoveUsesOriginalBackgroundTabAndCurrentTickets() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = destinations()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        for stale in [false, true] {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
            let parent = Menu(scope: scope, owner: owner, tab: tab)
            var source = Menu.Source(
                workspace: .init(scope: scope, admitted: true, availability: .windows),
                host: .windows(row: 7, duplicate: true, window: 8))
            let move = try moveEvent(parent, source, "move|1", windows: true)
            if stale {
                source.host = .windows(row: 9, duplicate: true, window: 8)
                XCTAssertNil(parent.resolve(move, current: source))
            } else {
                XCTAssertEqual(
                    parent.resolve(move, current: source),
                    .move(.move(space: scope.space, tab: tab, destination: workspace.spaces[1].id)))
            }
            XCTAssertNil(parent.resolve(action(parent, "window"), current: source))
        }
        XCTAssertEqual(owner.rawSnapshot, before)
    }

    func testCombinedMenuRecordAndByteLimitsIncludeParent() {
        var workspace = model()
        let profile = workspace.profiles[0].id
        for _ in 1..<251 { workspace.spaces.append(AvenSpace(name: "X", profileID: profile)) }
        func accepts(show: Bool, split: Bool = false) -> Bool {
            var source = mac(workspace, show: show)
            source.host = .macOS(showWindow: show, split: split)
            return menu(source).present(source, includeMove: true) != nil
        }
        // 256 records, 12 header bytes and 46 bytes of fixed labels.
        for index in 0..<250 { workspace.spaces[index].name = String(repeating: "x", count: 241) }
        workspace.spaces[250].name = String(repeating: "y", count: 108)
        XCTAssertTrue(accepts(show: true))
        XCTAssertFalse(accepts(show: true, split: true))
        // Show in New Window and Open in Split View each add one 18-byte label.
        XCTAssertTrue(accepts(show: false, split: true))
        workspace.spaces[250].name += "x"
        XCTAssertFalse(accepts(show: false, split: true))
        XCTAssertFalse(accepts(show: true))
        XCTAssertTrue(accepts(show: false))
        workspace.spaces[250].name = "X"
        workspace.spaces.append(AvenSpace(name: "X", profileID: profile))
        XCTAssertFalse(accepts(show: true))
        XCTAssertTrue(accepts(show: false))
        workspace.spaces.append(AvenSpace(name: "X", profileID: profile))
        XCTAssertFalse(accepts(show: false))
    }
}

extension DesktopTabMenuTests {
    private func websiteActions(_ parent: Menu, _ source: Menu.Source) throws -> (choose: Data, new: Data) {
        let data = try XCTUnwrap(parent.present(source, includeMove: true, includeWebsite: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        let child = try XCTUnwrap(frame["websiteProfile"] as? NSDictionary)
        let website = try XCTUnwrap(child["session"] as? String)
        let move = try XCTUnwrap((frame["moveTo"] as? NSDictionary)?["session"] as? String)
        XCTAssertEqual(
            Set([parent.session.uuidString, website, move, source.workspace.scope.generation.uuidString]).count, 4)
        XCTAssertEqual(
            child,
            [
                "version": 1, "revision": 1, "session": website, "enabled": true,
                "profiles": ["Work", "Work"], "selected": 0,
            ])
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("example.invalid"))
        return (Data("1|\(website)|1|choose|2".utf8), Data("1|\(move)|1|new".utf8))
    }

    func testWebsiteRuleAndSiblingsHaveOneLifetime() throws {
        var workspace = destinations()
        workspace.profiles[0].name = "Work"
        workspace.profiles.append(AvenProfile(name: "Work"))
        let source = mac(workspace)
        let parent = menu(source)
        let events = try websiteActions(parent, source)
        XCTAssertNil(parent.resolve(action(parent, "choose|2"), current: source))
        XCTAssertEqual(
            parent.resolve(events.choose, current: source),
            .website(
                .choose(
                    space: workspace.selectedSpaceID, tab: tab, host: "example.invalid", expected: nil,
                    profile: workspace.profiles[1].id)))
        XCTAssertNil(parent.resolve(events.new, current: source))
        XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
        XCTAssertNil(parent.resolve(events.choose, current: source))
        XCTAssertNil(workspace.websiteProfiles?["example.invalid"])

        for change in ["website", "move", "parent"] {
            let original = mac(workspace)
            let next = menu(original)
            let pending = try websiteActions(next, original)
            var edited = workspace
            let request: Data
            switch change {
            case "website":
                edited.profiles[1].name = "Changed"
                request = pending.new
            case "move":
                edited.spaces[1].id = UUID()
                request = pending.choose
            default:
                edited.profiles.swapAt(0, 1)
                request = action(next, "window")
            }
            let changed = mac(edited, presentation: original.workspace.scope.generation)
            XCTAssertNil(next.resolve(request, current: changed))
            XCTAssertFalse(next.isCurrent(original))
            XCTAssertNil(next.resolve(pending.choose, current: original))
        }
    }

    func testWebsiteOnlyCheckedSelectionAndRemovalBothConsumeParent() throws {
        var workspace = model()
        let profile = workspace.profiles[0].id
        workspace.websiteProfiles = ["example.invalid": profile]
        for index in [0, 1] {
            let source = mac(workspace)
            let parent = menu(source)
            let bytes = try XCTUnwrap(parent.present(source, includeWebsite: true))
            let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
            XCTAssertNil(frame["moveTo"])
            let child = try XCTUnwrap(frame["websiteProfile"] as? NSDictionary)
            XCTAssertEqual(child["selected"] as? Int, 1)
            let session = try XCTUnwrap(child["session"] as? String)
            let request = Data("1|\(session)|1|choose|\(index)".utf8)
            let removal = Menu.Effect.website(
                .choose(
                    space: workspace.selectedSpaceID, tab: tab, host: "example.invalid", expected: profile, profile: nil
                ))
            XCTAssertEqual(parent.resolve(request, current: source), index == 0 ? removal : nil)
            XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
        }
    }

    func testIneligibleWebsiteOmittedButInvalidProjectionRetiresParent() throws {
        var workspace = model()
        workspace.profiles[0].name = String(repeating: "x", count: 257)
        let invalid = mac(workspace)
        let parent = menu(invalid)
        XCTAssertNil(parent.present(invalid, includeMove: true, includeWebsite: true))
        XCTAssertNil(parent.present(invalid))
        workspace.spaces[0].tabs[1].url = try XCTUnwrap(URL(string: "https://chromewebstore.google.com/"))
        let source = mac(workspace)
        let fresh = menu(source)
        let bytes = try XCTUnwrap(fresh.present(source, includeMove: true, includeWebsite: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        XCTAssertNil(frame["websiteProfile"])
        XCTAssertNotNil(frame["moveTo"])
        XCTAssertEqual(
            fresh.resolve(action(fresh, "duplicate"), current: source),
            .duplicate(space: workspace.selectedSpaceID, tab: tab))
    }

    func testWebsiteBudgetIncludesSiblingSubmenuAndParent() {
        var workspace = model()
        workspace.spaces[0].name = "X"
        workspace.profiles[0].name = String(repeating: "p", count: 59)
        for _ in 1..<248 { workspace.profiles.append(AvenProfile(name: String(repeating: "x", count: 244))) }
        func accepts(move: Bool = true) -> Bool {
            let source = mac(workspace)
            return menu(source).present(source, includeMove: move, includeWebsite: true) != nil
        }
        // 256 records, 12 header bytes, 76 fixed label bytes and one single-byte Space.
        XCTAssertTrue(accepts())
        workspace.profiles[0].name += "x"
        XCTAssertFalse(accepts())
        XCTAssertTrue(accepts(move: false))
        workspace.profiles[0].name = "Y"
        workspace.profiles.append(AvenProfile(name: "Z"))
        XCTAssertFalse(accepts())
        XCTAssertTrue(accepts(move: false))
    }
}

extension DesktopTabMenuTests {
    private func splitFrame(_ parent: Menu, _ source: Menu.Source, style: String?) throws {
        let data = try XCTUnwrap(parent.present(source))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        if let style {
            XCTAssertEqual(frame["splitView"] as? String, style)
        } else {
            XCTAssertNil(frame["splitView"])
        }
    }

    private func fullSplit() -> Workspace {
        var workspace = model()
        let members = [selected, UUID(), UUID(), UUID()]
        let url = workspace.spaces[0].tabs[0].url
        workspace.spaces[0].tabs += members.dropFirst().map { AvenTab(id: $0, url: url) }
        workspace.spaces[0].setSplit(members, layout: .grid)
        return workspace
    }

    func testMacSplitUsesSelectedOrBackgroundRowAndConsumesDeclinedChoice() throws {
        for target in [selected, tab] {
            let workspace = model()
            var source = mac(workspace)
            source.host = .macOS(showWindow: false, split: true)
            let parent = Menu(scope: source.workspace.scope, macSource: store, tab: target)
            try splitFrame(parent, source, style: "mac")
            XCTAssertNil(parent.resolve(action(parent, "split|0"), current: source))
            XCTAssertEqual(
                parent.resolve(action(parent, "split"), current: source),
                .split(space: workspace.selectedSpaceID, tab: target))
            XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
        }
        var full = mac(fullSplit())
        full.host = .macOS(showWindow: true, split: true)
        let denied = menu(full)
        try splitFrame(denied, full, style: "mac")
        XCTAssertNil(denied.resolve(action(denied, "split"), current: full))
        XCTAssertFalse(denied.isCurrent(full))
    }

    func testMacSplitRechecksAnchorAccessSelectionAndHost() throws {
        var workspace = model()
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        workspace.spaces[0].tabs[0].profileID = other.id
        for change in ["anchor", "grant", "selection", "host"] {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, split: true)
            let parent = menu(source)
            try splitFrame(parent, source, style: "mac")
            var changed = workspace
            if change == "anchor" {
                changed.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "https://next.invalid/"))
            }
            if change == "selection" { changed.spaces[0].selectedTabID = tab }
            var current = mac(changed, presentation: source.workspace.scope.generation)
            if change == "grant" {
                current.workspace.availability = .macOS(
                    source: store, revision: 1, workspace: changed, isPrivate: false,
                    accessible: [workspace.profiles[0].id])
            }
            if change != "host" { current.host = source.host }
            XCTAssertNil(parent.resolve(action(parent, "split"), current: current))
            XCTAssertFalse(parent.isCurrent(source))
        }
    }

    func testWindowsSplitChecksCorePreviewAndTicketWithoutMutation() throws {
        for (workspace, target, ticket, stale) in [
            (model(), selected, 8, false), (model(), tab, 8, false), (model(), tab, 0, false),
            (model(), tab, 8, true), (fullSplit(), tab, 8, false),
        ] {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            try JSONEncoder().encode(workspace).write(to: file)
            let owner = try DesktopWorkspace(path: file.path)
            let before = owner.rawSnapshot
            let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
            let parent = Menu(scope: scope, owner: owner, tab: target)
            var source = Menu.Source(
                workspace: .init(scope: scope, admitted: true, availability: .windows),
                host: .windows(row: 1, duplicate: true, window: nil, split: UInt64(ticket)))
            let offered = ticket != 0 && workspace.spaces[0].activeSplit == nil
            try splitFrame(parent, source, style: offered ? "windows" : nil)
            if stale { source.host = .windows(row: 1, duplicate: true, window: nil, split: 9) }
            XCTAssertEqual(
                parent.resolve(action(parent, "split"), current: source),
                offered && !stale ? .split(space: scope.space, tab: target) : nil)
            XCTAssertEqual(parent.isCurrent(source), !offered)
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }
}

extension DesktopTabMenuTests {
    private func pinFrame(_ parent: Menu, _ source: Menu.Source, style: String?) throws {
        let bytes = try XCTUnwrap(parent.present(source, includeMove: true, includeWebsite: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        if let style {
            XCTAssertEqual(frame["pin"] as? String, style)
        } else {
            XCTAssertNil(frame["pin"])
        }
    }

    func testMacPinConsumesOneOrdinaryRowAndRechecksAdmission() throws {
        let workspace = model()
        for target in [selected, tab] {
            var source = mac(workspace)
            source.host = .macOS(showWindow: false, pin: true)
            let parent = Menu(scope: source.workspace.scope, macSource: store, tab: target)
            try pinFrame(parent, source, style: "mac")
            XCTAssertNil(parent.resolve(action(parent, "pin|1"), current: source))
            let pin = action(parent, "pin")
            XCTAssertEqual(parent.resolve(pin, current: source), .pin(space: workspace.selectedSpaceID, tab: target))
            XCTAssertNil(parent.resolve(pin, current: source))
            XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
        }
        for revoked in [false, true] {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, pin: true)
            let parent = menu(source)
            try pinFrame(parent, source, style: "mac")
            var changed = source
            if revoked {
                changed.host = .macOS(showWindow: true)
            } else {
                changed.workspace.admitted = false
            }
            XCTAssertNil(parent.resolve(action(parent, "pin"), current: changed))
            XCTAssertFalse(parent.isCurrent(source))
        }
    }

    func testWindowsPinRequiresCurrentPreparationAndLeavesSnapshotUnchanged() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        for target in [selected, tab] {
            for ticket in [nil, 0, 7, 8] as [UInt64?] {
                let scope = Menu.Scope(
                    window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
                let parent = Menu(scope: scope, owner: owner, tab: target)
                var source = Menu.Source(
                    workspace: .init(scope: scope, admitted: true, availability: .windows),
                    host: .windows(row: 4, duplicate: true, window: nil, pin: ticket))
                let prepared = (ticket ?? 0) != 0
                try pinFrame(parent, source, style: prepared ? "windows" : nil)
                if ticket == 8 { source.host = .windows(row: 4, duplicate: true, window: nil, pin: 9) }
                let pin = action(parent, "pin")
                XCTAssertEqual(
                    parent.resolve(pin, current: source), ticket == 7 ? .pin(space: scope.space, tab: target) : nil)
                XCTAssertNil(parent.resolve(pin, current: source))
                XCTAssertEqual(parent.isCurrent(source), !prepared)
                XCTAssertEqual(owner.rawSnapshot, before)
            }
        }
    }

    func testCombinedBudgetIncludesMacPinAndItsDivider() {
        var workspace = model()
        let profile = workspace.profiles[0].id
        for _ in 1..<249 {
            workspace.spaces.append(AvenSpace(name: String(repeating: "x", count: 243), profileID: profile))
        }
        func accepts() -> Bool {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, pin: true)
            return menu(source).present(source, includeMove: true) != nil
        }
        // 256 records including the two dividers, 12 header bytes and 49 fixed label bytes.
        workspace.spaces[0].name = String(repeating: "y", count: 91)
        XCTAssertTrue(accepts())
        workspace.spaces[0].name += "x"
        XCTAssertFalse(accepts())
        workspace.spaces[0].name = "X"
        workspace.spaces.append(AvenSpace(name: "X", profileID: profile))
        XCTAssertFalse(accepts())
    }
}

extension DesktopTabMenuTests {
    private func folderModel() -> Workspace {
        var workspace = model()
        let first = AvenFolder(name: "Work")
        var nested = AvenFolder(name: "Links")
        nested.parentID = first.id
        workspace.spaces[0].folders = [first, AvenFolder(name: "Work"), nested]
        return workspace
    }

    private func placementFrame(
        _ parent: Menu, _ source: Menu.Source, labels: [String], windows: Bool = false, essential: Bool = false
    ) throws {
        let bytes = try XCTUnwrap(parent.present(source, includeMove: true, includeWebsite: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let style = windows ? "windows" : "mac"
        XCTAssertEqual(frame["pin"] as? String, style)
        if essential {
            XCTAssertEqual(frame["essentials"] as? Bool, true)
        } else {
            XCTAssertNil(frame["essentials"])
        }
        if labels.isEmpty {
            XCTAssertNil(frame["folders"])
        } else {
            XCTAssertEqual(frame["folders"] as? NSDictionary, ["style": style, "labels": labels])
        }
    }

    func testMacFolderPathsAndEqualLabelsResolveByOriginalIndex() throws {
        var workspace = folderModel()
        let id = workspace.spaces[0].folders[1].id
        var live = AvenFolder(name: "Feed")
        live.live = LiveFolderSource(service: .github)
        workspace.spaces[0].folders.insert(live, at: 1)
        var source = mac(workspace)
        source.host = .macOS(showWindow: true, pin: true, folders: true)
        let parent = menu(source)
        try placementFrame(parent, source, labels: ["Work", "Work", "Work › Links"])
        for bad in ["folder|01", "folder|3", "folder|-1", "folder|0|1", "essential"] {
            XCTAssertNil(parent.resolve(action(parent, bad), current: source))
        }
        let request = action(parent, "folder|1")
        XCTAssertEqual(
            parent.resolve(request, current: source), .folder(space: workspace.selectedSpaceID, tab: tab, folder: id))
        XCTAssertNil(parent.resolve(request, current: source))
        XCTAssertNil(parent.resolve(action(parent, "pin"), current: source))
    }

    func testReparentingWithSameLabelAndReorderingRetireAllActions() throws {
        let workspace = folderModel()
        for reorder in [false, true] {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, pin: true, folders: true)
            let parent = menu(source)
            try placementFrame(parent, source, labels: ["Work", "Work", "Work › Links"])
            var replacement = workspace
            if reorder {
                replacement.spaces[0].folders.swapAt(0, 1)
            } else {
                replacement.spaces[0].folders[2].parentID = workspace.spaces[0].folders[1].id
            }
            var current = mac(replacement, presentation: source.workspace.scope.generation)
            current.host = source.host
            XCTAssertNil(parent.resolve(action(parent, reorder ? "pin" : "folder|2"), current: current))
            XCTAssertFalse(parent.isCurrent(source))
        }
    }

    func testWindowsPlacementTicketsAndCorePreviewInBothWindows() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = folderModel()
        let space = workspace.selectedSpaceID
        let folder = workspace.spaces[0].folders[2].id
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        for window in [owner.primaryWindowID, child.id] {
            if window == child.id {
                try owner.transferWindowTab(from: nil, to: child, tab: tab, before: nil, commit: true)
            }
            let before = owner.commandSnapshot(in: window == child.id ? window : nil)
            let actions: [(String, Menu.Effect?)] = [
                ("pin", .pin(space: space, tab: tab)), ("essential", .essential(space: space, tab: tab)),
                ("folder|0", .folder(space: space, tab: tab, folder: folder)), ("duplicate", nil),
            ]
            for (key, expected) in actions {
                let scope = Menu.Scope(window: window, space: space, generation: UUID())
                let parent = Menu(scope: scope, owner: owner, tab: tab)
                func host(_ ticket: UInt64) -> Menu.Host {
                    .windows(
                        row: 1, duplicate: true, window: nil,
                        placement: .init(pin: 2, essential: 3, folders: [folder: ticket]))
                }
                var source = Menu.Source(
                    workspace: .init(scope: scope, admitted: true, availability: .windows), host: host(4))
                try placementFrame(parent, source, labels: ["Work › Links"], windows: true, essential: true)
                if key == "duplicate" { source.host = host(5) }
                XCTAssertEqual(parent.resolve(action(parent, key), current: source), expected)
                XCTAssertFalse(parent.isCurrent(source))
                XCTAssertEqual(owner.commandSnapshot(in: window == child.id ? window : nil), before)
            }
        }
    }

    func testWindowsFullEssentialsAndUnavailableFolderTicketsDoNotAuthorizeActions() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = folderModel()
        let folder = workspace.spaces[0].folders[0].id
        for index in 0..<AvenSpace.essentialsLimit {
            var pin = AvenTab(url: try XCTUnwrap(URL(string: "https://pin.invalid/\(index)")), pinned: true)
            pin.essential = true
            workspace.spaces[0].tabs.append(pin)
        }
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
        let parent = Menu(scope: scope, owner: owner, tab: tab)
        let source = Menu.Source(
            workspace: .init(scope: scope, admitted: true, availability: .windows),
            host: .windows(
                row: 1, duplicate: true, window: nil, placement: .init(pin: 2, essential: 3, folders: [folder: 0])))
        try placementFrame(parent, source, labels: [], windows: true)
        XCTAssertNil(parent.resolve(action(parent, "essential"), current: source))
        XCTAssertNil(parent.resolve(action(parent, "folder|0"), current: source))
        XCTAssertEqual(parent.resolve(action(parent, "pin"), current: source), .pin(space: scope.space, tab: tab))
    }

    func testWindowsRejectsAmbiguousOrStalePlacementBindings() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = folderModel()
        let folder = workspace.spaces[0].folders[0].id
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let hosts: [Menu.Host] = [
            .windows(
                row: 1, duplicate: true, window: nil, pin: 2, placement: .init(pin: 3, essential: 4, folders: [:])),
            .windows(
                row: 1, duplicate: true, window: nil, placement: .init(pin: 3, essential: 4, folders: [folder: 3])),
            .windows(
                row: 1, duplicate: true, window: nil, placement: .init(pin: 3, essential: 4, folders: [UUID(): 5])),
        ]
        for host in hosts {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
            let parent = Menu(scope: scope, owner: owner, tab: tab)
            let source = Menu.Source(workspace: .init(scope: scope, admitted: true, availability: .windows), host: host)
            XCTAssertNil(parent.present(source))
            XCTAssertNil(parent.resolve(action(parent, "pin"), current: source))
        }
    }

    func testFolderSubmenuAndPinShareOneNativeBudget() {
        var workspace = model()
        workspace.spaces[0].folders = (0..<251).map { _ in AvenFolder(name: String(repeating: "x", count: 241)) }
        func accepts() -> Bool {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, pin: true, folders: true)
            return menu(source).present(source) != nil
        }
        // 256 records, 12 header bytes and 44 bytes of fixed labels.
        workspace.spaces[0].folders[0].name = String(repeating: "y", count: 110)
        XCTAssertTrue(accepts())
        workspace.spaces[0].folders[0].name += "x"
        XCTAssertFalse(accepts())
        workspace.spaces[0].folders[0].name = "X"
        workspace.spaces[0].folders.append(AvenFolder(name: "Y"))
        XCTAssertFalse(accepts())
    }
}

extension DesktopTabMenuTests {
    private func linkFrame(_ parent: Menu, _ source: Menu.Source, style: String) throws {
        let data = try XCTUnwrap(parent.present(source, includeMove: true, includeWebsite: true))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
        XCTAssertEqual(frame["copyLink"] as? NSDictionary, ["style": style, "enabled": true])
        let wire = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(wire.contains("example.invalid"))
        XCTAssertFalse(wire.contains("secret"))
        XCTAssertFalse(String(reflecting: source.host).contains("secret"))
    }

    func testCopyRejectsIdenticalAddressFromAnotherTab() throws {
        let workspace = model()
        let address = workspace.spaces[0].tabs[1].url
        XCTAssertEqual(address, workspace.spaces[0].tabs[0].url)
        var source = mac(workspace)
        source.host = .macOS(showWindow: true, copyLink: .init(tab: selected, address: address, generation: 1))
        XCTAssertNil(menu(source).present(source))

        let wrong = source
        source.host = .macOS(showWindow: true, copyLink: .init(tab: tab, address: address, generation: 1))
        let parent = menu(source)
        try linkFrame(parent, source, style: "mac")
        XCTAssertNil(parent.resolve(action(parent, "copy"), current: wrong))
        XCTAssertNil(parent.resolve(action(parent, "exact"), current: source))
    }

    func testMacCopyUsesAddressedRowAndCoreFeedback() throws {
        var workspace = model()
        let base = "https://example.invalid/secret?q=kept"
        for tracked in [false, true] {
            let address = try XCTUnwrap(URL(string: base + (tracked ? "&utm_source=x" : "") + "#position"))
            workspace.spaces[0].tabs[1].url = address
            for exact in [false, true] {
                var source = mac(workspace)
                source.host = .macOS(showWindow: true, copyLink: .init(tab: tab, address: address, generation: 1))
                let parent = menu(source)
                try linkFrame(parent, source, style: "mac")
                XCTAssertNil(parent.resolve(action(parent, "copy|1"), current: source))
                let request = action(parent, exact ? "exact" : "copy")
                let result = try XCTUnwrap(parent.resolve(request, current: source))
                XCTAssertEqual(
                    result,
                    .copy(
                        space: workspace.selectedSpaceID, tab: tab,
                        text: exact ? address.absoluteString : base + "#position",
                        confirmation: exact ? "Exact URL copied" : (tracked ? "Clean link copied" : "Link copied")))
                XCTAssertFalse(String(describing: result).contains("secret"))
                XCTAssertFalse(String(reflecting: result).contains("secret"))
                var logged = ""
                dump(result, to: &logged)
                XCTAssertFalse(logged.contains("secret"))
                XCTAssertNil(parent.resolve(request, current: source))
                XCTAssertNil(parent.resolve(action(parent, "window"), current: source))
            }
        }
    }

    func testWindowsCopyKeepsTrackingAndRequiresCurrentDocument() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var workspace = model()
        let address = try XCTUnwrap(URL(string: "https://example.invalid/secret?utm_source=test#here"))
        workspace.spaces[0].tabs[1].url = address
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        for generation in [nil, 1, 2] as [UInt64?] {
            let scope = Menu.Scope(window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
            let parent = Menu(scope: scope, owner: owner, tab: tab)
            func host(_ epoch: UInt64?) -> Menu.Host {
                .windows(
                    row: 1, duplicate: true, window: nil,
                    copyLink: epoch.map { .init(tab: tab, address: address, generation: $0) })
            }
            var source = Menu.Source(
                workspace: .init(scope: scope, admitted: true, availability: .windows), host: host(1))
            try linkFrame(parent, source, style: "windows")
            XCTAssertNil(parent.resolve(action(parent, "exact"), current: source))
            source.host = host(generation)
            let expected = Menu.Effect.copy(
                space: scope.space, tab: tab, text: address.absoluteString, confirmation: nil)
            XCTAssertEqual(parent.resolve(action(parent, "copy"), current: source), generation == 1 ? expected : nil)
            XCTAssertFalse(parent.isCurrent(source))
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testCopyRejectsChangedAddressNavigationProfileOrAccess() throws {
        var workspace = model()
        let profile = AvenProfile(name: "Second")
        workspace.profiles.append(profile)
        let original = workspace.spaces[0].tabs[1].url
        let next = try XCTUnwrap(URL(string: original.absoluteString + "#next"))
        for change in ["address", "navigation", "pending", "profile", "access", "host"] {
            var source = mac(workspace)
            source.host = .macOS(showWindow: true, copyLink: .init(tab: tab, address: original, generation: 3))
            let parent = menu(source)
            try linkFrame(parent, source, style: "mac")
            var model = workspace
            switch change {
            case "address": model.spaces[0].tabs[1].url = next
            case "navigation":
                model.tabNavigation = [
                    tab: try XCTUnwrap(
                        TabNavigation(snapshot: [
                            "urls": [next.absoluteString, original.absoluteString], "selectedIndex": 1,
                        ]))
                ]
            case "pending": model.spaces[0].tabs[1].pendingWebNavigation = true
            case "profile": model.spaces[0].tabs[1].profileID = profile.id
            default: break
            }
            var current = mac(model, presentation: source.workspace.scope.generation)
            current.workspace.admitted = change != "access"
            current.host = .macOS(
                showWindow: true,
                copyLink: .init(
                    tab: tab, address: change == "host" ? next : model.spaces[0].tabs[1].url, generation: 3))
            XCTAssertNil(parent.resolve(action(parent, "copy"), current: current))
            XCTAssertNil(parent.resolve(action(parent, "exact"), current: source))
        }
        var denied = mac(workspace)
        denied.host = .macOS(showWindow: true, copyLink: .init(tab: tab, address: original, generation: 0))
        XCTAssertNil(menu(denied).present(denied))
    }

    func testMacCopyLabelsAndDividerShareBudgetWithMoveAndPin() {
        var workspace = model()
        let address = workspace.spaces[0].tabs[1].url
        let profile = workspace.profiles[0].id
        for _ in 1..<246 {
            workspace.spaces.append(AvenSpace(name: String(repeating: "x", count: 246), profileID: profile))
        }
        func accepts() -> Bool {
            var source = mac(workspace)
            source.host = .macOS(
                showWindow: true, pin: true, copyLink: .init(tab: tab, address: address, generation: 1))
            return menu(source).present(source, includeMove: true) != nil
        }
        // 256 records including three dividers, 12 header bytes and 78 fixed label bytes.
        workspace.spaces[0].name = String(repeating: "y", count: 56)
        XCTAssertTrue(accepts())
        workspace.spaces[0].name += "x"
        XCTAssertFalse(accepts())
        workspace.spaces[0].name = "X"
        workspace.spaces.append(AvenSpace(name: "X", profileID: profile))
        XCTAssertFalse(accepts())
    }
}

extension DesktopTabMenuTests {
    func testMacEditUsesOriginalMuteStateAndRetiresSiblingsOnChange() throws {
        var workspace = model()
        workspace.spaces[0].tabs[1].muted = true
        var source = mac(workspace)
        source.host = .macOS(showWindow: true, editing: true)
        let parent = menu(source)
        let bytes = try XCTUnwrap(parent.present(source))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        XCTAssertEqual(
            frame["editing"] as? NSDictionary, ["style": "mac", "icon": true, "rename": true, "muted": true])
        for invalid in ["mute", "unmute|1", "icon|", "rename|1"] {
            XCTAssertNil(parent.resolve(action(parent, invalid), current: source))
        }
        XCTAssertEqual(
            parent.resolve(action(parent, "unmute"), current: source),
            .mute(space: workspace.selectedSpaceID, tab: tab, muted: false))
        XCTAssertNil(parent.resolve(action(parent, "rename"), current: source))

        workspace.spaces[0].tabs[1].muted = false
        for suffix in ["icon", "unmute", "rename", "duplicate"] {
            var opening = source
            opening.workspace.scope = .init(window: window, space: workspace.selectedSpaceID, generation: UUID())
            var current = mac(workspace, presentation: opening.workspace.scope.generation)
            current.host = opening.host
            let stale = menu(opening)
            XCTAssertNotNil(stale.present(opening))
            XCTAssertNil(stale.resolve(action(stale, suffix), current: current))
            XCTAssertNil(stale.resolve(action(stale, "icon"), current: opening))
        }
    }

    func testWindowsEditingRequiresCurrentBindingsAndDistinguishesPlacementOrder() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let workspace = model()
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let before = owner.rawSnapshot
        for rich in [false, true] {
            func host(_ actions: UInt64, _ rename: UInt64) -> Menu.Host {
                .windows(
                    row: 1, duplicate: true, window: nil, pin: rich ? nil : 2,
                    placement: rich ? .init(pin: 2, essential: 0, folders: [:]) : nil,
                    editing: .init(actions: actions, rename: rename))
            }
            for (actions, rename) in [(0, 0), (3, 0), (0, 4), (3, 4)] as [(UInt64, UInt64)] {
                let scope = Menu.Scope(
                    window: owner.primaryWindowID, space: workspace.selectedSpaceID, generation: UUID())
                let parent = Menu(scope: scope, owner: owner, tab: tab)
                let source = Menu.Source(
                    workspace: .init(scope: scope, admitted: true, availability: .windows),
                    host: host(actions, rename))
                let bytes = try XCTUnwrap(parent.present(source))
                let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
                if actions == 0 && rename == 0 {
                    XCTAssertNil(frame["editing"])
                } else {
                    let fields = try XCTUnwrap(frame["editing"] as? NSDictionary)
                    XCTAssertEqual(fields["style"] as? String, "windows")
                    XCTAssertEqual(fields["icon"] as? Bool, actions != 0)
                    XCTAssertEqual(fields["rename"] as? Bool, rename != 0)
                    XCTAssertEqual(fields["muted"] as? Bool, actions != 0 ? false : nil)
                    XCTAssertEqual(fields["placement"] as? Bool, rich && rename != 0 ? true : nil)
                }
                if actions == 0 {
                    XCTAssertNil(parent.resolve(action(parent, "icon"), current: source))
                    XCTAssertNil(parent.resolve(action(parent, "mute"), current: source))
                }
                if rename == 0 { XCTAssertNil(parent.resolve(action(parent, "rename"), current: source)) }
                var current = source
                current.host = rename != 0 ? host(actions, 5) : host(6, rename)
                XCTAssertNil(parent.resolve(action(parent, rename != 0 ? "rename" : "mute"), current: current))
                XCTAssertNil(parent.resolve(action(parent, "duplicate"), current: source))
            }
        }
        XCTAssertEqual(owner.rawSnapshot, before)
    }

    func testEditingLabelsAndDividerShareFullMenuBudget() {
        var workspace = model()
        workspace.spaces[0].tabs[1].muted = true
        let address = workspace.spaces[0].tabs[1].url
        let profile = workspace.profiles[0].id
        for _ in 1..<242 {
            workspace.spaces.append(AvenSpace(name: String(repeating: "x", count: 250), profileID: profile))
        }
        func accepts() -> Bool {
            var source = mac(workspace)
            source.host = .macOS(
                showWindow: true, pin: true, copyLink: .init(tab: tab, address: address, generation: 1), editing: true)
            return menu(source).present(source, includeMove: true) != nil
        }
        // 256 records including four dividers, 12 header bytes and 107 fixed label bytes.
        workspace.spaces[0].name = String(repeating: "y", count: 47)
        XCTAssertTrue(accepts())
        workspace.spaces[0].name += "x"
        XCTAssertFalse(accepts())
        workspace.spaces[0].name = "X"
        workspace.spaces.append(AvenSpace(name: "X", profileID: profile))
        XCTAssertFalse(accepts())
    }
}
