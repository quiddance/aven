import Foundation
import XCTest

@testable import AvenCore

final class ZenSessionImportTests: XCTestCase {
    private func fixture() -> [String: Any] {
        [
            "spaces": [
                ["uuid": "one", "name": "Personal", "containerTabId": 0],
                ["uuid": "two", "name": "Work", "containerTabId": 4],
            ],
            "folders": [
                ["id": "outer", "name": "Projects", "workspaceId": "two", "pinned": true, "collapsed": false],
                ["id": "inner", "name": "Design", "workspaceId": "two", "parentId": "outer", "pinned": true],
                ["id": "smart", "name": "Pull Requests", "workspaceId": "two", "isLiveFolder": true],
            ],
            "tabs": [
                [
                    "zenSyncId": "essential", "zenEssential": true, "userContextId": 0,
                    "entries": [["url": "https://mail.example.test", "title": "Mail"]],
                ],
                [
                    "zenSyncId": "pin", "zenWorkspace": "two", "pinned": true, "groupId": "inner", "userContextId": 4,
                    "_zenPinnedInitialState": ["entry": ["url": "https://example.test/base"]],
                    "entries": [["url": "https://example.test/current", "title": "Pin"]],
                ],
                [
                    "zenSyncId": "other-container", "zenWorkspace": "two", "userContextId": 0,
                    "entries": [["url": "https://personal.example.test", "title": "Personal account"]],
                ],
                [
                    "zenSyncId": "automatic", "zenWorkspace": "two", "groupId": "smart",
                    "entries": [["url": "https://github.com/example/pr/1"]],
                ],
                ["zenSyncId": "bad", "zenWorkspace": "one", "entries": [["url": "file:///secret"]]],
            ],
        ]
    }

    func testBatchKeepsZenContainerNamesAndSeparatesEssentials() throws {
        var batch = BrowserImportBatch()
        let prefs = Data(#"user_pref("zen.workspaces.separate-essentials", true);"#.utf8)
        let names = Data(#"{"identities":[{"public":true,"userContextId":4,"name":"Office"}]}"#.utf8)
        let json = try JSONSerialization.data(withJSONObject: fixture())
        for name in ["Zen — Alpha", "Zen — Beta"] {
            try batch.add(format: .zen, name: name, data: json, preferences: prefs, containers: names)
        }
        XCTAssertEqual(batch.profiles.count, 4)
        XCTAssertEqual(batch.spaces.map(\.name), ["Personal", "Work", "Personal", "Work"])
        XCTAssertEqual(batch.profiles[1].name, "Zen — Alpha · Office")
        XCTAssertEqual(batch.spaces.map(\.profileID), batch.profiles.map(\.id))
        XCTAssertEqual(batch.spaces[1].tabs.map(\.title), ["Pin", "Personal account"])
        XCTAssertEqual(batch.spaces[1].tabs.first?.pinnedURL?.absoluteString, "https://example.test/base")
        XCTAssertEqual(batch.spaces[1].tabs.last?.profileID, batch.profiles[0].id)
        XCTAssertEqual(batch.spaces[3].tabs.last?.profileID, batch.profiles[2].id)
        XCTAssertEqual(BrowserSpaceCounts(batch.spaces[0]).essentials, 1)
        XCTAssertEqual(BrowserSpaceCounts(batch.spaces[1]).pins, 1)
        XCTAssertEqual(BrowserSpaceCounts(batch.spaces[1]).tabs, 1)
    }

    func testOrganizationProfileMappingFoldersAndPinsSurviveRepeatedAdditiveImports() throws {
        let session = try ZenSessionImport(data: JSONSerialization.data(withJSONObject: fixture()))
        XCTAssertEqual(session.contexts, [0, 4])
        let profiles = [("0", "Default"), ("4", "Work")]
        let first = BrowserOrganizationImport.additions(
            organization: session.organization, profiles: profiles, includingSpaces: true)
        let second = BrowserOrganizationImport.additions(
            organization: session.organization, profiles: profiles, includingSpaces: true)
        XCTAssertEqual(first.spaces.map(\.name), ["Personal", "Work"])
        let work = first.spaces[1]
        XCTAssertEqual(work.folders.map(\.name), ["Projects", "Design"])
        XCTAssertEqual(work.folders.map(\.collapsed), [false, true])
        XCTAssertEqual(work.tabs.map(\.title), ["Mail", "Pin", "Personal account"])
        XCTAssertEqual(work.tabs[1].pinnedURL?.absoluteString, "https://example.test/base")
        XCTAssertEqual(work.folders[1].parentID, work.folders[0].id)
        XCTAssertEqual(work.tabs[1].folderID, work.folders[1].id)
        XCTAssertEqual(work.tabs[2].profileID, first.destinations["0"])
        XCTAssertEqual(work.tabs[0].profileID, first.destinations["0"])
        XCTAssertNil(work.tabs[1].profileID)
        XCTAssertNotEqual(first.spaces[0].id, second.spaces[0].id)
        XCTAssertNotEqual(first.spaces[1].tabs[1].id, second.spaces[1].tabs[1].id)
        XCTAssertNotEqual(first.spaces[1].folders[1].id, second.spaces[1].folders[1].id)
    }

    func testLiveSubtreesAndDetachedGeneratedItemsAreExcludedButMatchingOrdinaryNamesRemain() throws {
        var document = fixture()
        var folders = try XCTUnwrap(document["folders"] as? [[String: Any]])
        folders += [
            ["id": "nested-live", "name": "Generated", "workspaceId": "two", "parentId": "smart"],
            ["id": "ordinary", "name": "Pull Requests", "workspaceId": "two"],
        ]
        var tabs = try XCTUnwrap(document["tabs"] as? [[String: Any]])
        tabs += [
            [
                "zenSyncId": "nested", "zenWorkspace": "two", "groupId": "nested-live",
                "entries": [["url": "https://generated.example.test/nested"]],
            ],
            [
                "zenSyncId": "detached", "zenWorkspace": "two", "zenLiveFolderItemId": "generated",
                "entries": [["url": "https://generated.example.test/detached"]],
            ],
            [
                "zenSyncId": "saved", "zenWorkspace": "two", "groupId": "ordinary", "pinned": true,
                "entries": [["url": "https://saved.example.test/"]],
            ],
        ]
        document["folders"] = folders
        document["tabs"] = tabs
        let imported = try ZenSessionImport(data: JSONSerialization.data(withJSONObject: document)).organization
        let work = imported.spaces[1].space
        XCTAssertEqual(work.folders.map(\.name), ["Projects", "Design", "Pull Requests"])
        XCTAssertTrue(work.folders.allSatisfy { $0.live == nil })
        XCTAssertTrue(work.tabs.contains { $0.url.host == "saved.example.test" })
        XCTAssertFalse(imported.spaces.flatMap { $0.space.tabs }.contains { $0.url.host == "generated.example.test" })
    }

    func testContainerSpecificEssentialsAndInvalidHierarchy() throws {
        let session = try ZenSessionImport(
            data: JSONSerialization.data(withJSONObject: fixture()), containerSpecificEssentials: true)
        XCTAssertFalse(session.organization.spaces[1].space.tabs.contains(where: \.isEssential))
        var cycle = fixture()
        cycle["folders"] = [["id": "cycle", "parentId": "cycle"]]
        XCTAssertThrowsError(try ZenSessionImport(data: JSONSerialization.data(withJSONObject: cycle)))
        var duplicate = fixture()
        duplicate["spaces"] = [["uuid": "same"], ["uuid": "same"]]
        XCTAssertThrowsError(try ZenSessionImport(data: JSONSerialization.data(withJSONObject: duplicate)))
        var invalidContext = fixture()
        for boolean in [true, false] {
            invalidContext["spaces"] = [["uuid": "one", "containerTabId": boolean]]
            XCTAssertThrowsError(try ZenSessionImport(data: JSONSerialization.data(withJSONObject: invalidContext)))
        }
        for number in [0, 1, 1_000_000] {
            let data = try JSONSerialization.data(withJSONObject: [
                "spaces": [["uuid": "one", "containerTabId": number]]
            ])
            XCTAssertEqual(try ZenSessionImport(data: data).contexts, [number])
        }
        invalidContext["spaces"] = [["uuid": "one", "containerTabId": NSDecimalNumber(string: "18446744073709551616")]]
        XCTAssertThrowsError(try ZenSessionImport(data: JSONSerialization.data(withJSONObject: invalidContext)))
    }

    func testLZ4LiteralMatchBoundsAndTruncation() throws {
        let payload = Data("{\"spaces\":[]}".utf8)
        var literal = Data("mozLz40\0".utf8)
        literal.append(contentsOf: [UInt8(payload.count), 0, 0, 0, UInt8(payload.count << 4)])
        literal.append(payload)
        XCTAssertEqual(try MozillaLZ4.decode(literal), payload)
        // Three literals followed by an overlapping nine-byte match at distance three.
        let match = Data("mozLz40\0".utf8) + Data([12, 0, 0, 0, 0x35, 97, 98, 99, 3, 0])
        XCTAssertEqual(try MozillaLZ4.decode(match), Data("abcabcabcabc".utf8))
        XCTAssertThrowsError(try MozillaLZ4.decode(literal.dropLast()))
        XCTAssertThrowsError(try MozillaLZ4.decode(Data("mozLz40\0".utf8) + Data([255, 255, 255, 127, 0])))
        XCTAssertThrowsError(try MozillaLZ4.decode(Data("mozLz40\0".utf8) + Data([4, 0, 0, 0, 0, 0, 0])))
    }
}
