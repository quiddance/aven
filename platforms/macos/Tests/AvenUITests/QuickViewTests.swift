import AppKit
import AvenBridge
import AvenKit
import XCTest
import SwiftUI
@testable import AvenUI

final class QuickViewTests: XCTestCase {
    func testHoverPreviewUsesOnlyTheConfiguredModifier() {
        XCTAssertTrue(QuickViewHoverModifier.shift.matches([.shift, .capsLock]))
        XCTAssertFalse(QuickViewHoverModifier.shift.matches([.shift, .command]))
        XCTAssertTrue(QuickViewHoverModifier.option.matches(.option))
        XCTAssertFalse(QuickViewHoverModifier.option.matches(.shift))
        XCTAssertFalse(QuickViewHoverModifier.off.matches([]))
    }

    func testPreviewUsesTheWebAreaAndKeepsItsOriginInsideIt() {
        for area in [CGSize(width: 800, height: 600), CGSize(width: 420, height: 460)] {
            let layout = QuickViewLayout(area: area)
            XCTAssertEqual(layout.preview.width, area.width * 0.75)
            XCTAssertEqual(layout.preview.height, area.height * 0.95)
            XCTAssertGreaterThan(layout.identityHeight, 0)
            XCTAssertLessThanOrEqual(layout.preview.height + layout.identityHeight, area.height)
            XCTAssertEqual(layout.origin(nil), layout.center)
            XCTAssertEqual(layout.origin(CGPoint(x: -10, y: 10000)), CGPoint(x: 0, y: area.height))
            XCTAssertEqual(layout.origin(CGPoint(x: 80, y: 90)), CGPoint(x: 80, y: 90))
        }
    }

    @MainActor
    func testNativePageFollowsHostResizingAndTransfer() {
        let page = QuickViewTestPage(UUID().uuidString)
        let first = NSHostingView(rootView: PageHost(page: page, focused: false))
        first.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let window = NSWindow(contentRect: first.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = first
        defer { window.contentView = nil; window.close() }
        first.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.nativeView.bounds.size, first.bounds.size)
        XCTAssertEqual(page.rendererSizes.last, first.bounds.size)
        first.setFrameSize(NSSize(width: 500, height: 300))
        first.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.nativeView.bounds.size, first.bounds.size)
        XCTAssertEqual(page.rendererSizes.last, first.bounds.size)
        let second = NSHostingView(rootView: PageHost(page: page, focused: false))
        second.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        second.layoutSubtreeIfNeeded()
        first.rootView = PageHost(page: page, focused: false)
        first.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.nativeView.bounds.size, second.bounds.size)
        XCTAssertTrue(page.nativeView.isDescendant(of: second))
    }

    @MainActor
    func testPageHostUpdatesToAnotherLivePageWithoutReloading() {
        let first = QuickViewTestPage(UUID().uuidString)
        let second = QuickViewTestPage(UUID().uuidString)
        let host = NSHostingView(rootView: PageHost(page: first, focused: false))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        host.rootView = PageHost(page: second, focused: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(second.nativeView.isDescendant(of: host))
        XCTAssertFalse(first.nativeView.isDescendant(of: host))
        XCTAssertEqual(second.loadCount, 0)
    }

    @MainActor
    func testNativePresentationFadesAndRoundsTheScaledPage() {
        let page = QuickViewTestPage(UUID().uuidString)
        let host = NSHostingView(
            rootView: PageHost(page: page, focused: false)
                .environment(\.pageOpacity, 0.6).scaleEffect(0.96))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        let container = page.nativeView.superview!
        XCTAssertEqual(container.alphaValue, 0.6, accuracy: 0.001)
        XCTAssertEqual(container.layer!.cornerRadius, BrowserShape.cornerRadius)
        XCTAssertTrue(container.layer!.masksToBounds)
    }

    @MainActor
    func testNativeContentIsRevealedWithoutReloadingAndHostStaysTransparent() {
        let page = QuickViewTestPage(UUID().uuidString)
        let host = NSHostingView(rootView: PageHost(page: page, focused: false, contentVisible: false))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.nativeView.alphaValue, 0)
        let container = page.nativeView.superview!
        container.appearance = NSAppearance(named: .darkAqua)
        container.viewDidChangeEffectiveAppearance()
        let dark = container.layer!.backgroundColor!
        XCTAssertEqual(dark.alpha, 0)
        container.appearance = NSAppearance(named: .aqua)
        container.viewDidChangeEffectiveAppearance()
        XCTAssertEqual(container.layer!.backgroundColor?.alpha, 0)
        host.rootView = PageHost(page: page, focused: false, contentVisible: true)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.nativeView.alphaValue, 1)
        XCTAssertEqual(page.loadCount, 0)
    }

    @MainActor
    func testOpeningAndClosingQuickViewKeepsTheSourceHostMounted() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        store.navigate("https://example.test/source")
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown() }
        let source = QuickViewTestPage(UUID().uuidString)
        let host = NSHostingView(
            rootView: QuickViewHost(coordinator: coordinator, sourceID: store.selectedTab?.id) {
                PageHost(page: source, focused: false)
            })
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        host.layoutSubtreeIfNeeded()
        let container = try XCTUnwrap(source.nativeView.superview)
        coordinator.open(URL(string: "https://example.com/preview")!, asQuickView: true)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(source.nativeView.superview === container)
        let session = try XCTUnwrap(coordinator.quickView)
        coordinator.close(session.id)
        for _ in 0..<50 where coordinator.quickView != nil { try await Task.sleep(for: .milliseconds(20)) }
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(coordinator.quickView)
        XCTAssertTrue(source.nativeView.superview === container)
    }

    @MainActor
    func testCancelledUnloadKeepsQuickViewAndMaximizeAdoptsWithoutLoading() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        store.navigate("https://example.test/source")
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown() }
        coordinator.open(URL(string: "https://example.com/preview")!, asQuickView: true)
        let session = try XCTUnwrap(coordinator.quickView)
        let page = QuickViewTestPage(session.id.uuidString)
        page.url = session.record.url
        page.ignoresSiteStyles = true
        session.page = page; session.phase = .presented
        page.allowsClose = false
        coordinator.close(session.id)
        XCTAssertTrue(coordinator.quickView === session)
        XCTAssertFalse(session.closing)
        XCTAssertEqual(session.phase, .presented)
        let count = store.space.tabs.count
        coordinator.maximize(session)
        for _ in 0..<50 where coordinator.quickView != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(coordinator.quickView)
        XCTAssertTrue(store.selectedPage === page)
        XCTAssertEqual(store.space.tabs.count, count + 1)
        XCTAssertEqual(store.selectedTab?.url, page.url)
        XCTAssertTrue(page.actions.isEmpty)
        XCTAssertEqual(page.loadCount, 0)
        XCTAssertFalse(page.ignoresSiteStyles)
    }
}
