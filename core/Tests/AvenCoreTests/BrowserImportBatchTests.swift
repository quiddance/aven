import Foundation
import XCTest

@testable import AvenCore

final class BrowserImportBatchTests: XCTestCase {
    func testEmbeddedNullLabelsAreSkippedInBothBookmarkFlows() throws {
        let data = Data(
            #"""
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"folder","name":"Bad\u0000Folder","children":[
                {"type":"url","name":"One","url":"https://one.test"}]},
              {"type":"url","name":"Two\u0000Hidden","url":"https://two.test"},
              {"type":"url","name":"Keep","url":"https://three.test"}]}}}
            """#.utf8)
        var batch = BrowserImportBatch()
        try batch.add(format: .chromium, name: "Profile", data: data)
        let space = try XCTUnwrap(batch.spaces.first)
        XCTAssertEqual(space.tabs.map(\.title), ["Keep"])
        XCTAssertEqual(batch.skipped, 2)
        XCTAssertEqual(try BookmarkImport.chromium(data).preview(in: space).skipped, 2)
    }

    func testLockedNamesCannotAffectReviewedOrSavedProfileLabels() throws {
        var seed = Workspace()
        seed.profiles[0].name = "Private source"
        seed.spaces[0].protection = .init(method: .password)
        let visible = ProtectedSpaceAccess().presentation(seed)
        XCTAssertEqual(visible.profiles[0].name, "Private Profile")
        var batch = BrowserImportBatch()
        try batch.add(format: .databaseWithVisits, name: "Private source", data: Data())
        batch.prepareNames(in: visible)
        XCTAssertEqual(batch.profiles.first?.name, "Private source")
        XCTAssertTrue(batch.canAppend(to: visible))
        XCTAssertFalse(batch.canAppend(to: seed))
    }

    func testDatabaseOnlyImportRequiresUsefulDataAndPreservesVisitsDespiteInvalidBookmarks() throws {
        var batch = BrowserImportBatch()
        let invalid = try BookmarkImport { collect in
            try collect("file:///invalid", "Ignored", ["Bookmarks"])
        }
        XCTAssertThrowsError(try batch.add(format: .database, name: "Zen", data: Data(), gecko: invalid))
        XCTAssertThrowsError(try batch.add(format: .database, name: "Zen", data: Data()))
        XCTAssertTrue(batch.profiles.isEmpty)
        try batch.add(format: .databaseWithVisits, name: "Zen", data: Data(), gecko: invalid)
        XCTAssertEqual(batch.profiles.count, 1)
        XCTAssertEqual(batch.historyDestination, batch.profiles.first?.id)
        XCTAssertEqual(batch.spaces.first?.tabs.count, 0)
        XCTAssertEqual(batch.skipped, 1)
    }

    func testSiteIconsAndHistoryAreBoundToEachSourceEvenForMatchingPages() throws {
        let json = Data(
            #"""
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"url","name":"One","url":"https://one.test/"}]}}}
            """#.utf8)
        var batch = BrowserImportBatch()
        let image = Data([137, 80, 78, 71, 13, 10, 26, 10, 1])
        try batch.add(format: .chromium, name: "First", data: json)
        XCTAssertEqual(batch.historyDestination, batch.profiles.first?.id)
        try batch.add(format: .chromium, name: "Second", data: json)
        XCTAssertNotEqual(batch.historyDestination, batch.profiles.first?.id)
        XCTAssertEqual(batch.historyDestination, batch.profiles.last?.id)
        XCTAssertFalse(batch.attachIcon(image, to: "https://other.test/"))
        XCTAssertFalse(batch.attachIcon(Data([0]), to: "https://one.test/"))
        XCTAssertTrue(batch.attachIcon(image, to: "https://one.test/"))
        XCTAssertFalse(batch.attachIcon(image, to: "https://one.test/"))
        XCTAssertNil(batch.spaces[0].tabs[0].faviconData)
        XCTAssertEqual(batch.spaces[1].tabs[0].faviconData, image)
    }

    func testOperaCustomRootsAreOptInAndEmptyProfileDoesNotCreateASpace() throws {
        let json = Data(
            """
            {"roots":{"custom_root":{
              "userRoot":{"type":"folder","name":"Work","children":[
                {"type":"url","name":"First","url":"https://example.test/first"}]},
              "unsorted":{"type":"folder","name":"Other","children":[
                {"type":"url","name":"Second","url":"https://example.test/second"}]},
              "speedDial":{"type":"url","name":"Unsupported","url":"https://example.test/third"}
            }}}
            """.utf8)
        var batch = BrowserImportBatch()
        XCTAssertThrowsError(try batch.add(format: .chromium, name: "Brave", data: json))
        XCTAssertThrowsError(
            try batch.add(format: .opera, name: "Empty", data: Data(#"{"roots":{}}"#.utf8)))
        try batch.add(format: .opera, name: "Opera", data: json)
        XCTAssertEqual(batch.profiles.map(\.name), ["Opera"])
        let space = try XCTUnwrap(batch.spaces.first)
        XCTAssertEqual(space.tabs.map(\.title), ["First", "Second"])
        XCTAssertEqual(space.folders.map(\.name), ["Work", "Other"])
        XCTAssertNil(space.tabs.first?.icon)
    }

    func testSpaceSelectionRetainsSharedProfilesAndZenTabOwners() throws {
        var batch = BrowserImportBatch()
        try batch.add(format: .arc, name: "Sidebar.json", data: testFixtureData())
        XCTAssertTrue(batch.selectSpace(3, included: false))
        XCTAssertEqual(batch.selectedProfiles.map(\.id), [batch.spaces[0].profileID])
        XCTAssertEqual(batch.spacesForImport(pinning: []).map(\.name), ["Personal", "Reading"])
        XCTAssertTrue(batch.selectSpace(1, included: false))
        XCTAssertEqual(batch.spacesForImport(pinning: []).map(\.name), ["Reading"])
        XCTAssertEqual(batch.selectedProfiles.map(\.id), [batch.spaces[1].profileID])
        XCTAssertTrue(batch.selectSpace(-1, included: false))
        XCTAssertFalse(batch.canAppend(to: Workspace()))
        XCTAssertTrue(batch.selectSpace(-1, included: true))
        XCTAssertEqual(batch.spacesForImport(pinning: []), batch.spaces)

        batch = BrowserImportBatch()
        let session = Data(
            """
            {"spaces":[{"uuid":"one","name":"Home"},{"uuid":"two","name":"Work","containerTabId":4}],
             "tabs":[{"zenWorkspace":"two","userContextId":0,"entries":[{"url":"https://example.test/"}]}]}
            """.utf8)
        try batch.add(format: .zen, name: "Zen", data: session)
        XCTAssertTrue(batch.selectSpace(1, included: false))
        XCTAssertEqual(batch.spacesForImport(pinning: []).map(\.name), ["Work"])
        XCTAssertEqual(batch.selectedProfiles.map(\.id), batch.profiles.map(\.id))
        XCTAssertEqual(batch.spaces[1].tabs.first?.profileID, batch.profiles[0].id)
    }

    func testArcAndDiaOrganizationBackedByIndependentFreshProfiles() throws {
        var batch = BrowserImportBatch()
        try batch.add(format: .arc, name: "Sidebar.json", data: testFixtureData())
        try batch.add(
            format: .dia, name: "Spaces.md",
            data: Data("# One\n## Favorites\n- https://news.test\n# Two\n## Tabs\n- https://mail.test\n".utf8))
        XCTAssertFalse(batch.selectSpace(-1, included: false))
        XCTAssertEqual(batch.profiles.count, 4)
        XCTAssertEqual(batch.spaces.map(\.name), ["Personal", "Reading", "Work", "One", "Two"])
        XCTAssertEqual(batch.spaces[0].profileID, batch.spaces[1].profileID)
        XCTAssertNotEqual(batch.spaces[0].profileID, batch.spaces[2].profileID)
        XCTAssertNotEqual(batch.spaces[3].profileID, batch.spaces[4].profileID)
        XCTAssertEqual(batch.spaces[0].folders.map(\.name), ["Projects", "Research", "Empty"])
        XCTAssertEqual(BrowserSpaceCounts(batch.spaces[3]).essentials, 1)
        XCTAssertEqual(BrowserSpaceCounts(batch.spaces[4]).tabs, 1)
        XCTAssertEqual(batch.skipped, 1)
        XCTAssertTrue(batch.spaces.allSatisfy { $0.selectedTabID == nil })
    }

    func testArcSharedTitlesDoNotHideDistinctProfileDestinations() throws {
        let json = Data(
            """
            {"sidebar":{"containers":[{"items":[],"spaces":[
              "a",{"title":"Shared","profile":{"default":true}},
              "b",{"title":"Shared","profile":{"custom":{"_0":{"directoryBasename":"Profile 2"}}}},
              "c",{"title":"Shared"},"d",{"title":"Shared"}
            ]}]}}
            """.utf8)
        var batch = BrowserImportBatch()
        try batch.add(format: .arc, name: "Sidebar.json", data: json)
        XCTAssertEqual(batch.spaces.map(\.name), ["Shared", "Shared", "Shared", "Shared"])
        XCTAssertEqual(batch.spaces.map(\.profileID), batch.profiles.map(\.id))
        XCTAssertEqual(
            batch.profiles.map(\.name), ["Arc — Default", "Arc — Profile 2", "Arc — Shared", "Arc — Shared (2)"])
    }

    func testMissingSourceBeforeReviewAndUnreadableSessionLeaveEarlierAdditionsIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("zen-sessions.jsonlz4")
        let data = Data(
            """
            {"spaces":[{"uuid":"one","name":"Home"}],"tabs":[
              {"zenWorkspace":"one","index":-9223372036854775808,"entries":[{"url":"https://example.test/"}]}]}
            """.utf8)
        try data.write(to: file)
        var batch = BrowserImportBatch()
        try batch.add(format: .zen, name: "Zen", data: Data(contentsOf: file))
        XCTAssertEqual(try Data(contentsOf: file), data)
        try FileManager.default.removeItem(at: file)
        XCTAssertThrowsError(try batch.add(format: .zen, name: "Missing", data: Data(contentsOf: file)))
        XCTAssertThrowsError(try batch.add(format: .zen, name: "Corrupt", data: Data("{".utf8)))
        XCTAssertEqual(batch.spaces.map(\.name), ["Home"])
        XCTAssertTrue(batch.spaces[0].tabs.isEmpty)
        XCTAssertEqual(batch.skipped, 1)
    }
}
