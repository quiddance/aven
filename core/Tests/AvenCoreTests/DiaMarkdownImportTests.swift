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
        XCTAssertEqual(home.folders.map(\.name), ["Project", "Notes", "Empty"])
        XCTAssertTrue(home.folders.allSatisfy(\.collapsed))
        XCTAssertEqual(imported.layout.spaces.last?.space.tabs.count, 1)
        XCTAssertEqual(imported.layout.skipped, 4)
    }

    func testEmptyHeadingsRemainValidButUnrelatedListsDoNotCreateSpaces() throws {
        for text in ["# Empty", "# First\n# Second\n## Tabs", "# Empty\n## Tabs\n### Group"] {
            let review = try DiaMarkdownImport(data: Data(text.utf8)).layout
            XCTAssertFalse(review.spaces.isEmpty)
            XCTAssertTrue(review.spaces.allSatisfy { $0.space.tabs.isEmpty })
        }
        let prefix = "# Notes\n## Tabs\n"
        for line in ["- item one\n- item two", "- [ ] unrelated task", "- [label](https://example.test)"] {
            XCTAssertThrowsError(try DiaMarkdownImport(data: Data((prefix + line).utf8)))
        }
        let unsupported = try DiaMarkdownImport(data: Data((prefix + "- file:///unsupported").utf8)).layout
        XCTAssertEqual(unsupported.skipped, 1)
        let mixed = try DiaMarkdownImport(data: Data((prefix + "- bad\n- https://test.example").utf8)).layout
        XCTAssertEqual(mixed.skipped, 1)
        XCTAssertEqual(mixed.spaces.first?.space.tabs.count, 1)
    }

    func testOverlongAddressKeepsEmptySpacesAndGroups() throws {
        let address = "https://example.test/" + String(repeating: "x", count: 8192)
        let source = "# Empty\n# Second\n## Tabs\n### Kept\n- \(address)"
        let review = try DiaMarkdownImport(data: Data(source.utf8)).layout
        XCTAssertEqual(review.skipped, 1)
        XCTAssertEqual(review.spaces.map(\.space.name), ["Empty", "Second"])
        XCTAssertEqual(review.spaces.last?.space.folders.map(\.name), ["Kept"])
        XCTAssertTrue(review.spaces.allSatisfy { $0.space.tabs.isEmpty })
    }

    func testManualReservedNameNeedsAnExplicitRenameInThePortableCopy() throws {
        let source = """
            # First
            ## Tabs
            ### Pull Requests
            - https://example.test/manual
            #### Notes
            - https://example.test/notes
            ### Following
            - https://example.test/after
            # Second
            ## Tabs
            ### gItHuB PuLl ReQuEsTs
            - https://example.test/live
            """
        let scan = try DiaMarkdownImport(data: Data(source.utf8)).layout
        XCTAssertEqual(scan.skipped, 6)
        XCTAssertEqual(scan.spaces[0].space.folders.map(\.name), ["Following"])
        XCTAssertEqual(scan.spaces[0].space.tabs.map(\.url.path), ["/after"])
        XCTAssertTrue(scan.spaces[1].space.tabs.isEmpty)
        let copy = source.replacingOccurrences(of: "### Pull Requests", with: "### Review queue")
        let retry = try DiaMarkdownImport(data: Data(copy.utf8)).layout
        XCTAssertEqual(retry.skipped, 2)
        let restored = retry.spaces[0].space
        XCTAssertEqual(restored.folders.map(\.name), ["Review queue", "Notes", "Following"])
        XCTAssertEqual(restored.folders[1].parentID, restored.folders[0].id)
        XCTAssertEqual(restored.tabs.map(\.folderID), restored.folders.map { Optional($0.id) })
        XCTAssertTrue(retry.spaces[1].space.folders.isEmpty)
        XCTAssertNotEqual(retry.spaces[0].profile, retry.spaces[1].profile)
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
