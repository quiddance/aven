import AvenCore
import Foundation
import XCTest

final class SplitSizingTests: XCTestCase {
    private func workspace(_ layout: SplitLayout) -> Workspace {
        var value = Workspace()
        let tabs = (0..<layout.tileCount).map { AvenTab(url: URL(string: "https://example.test/\($0)")!) }
        value.spaces[0].tabs = tabs
        value.spaces[0].selectedTabID = tabs[0].id
        value.spaces[0].splits = [AvenSplit(tabIDs: tabs.map(\.id), layout: layout, anchor: tabs[0].id)]
        return value
    }

    func testSizingRoundTripsAndAnOlderSplitStillUsesDefaults() throws {
        for layout in SplitLayout.allCases {
            var value = workspace(layout)
            let id = value.spaces[0].splits[0].id
            var sizing = SplitSizing(primary: 0.3, secondary: 0.65)
            if layout == .grid { sizing.gridAxis = .rows }
            XCTAssertTrue(value.spaces[0].resizeSplit(id, sizing: sizing))
            try value.validate()
            let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(value))
            XCTAssertEqual(restored.spaces[0].splits[0].sizing, sizing)
            let original = workspace(layout).spaces[0].splits[0]
            let data = try JSONSerialization.data(withJSONObject: [
                "id": original.id.uuidString, "tabIDs": original.tabIDs.map(\.uuidString),
                "layout": layout.rawValue, "anchor": original.anchor.uuidString,
            ])
            XCTAssertNil(try JSONDecoder().decode(AvenSplit.self, from: data).sizing)
        }
    }

    func testInvalidSizingIsRejectedWithoutMutationAndDefaultsNormalizeToNil() throws {
        for sizing in [
            SplitSizing(primary: .nan), SplitSizing(primary: .infinity), SplitSizing(primary: 0),
            SplitSizing(primary: 1), SplitSizing(primary: 0.3), SplitSizing(secondary: -0.2, gridAxis: .rows),
        ] {
            var value = workspace(.grid)
            let original = value
            XCTAssertFalse(value.spaces[0].resizeSplit(value.spaces[0].splits[0].id, sizing: sizing))
            XCTAssertEqual(value, original)
            value.spaces[0].splits[0].sizing = sizing
            XCTAssertThrowsError(try value.validate())
        }
        var value = workspace(.grid)
        let id = value.spaces[0].splits[0].id
        XCTAssertTrue(value.spaces[0].resizeSplit(id, sizing: SplitSizing(gridAxis: .columns)))
        XCTAssertNil(value.spaces[0].splits[0].sizing)
        XCTAssertFalse(value.spaces[0].resizeSplit(UUID(), sizing: nil))
        value = workspace(.columns)
        XCTAssertFalse(
            value.spaces[0].resizeSplit(
                value.spaces[0].splits[0].id,
                sizing: SplitSizing(primary: 0.7, secondary: 0.3)))
    }

    func testReorderingRetainsProportionsAndChangingTheTopologyResetsThem() {
        var space = workspace(.grid).spaces[0]
        let original = space.splits[0]
        let sizing = SplitSizing(primary: 0.3, secondary: 0.7, gridAxis: .rows)
        XCTAssertTrue(space.resizeSplit(original.id, sizing: sizing))
        XCTAssertTrue(space.applySplit(original.tabIDs.reversed(), layout: .grid, focus: original.anchor, beside: nil))
        XCTAssertEqual(space.activeSplit?.sizing, sizing)
        _ = space.removeSplitTab(original.tabIDs[0])
        XCTAssertNil(space.splits[0].sizing)
        let ids = Array(space.splits[0].tabIDs.prefix(2))
        XCTAssertTrue(space.applySplit(ids, layout: .stacked, focus: ids[0], beside: nil))
        XCTAssertNil(space.splits[0].sizing)
    }
}
