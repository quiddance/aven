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
