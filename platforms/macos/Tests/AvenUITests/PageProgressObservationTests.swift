import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class PageProgressObservationTests: XCTestCase {
    @MainActor
    func testMountedIndicatorTracksProgressWithoutReplacingRoot() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/page")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        page.url = store.selectedTab?.url
        page.loading = true
        page.loadingProgress = 0.1
        store.pages[id] = page
        store.pageDidChange(page.identifier)
        let load = try XCTUnwrap(store.pageLoad(for: id))
        let tab = try XCTUnwrap(store.selectedTab)
        var reloadStates: [Bool] = []
        var backStates: [Bool] = []
        let host = NSHostingView(
            rootView: VStack {
                PageStatusControls(loading: true, load: load) { EmptyView() }
                LabelProbe(store: store, tab: tab)
                AddressBar(store: store)
                PageNavigationControls(store: store) { state in
                    Text(state.loading ? "Stop" : "Reload")
                        .onChange(of: state.canGoBack, initial: true) { _, back in backStates.append(back) }
                        .onChange(of: state.loading, initial: true) { _, loading in reloadStates.append(loading) }
                }
            }.transaction { $0.disablesAnimations = true })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 220), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        @MainActor func pixels() async throws -> Data {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            return try XCTUnwrap(image.representation(using: .png, properties: [:]))
        }
        let start = try await pixels()
        page.loadingProgress = 0.8
        store.pageDidChange(page.identifier)
        let advanced = try await pixels()
        XCTAssertNotEqual(start, advanced)
        page.title = "Updated title"
        store.pageDidChange(page.identifier)
        let titled = try await pixels()
        XCTAssertNotEqual(advanced, titled)
        page.favicon = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)
        store.pageDidChange(page.identifier)
        let icon = try await pixels()
        XCTAssertNotEqual(titled, icon)
        page.url = URL(string: "https://redirect.test/new")
        page.canGoBack = true
        store.pageDidChange(page.identifier)
        let redirected = try await pixels()
        XCTAssertNotEqual(icon, redirected)
        XCTAssertEqual(backStates, [false, true])
        page.connectionSecurity = .dangerous
        store.pageDidChange(page.identifier)
        let warning = try await pixels()
        XCTAssertNotEqual(redirected, warning)
        page.loading = false
        store.pageDidChange(page.identifier)
        let finished = try await pixels()
        XCTAssertNotEqual(warning, finished)
        page.loading = true
        store.pageDidChange(page.identifier)
        let restarted = try await pixels()
        XCTAssertNotEqual(finished, restarted)
        XCTAssertEqual(reloadStates, [true, false, true])
        XCTAssertFalse(window.isVisible)
    }

    private struct LabelProbe: View {
        let store: AvenStore
        let tab: AvenTab

        var body: some View {
            HStack {
                TabFavicon(tab: tab, store: store)
                Text(store.tabForDisplay(tab).displayTitle)
            }
        }
    }
}
