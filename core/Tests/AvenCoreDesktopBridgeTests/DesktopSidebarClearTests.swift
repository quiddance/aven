import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSidebarClearTests: XCTestCase {
    private typealias Clear = DesktopSidebarClear
    private typealias Binding = DesktopSidebarBinding

    private func fixture() throws -> (DesktopWorkspace, DesktopSidebarState, Clear.Source, [UUID]) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.invalid/secret"))
        let pin = AvenTab(url: url, pinned: true)
        let rows = (0..<7).map { _ in AvenTab(url: url, title: "Private title") }
        workspace.spaces[0].name = "Work"
        workspace.spaces[0].tabs = [pin] + rows
        workspace.spaces[0].selectedTabID = rows[0].id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let state = DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: workspace.selectedSpaceID)
        let tabs = Dictionary(
            uniqueKeysWithValues: rows.map {
                ($0.id, Clear.Tab(profile: workspace.spaces[0].profileID, page: UUID(), available: true))
            })
        let source = Clear.Source(
            window: state.windowID, space: state.spaceID, host: .windows(ticket: 42),
            admitted: true, tabs: tabs)
        return (owner, state, source, rows.map(\.id))
    }

    private func action(_ source: Clear.Source, _ token: UUID, _ suffix: String = "clear") -> Data {
        Data("1|\(source.window)|\(source.space)|\(token)|\(suffix)".utf8)
    }

    private func grant(
        _ binding: Binding, _ state: DesktopSidebarState, _ source: Clear.Source,
        enabled: Bool = true
    ) throws -> UUID {
        let shown = try XCTUnwrap(binding.present(state))
        let bytes = try XCTUnwrap(binding.presentClear(state, presentation: shown.token, current: source))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary)
        let style: String
        switch source.host {
        case .windows: style = "windows"
        case .macOS: style = "mac"
        }
        XCTAssertEqual(
            frame,
            [
                "version": 1, "window": source.window.uuidString, "space": source.space.uuidString,
                "presentation": shown.token.uuidString, "style": style, "name": "Work", "enabled": enabled,
            ])
        XCTAssertNil(binding.presentClear(state, presentation: shown.token, current: source))
        return shown.token
    }

    func testMediaAndHostEligibilityInSpaceOrderWithoutClosingTabs() throws {
        let (owner, state, initial, ids) = try fixture()
        try owner.mutate {
            $0.spaces[0].tabs[5].folioID = UUID()
            $0.spaces[0].tabs[6].pendingWebNavigation = true
        }
        let before = owner.rawSnapshot
        let binding = Binding(owner: owner, window: state.windowID)
        for windows in [false, true] {
            var source = initial
            source.tabs[ids[0]]?.page = nil
            source.tabs[ids[1]]?.audible = true
            source.tabs[ids[2]]?.meeting = true
            source.tabs[ids[3]]?.pictureInPicture = true
            if windows {
                source.tabs[ids[6]]?.available = false
            } else {
                source.host = .macOS(store: UUID(), revision: 1)
                source.tabs[ids[6]]?.streaming = true
            }
            let token = try grant(binding, state, source)
            let click = action(source, token)
            XCTAssertNil(binding.resolve(click, state: state))
            XCTAssertNil(binding.resolveClear(action(source, token, "clear|1"), state: state, current: source))
            XCTAssertEqual(
                binding.resolveClear(click, state: state, current: source),
                Clear.Proposal(space: state.spaceID, tabs: windows ? [ids[0]] : [ids[0], ids[4], ids[5]]))
            XCTAssertNil(binding.resolveClear(click, state: state, current: source))
            XCTAssertNil(binding.resolve(action(source, token, "new"), state: state))
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testNoGrantWithoutMatchingEvidenceForEveryUnpinnedRow() throws {
        let (owner, state, initial, ids) = try fixture()
        let binding = Binding(owner: owner, window: state.windowID)
        for invalid in ["profile", "page", "absent", "extra", "window", "space", "loaded"] {
            var source = initial
            var current = state
            switch invalid {
            case "profile": source.tabs[ids[0]]?.profile = UUID()
            case "page": source.tabs[ids[1]] = initial.tabs[ids[0]]
            case "absent": source.tabs[ids[2]] = nil
            case "extra": source.tabs[UUID()] = initial.tabs[ids[0]]
            case "window": source.window = UUID()
            case "space": source.space = UUID()
            default:
                current.loadedTabIDs.insert(ids[1])
                source.tabs[ids[1]]?.page = nil
            }
            let shown = try XCTUnwrap(binding.present(current))
            XCTAssertNil(binding.presentClear(current, presentation: shown.token, current: source), invalid)
            XCTAssertNil(binding.resolveClear(action(initial, shown.token), state: current, current: initial))
        }
    }

    func testDisabledAndStaleClearNeverRevive() throws {
        let (owner, state, source, ids) = try fixture()
        let binding = Binding(owner: owner, window: state.windowID)
        for reason in ["media", "ticket", "access"] {
            var disabled = source
            switch reason {
            case "media": for id in ids { disabled.tabs[id]?.meeting = true }
            case "ticket": disabled.host = .windows(ticket: 0)
            default: disabled.admitted = false
            }
            let token = try grant(binding, state, disabled, enabled: false)
            XCTAssertNil(binding.resolveClear(action(source, token), state: state, current: disabled))
            XCTAssertNil(binding.resolveClear(action(source, token), state: state, current: source))
        }
        for reason in ["media", "page", "missing", "ticket", "denied", "presentation", "sibling", "access"] {
            let token = try grant(binding, state, source)
            var changed = source
            switch reason {
            case "media": changed.tabs[ids[0]]?.meeting = true
            case "page": changed.tabs[ids[0]]?.page = UUID()
            case "missing": changed.tabs[ids[0]] = nil
            case "ticket": changed.host = .windows(ticket: 43)
            case "denied": changed.admitted = false
            case "presentation": XCTAssertNotNil(binding.present(state))
            case "sibling":
                XCTAssertEqual(binding.resolve(action(source, token, "new"), state: state), .command(.newTab))
            default: owner.protectedAccessChanged()
            }
            XCTAssertNil(binding.resolveClear(action(source, token), state: state, current: changed), reason)
            XCTAssertNil(binding.resolveClear(action(source, token), state: state, current: source))
        }
    }

    func testChildRetirementAndPendingCloseRejectOriginalPlan() throws {
        let (owner, state, initial, ids) = try fixture()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let childState = DesktopSidebarState(windowID: child.id, spaceID: state.spaceID)
        var source = initial
        source.window = child.id
        let binding = Binding(owner: owner, window: child.id)
        let token = try grant(binding, childState, source)
        owner.closeRegularWindow(child.id)
        XCTAssertNil(binding.resolveClear(action(source, token), state: childState, current: source))

        let primary = Binding(owner: owner, window: state.windowID)
        let first = try grant(primary, state, initial)
        let page = try XCTUnwrap(initial.tabs[ids[0]]?.page)
        let lease = try owner.beginTabClose(in: nil, tab: ids[0], page: page)
        XCTAssertNil(primary.resolveClear(action(initial, first), state: state, current: initial))
        try owner.finishTabClose(in: nil, tab: ids[0], page: page, token: lease, allowed: false)
        XCTAssertNil(primary.resolveClear(action(initial, first), state: state, current: initial))
    }
}
