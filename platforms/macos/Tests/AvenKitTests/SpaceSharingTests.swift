import AppKit
import AvenCore
import XCTest

@testable import AvenKit

final class SpaceSharingTests: XCTestCase {
    @MainActor
    func testSharesOnlyThisSpacesWebLinksAndRefusesProtectedOrPrivateSpaces() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.addFolder(name: "Collapsed")
        let folder = try XCTUnwrap(store.space.folders.first?.id)
        store.navigate("https://user:secret@example.test/landing")
        let pin = try XCTUnwrap(store.selectedTab?.id)
        store.renameTab(pin, name: "Pinned landing")
        store.placeTab(pin, in: .folder(folder))
        store.toggleFolder(folder)
        store.navigate("https://example.test/another")
        store.navigate("file:///tmp/local-private-file")
        let original = store.space.id
        store.addSpace(name: "Other", profileID: store.space.profileID)
        store.navigate("https://other-space.test/")
        let text = try XCTUnwrap(store.spaceSharingText(original))
        XCTAssertTrue(text.contains("Pinned landing\nhttps://example.test/landing"))
        XCTAssertTrue(text.contains("https://example.test/another"))
        for excluded in ["user:secret", "local-private-file", "other-space.test"] {
            XCTAssertFalse(text.contains(excluded))
        }
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertNil(store.spaceSharingText(original))
        XCTAssertNil(store.spaceSharingText(UUID()))
        let privateStore = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("private.json"),
            privateProfile: AvenProfile(name: "Private"))
        defer { privateStore.shutdown() }
        privateStore.navigate("https://example.test/private")
        XCTAssertNil(privateStore.spaceSharingText(privateStore.space.id))
    }
}

extension SpaceSharingTests {
    @MainActor
    func testCollectionInvalidationAndIsolatedClipboard() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard.withUniqueName()
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), pasteboard: board)
        defer {
            store.shutdown()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: directory)
        }
        store.navigate("https://example.test/guide")
        let original = store.workspace
        let review = try XCTUnwrap(store.linkCollection(in: store.space.id, scope: .space))
        XCTAssertTrue(store.canPublish(review))
        XCTAssertNil(board.string(forType: .string))
        store.copySpaceLinks(store.space.id)
        XCTAssertEqual(board.string(forType: .string), store.spaceSharingText(store.space.id))
        let secondary = store.makeRegularWindowStore()
        defer { secondary.shutdown() }
        XCTAssertTrue(secondary.pasteboard === board)
        XCTAssertTrue(secondary.canPublish(review))
        XCTAssertEqual(store.workspace, original)
        store.workspace.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "https://changed.test/"))
        XCTAssertFalse(store.canPublish(review))
        store.workspace = original
        store.workspace.spaces[0].protection = SpaceProtectionSettings(method: .password)
        XCTAssertFalse(store.canPublish(review))
        XCTAssertFalse(store.importCollection(review.document, into: store.space.id))
    }

    @MainActor
    func testCollectionRequiresDurableStorage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = root.appendingPathComponent("workspace.json")
        let store = AvenStore(engine: nil, stateURL: url, monitorDownloadFiles: false)
        defer {
            store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
        store.navigate("https://example.test/guide")
        let original = store.workspace
        let doc = try XCTUnwrap(store.linkCollection(in: store.space.id, scope: .space)).document
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data().write(to: url.appendingPathComponent("keep"))
        XCTAssertFalse(store.importCollection(doc, into: store.space.id))
        XCTAssertEqual(store.workspace, original)
    }
}
