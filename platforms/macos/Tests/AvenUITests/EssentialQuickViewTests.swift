import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class EssentialQuickViewTests: XCTestCase {
    @MainActor
    func testFloatingMeetingLinkSelectsANewTabInTheCallSpaceWithoutQuickView() throws {
        for placement in [TabPlacement.essentials, .pins, .tabs] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
            defer { coordinator.shutdown(); store.shutdown() }
            store.navigate("https://example.test/call")
            let opener = try XCTUnwrap(store.selectedTab?.id)
            if placement != .tabs { XCTAssertTrue(store.placeTab(opener, in: placement)) }
            let original = try XCTUnwrap(store.tab(opener))
            let callSpace = store.space
            store.addProfile(name: "Elsewhere")
            XCTAssertNotEqual(store.space.profileID, callSpace.profileID)
            XCTAssertNotEqual(store.space.id, callSpace.id)
            store.navigate("https://example.test/other")
            store.librarySection = .downloads
            store.commandBarPresented = true
            let focus = store.focusBrowserRequest
            let page = QuickViewTestPage(UUID().uuidString)
            page.url = URL(string: "https://example.test/chat-link")
            page.openingURL = page.url
            page.openedFromPictureInPicture = true

            store.didCreatePage(
                page, profile: callSpace.profileID.uuidString, opener: opener.uuidString, foreground: false)

            XCTAssertEqual(store.space.id, callSpace.id)
            XCTAssertEqual(store.selectedTab?.id.uuidString, page.identifier)
            XCTAssertFalse(try XCTUnwrap(store.selectedTab).pinned)
            XCTAssertTrue(store.selectedPage === page)
            XCTAssertEqual(store.focusBrowserRequest, focus + 1)
            XCTAssertNil(store.librarySection)
            XCTAssertFalse(store.commandBarPresented)
            XCTAssertNil(coordinator.quickView)
            XCTAssertNil(store.toast)
            let connection = try XCTUnwrap(store.selectedTab?.connectionID)
            var expectedOpener = original
            if placement == .tabs {
                expectedOpener.connectionID = connection
            } else {
                XCTAssertEqual(connection, opener)
            }
            XCTAssertEqual(store.tab(opener), expectedOpener)
            XCTAssertEqual(page.loadCount, 0)
            XCTAssertTrue(store.canGoBack)
        }
    }

    @MainActor
    func testRendererCreatedPagesFromEssentialsAreAdoptedAsQuickViewWithoutNewTabs() throws {
        let modifiers: [NSEvent.ModifierFlags] = [[], .command, [.command, .shift]]
        for flags in modifiers {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
            defer { coordinator.shutdown(); store.shutdown() }
            store.navigate("https://example.test/home")
            let opener = try XCTUnwrap(store.selectedTab?.id)
            XCTAssertTrue(store.placeTab(opener, in: .essentials))
            store.updatePreferences { $0.quickViewPinnedLinks = false }
            let original = try XCTUnwrap(store.tab(opener))
            let page = QuickViewTestPage(UUID().uuidString)
            page.url = URL(string: "https://example.test/linked")
            page.openingURL = page.url
            page.openingModifiers = flags.rawValue

            store.didCreatePage(
                page, profile: store.space.profileID.uuidString, opener: opener.uuidString, foreground: flags.isEmpty)

            let preview = try XCTUnwrap(coordinator.quickView)
            XCTAssertTrue(preview.page === page)
            XCTAssertEqual(preview.record.profileID, store.space.profileID)
            XCTAssertEqual(preview.networkSpaceID, store.space.id)
            XCTAssertEqual(store.space.tabs.map(\.id), [opener])
            XCTAssertEqual(store.tab(opener), original)
            XCTAssertEqual(store.selectedTab?.id, opener)
            XCTAssertNil(store.toast)
            XCTAssertEqual(page.loadCount, 0, "Adopt the renderer's page without another request")
        }
    }

    @MainActor
    func testExplicitNewTabMenuAndOrdinaryBackgroundClicksKeepTheirDestination() throws {
        for essential in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
            defer { coordinator.shutdown(); store.shutdown() }
            store.navigate("https://example.test/home")
            let opener = try XCTUnwrap(store.selectedTab?.id)
            if essential { XCTAssertTrue(store.placeTab(opener, in: .essentials)) }
            let page = QuickViewTestPage(UUID().uuidString)
            page.url = URL(string: "https://example.test/linked")
            page.openingModifiers = NSEvent.ModifierFlags.command.rawValue
            page.openedFromContextMenu = essential

            store.didCreatePage(
                page, profile: store.space.profileID.uuidString, opener: opener.uuidString, foreground: false)

            XCTAssertNil(coordinator.quickView)
            XCTAssertEqual(store.space.tabs.count, 2)
            XCTAssertEqual(store.selectedTab?.id, opener)
            XCTAssertEqual(store.toast?.tabID?.uuidString, page.identifier)
        }
    }
}
