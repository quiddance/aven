import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class QuickViewTabButtonTests: XCTestCase {
    @MainActor
    func testPreviewAndIndicatorStayWithSourceAcrossSelectionAndClosing() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown() }
        store.navigate("https://example.test/source")
        let source = try XCTUnwrap(store.selectedTab?.id)

        func width(_ id: UUID) -> CGFloat {
            let host = NSHostingView(rootView: QuickViewTabButton(coordinator: coordinator, tabID: id))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.width
        }

        XCTAssertEqual(width(source), 0)
        coordinator.open(URL(string: "https://example.test/preview")!, asQuickView: true)
        let session = try XCTUnwrap(coordinator.quickView)
        let page = QuickViewTestPage(session.id.uuidString)
        session.page = page
        session.phase = .presented
        session.contentRevealed = true
        XCTAssertEqual(session.sourceID, source)
        XCTAssertGreaterThan(width(source), 0)

        store.openURL(URL(string: "https://example.test/other")!, inSpace: store.space.id)
        let other = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertNotEqual(source, other)
        coordinator.updateQuickViewVisibility()
        XCTAssertNil(coordinator.quickView)
        XCTAssertFalse(page.visible)
        XCTAssertFalse(coordinator.perform(.reload))
        XCTAssertTrue(coordinator.quickView(for: source) === session)
        XCTAssertGreaterThan(width(source), 0, "The background source keeps its indicator without hover")
        XCTAssertEqual(width(other), 0)

        coordinator.focusQuickView(session)
        XCTAssertEqual(store.selectedTab?.id, source)
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertTrue(page.visible)
        XCTAssertEqual(page.loadCount, 0)
        XCTAssertEqual(session.phase, .presented)

        store.closeTab(source)
        XCTAssertNil(coordinator.quickView(for: source))
        XCTAssertNil(coordinator.sessions[session.id])
        XCTAssertEqual(width(source), 0)
    }

    @MainActor
    func testClosingSourcePreservesPreviewWhenItsFormVetoesUnload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown() }
        store.navigate("https://example.test/source")
        let source = try XCTUnwrap(store.selectedTab?.id)
        coordinator.open(URL(string: "https://example.test/preview")!, asQuickView: true)
        let session = try XCTUnwrap(coordinator.quickView)
        let page = QuickViewTestPage(session.id.uuidString)
        session.page = page
        page.allowsClose = false
        let sourcePage = QuickViewTestPage(source.uuidString)
        store.pages[source] = sourcePage
        store.closeTab(source)
        XCTAssertNotNil(store.tab(source))
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertTrue(session.page === page)
        page.allowsClose = true
        sourcePage.allowsClose = false
        store.closeTab(source)
        XCTAssertNotNil(store.tab(source))
        XCTAssertTrue(coordinator.quickView === session, "Source veto must not retire an approved preview")
        sourcePage.allowsClose = true
        store.closeTab(source)
        XCTAssertNil(store.tab(source))
        XCTAssertNil(coordinator.sessions[session.id])
    }
    @MainActor
    func testEachSourceKeepsItsOwnPreviewAndLateRendererCreationDoesNotRetarget() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown() }
        store.navigate("https://example.test/first")
        let first = try XCTUnwrap(store.selectedTab?.id)
        XCTAssertTrue(store.placeTab(first, in: .essentials))
        store.openURL(URL(string: "https://example.test/second")!, inSpace: store.space.id)
        let second = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(UUID().uuidString)
        page.url = URL(string: "https://example.test/late-preview")
        store.didCreatePage(
            page, profile: store.space.profileID.uuidString, opener: first.uuidString, foreground: false)
        let original = try XCTUnwrap(coordinator.quickView(for: first))
        XCTAssertTrue(original.page === page)
        XCTAssertNil(coordinator.quickView)
        XCTAssertFalse(page.visible)
        XCTAssertEqual(store.selectedTab?.id, second)

        coordinator.open(URL(string: "https://example.test/second-preview")!, asQuickView: true)
        let next = try XCTUnwrap(coordinator.quickView)
        XCTAssertEqual(next.sourceID, second)
        XCTAssertNotEqual(original.id, next.id)
        XCTAssertTrue(coordinator.quickView(for: first) === original)
        store.selectTab(first)
        coordinator.updateQuickViewVisibility()
        XCTAssertTrue(coordinator.quickView === original)
        XCTAssertTrue(page.visible)
        XCTAssertTrue(coordinator.quickView(for: second) === next)
        store.closeTab(second)
        XCTAssertNil(coordinator.quickView(for: second))
        XCTAssertTrue(coordinator.quickView === original)
        XCTAssertEqual(page.loadCount, 0)
    }

}
