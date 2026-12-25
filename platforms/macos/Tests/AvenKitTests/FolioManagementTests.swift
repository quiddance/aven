import Foundation
import XCTest

@testable import AvenKit

@MainActor
final class FolioManagementTests: XCTestCase {
    private func fixture() -> AvenStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(
            engine: TestEngine(), stateURL: root.appendingPathComponent("state.json"), monitorDownloadFiles: false)
        addTeardownBlock {
            await MainActor.run {
                store.shutdown()
                try? FileManager.default.removeItem(at: root)
            }
        }
        return store
    }

    func testTrashClosesAllWindowsAndKeepsTheOtherSideOfASplit() throws {
        let store = fixture()
        let group = RegularWindows(primary: store)
        let library = try XCTUnwrap(store.folios)
        let id = try library.create(drawing: testFolioPage("A"))
        let other = try library.duplicate(id)
        store.navigate("https://example.test/")
        let web = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.openFolio(id, split: true))
        XCTAssertEqual(store.visibleTabIDs.count, 2)
        let child = store.makeRegularWindowStore()
        child.configureTabWindow([], spaceID: store.space.id)
        group.add(child)
        defer { group.remove(child); child.shutdown() }
        XCTAssertTrue(child.openFolio(id, split: false))
        XCTAssertEqual(store.workspace.spaces.flatMap(\.tabs).filter { $0.folioID == id }.count, 2)
        store.selectedFolioID = id
        child.selectedFolioID = id
        try store.trashFolio(id)
        XCTAssertNil(store.selectedFolioID)
        XCTAssertNil(child.selectedFolioID)
        XCTAssertTrue(child.windowTabIDs?.isEmpty == true)
        XCTAssertFalse(child.space.tabs.contains { $0.folioID == id })
        XCTAssertFalse(store.workspace.spaces.flatMap(\.tabs).contains { $0.folioID == id })
        XCTAssertEqual(store.visibleTabIDs, [web])
        XCTAssertTrue(store.space.splits.isEmpty)
        XCTAssertFalse(store.workspace.archivedTabs?.contains { $0.tab.folioID == id } ?? false)
        XCTAssertFalse(store.matchingFolios("folio", split: false).contains { $0.id == id })
        XCTAssertNotNil(library.entry(other))
        try library.restore(id)
        XCTAssertEqual(library.entry(id)?.drawing, testFolioPage("A"))
        XCTAssertTrue(store.openFolio(id, split: false))
    }

    func testTrashFromAnotherRegularWindowKeepsSplitNeighborSelected() throws {
        let store = fixture()
        let group = RegularWindows(primary: store)
        let library = try XCTUnwrap(store.folios)
        let id = try library.create(drawing: testFolioPage("Sketch"))
        store.navigate("https://example.test/")
        let web = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.openFolio(id, split: true))
        XCTAssertEqual(store.selectedTab?.folioID, id)
        let other = store.makeRegularWindowStore()
        group.add(other)
        defer { group.remove(other); other.shutdown() }
        other.librarySection = .folios
        other.selectedFolioID = id
        try other.trashFolio(id)
        XCTAssertEqual(store.visibleTabIDs, [web])
        XCTAssertEqual(store.selectedTab?.id, web)
        XCTAssertNil(other.selectedFolioID)
        XCTAssertTrue(store.space.splits.isEmpty)
    }

    func testFailedSaveLeavesCurrentRevisionAndTabsOpenUntilRetry() throws {
        let store = fixture()
        let library = try XCTUnwrap(store.folios)
        let id = try library.create(drawing: testFolioPage("A"))
        XCTAssertTrue(store.openFolio(id, split: false))
        let moved = library.directory.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: library.directory, to: moved)
        try Data([0]).write(to: library.directory)
        library.update(id, drawing: testFolioPage("B"))
        XCTAssertThrowsError(try store.trashFolio(id))
        XCTAssertTrue(library.unsaved.contains(id))
        XCTAssertEqual(store.selectedTab?.folioID, id)
        XCTAssertEqual(library.entry(id)?.drawing, testFolioPage("B"))
        try FileManager.default.removeItem(at: library.directory)
        try FileManager.default.moveItem(at: moved, to: library.directory)
        let copy = try library.duplicate(id)
        XCTAssertEqual(library.entry(copy)?.drawing, testFolioPage("B"))
        try store.trashFolio(id)
        XCTAssertTrue(library.unsaved.isEmpty)
        let reopened = FolioLibrary(workspace: store.workspaceURL)
        reopened.load()
        XCTAssertEqual(reopened.trash.first?.drawing, testFolioPage("B"))
    }

    func testSharedOwnerAndUnavailableJournalCannotLoseTheirOnlyLocalCopy() throws {
        let store = fixture()
        let library = try XCTUnwrap(store.folios)
        let id = try library.create(drawing: testFolioPage("Shared"))
        try library.persistIDs(id)
        let original = try XCTUnwrap(library.entry(id))
        let copy = try library.duplicate(id)
        XCTAssertNil(library.entry(copy)?.objectIDs)
        try store.trashFolio(id)
        let generation = library.generation(id)
        XCTAssertThrowsError(try library.deletePermanently(id, generation: generation) { true })
        XCTAssertThrowsError(
            try library.deletePermanently(id, generation: generation) { throw CocoaError(.fileReadNoPermission) })
        XCTAssertEqual(library.trash, [original])
        try library.restore(id)
        XCTAssertEqual(library.entry(id), original)
        try store.trashFolio(id)
        XCTAssertThrowsError(try library.deletePermanently(id, generation: generation) { false })
        XCTAssertEqual(library.trash, [original])
        try library.deletePermanently(id, generation: library.generation(id)) { false }
        XCTAssertTrue(library.trash.isEmpty)
        XCTAssertNotNil(library.entry(copy))
    }
}
