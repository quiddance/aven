import AvenCore
import Foundation
import XCTest

final class TabSwitcherPolicyTests: XCTestCase {
    private func tabs(_ count: Int) -> [AvenTab] {
        (0..<count).map { index in
            var tab = AvenTab(url: URL(string: "https://example.test/\(index)")!)
            tab.lastVisitedAt = Date(timeIntervalSince1970: TimeInterval(index))
            return tab
        }
    }

    func testCountAndLoopInBothDirections() {
        var workspace = Workspace()
        let items = tabs(9)
        workspace.spaces[0].tabs = items
        var settings = TabSwitcherPreferences()
        for size in TabSwitcherPreferences.Count.allCases {
            settings.count = size
            var ring = RecentTabs.switcher(
                in: workspace, selected: items[5].id, preferences: settings, openTabIDs: [])
            let expected = [5, 8, 0, 1, 2, 3, 4].prefix(size.rawValue).map { items[$0].id }
            XCTAssertEqual(ring.ids, expected)
            for index in 1...size.rawValue {
                ring.step(backward: false)
                XCTAssertEqual(ring.index, index % size.rawValue)
            }
            for index in (0..<size.rawValue).reversed() {
                ring.step(backward: true)
                XCTAssertEqual(ring.index, index)
            }
        }
    }

    func testOnlyThePreviousTabUsesRecencyThenSidebarOrder() {
        var workspace = Workspace()
        var items = tabs(6)
        items[3].pinned = true
        items[2].essential = true
        items[2].pinned = true
        workspace.spaces[0].tabs = items
        let ring = RecentTabs.switcher(
            in: workspace, selected: items[1].id, preferences: .init(), openTabIDs: [])
        XCTAssertEqual(ring.ids, [1, 5, 2, 3, 0].map { items[$0].id })
    }

    func testScopeFiltersBeforePickingPreviousAndApplyingLimit() {
        var workspace = Workspace()
        let items = tabs(6)
        workspace.spaces[0].tabs = Array(items.prefix(4))
        var work = AvenSpace(name: "Work", profileID: workspace.profiles[0].id)
        work.tabs = Array(items.suffix(2))
        workspace.spaces.append(work)
        var settings = TabSwitcherPreferences()
        settings.count = .three
        for scope in [TabSwitcherPreferences.Scope.currentSpace, .allSpaces] {
            settings.scope = scope
            let ring = RecentTabs.switcher(
                in: workspace, selected: items[1].id, preferences: settings, openTabIDs: [])
            XCTAssertEqual(ring.ids, [1, scope == .currentSpace ? 3 : 5, 0].map { items[$0].id })
        }
    }

    func testOldAndInvalidPreferencesAndRoundTrip() throws {
        let decoder = JSONDecoder()
        let old = try decoder.decode(BrowserPreferences.self, from: Data("{}".utf8))
        XCTAssertEqual(old.tabSwitcher.count, .five)
        XCTAssertEqual(old.tabSwitcher.scope, .allSpaces)
        XCTAssertEqual(old.tabSwitcher.layout, .list)
        let invalid = Data(#"{"tabSwitcher":{"count":9,"scope":"unknown","layout":"gallery"}}"#.utf8)
        var settings = try decoder.decode(BrowserPreferences.self, from: invalid)
        XCTAssertEqual(settings.tabSwitcher.count, .five)
        XCTAssertEqual(settings.tabSwitcher.scope, .allSpaces)
        XCTAssertEqual(settings.tabSwitcher.layout, .gallery)
        settings.tabSwitcher.count = .seven
        settings.tabSwitcher.scope = .currentSpace
        let encoded = try JSONEncoder().encode(settings)
        XCTAssertEqual(try decoder.decode(BrowserPreferences.self, from: encoded), settings)
    }
}
