import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class QuickViewSplitTests: XCTestCase {
    @MainActor
    func testOpenInSplitTransfersTheLivePageAndReleasesThePreview() throws {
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
        let page = QuickViewTestPage(UUID().uuidString)
        page.url = URL(string: "https://example.test/preview")
        page.openingModifiers = NSEvent.ModifierFlags.shift.rawValue
        page.requiresCloseConfirmation = true
        page.allowsClose = false
        store.didCreatePage(
            page, profile: store.space.profileID.uuidString, opener: source.uuidString, foreground: true)
        let session = try XCTUnwrap(coordinator.quickView)
        XCTAssertFalse(coordinator.canOpenInSplit(session))
        session.phase = .presented
        session.contentRevealed = true
        var focused = false
        page.onFocus = { focused = true }
        var raisedMain = false
        coordinator.showMain = { raisedMain = true }
        XCTAssertTrue(coordinator.canOpenInSplit(session))
        let host = NSHostingView(rootView: QuickViewHost(coordinator: coordinator, sourceID: source) { Color.clear })
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.nativeView.isDescendant(of: host))
        let rendererHost = try XCTUnwrap(page.nativeView.superview)
        for covered in [true, false] {
            host.rootView = QuickViewHost(coordinator: coordinator, sourceID: source, covered: covered) { Color.clear }
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(page.nativeView.superview === rendererHost)
            XCTAssertTrue(page.nativeView.isDescendant(of: host))
        }
        coordinator.openInSplit(session)
        coordinator.openInSplit(session)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(page.nativeView.isDescendant(of: host))

        XCTAssertNil(coordinator.quickView(for: source))
        XCTAssertNil(session.page)
        XCTAssertEqual(store.space.tabs.map(\.id), [source, session.id])
        XCTAssertEqual(store.visibleTabIDs, [source, session.id])
        XCTAssertEqual(store.space.splitLayout, .sideBySide)
        XCTAssertEqual(store.selectedTab?.id, session.id)
        XCTAssertTrue(store.selectedPage === page)
        XCTAssertTrue(focused)
        XCTAssertFalse(raisedMain)
        XCTAssertTrue(page.visible)
        XCTAssertFalse(page.ignoresSiteStyles)
        XCTAssertEqual(page.loadCount, 0)
        XCTAssertTrue(page.actions.isEmpty)
    }

    @MainActor
    func testInactiveLockedOrFullSourceKeepsThePreview() throws {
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
        coordinator.open(URL(string: "https://example.test/preview")!, asQuickView: true)
        let session = try XCTUnwrap(coordinator.quickView)
        XCTAssertFalse(coordinator.canMaximize(session))
        let page = QuickViewTestPage(session.id.uuidString)
        page.url = session.record.url
        session.page = page
        session.phase = .presented
        session.contentRevealed = true
        page.accessLocked = true
        XCTAssertFalse(coordinator.canMaximize(session))
        coordinator.maximize(session)
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertFalse(coordinator.canOpenInSplit(session))
        coordinator.openInSplit(session)
        page.accessLocked = false
        XCTAssertTrue(coordinator.canMaximize(session))
        XCTAssertTrue(coordinator.canOpenInSplit(session))

        for index in 1...3 {
            store.openURL(URL(string: "https://example.test/\(index)")!, inSpace: store.space.id)
        }
        XCTAssertFalse(coordinator.canOpenInSplit(session))
        coordinator.openInSplit(session)
        let tabs = store.space.tabs.map(\.id)
        XCTAssertEqual(tabs.count, 4)
        let pair = Array(tabs.prefix(2))
        store.applySplit(pair, layout: .sideBySide, focus: source)
        XCTAssertTrue(coordinator.canOpenInSplit(session))
        store.configureTabWindow([source], spaceID: store.space.id)
        XCTAssertFalse(coordinator.canOpenInSplit(session))
        coordinator.openInSplit(session)
        XCTAssertTrue(session.page === page)
        store.configureTabWindow(tabs, spaceID: store.space.id)
        store.applySplit(tabs, layout: .grid, focus: source)
        XCTAssertTrue(coordinator.canMaximize(session))
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertFalse(coordinator.canOpenInSplit(session))
        coordinator.openInSplit(session)
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertTrue(session.page === page)
        XCTAssertEqual(store.visibleTabIDs, tabs)
        XCTAssertEqual(store.space.tabs.map(\.id), tabs)
        XCTAssertEqual(page.loadCount, 0)
    }
}
