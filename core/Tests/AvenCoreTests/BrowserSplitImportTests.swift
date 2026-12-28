import Foundation
import XCTest

@testable import AvenCore

final class BrowserSplitImportTests: XCTestCase {
    private let arc = Data(
        #"""
        {"sidebar":{"containers":[{"spaces":[
          "a",{"title":"Same","profile":{"default":true},"containerIDs":["pinned","r"]},
          "b",{"title":"Same","profile":{"custom":{"_0":{"directoryBasename":"Second"}}},
               "containerIDs":["unpinned","s"]}],
         "items":["r",{"childrenIds":["f"]},
          "f",{"title":"Folder","data":{"list":{}},"childrenIds":["h"]},
          "h",{"title":"Nested","data":{"list":{}},"childrenIds":["x"]},
          "x",{"data":{"splitView":{"layout":"stacked"}},"childrenIds":["right","left"]},
          "left",{"data":{"tab":{"savedURL":"https://left.test/"}}},
          "right",{"data":{"tab":{"savedURL":"https://right.test/"}}},
          "s",{"childrenIds":["bad","unknown","smart"]},
          "bad",{"data":{"splitView":{}},"childrenIds":["ok","broken","unsafe"]},
          "ok",{"data":{"tab":{"savedURL":"https://one.test/"}}},
          "broken",{"data":{"tab":{"savedURL":"https://two.test/"}}},
          "unsafe",{"data":{"tab":{"savedURL":"javascript:alert(1)"}}},
          "unknown",{"data":{"splitView":{"layout":"custom"}},"childrenIds":["u","v"]},
          "u",{"data":{"tab":{"savedURL":"https://three.test/"}}},
          "v",{"data":{"tab":{"savedURL":"https://four.test/"}}},
          "smart",{"data":{"list":{"automaticLiveFolderData":{}}},"childrenIds":["live"]},
          "live",{"data":{"tab":{"savedURL":"https://live.test/"}}}]}]}}
        """#.utf8)

    func testArcPinnedSplitOrderRemapsIntoNestedFoldersAndCountsSelectedFallbacks() throws {
        let sidebar = try ArcSidebarImport(data: arc)
        XCTAssertTrue(sidebar.layout.spaces.allSatisfy { $0.space.splits.isEmpty })
        var batch = BrowserImportBatch()
        try batch.add(format: .arc, name: "Arc", data: arc)
        XCTAssertEqual(batch.spaces.map(\.name), ["Same", "Same"])
        let first = batch.spaces[0], second = batch.spaces[1]
        XCTAssertNotEqual(first.profileID, second.profileID)
        XCTAssertEqual(first.tabs.map(\.url.host), ["right.test", "left.test"])
        XCTAssertEqual(first.folders[1].parentID, first.folders[0].id)
        XCTAssertTrue(first.tabs.allSatisfy { $0.pinned && $0.folderID == first.folders[1].id })
        let group = try XCTUnwrap(first.splits.first)
        XCTAssertEqual(group.layout, .stacked)
        XCTAssertEqual(group.tabIDs, first.tabs.map(\.id))
        XCTAssertEqual(group.anchor, first.tabs[0].id)
        XCTAssertTrue(second.splits.isEmpty)
        XCTAssertEqual(second.tabs.count, 4)
        XCTAssertEqual(batch.skipped, 2)
        XCTAssertEqual(batch.splitCounts.preserved, 1)
        XCTAssertEqual(batch.splitCounts.separate, 2)
        XCTAssertTrue(batch.selectSpace(2, included: false))
        XCTAssertEqual(batch.splitCounts.separate, 0)
        XCTAssertEqual(batch.selectedProfiles.map(\.id), [first.profileID])
        XCTAssertTrue(batch.selectSpace(-1, included: false))
        XCTAssertEqual(batch.splitCounts.preserved, 0)
        XCTAssertTrue(batch.selectSpace(-1, included: true))
        XCTAssertEqual(batch.spacesForImport(pinning: [])[0].splits, [group])
        try batch.add(format: .arc, name: "Another", data: arc)
        let other = try XCTUnwrap(batch.spaces[2].splits.first)
        XCTAssertNotEqual(other.id, group.id)
        XCTAssertTrue(Set(group.tabIDs).isDisjoint(with: other.tabIDs))
    }

    private func zen(_ members: [[String: Any]]) throws -> BrowserImportBatch {
        let tabs = members.enumerated().map { index, source in
            source.merging([
                "zenWorkspace": "work", "groupId": "group", "pinned": true,
                "entries": [["url": "https://page\(index).test/"]],
            ]) { old, _ in old }
        }
        let json: [String: Any] = [
            "spaces": [["uuid": "work", "name": "Home", "icon": "🌱"]],
            "folders": [
                ["id": "group", "workspaceId": "work", "splitViewGroup": true, "parentId": "outer"],
                ["id": "outer", "workspaceId": "work", "name": "Folder", "pinned": true],
            ],
            "tabs": tabs,
        ]
        var batch = BrowserImportBatch()
        try batch.add(format: .zen, name: "Zen", data: JSONSerialization.data(withJSONObject: json))
        return batch
    }

    func testZenGroupsKeepTheirContainerPinOrderAndSymbol() throws {
        for layout in [SplitLayout.sideBySide, .columns, .grid] {
            let batch = try zen(Array(repeating: ["userContextId": 4], count: layout.tileCount))
            let space = batch.spaces[0]
            let split = try XCTUnwrap(space.splits.first)
            XCTAssertEqual(space.symbol, "🌱")
            XCTAssertEqual(split.layout, layout)
            XCTAssertEqual(split.tabIDs, space.tabs.map(\.id))
            XCTAssertTrue(space.tabs.allSatisfy { $0.profileID == batch.profiles[1].id })
            XCTAssertTrue(space.tabs.allSatisfy { $0.pinned && $0.folderID == space.folders[0].id })
        }
    }

    func testZenIncompleteOrMixedGroupsRetainOnlySeparateEligibleTabs() throws {
        let mixed = try zen([[:], ["userContextId": 8]])
        XCTAssertNotEqual(mixed.spaces[0].tabs[0].profileID, mixed.spaces[0].tabs[1].profileID)
        let partial = try zen([[:], ["isPrivate": true], [:]])
        XCTAssertEqual(partial.spaces[0].tabs.count, 2)
        XCTAssertEqual(partial.skipped, 1)
        for batch in [
            mixed, partial, try zen([[:], ["pinned": false]]), try zen([[:], ["zenWorkspace": "other"], [:]]),
            try zen(Array(repeating: [:], count: 5)), try zen([[:]]),
        ] {
            XCTAssertTrue(batch.spaces[0].splits.isEmpty)
            XCTAssertEqual(batch.splitCounts.separate, 1)
        }
    }

    func testZenCrossSpaceFallbackCountsOneGroupPerSelectedSource() throws {
        let json = Data(
            #"""
            {"spaces":[{"uuid":"a"},{"uuid":"b"}],
             "folders":[{"id":"group","splitViewGroup":true,"workspaceId":"a"}],
             "tabs":[{"zenWorkspace":"a","groupId":"group","entries":[{"url":"https://first.test"}]},
                     {"zenWorkspace":"b","groupId":"group","entries":[{"url":"https://second.test"}]}]}
            """#.utf8)
        var batch = BrowserImportBatch()
        try batch.add(format: .zen, name: "Zen", data: json)
        XCTAssertEqual(batch.spaces.map { $0.tabs.count }, [1, 1])
        XCTAssertEqual(batch.splitCounts.preserved, 0)
        XCTAssertEqual(batch.splitCounts.separate, 1)
        XCTAssertTrue(batch.selectSpace(1, included: false))
        XCTAssertEqual(batch.splitCounts.separate, 1)
        XCTAssertTrue(batch.selectSpace(2, included: false))
        XCTAssertEqual(batch.splitCounts.separate, 0)
        XCTAssertTrue(batch.selectSpace(1, included: true))
        XCTAssertEqual(batch.splitCounts.separate, 1)
        XCTAssertTrue(batch.selectSpace(2, included: true))
        XCTAssertEqual(batch.splitCounts.separate, 1)
        try batch.add(format: .zen, name: "Zen", data: json)
        XCTAssertEqual(batch.splitCounts.separate, 2)
    }

    func testArchiveIsBoundedFlattenedAndIndependentOfProfileData() throws {
        let links = try BookmarkImport { add in
            try add("https://page0.test", "Original", ["Folder"])
            try add("https://page0.test/", "Duplicate", [])
            try add("https://page.test/?access_token=ignored", "Protected", [])
            try add("https://user@example.test", "Credentials", [])
            try add("javascript:bad", "Script", [])
            try add("http://localhost", "Local", [])
            for i in 1...502 { try add("https://page\(i).test/", "Item \(i)", []) }
        }
        var batch = try XCTUnwrap(BrowserImportBatch(archive: links))
        XCTAssertEqual(batch.archiveCount, 500)
        XCTAssertEqual(batch.excess, 3)
        XCTAssertEqual(batch.skipped, 4)
        XCTAssertEqual(batch.duplicates, 1)
        XCTAssertEqual(batch.archivedTabs().first?.tab.title, "Original")
        XCTAssertEqual(batch.archivedTabs().last?.tab.title, "Item 499")
        XCTAssertTrue(batch.archivedTabs().allSatisfy { $0.tab.folderID == nil && !$0.tab.pinned })
        XCTAssertTrue(batch.historyProfiles.isEmpty)
        XCTAssertTrue(batch.spaces[0].tabs.isEmpty)
        XCTAssertFalse(batch.selectSpace(-1, included: false))
        XCTAssertThrowsError(try batch.add(format: .arc, name: "Arc", data: arc))
    }
}
