import XCTest

@testable import AvenCore

final class DiaMarkdownImportTests: XCTestCase {
    func testExportPreservesProfilesFavoritesGroupsEmptyFoldersAndWholeURLs() throws {
        let imported = try DiaMarkdownImport(
            data: Data(
                """
                # Home
                ## Favorites
                - https://example.test/favorite
                ## Tabs
                - https://example.test/ordinary?query=(one)%20two
                ### Project
                - https://example.test/pin
                #### Notes
                - https://example.test/nested
                ### Empty
                ### Pull Requests
                - https://example.test/live
                # Work
                ## Favorites
                ## Tabs
                - chrome-untrusted://example.test/internal
                - https://user:secret@example.test/private
                - https://example.test/work
                """.utf8))
        XCTAssertEqual(imported.layout.spaces.map { $0.space.name }, ["Home", "Work"])
        XCTAssertEqual(imported.layout.profileIDs.count, 2)
        let home = try XCTUnwrap(imported.layout.spaces.first?.space)
        XCTAssertEqual(home.tabs.count, 4)
        XCTAssertTrue(home.tabs[0].isEssential)
        XCTAssertFalse(home.tabs[1].pinned)
        XCTAssertEqual(home.tabs[1].url.absoluteString, "https://example.test/ordinary?query=(one)%20two")
        XCTAssertTrue(home.tabs[2].pinned)
        XCTAssertEqual(home.tabs[2].folderID, home.folders.first?.id)
        XCTAssertEqual(home.folders.map(\.name), ["Project", "Project › Notes", "Empty"])
        XCTAssertTrue(home.folders.allSatisfy(\.collapsed))
        XCTAssertEqual(imported.layout.spaces.last?.space.tabs.count, 1)
        XCTAssertEqual(imported.layout.skipped, 4)
    }

    func testMalformedOversizedAndOutOfOrderExportsAreRejected() throws {
        for text in [
            "", "# Home\n- https://example.test", "## Tabs", "# Home\n## Unknown",
            "# Home\n## Tabs\n#### Missing parent", "# Home\n## Tabs\nnot an export",
        ] {
            XCTAssertThrowsError(try DiaMarkdownImport(data: Data(text.utf8)))
        }
        XCTAssertThrowsError(try DiaMarkdownImport(data: Data(repeating: 65, count: 16 * 1024 * 1024 + 1)))
        let tooMany = "# Home\n## Tabs\n" + String(repeating: "- https://example.test\n", count: 20_001)
        XCTAssertThrowsError(try DiaMarkdownImport(data: Data(tooMany.utf8)))
        let favorites =
            "# Home\n## Favorites\n"
            + String(repeating: "- https://example.test\n", count: AvenSpace.essentialsLimit + 2)
        let space = try XCTUnwrap(DiaMarkdownImport(data: Data(favorites.utf8)).layout.spaces.first?.space)
        XCTAssertEqual(space.tabs.filter(\.isEssential).count, AvenSpace.essentialsLimit)
        XCTAssertTrue(space.tabs.allSatisfy(\.pinned))
    }
}
