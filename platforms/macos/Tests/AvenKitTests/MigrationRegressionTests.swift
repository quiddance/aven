import Foundation
import XCTest

@testable import AvenKit

final class MigrationRegressionTests: XCTestCase {
    @MainActor
    func testSpaceDeletionRejectsAPageThatAppearedDuringApproval() throws {
        try withState { state in
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.addSpace(name: "Delete", profileID: store.space.profileID)
            let space = store.space.id
            store.navigate("https://example.test/first")
            let firstID = try XCTUnwrap(store.selectedTab?.id)
            let first = try XCTUnwrap(store.pages[firstID] as? TestPage)
            store.navigate("https://example.test/second")
            let secondID = try XCTUnwrap(store.selectedTab?.id)
            let second = try XCTUnwrap(store.pages.removeValue(forKey: secondID))
            var reply: (@Sendable (Bool) -> Void)?
            first.closeRequest = { reply = $0 }
            store.deleteSpace(space)
            let approve = try XCTUnwrap(reply)
            store.pages[secondID] = second
            approve(true)
            XCTAssertTrue(store.workspace.spaces.contains { $0.id == space })
            XCTAssertTrue(engine.closed.isEmpty)
        }
    }

    @MainActor
    func testShutdownReleasesABatchWaitingForApproval() throws {
        try withState { state in
            let engine = TestEngine()
            var store: AvenStore? = AvenStore(engine: engine, stateURL: state)
            store?.navigate("https://example.test/")
            let page = try XCTUnwrap(engine.page)
            var reply: (@Sendable (Bool) -> Void)?
            page.closeRequest = { reply = $0 }
            var result: Bool?
            store?.confirmQuit { result = $0 }
            let approve = try XCTUnwrap(reply)
            weak var released = store
            store?.shutdown()
            store = nil
            XCTAssertNil(released)
            approve(true)
            XCTAssertNil(result)
        }
    }

    @MainActor
    func testSecondaryWindowHonorsPrimaryWorkspaceWriteLock() throws {
        try withState { state in
            let damaged = Data("unreadable workspace".utf8)
            try damaged.write(to: state)
            let primary = AvenStore(engine: nil, stateURL: state)
            let secondary = primary.makeRegularWindowStore()
            let bookmarks = try BookmarkImport { collect in
                try collect("https://example.test/", "Example", [])
            }
            XCTAssertThrowsError(try secondary.importBookmarks(bookmarks, into: secondary.space.id))
            XCTAssertThrowsError(try secondary.scheduleWorkspaceRestore(primary.workspace))
            XCTAssertEqual(try Data(contentsOf: state), damaged)
            XCTAssertFalse(secondary.workspaceRestoreScheduled)
        }
    }

    @MainActor
    func testSiteSettingsUsesTheSourceTabsWebsiteProfile() throws {
        try withState { state in
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            let profile = AvenProfile(name: "Work")
            store.workspace.profiles.append(profile)
            XCTAssertTrue(store.setWebsiteProfile(profile.id, for: "example.test"))
            store.navigate("https://example.test/site")
            let source = try XCTUnwrap(store.selectedTab?.id)
            let space = store.space.id
            store.openSiteSettings(forTab: source)
            XCTAssertEqual(store.space.id, space)
            XCTAssertEqual(store.selectedTab?.profileID, profile.id)
            XCTAssertEqual(engine.createdProfiles.last, profile.id.uuidString)
            XCTAssertEqual(
                store.selectedTab.flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false) }?
                    .queryItems?.first?.value,
                "https://example.test/site")
        }
    }

    @MainActor
    func testClearTabsAvailabilityProtectsSilentMeetingAndPictureInPicture() throws {
        try withState { state in
            let engine = TestEngine()
            let store = AvenStore(engine: engine, stateURL: state)
            store.navigate("https://example.test/")
            let page = try XCTUnwrap(engine.page)
            page.meeting = true
            XCTAssertFalse(store.canClearTabs(inSpace: store.space.id))
            page.meeting = false
            page.pictureInPicture = true
            XCTAssertFalse(store.canClearTabs(inSpace: store.space.id))
            store.clearTabs(inSpace: store.space.id)
            XCTAssertNotNil(store.selectedTab)
            page.pictureInPicture = false
            XCTAssertTrue(store.canClearTabs(inSpace: store.space.id))
        }
    }

    private func withState(_ run: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try run(folder.appendingPathComponent("workspace.json"))
    }
}
