import AppKit
import AvenBridge
import AvenKit
import XCTest
import SwiftUI
@testable import AvenUI

@MainActor
final class QuickViewTestPage: NSObject, AVPage {
    func insertMediaText(_ text: String) -> Bool { false }
    var accessLocked = false
    var permissionRequest: AVPermissionRequest? { nil }
    var extensionActions: [[String: Any]] = []
    func performExtensionAction(
        _ identifier: String, completion: @escaping @Sendable (AVExtensionPopup?, String?) -> Void
    ) {
        completion(nil, "No extension fixture")
    }
    let identifier: String
    let nativeView: NSView
    var openingURL: URL?
    var openingModifiers: UInt = 0
    var openingScreenPoint: NSValue?
    var openedFromContextMenu = false
    var openedFromPictureInPicture = false
    var title = "Example"
    var favicon: NSImage?
    var url: URL?
    var siteScriptOrigin: String?
    var committedURL: URL? { url }
    var loading = false
    var blockedAds: UInt = 0
    var blockedTrackers: UInt = 0
    var requiresCloseConfirmation = false
    var loadingProgress = 1.0
    var connectionSecurity: AVConnectionSecurity = .unknown
    var hasCertificate = false
    var audioMuted = false
    var audible = false
    var mediaKind: AVMediaKind = .none
    var mediaPlaying = false
    var canTogglePlayback = false
    var canGoToPreviousTrack = false
    var canGoToNextTrack = false
    var pictureInPicture = false
    var capturingCamera = false
    var capturingMicrophone = false
    var meeting = false
    var canFloatMeeting = false
    var zoomFactor = 1.0
    var findMatchCount = 0
    var findActiveMatch = 0
    var actions = [AVPageAction]()
    var findRequests = [(String, Bool, Bool)]()
    var stoppedFind = 0
    var visible = false
    var canGoBack = false
    var canGoForward = false
    var navigationHistory: [String: Any]? { nil }
    var failure: String?
    var loadCount = 0
    var rendererSizes = [NSSize]()
    var onFocus: (() -> Void)?
    var allowsClose = true
    var screenshotImage: NSImage?
    var screenshotRegions = [NSRect]()
    var fullPageRequests = [(Progress, @Sendable (Data?, String?) -> Void)]()
    func captureFullPage(progress: Progress, completion: @escaping @Sendable (Data?, String?) -> Void) {
        fullPageRequests.append((progress, completion))
    }
    init(_ identifier: String, nativeView: NSView? = nil) {
        self.identifier = identifier
        self.nativeView = nativeView ?? NSView()
    }
    func load(_ url: URL) { loadCount += 1; self.url = url }
    func loadWebLink(_ url: URL) { load(url) }
    func loadLinkPreview(_ url: URL) { load(url) }
    var ignoresSiteStyles = false
    func promoteLinkPreview() { audioMuted = false }
    func restoreNavigation(_ urls: [String], selectedIndex: Int) -> Bool { false }
    func extractReaderArticle(_ completion: @escaping ([String: Any]?) -> Void) { completion(nil) }
    var screenshotViewport = NSRect.zero
    func captureScreenshot(in region: NSRect, completion: @escaping @Sendable (NSImage?) -> Void) {
        screenshotRegions.append(region)
        completion(CGRect(x: 0, y: 0, width: 1, height: 1).contains(region) ? screenshotImage : nil)
    }
    func screenshotElement(at point: NSPoint, completion: @escaping @Sendable (NSValue?) -> Void) {
        completion(nil)
    }
    func goBack() {}
    func goForward() {}
    func reload() {}
    func stop() {}
    func perform(_ action: AVPageAction) { actions.append(action) }
    func findText(_ text: String, forward: Bool, next: Bool) { findRequests.append((text, forward, next)) }
    func stopFinding() { stoppedFind += 1; findMatchCount = 0; findActiveMatch = 0 }
    func setVisible(_ visible: Bool) {
        self.visible = visible
        nativeView.isHidden = !visible
    }
    func resize(to size: NSSize) {
        nativeView.setFrameSize(size)
        rendererSizes.append(size)
    }
    func focus() { onFocus?() }
    func requestClose(_ completion: @escaping @Sendable (Bool) -> Void) { completion(allowsClose) }
}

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
            rootView: QuickViewHost(coordinator: coordinator, sourceID: store.selectedTab?.id) { PageHost(page: source, focused: false) })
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
