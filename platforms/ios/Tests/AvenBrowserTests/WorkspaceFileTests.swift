import AvenBrowser
import AvenCore
import Foundation
import XCTest

final class WorkspaceFileTests: XCTestCase {
    func testNetscapeBookmarkHTMLRecoversNestedListsAndIgnoresUnsupportedLinks() throws {
        let html = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
            <TITLE>Bookmarks</TITLE>
            <DL><p>
                <DT><H3>Work &amp; study</H3>
                <DL><p>
                    <DT><H3>Research</H3>
                    <DL><p>
                        <DT><A HREF="https://example.test">Page &amp; title</A>
                        <DT><A HREF="javascript:alert(1)">Unsupported</A>
                    </DL><p>
                </DL><p>
            </DL><p>
            """
        let bookmarks = try WorkspaceFile.bookmarks(Data(html.utf8), fileExtension: "html")
        var space = Workspace().spaces[0]
        let summary = bookmarks.addPins(to: &space)
        XCTAssertEqual(space.tabs.map(\.displayTitle), ["Page & title"])
        XCTAssertEqual(space.folders.map(\.name), ["Work & study", "Research"])
        XCTAssertEqual(summary.skipped, 1)
        XCTAssertTrue(summary.hasNestedFolders)
    }

    func testMarkdownAndBrowserExportsUseSharedBookmarkRules() throws {
        let markdown = Data("# Saved\n- [Read **this**](https://example.test/)".utf8)
        let json = Data(
            #"{"roots":{"bookmark_bar":{"type":"folder","name":"Saved","children":[{"type":"url","name":"Read this","url":"https://example.test/"}]}}}"#
                .utf8
        )
        let propertyList = try PropertyListSerialization.data(
            fromPropertyList: [
                "Title": "Saved",
                "Children": [
                    ["URLString": "https://example.test/", "URIDictionary": ["title": "Read this"]]
                ],
            ], format: .xml, options: 0)
        for (data, ext) in [(markdown, "md"), (json, "json"), (propertyList, "plist")] {
            let bookmarks = try WorkspaceFile.bookmarks(data, fileExtension: ext)
            var space = Workspace().spaces[0]
            XCTAssertEqual(bookmarks.addPins(to: &space).pins, 1, ext)
            XCTAssertEqual(space.tabs.map(\.displayTitle), ["Read this"], ext)
            XCTAssertEqual(space.folders.map(\.name), ["Saved"], ext)
        }
    }

    func testChromiumFilesPreviewEmptyAndRetainSeparatePinLocations() throws {
        var space = Workspace().spaces[0]
        let empty = Data(#"{"roots":{"other":{"name":"Other","type":"folder","children":[]}}}"#.utf8)
        let plan = try WorkspaceFile.bookmarks(empty, fileExtension: "json")
        XCTAssertEqual(plan.preview(in: space).pins, 0)
        let data = Data(
            #"""
            {"roots":{"other":{"name":"Other","type":"folder","children":[
              {"name":"Loose","type":"url","url":"https://example.test/"},
              {"name":"Saved","type":"folder","children":[
                {"name":"Nested","type":"url","url":"https://example.test/"}]}]}}}
            """#.utf8)
        let placements = try WorkspaceFile.bookmarks(data, fileExtension: "json")
        XCTAssertEqual(placements.addPins(to: &space).pins, 2)
        XCTAssertEqual(space.tabs.map(\.folderID), space.folders.map(\.id))
        XCTAssertEqual(placements.preview(in: space).duplicates, 2)
    }

    func testExternalEntitiesAndOversizedFilesAreRejected() throws {
        let suspicious = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <!DOCTYPE html [<!ENTITY secret SYSTEM "file:///etc/passwd">]>
            <DL><DT><A HREF="https://example.test">&secret;</A></DL>
            """
        XCTAssertThrowsError(try WorkspaceFile.bookmarks(Data(suspicious.utf8), fileExtension: "html"))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).json")
        try Data("abc".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertThrowsError(try WorkspaceFile.readLocal(file, maximumSize: 2))
        XCTAssertEqual(try WorkspaceFile.readLocal(file, maximumSize: 3), Data("abc".utf8))
    }
}
