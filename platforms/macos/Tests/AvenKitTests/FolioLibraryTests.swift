import AppKit
import XCTest

@testable import AvenKit

func testFolioPage(_ text: String) -> Data {
    Data(
        #"""
        {"version":1,"drawing":{"version":1,"rectangles":[{"id":7,"origin":[10,20],"size":[160,100]}],"connectors":[]},"notes":{"7":"\#(text)"}}
        """#.utf8)
}

final class FolioLibraryTests: XCTestCase {
    @MainActor
    func testDrawerPromotionAndCommandSplitKeepLocalDataOutOfWorkspace() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let state = root.appendingPathComponent("workspace.json")
        let engine = TestEngine()
        let store = AvenStore(engine: engine, stateURL: state, monitorDownloadFiles: false)
        defer { store.shutdown() }
        let library = try XCTUnwrap(store.folios)
        store.navigate("https://example.com")
        let web = try XCTUnwrap(store.selectedTab?.id)
        let page = try XCTUnwrap(store.selectedPage)
        store.librarySection = .folios
        XCTAssertFalse(store.browsingContentVisible)
        let first = try library.create(drawing: testFolioPage("first"))
        let second = try library.create(drawing: testFolioPage("second"))
        store.renameFolio(first, title: "Sketchbook")
        XCTAssertTrue(store.openFolio(first, split: false))
        XCTAssertNil(store.librarySection)
        XCTAssertNil(store.selectedPage)
        let tab = try XCTUnwrap(store.selectedTab)
        XCTAssertEqual(tab.folioID, first)
        store.selectTab(web)
        store.showCommandBar(addingSplit: true)
        XCTAssertTrue(store.commandBarAddsSplit)
        XCTAssertEqual(store.matchingFolios("sketch", split: true).map(\.id), [first])
        XCTAssertEqual(store.matchingFolios("Folios SKET", split: true).map(\.id), [first])
        XCTAssertEqual(store.matchingFolios("folio", split: true).count, 2)
        XCTAssertTrue(store.openFolio(first, split: true))
        XCTAssertEqual(store.visibleTabIDs, [web, tab.id])
        XCTAssertFalse(store.commandBarPresented)
        XCTAssertEqual(store.matchingFolios("folio", split: true).map(\.id), [second])
        XCTAssertTrue(store.pageForDisplay(web) === page)
        XCTAssertEqual(engine.createdProfiles.count, 1)
        store.renameFolio(first, title: "Private design")
        XCTAssertEqual(store.selectedTab?.title, "Private design")
        try store.workspace.save(to: state)
        let exported = root.appendingPathComponent("export.json")
        try store.workspace.export(to: exported)
        for url in [state, exported] {
            let data = try Data(contentsOf: url)
            let json = String(decoding: data, as: UTF8.self)
            XCTAssertFalse(json.contains(first.uuidString))
            XCTAssertFalse(json.contains("Private design"))
            let saved = try Workspace.load(from: url)
            XCTAssertEqual(saved.spaces[0].tabs.map(\.id), [web])
            XCTAssertTrue(saved.spaces[0].splits.isEmpty)
        }
        store.closeTab(tab.id)
        XCTAssertFalse(store.workspace.archivedTabs?.contains { $0.tab.id == tab.id } ?? false)
        library.update(first, drawing: testFolioPage("changed"))
        let restored = FolioLibrary(workspace: state)
        restored.load()
        XCTAssertEqual(restored.entry(first)?.drawing, testFolioPage("changed"))
        XCTAssertEqual(restored.entry(second)?.drawing, testFolioPage("second"))
        XCTAssertEqual(restored.entry(first)?.title, "Private design")
        let other = AvenStore(
            engine: nil, stateURL: state, privateProfile: AvenProfile(name: "Private"), monitorDownloadFiles: false)
        defer { other.shutdown() }
        XCTAssertNil(other.folios)
        other.librarySection = .folios
        XCTAssertNil(other.librarySection)
        XCTAssertFalse(other.openFolio(first, split: false))
        XCTAssertEqual(LibrarySection.visible(isPrivate: false), [.media, .downloads, .spaces, .folios, .archived])
        XCTAssertFalse(LibrarySection.visible(isPrivate: true).contains(.folios))
    }

    @MainActor
    func testRetryAndUnreadableFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = root.appendingPathComponent("state")
        let library = FolioLibrary(workspace: workspace)
        let id = try library.create(drawing: testFolioPage("1"))
        let backup = root.appendingPathComponent("backup")
        try FileManager.default.moveItem(at: library.directory, to: backup)
        try Data([0]).write(to: library.directory)
        library.update(id, drawing: testFolioPage("2"))
        XCTAssertTrue(library.unsaved.contains(id))
        try FileManager.default.removeItem(at: library.directory)
        try FileManager.default.moveItem(at: backup, to: library.directory)
        library.update(id)
        XCTAssertTrue(library.unsaved.isEmpty)
        let broken = library.directory.appendingPathComponent("broken.folio")
        try Data([3]).write(to: broken)
        let restored = FolioLibrary(workspace: workspace)
        restored.load()
        XCTAssertEqual(restored.entry(id)?.drawing, testFolioPage("2"))
        XCTAssertNotNil(restored.failure)
        XCTAssertEqual(try Data(contentsOf: broken), Data([3]))
    }
}
