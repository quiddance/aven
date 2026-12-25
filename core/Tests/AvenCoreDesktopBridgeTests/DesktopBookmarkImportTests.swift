import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopBookmarkImportTests: XCTestCase {
    private let html = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!-- <A HREF="https://ignore.test">comment</A> -->
        <DL><p><DT><H3>Work &amp; Tools</H3>
        <DL><DT><H3>Docs</H3><DL>
        <DT><A ADD_DATE="123" HREF="https://example.test?a=1&amp;b=2">One &#x26; Two</A>
        <DT><A HREF='https://EXAMPLE.test:443/?a=1&amp;b=2'>Duplicate</A>
        <DT><A HREF="javascript:void(0)">Script</A>
        <DT><A HREF="https://user@example.test/">User</A>
        </DL></DL></DL>
        """

    private func withWorkspace(protected: Bool = false, _ body: (DesktopWorkspace, URL, AvenSpace) throws -> Void)
        throws
    {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let profile = AvenProfile(name: "Other")
        let space = AvenSpace(name: "Work", profileID: profile.id)
        workspace.profiles.append(profile)
        workspace.spaces.append(space)
        if protected {
            workspace.version = 2
            workspace.spaces[1].protection = .init(method: .password)
        }
        try JSONEncoder().encode(workspace).write(to: file)
        try body(DesktopWorkspace(path: file.path, supportsProtection: protected), file, space)
    }

    func testHTMLReviewDoesNotWriteAndSaveIsScopedAndIdempotent() throws {
        try withWorkspace { owner, file, space in
            let before = try Data(contentsOf: file)
            let original = try XCTUnwrap(owner.snapshot)
            let plan = DesktopBookmarkImport(try DesktopBookmarkFile.html.read(Data(html.utf8)))
            let review = try plan.review(in: owner, space: space.id, profile: space.profileID)
            XCTAssertEqual(review.pins, 1)
            XCTAssertEqual(review.duplicates, 1)
            XCTAssertEqual(review.skipped, 2)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(try plan.save(in: owner, space: space.id, profile: space.profileID), review)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file))
            XCTAssertEqual(original.selectedSpaceID, saved.selectedSpaceID)
            XCTAssertEqual(original.spaces[0], saved.spaces[0])
            let target = saved.spaces[1]
            XCTAssertNil(target.selectedTabID)
            XCTAssertEqual(target.folders.map(\.name), ["Work & Tools", "Docs"])
            XCTAssertEqual(target.tabs.first?.title, "One & Two")
            XCTAssertEqual(target.tabs.first?.folderID, target.folders.last?.id)
            XCTAssertEqual(target.tabs.first?.pinned, true)
            XCTAssertThrowsError(try plan.save(in: owner, space: space.id, profile: space.profileID))
            XCTAssertEqual(plan.bookmarks.preview(in: target).pins, 0)
        }
    }

    func testStaleDestinationAndFailedPersistenceLeaveWorkspaceIntact() throws {
        try withWorkspace { owner, file, space in
            let draft = DesktopBookmarkImport(try DesktopBookmarkFile.html.read(Data(html.utf8)))
            XCTAssertThrowsError(try draft.save(in: owner, space: space.id, profile: space.profileID))
            XCTAssertThrowsError(try draft.review(in: owner, space: space.id, profile: UUID()))
            _ = try draft.review(in: owner, space: space.id, profile: space.profileID)
            try owner.mutate { $0.spaces[1].name = "Renamed" }
            XCTAssertThrowsError(try draft.save(in: owner, space: space.id, profile: space.profileID))
            _ = try draft.review(in: owner, space: space.id, profile: space.profileID)
            let original = owner.snapshot
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertThrowsError(try draft.save(in: owner, space: space.id, profile: space.profileID))
            XCTAssertEqual(owner.snapshot, original)
        }
    }

    func testProfileRenameAfterReviewRequiresFreshConsent() throws {
        try withWorkspace { owner, file, space in
            let draft = DesktopBookmarkImport(try DesktopBookmarkFile.html.read(Data(html.utf8)))
            _ = try draft.review(in: owner, space: space.id, profile: space.profileID)
            try owner.mutate { $0.profiles[1].name = "Changed elsewhere" }
            let before = try Data(contentsOf: file)
            XCTAssertThrowsError(try draft.save(in: owner, space: space.id, profile: space.profileID))
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(owner.snapshot?.spaces[1].tabs.count, 0)
            _ = try draft.review(in: owner, space: space.id, profile: space.profileID)
            XCTAssertEqual(try draft.save(in: owner, space: space.id, profile: space.profileID).pins, 1)
        }
    }

    func testChromiumAndMarkdownExports() throws {
        let json = """
            {"roots":{"bookmark_bar":{"type":"folder","name":"Bar","children":[
              {"type":"url","name":"Docs","url":"https://docs.test"}]}}}
            """
        let markdown = "# Links\n- [Docs](https://docs.test/v_(1))\n~~~\nhttps://ignore.test\n~~~\n<https://two.test>"
        let space = try XCTUnwrap(Workspace().spaces.first)
        XCTAssertEqual(try DesktopBookmarkFile.chromium.read(Data(json.utf8)).preview(in: space).pins, 1)
        let review = try DesktopBookmarkFile.markdown.read(Data(markdown.utf8)).preview(in: space)
        XCTAssertEqual(review.pins, 2)
        XCTAssertEqual(review.folders, 1)
        XCTAssertEqual(review.sampleTitles.first, "Docs")
    }

    // This synthetic v2 workspace is a host fixture. The Windows storage
    // adapter requires SDK-backed protection even for a test workspace.
    #if !os(Windows)
        func testProtectedSpaceIsNeverAnImportDestination() throws {
            try withWorkspace(protected: true) { owner, _, space in
                let state = try XCTUnwrap(owner.snapshot)
                let targets = DesktopBookmarkImport.destinations(in: owner)
                XCTAssertEqual(targets.map { $0.0.id }, [state.spaces[0].id])
                let draft = DesktopBookmarkImport(try DesktopBookmarkFile.html.read(Data(html.utf8)))
                XCTAssertThrowsError(try draft.review(in: owner, space: space.id, profile: space.profileID))
            }
        }

    #endif

    func testChangedPinsNeedFreshReview() throws {
        try withWorkspace { owner, _, space in
            let draft = DesktopBookmarkImport(try DesktopBookmarkFile.html.read(Data(html.utf8)))
            _ = try draft.review(in: owner, space: space.id, profile: space.profileID)
            let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://added.test")), pinned: true)
            try owner.mutate { $0.spaces[1].tabs.append(tab) }
            XCTAssertThrowsError(try draft.save(in: owner, space: space.id, profile: space.profileID))
            XCTAssertEqual(owner.snapshot?.spaces[1].tabs.map(\.id), [tab.id])
        }
    }

    func testMalformedInputAndUnsupportedFormats() {
        for text in [
            "", "<a>Not a bookmark export</a>", html + "<DL>", html + "<!ENTITY bad>",
            html + "<script>", html + "<A HREF='unfinished", html + "\0",
        ] {
            XCTAssertThrowsError(try DesktopBookmarkFile.html.read(Data(text.utf8)))
        }
        XCTAssertThrowsError(try DesktopBookmarkFile.chromium.read(Data("{}".utf8)))
        XCTAssertThrowsError(try DesktopBookmarkFile.markdown.read(Data("No links".utf8)))
        XCTAssertNil(parseDesktopBookmarks(0, nil, 1))
        XCTAssertNil(parseDesktopBookmarks(2, nil, .max))
    }
}
