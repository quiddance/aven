import XCTest

@testable import AvenCore

final class DiaPinReviewTests: XCTestCase {
    private let export = Data(
        """
        # Personal
        ## Favorites
        - https://example.test/favorite
        ## Tabs
        - https://example.test/report?ref=one#anchor
        - https://example.test/report?ref=one#anchor
        - https://example.test/report?ref=two
        - file:///unsupported
        ### Research
        - https://example.test/group
        #### Notes
        - https://example.test/nested
        # Work
        ## Tabs
        - https://example.test/report?ref=one#anchor
        """.utf8)

    func testChoicesAreIndependentAndCountsMatchTheAppliedLayout() throws {
        let original = try DiaMarkdownImport(data: export).layout
        let review = DiaPinReview(original)
        let rows = review.entries
        XCTAssertEqual(rows.map(\.position), [1, 2, 3, 4])
        XCTAssertEqual(rows.map(\.spaceName), ["Personal", "Personal", "Personal", "Work"])
        XCTAssertEqual(Set(rows.map(\.address)), ["https://example.test/report"])
        XCTAssertEqual(Set(rows.map(\.id)).count, 4)
        let selection: Set<UUID> = [rows[1].id, rows[2].id, rows[3].id, UUID()]
        let counts = review.selectedCounts(selection)
        let updated = DiaPinReview.applying(selection, to: original)
        XCTAssertEqual(updated.profileIDs, original.profileIDs)
        XCTAssertEqual(updated.skipped, 1)
        for (source, result) in zip(original.spaces, updated.spaces) {
            let before = BrowserSpaceCounts(source.space)
            let after = BrowserSpaceCounts(result.space)
            XCTAssertEqual(before.pins + (counts[source.space.id] ?? 0), after.pins)
            XCTAssertEqual(before.tabs - (counts[source.space.id] ?? 0), after.tabs)
            XCTAssertEqual(source.space.tabs.map(\.id), result.space.tabs.map(\.id))
            XCTAssertEqual(source.space.folders, result.space.folders)
            XCTAssertEqual(source.space.tabs.map(\.folderID), result.space.tabs.map(\.folderID))
        }
        let home = updated.spaces[0].space
        XCTAssertEqual(home.tabs.map(\.pinned), [true, false, true, true, true, true])
        XCTAssertTrue(home.tabs[0].isEssential)
        XCTAssertEqual(home.tabs[2].pinnedURL?.absoluteString, "https://example.test/report?ref=one#anchor")
        XCTAssertEqual(home.tabs[2].pinnedTitle, home.tabs[2].title)
        XCTAssertEqual(home.pinnedItems, [.tab(rows[1].id), .tab(rows[2].id), .folder(home.folders[0].id)])
        XCTAssertFalse(original.spaces[0].space.tabs[2].pinned)
    }

    func testNoChoiceAndChoicesFromAnotherScanLeaveEverySpaceAlone() throws {
        let original = try DiaMarkdownImport(data: export).layout
        let rescan = try DiaMarkdownImport(data: export).layout
        let stale = Set(DiaPinReview(original).entries.map(\.id))
        XCTAssertTrue(DiaPinReview(rescan).selectedCounts(stale).isEmpty)
        for ids in [Set<UUID>(), stale] {
            XCTAssertEqual(DiaPinReview.applying(ids, to: rescan).spaces.map(\.space), rescan.spaces.map(\.space))
        }
    }

    func testFavoritesOverflowAndGroupsNeverAppearOrChange() throws {
        let text =
            "# Home\n## Favorites\n"
            + String(repeating: "- https://example.test/\n", count: AvenSpace.essentialsLimit + 3)
            + "## Tabs\n### Pinned\n- https://example.test/group"
        let layout = try DiaMarkdownImport(data: Data(text.utf8)).layout
        XCTAssertTrue(DiaPinReview(layout).entries.isEmpty)
        let space = layout.spaces[0].space
        let result = DiaPinReview.applying(Set(space.tabs.map(\.id)), to: layout)
        XCTAssertEqual(result.spaces[0].space, space)
    }
}
