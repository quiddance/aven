import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class QuickViewLinkTests: XCTestCase {
    @MainActor
    func testOnlyTheRevealedPreviewCanAcceptItsOwnNewTabNavigation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer {
            coordinator.shutdown()
            store.shutdown()
        }
        store.navigate("https://example.test/source")
        let source = try XCTUnwrap(store.selectedTab?.id)
        let link = try XCTUnwrap(URL(string: "https://other.test/target"))
        let page = QuickViewTestPage(UUID().uuidString)
        page.url = URL(string: "https://example.test/preview")
        page.openingModifiers = NSEvent.ModifierFlags.shift.rawValue
        store.didCreatePage(
            page, profile: store.space.profileID.uuidString, opener: source.uuidString, foreground: true)
        let session = try XCTUnwrap(coordinator.quickView)
        func reuse(_ flags: NSEvent.ModifierFlags = []) -> Bool {
            store.shouldReuseQuickView(page, for: link, modifiers: flags.rawValue)
        }
        XCTAssertFalse(reuse())
        session.phase = .presented
        session.contentRevealed = true
        XCTAssertTrue(reuse())
        XCTAssertTrue(reuse(.capsLock))
        XCTAssertFalse(reuse(.command))
        XCTAssertFalse(reuse(.shift))
        XCTAssertFalse(reuse([.command, .option]))
        XCTAssertFalse(store.shouldReuseQuickView(QuickViewTestPage(page.identifier), for: link, modifiers: 0))
        XCTAssertFalse(store.shouldReuseQuickView(QuickViewTestPage(source.uuidString), for: link, modifiers: 0))
        page.accessLocked = true
        XCTAssertFalse(reuse())
        page.accessLocked = false
        session.promoting = true
        XCTAssertFalse(reuse())
        session.promoting = false
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertEqual(store.space.tabs.map(\.id), [source])
        XCTAssertEqual(page.loadCount, 0, "Chromium retains the original navigation")
        store.openURL(link, inSpace: store.space.id)
        XCTAssertFalse(reuse())
        store.selectTab(source)
        XCTAssertTrue(reuse())
        coordinator.openInSplit(session)
        XCTAssertTrue(store.selectedPage === page)
        XCTAssertFalse(reuse())
    }
}
