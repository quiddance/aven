import AvenCore
import XCTest
@testable import AvenKit

final class ArchiveBatchTests: XCTestCase {
    @MainActor
    func testBatchClosesEligiblePagesInOrderAndFlushesLatestWorkspace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: TestEngine(), stateURL: path)
        let ids = try ["first", "camera", "second", "microphone", "preview", "selected"].map { name in
            store.navigate("https://example.test/\(name)")
            return try XCTUnwrap(store.selectedTab?.id)
        }
        try XCTUnwrap(store.pages[ids[1]] as? TestPage).capturingCamera = true
        try XCTUnwrap(store.pages[ids[3]] as? TestPage).capturingMicrophone = true
        for index in store.workspace.spaces[0].tabs.indices {
            store.workspace.spaces[0].tabs[index].lastVisitedAt = .distantPast
        }
        let preview = UUID()
        XCTAssertTrue(store.auxiliarySessions.register(preview, kind: .quickView(source: ids[4])))
        store.auxiliarySessions.suspendQuickView(preview)
        store.archiveInactiveTabs()
        let batch = try Workspace.load(from: path)
        XCTAssertEqual(batch.archivedTabs?.map(\.tab.id), [ids[0], ids[2]])
        XCTAssertEqual(store.workspace.archivedTabs?.map(\.tab.id), [ids[0], ids[2]])
        XCTAssertEqual(store.selectedTab?.id, ids[5])
        XCTAssertEqual(Set(store.pages.keys), [ids[1], ids[3], ids[4], ids[5]])
        store.closeTab(ids[5])
        store.shutdown()
        let saved = try WorkspaceSnapshot.decode(Data(contentsOf: path)).workspace
        XCTAssertEqual(saved.archivedTabs?.map(\.tab.id), [ids[0], ids[2], ids[5]])
        XCTAssertEqual(saved.spaces[0].tabs.map(\.id), [ids[1], ids[3], ids[4]])
    }
}
