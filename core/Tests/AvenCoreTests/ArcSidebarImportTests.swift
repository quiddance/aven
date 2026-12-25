import AvenCore
import Foundation
import XCTest

final class ArcSidebarImportTests: XCTestCase {
    private func fixture(_ name: String = "arc-import-sidebar.json") throws -> Data {
        try testFixtureData(name)
    }

    func testSpacesFavoritesPinsFoldersAndOpenTabsKeepProfileBoundaries() throws {
        let imported = try ArcSidebarImport(data: fixture())
        let result = ArcSidebarImport.additions(
            organization: imported, profiles: [("Default", "Personal"), ("Profile 2", "Work")], includingSpaces: true)
        XCTAssertEqual(result.spaces.map(\.name), ["Personal", "Reading", "Work"])
        XCTAssertEqual(result.profiles.count, 2)
        XCTAssertEqual(result.spaces[0].profileID, result.spaces[1].profileID)
        XCTAssertNotEqual(result.spaces[0].profileID, result.spaces[2].profileID)
        XCTAssertEqual(result.spaces[0].tabs.map(\.title), ["My Mail", "Renamed article", "Today"])
        XCTAssertEqual(result.spaces[0].tabs.map(\.pinned), [true, true, false])
        XCTAssertEqual(result.spaces[0].tabs.map(\.isEssential), [true, false, false])
        XCTAssertEqual(result.spaces[1].tabs.map(\.title), ["My Mail"])
        XCTAssertFalse(result.spaces[2].tabs.contains { $0.isEssential })
        XCTAssertEqual(result.spaces[0].folders.map(\.name), ["Projects", "Research", "Empty"])
        XCTAssertTrue(result.spaces[0].folders.allSatisfy(\.collapsed))
        XCTAssertEqual(result.spaces[0].folders[1].parentID, result.spaces[0].folders[0].id)
        XCTAssertEqual(result.spaces[0].folders[2].parentID, result.spaces[0].folders[0].id)
        XCTAssertEqual(result.spaces[0].tabs[1].folderID, result.spaces[0].folders[1].id)
        XCTAssertEqual(imported.skipped, 1)
        XCTAssertTrue(
            result.spaces.allSatisfy { $0.selectedTabID == nil && $0.tabs.allSatisfy { $0.profileID == nil } })
        let again = ArcSidebarImport.additions(
            organization: imported, profiles: [("Default", "Personal"), ("Profile 2", "Work")], includingSpaces: true)
        XCTAssertTrue(
            Set(result.spaces.flatMap { $0.tabs.map(\.id) }).isDisjoint(
                with: again.spaces.flatMap { $0.tabs.map(\.id) }))
        XCTAssertTrue(
            Set(result.spaces.flatMap { $0.folders.map(\.id) }).isDisjoint(
                with: again.spaces.flatMap { $0.folders.map(\.id) }))
    }

    func testFolderExpansionUsesTheFirstRegularWindowAndFallsBackToCollapsed() throws {
        let sidebar = try fixture(), windows = try fixture("arc-import-windows.json")
        func folders(_ windowData: Data?) throws -> [AvenFolder] {
            let imported = try ArcSidebarImport(data: sidebar, windowData: windowData)
            return ArcSidebarImport.additions(
                organization: imported, profiles: [("Default", "Personal")], includingSpaces: true
            ).spaces[0].folders
        }
        XCTAssertEqual(try folders(windows).map(\.collapsed), [false, true, true])
        for missing in [
            nil, Data("invalid".utf8), Data(repeating: 0, count: 16 * 1024 * 1024 + 1),
            Data(
                #"{"windows":[{"style":{"standard":{"sidebarContext":{"global":{}}}},"expandedItems":["folder"]}]}"#
                    .utf8),
        ] {
            XCTAssertTrue(try folders(missing).allSatisfy(\.collapsed))
        }
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: windows) as? [String: Any])
        var saved = try XCTUnwrap(document["windows"] as? [[String: Any]])
        saved.insert(
            [
                "style": ["standard": ["sidebarContext": ["private": [:]]]],
                "expandedItems": ["nested", ["expanded": [:]]],
            ], at: 0)
        saved.append(
            [
                "style": ["standard": ["sidebarContext": ["global": [:]]]],
                "expandedItems": ["empty", ["expanded": [:]]],
            ])
        document["windows"] = saved
        XCTAssertEqual(
            try folders(JSONSerialization.data(withJSONObject: document)).map(\.collapsed), [false, true, true])
    }

    func testLiveFoldersAndTheirDescendantsAreSkippedWithoutMatchingNames() throws {
        var document = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture()) as? [String: Any])
        var sidebar = try XCTUnwrap(document["sidebar"] as? [String: Any])
        var containers = try XCTUnwrap(sidebar["containers"] as? [[String: Any]])
        var items = try XCTUnwrap(containers[1]["items"] as? [Any])
        let root = try XCTUnwrap(items.firstIndex { ($0 as? String) == "personal-pins" }) + 1
        items[root] = ["childrenIds": ["folder", "unsafe", "live", "manual", "detached-generated"]]
        items += [
            "live",
            [
                "parentID": "personal-pins", "title": "Renamed live folder",
                "data": ["list": ["automaticLiveFolderData": ["dataSource": ["github": [:]]]]],
                "childrenIds": ["generated", "generated-folder"],
            ],
            "generated", ["parentID": "live", "data": ["tab": ["savedURL": "https://generated.example.test/"]]],
            "generated-folder",
            [
                "parentID": "live", "title": "Nested generated folder", "data": ["list": [:]],
                "childrenIds": ["deep"],
            ],
            "deep", ["parentID": "generated-folder", "data": ["tab": ["savedURL": "https://deep.example.test/"]]],
            "manual",
            [
                "parentID": "personal-pins", "title": "Pull Requests",
                "data": ["list": ["automaticLiveFolderData": NSNull()]],
                "childrenIds": ["saved"],
            ],
            "saved",
            [
                "parentID": "manual",
                "data": ["tab": ["savedURL": "https://saved.example.test/", "liveItemID": NSNull()]],
            ],
            "detached-generated",
            [
                "parentID": "personal-pins",
                "data": [
                    "tab": [
                        "savedURL": "https://generated.example.test/detached", "liveItemID": ["url": "fixture"],
                    ]
                ],
            ],
        ]
        containers[1]["items"] = items; sidebar["containers"] = containers; document["sidebar"] = sidebar
        let imported = try ArcSidebarImport(data: JSONSerialization.data(withJSONObject: document))
        let space = ArcSidebarImport.additions(
            organization: imported, profiles: [("Default", "Personal")], includingSpaces: true
        ).spaces[0]
        XCTAssertEqual(imported.skipped, 3)
        XCTAssertEqual(
            space.folders.map(\.name), ["Projects", "Research", "Empty", "Pull Requests"])
        XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
        XCTAssertEqual(
            space.tabs.compactMap { $0.url.host },
            ["mail.example.test", "reading.example.test", "saved.example.test", "today.example.test"])
    }

    func testCyclesDuplicateIDsAndCrossProfileReferencesAreRejected() throws {
        let source = String(decoding: try fixture(), as: UTF8.self)
        for changed in [
            source.replacingOccurrences(of: "\"childrenIds\": [\"article\"]", with: "\"childrenIds\": [\"folder\"]"),
            source.replacingOccurrences(
                of: "\"work-pins\", {\"childrenIds\"", with: "\"personal-pins\", {\"childrenIds\""),
            source.replacingOccurrences(of: "\"childrenIds\": [\"work-pin\"]", with: "\"childrenIds\": [\"article\"]"),
        ] {
            XCTAssertThrowsError(try ArcSidebarImport(data: Data(changed.utf8)))
        }
        for name in ["../Default", "/tmp/profile", "..", "Profile\\2", "\0"] {
            XCTAssertFalse(ArcSidebarImport.validProfileDirectory(name))
        }
    }

    func testHistoryOnlyImportStillCreatesIndependentDestinationProfiles() throws {
        let result = ArcSidebarImport.additions(
            organization: nil, profiles: [("Default", "Arc")], includingSpaces: false)
        XCTAssertEqual(result.spaces.count, 1)
        XCTAssertTrue(result.spaces[0].tabs.isEmpty)
        XCTAssertEqual(result.spaces[0].profileID, result.profiles[0].id)
    }

    func testAmbiguousProfileTagsStaySeparateInsteadOfFallingBackToDefault() throws {
        let source = String(decoding: try fixture(), as: UTF8.self)
        let changed = source.replacingOccurrences(
            of: "\"profile\": {\"custom\":", with: "\"profile\": {\"default\": false, \"custom\":")
        let imported = try ArcSidebarImport(data: Data(changed.utf8))
        XCTAssertTrue(imported.hasUnassignedProfiles)
        XCTAssertFalse(imported.profileIDs.contains("Profile 2"))
        let result = ArcSidebarImport.additions(
            organization: imported, profiles: imported.profileIDs.map { (id: $0, name: $0) }, includingSpaces: true)
        XCTAssertNotEqual(result.spaces[0].profileID, result.spaces[2].profileID)
        XCTAssertTrue(result.spaces[2].tabs.allSatisfy { !$0.isEssential })
    }
}
