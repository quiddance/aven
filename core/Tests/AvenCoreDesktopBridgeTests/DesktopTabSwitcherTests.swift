import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabSwitcherTests: XCTestCase {
    private typealias Switcher = DesktopTabSwitcher

    private func fixture(_ configure: (inout Workspace) -> Void = { _ in }) throws -> (DesktopWorkspace, [UUID]) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var model = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let tabs = (0..<6).map { AvenTab(url: url, title: "Synthetic \($0)") }
        model.spaces[0].tabs = Array(tabs.prefix(4))
        model.spaces[0].selectedTabID = tabs[0].id
        var second = AvenSpace(name: "More", profileID: model.profiles[0].id)
        second.tabs = Array(tabs.suffix(2))
        model.spaces.append(second)
        var preferences = BrowserPreferences()
        preferences.tabSwitcher.layout = .gallery
        preferences.tabSwitcher.count = .three
        model.preferences = preferences
        configure(&model)
        try JSONEncoder().encode(model).write(to: file)
        return (try DesktopWorkspace(path: file.path, supportsProtection: true), tabs.map(\.id))
    }

    private func open(
        _ owner: DesktopWorkspace, window: UUID? = nil, previous: UUID? = nil,
        platform: Switcher.Platform = .macOS, backward: Bool = false
    ) throws -> Switcher {
        try XCTUnwrap(
            Switcher(
                owner: owner, windowID: window ?? owner.primaryWindowID, platform: platform,
                ownership: { _ in .regular(elsewhere: []) }, previous: previous, loaded: [], backward: backward))
    }

    func testBoundedHoldWrapsAndConsumesOnlyCurrentChoice() throws {
        let (owner, ids) = try fixture()
        let hold = try open(owner, previous: ids[5])
        let first = try XCTUnwrap(hold.choices)
        XCTAssertEqual(first.ids, [ids[0], ids[5], ids[1]])
        XCTAssertEqual(first.index, 1)
        XCTAssertEqual(first.preferences.layout, .gallery)
        let current = try XCTUnwrap(hold.refresh(first, stepBackward: true))
        let last = try XCTUnwrap(hold.refresh(current, stepBackward: true))
        XCTAssertEqual(last.index, 2)
        let wrap = try XCTUnwrap(hold.refresh(last, stepBackward: false))
        XCTAssertEqual(wrap.index, 0)
        XCTAssertNil(hold.finish(first, admitted: true))
        XCTAssertEqual(hold.finish(wrap, selecting: ids[5], admitted: true), ids[5])
        XCTAssertNil(hold.finish(wrap, admitted: true))
        XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, ids[0])
    }

    func testScopePrunesClosedRowsWithoutRefillOrImplicitRetargeting() throws {
        let (owner, ids) = try fixture { $0.preferences?.tabSwitcher.scope = .currentSpace }
        let hold = try open(owner, previous: ids[5])
        let first = try XCTUnwrap(hold.choices)
        XCTAssertEqual(first.ids, Array(ids.prefix(3)))
        let stale = try open(owner)
        let staleRows = try XCTUnwrap(stale.choices)
        try owner.closeRegularTab(in: owner.primaryWindowID, tab: ids[1], removePin: false)
        XCTAssertNil(stale.finish(staleRows, admitted: true))
        let pruned = try XCTUnwrap(hold.refresh(first))
        XCTAssertEqual(pruned.ids, [ids[0], ids[2]])
        XCTAssertEqual(hold.finish(pruned, admitted: true), ids[2])
    }

    func testChildSelectionAndRetirementNeverFallBack() throws {
        let (owner, ids) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        try owner.selectRegularWindow(id: child.id, action: Action.selectTab.rawValue, target: ids[2].uuidString)
        let hold = try open(owner, window: child.id, previous: ids[3], backward: true)
        let frame = try XCTUnwrap(hold.choices)
        XCTAssertEqual(frame.ids.first, ids[2])
        XCTAssertEqual(frame.index, 2)
        let primary = try open(owner)
        XCTAssertEqual(primary.choices?.ids.first, ids[0])
        XCTAssertNil(primary.finish(frame, admitted: true))
        owner.closeRegularWindow(child.id)
        XCTAssertNil(hold.finish(frame, admitted: true))
        XCTAssertNil(hold.choices)
    }

    func testPrivateTabsUseOwnerPreferencesOnly() throws {
        let (owner, ids) = try fixture()
        let window = try owner.openPrivateWindow(from: nil)
        let space = try XCTUnwrap(window.snapshot?.selectedSpaceID)
        let tab = try XCTUnwrap(
            window.apply(.addTab, id: space.uuidString, value: "https://private.test/", argument: "Synthetic"))
        func start(_ generation: UUID) -> Switcher? {
            Switcher(
                privateWindow: window, generation: generation, windowID: UUID(), platform: .windows,
                previous: ids[1], loaded: Set(ids), backward: false)
        }
        XCTAssertNil(start(UUID()))
        let hold = try XCTUnwrap(start(window.generation))
        let frame = try XCTUnwrap(hold.choices)
        XCTAssertEqual(frame.ids, [tab])
        XCTAssertEqual(frame.preferences.layout, .gallery)
        XCTAssertNil(hold.finish(frame, selecting: ids[1], admitted: true))
        XCTAssertNil(hold.finish(frame, admitted: true))
    }
}

extension DesktopTabSwitcherTests {
    func testWindowsRemovesLocalFoliosBeforeCount() throws {
        let (owner, ids) = try fixture()
        try owner.mutate { workspace in
            workspace.spaces[0].tabs[1].folioID = UUID()
        }
        let mac = try open(owner, previous: ids[1])
        XCTAssertEqual(mac.choices?.ids, Array(ids.prefix(3)))
        let windows = try open(owner, previous: ids[1], platform: .windows)
        let frame = try XCTUnwrap(windows.choices)
        XCTAssertEqual(frame.ids, [ids[0], ids[2], ids[3]])
        XCTAssertNil(windows.finish(frame, selecting: ids[1], admitted: true))
    }

    func testCancelDenyReentrancyAndScopeChange() throws {
        let (owner, ids) = try fixture()
        let cancelled = try open(owner)
        let first = try XCTUnwrap(cancelled.choices)
        cancelled.cancel()
        XCTAssertNil(cancelled.finish(first, admitted: true))
        let denied = try open(owner)
        let second = try XCTUnwrap(denied.choices)
        XCTAssertNil(denied.finish(second, admitted: false))
        XCTAssertNil(denied.finish(second, admitted: true))
        let held = try open(owner)
        let frame = try XCTUnwrap(held.choices)
        owner.visitSnapshot { _ in
            XCTAssertNil(held.refresh(frame))
        }
        XCTAssertNil(held.choices)
        let stale = try open(owner)
        let staleFrame = try XCTUnwrap(stale.choices)
        try owner.selectRegularWindow(
            id: owner.primaryWindowID, action: Action.selectTab.rawValue, target: ids[5].uuidString)
        XCTAssertNil(stale.finish(staleFrame, admitted: true))
    }

    #if !os(Windows)
        func testProtectionIsAppliedBeforeLimitAndRegrantCannotReviveHold() throws {
            let (owner, ids) = try fixture { model in
                model.version = 2
                let profile = AvenProfile(name: "Protected")
                model.profiles.append(profile)
                model.spaces[1].profileID = profile.id
                model.spaces[1].protection = .init(method: .password)
            }
            try owner.enableProtection()
            let space = try XCTUnwrap(owner.snapshot?.spaces.last?.id)
            let locked = try open(owner, previous: ids[4])
            XCTAssertEqual(locked.choices?.ids, Array(ids.prefix(3)))
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: Action.selectSpace.rawValue, target: space.uuidString)
            func grant() throws {
                let request = try owner.beginSpaceAuthentication(in: child.id, space: space)
                try owner.finishSpaceAuthentication(in: child.id, token: request.token, authenticated: true)
            }
            try grant()
            let hold = try open(owner, previous: ids[4])
            let frame = try XCTUnwrap(hold.choices)
            XCTAssertEqual(frame.ids, [ids[0], ids[4], ids[1]])
            try owner.lockProtectedSpace(space)
            try grant()
            XCTAssertNil(hold.finish(frame, admitted: true))
        }
    #endif
}

extension DesktopTabSwitcherTests {
    func testNoSelectionStartsAtFirstAndPreferenceChangeCancels() throws {
        let (owner, _) = try fixture { $0.spaces[0].selectedTabID = nil }
        let hold = try open(owner)
        let frame = try XCTUnwrap(hold.choices)
        XCTAssertEqual(frame.index, 0)
        try owner.mutate { $0.preferences?.tabSwitcher.count = .seven }
        XCTAssertNil(hold.refresh(frame))
        XCTAssertNil(hold.finish(frame, admitted: true))
    }

    func testEmptyCurrentSpaceDoesNotBorrowChoices() throws {
        let (owner, _) = try fixture {
            $0.spaces[0].selectedTabID = nil
            $0.spaces[0].tabs = []
            $0.preferences?.tabSwitcher.scope = .currentSpace
        }
        XCTAssertNil(
            Switcher(
                owner: owner, windowID: owner.primaryWindowID, platform: .windows,
                previous: nil, loaded: [], backward: false))
    }

    func testConfirmedPinCloseRemovesAnIDStillInTheWorkspace() throws {
        let (owner, ids) = try fixture { $0.spaces[0].tabs[1].pinned = true }
        let hold = try open(owner, previous: ids[1])
        let first = try XCTUnwrap(hold.choices)
        try owner.closeRegularTab(in: owner.primaryWindowID, tab: ids[1], removePin: false)
        XCTAssertNotNil(owner.snapshot?.tabLocation(ids[1]))
        let pruned = try XCTUnwrap(hold.refresh(first, removingClosed: ids[1]))
        XCTAssertEqual(pruned.ids, first.ids.filter { $0 != ids[1] })
        XCTAssertNil(hold.finish(pruned, selecting: ids[1], admitted: true))
    }
}

extension DesktopTabSwitcherTests {
    func testCancellationDuringOwnershipReadCannotReviveChoices() throws {
        let (owner, _) = try fixture()
        weak var active: Switcher?
        let hold = try XCTUnwrap(
            Switcher(
                owner: owner, windowID: owner.primaryWindowID, platform: .macOS,
                ownership: { _ in
                    active?.cancel()
                    return .regular(elsewhere: [])
                }, previous: nil, loaded: [], backward: false))
        active = hold
        let frame = try XCTUnwrap(hold.choices)
        XCTAssertNil(hold.refresh(frame))
        XCTAssertNil(hold.choices)
    }

    func testLiveMacOwnershipFiltersBeforeRankingAndAgainBeforeCommit() throws {
        let (owner, ids) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        try owner.selectRegularWindow(id: child.id, action: Action.selectTab.rawValue, target: ids[2].uuidString)
        var detached: Set<UUID> = [ids[2], ids[3]]
        func start(_ window: UUID, previous: UUID) throws -> Switcher {
            try XCTUnwrap(
                Switcher(
                    owner: owner, windowID: window, platform: .macOS,
                    ownership: { id in
                        if id == child.id { return .detached(detached) }
                        return id == owner.primaryWindowID ? .regular(elsewhere: detached) : nil
                    }, previous: previous, loaded: Set(ids), backward: false))
        }
        XCTAssertNil(
            Switcher(
                owner: owner, windowID: child.id, platform: .macOS,
                previous: ids[0], loaded: [], backward: false))
        let primary = try start(owner.primaryWindowID, previous: ids[2])
        let main = try XCTUnwrap(primary.choices)
        XCTAssertEqual(main.ids, [ids[0], ids[1], ids[4]])
        let other = try start(child.id, previous: ids[0])
        let rows = try XCTUnwrap(other.choices)
        XCTAssertEqual(rows.ids, [ids[2], ids[3]])
        let click = try start(child.id, previous: ids[0])
        let before = try XCTUnwrap(click.choices)
        detached = [ids[2], ids[1]]
        XCTAssertNil(primary.finish(main, selecting: ids[1], admitted: true))
        XCTAssertNil(click.finish(before, admitted: true))
        XCTAssertEqual(other.refresh(rows)?.ids, [ids[2]])
    }
}
