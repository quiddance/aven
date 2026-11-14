import AvenKit
import Foundation
import XCTest

@testable import AvenUI

final class BrowserUpdateUITests: XCTestCase {
    @MainActor
    func testAutomaticUpdatesDefaultOnAndPreviewConsumesOneOffer() throws {
        let suite = "AvenUpdatesTest.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = BrowserUpdates(distribution: false, defaults: defaults)
        XCTAssertTrue(updates.automatic)
        XCTAssertNil(updates.ready)
        updates.automatic = false
        XCTAssertFalse(BrowserUpdates(distribution: false, defaults: defaults).automatic)
        updates.preview()
        XCTAssertEqual(updates.consumePreview(), .fixture)
        XCTAssertNil(updates.consumePreview())
    }

    func testReleaseNotesComposeNativeSectionsAndPreserveCodeIndentation() {
        let markdown = """
            # Aven 1.1

            A short **intro**.

            ## New this week
            ### Tabs
            - Pin a tab.
            - Open a split.
            > Tip: use the sidebar.

            ```text
            Example
              Indented
            ```
            """
        let layout = ReleaseNotesLayout(markdown: markdown.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(layout.title, "Aven 1.1")
        XCTAssertEqual(layout.intro, "A short **intro**.")
        XCTAssertEqual(
            layout.sections,
            [
                .init(
                    title: "New this week",
                    blocks: [
                        .heading("Tabs"),
                        .bullets(["Pin a tab.", "Open a split."]),
                        .callout("Tip: use the sidebar."),
                        .code("Example\n  Indented"),
                    ])
            ])
    }

    @MainActor
    func testClosingWhatsNewRestoresTheCurrentTabWithoutChangingWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.com")
        let tab = try XCTUnwrap(store.selectedTab?.id)
        let before = store.workspace
        store.openReleaseNotes(.fixture)
        XCTAssertTrue(store.showingReleaseNotes)
        XCTAssertEqual(store.workspace, before)
        XCTAssertTrue(store.visibleTabIDs.isEmpty)
        store.selectTab(tab)
        XCTAssertFalse(store.showingReleaseNotes)
        XCTAssertNotNil(store.releaseNotes)
        store.selectReleaseNotes()
        store.closeSelectedTab { XCTFail("Closing What’s New should keep the window open") }
        XCTAssertNil(store.releaseNotes)
        XCTAssertEqual(store.selectedTab?.id, tab)
    }
}
