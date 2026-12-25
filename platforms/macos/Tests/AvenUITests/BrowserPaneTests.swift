import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class BrowserPaneTests: XCTestCase {
    @MainActor
    func testOneClipWrapsTheHeaderAndNativePage() async throws {
        for (header, radius) in [(false, 10.0), (true, 10.0), (true, 0.0)] {
            let page = QuickViewTestPage(UUID().uuidString)
            page.nativeView.wantsLayer = true
            page.nativeView.layer?.backgroundColor = NSColor.red.cgColor
            let host = NSHostingView(
                rootView:
                    BrowserPane(cornerRadius: radius) {
                        if header { Color.blue.frame(height: 34) }
                    } content: {
                        PageHost(page: page, focused: false, rounded: false)
                    }
                    .frame(width: 120, height: 80)
                    .padding(20)
                    .background(Color(.sRGB, red: 0, green: 1, blue: 0, opacity: 1)))
            host.frame = NSRect(x: 0, y: 0, width: 160, height: 120)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            XCTAssertEqual(page.nativeView.superview?.layer?.cornerRadius, 0)
            let scale = image.pixelsWide / 160
            let interior = try XCTUnwrap(image.colorAt(x: 80 * scale, y: 80 * scale)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(interior.redComponent - interior.greenComponent, 0.4)
            let background = try XCTUnwrap(image.colorAt(x: 10 * scale, y: 10 * scale)?.usingColorSpace(.sRGB))
            for (x, y) in [(21, 21), (138, 21), (21, 98), (138, 98)] {
                let color = try XCTUnwrap(image.colorAt(x: x * scale, y: y * scale)?.usingColorSpace(.sRGB))
                if radius > 0 {
                    XCTAssertEqual(color.redComponent, background.redComponent, accuracy: 0.02)
                    XCTAssertEqual(color.greenComponent, background.greenComponent, accuracy: 0.02)
                    XCTAssertEqual(color.blueComponent, background.blueComponent, accuracy: 0.02)
                } else {
                    let inside = try XCTUnwrap(image.colorAt(x: 80 * scale, y: y * scale)?.usingColorSpace(.sRGB))
                    XCTAssertEqual(color.redComponent, inside.redComponent, accuracy: 0.02)
                    XCTAssertEqual(color.greenComponent, inside.greenComponent, accuracy: 0.02)
                    XCTAssertEqual(color.blueComponent, inside.blueComponent, accuracy: 0.02)
                }
            }
        }
    }

    @MainActor
    func testCaptureRejectsStaleRegionsAndUnavailableDeveloperModeBeforeReadback() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("http://localhost/capture")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = tab.url
        store.pages[tab.id] = page
        let capture = DeveloperCapture()
        capture.selectRegion(store: store)
        XCTAssertTrue(store.selectingScreenshotRegion)
        capture.capture(page: page, bounds: CGRect(x: 0, y: 0.9, width: 1, height: 0.5), store: store)
        page.load(try XCTUnwrap(URL(string: "http://localhost/next")))
        capture.capture(page: page, bounds: CGRect(x: 0, y: 0, width: 0.5, height: 0.5), store: store)
        XCTAssertTrue(page.screenshotRegions.isEmpty)
        capture.cancel()
        store.selectingScreenshotRegion = false
        store.performCommand(.developerMode)
        capture.selectRegion(store: store)
        capture.capture(page: page, store: store)
        XCTAssertFalse(store.selectingScreenshotRegion)
        XCTAssertTrue(page.screenshotRegions.isEmpty)
    }

    @MainActor
    func testCaptureFullPageCancelsAndKeepsTheOriginalPNGWithItsPane() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("http://localhost/long")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        page.url = tab.url
        store.pages[tab.id] = page
        let capture = DeveloperCapture()
        let bitmap = try XCTUnwrap(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        capture.captureFullPage(page: page, store: store)
        XCTAssertTrue(capture.capturingFullPage(in: tab.id))
        capture.capture(page: page, store: store)
        XCTAssertTrue(page.screenshotRegions.isEmpty)
        let first = try XCTUnwrap(page.fullPageRequests.first)
        capture.cancel()
        XCTAssertTrue(first.0.isCancelled)
        capture.captureFullPage(page: page, store: store)
        first.1(png, nil)
        await Task.yield()
        XCTAssertTrue(capture.pending)
        XCTAssertNil(capture.result)
        let second = try XCTUnwrap(page.fullPageRequests.last)
        second.1(png, nil)
        await Task.yield()
        let binding = capture.resultBinding(region: false, tab: tab.id, fullPage: true)
        XCTAssertEqual(binding.wrappedValue?.fullPagePNG, png)
        XCTAssertNil(capture.resultBinding(region: false, tab: tab.id).wrappedValue)
        XCTAssertNil(capture.resultBinding(region: false, tab: UUID(), fullPage: true).wrappedValue)
        capture.captureFullPage(page: page, store: store)
        XCTAssertEqual(page.fullPageRequests.count, 3)
        page.load(try XCTUnwrap(URL(string: "http://localhost/changed")))
        page.fullPageRequests.last?.1(png, nil)
        await Task.yield()
        XCTAssertNil(capture.result)
        XCTAssertFalse(capture.pending)
    }

    @MainActor
    func testCaptureResultsStayWithTheirPaneAndRejectOldDismissals() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("http://localhost/first")
        let firstID = try XCTUnwrap(store.selectedTab?.id)
        store.navigate("http://localhost/second")
        let secondID = try XCTUnwrap(store.selectedTab?.id)
        for id in [firstID, secondID] {
            let page = QuickViewTestPage(id.uuidString)
            page.url = store.tab(id)?.url
            page.screenshotImage = NSImage(size: NSSize(width: 8, height: 8))
            store.pages[id] = page
        }
        let capture = DeveloperCapture()
        let first = try XCTUnwrap(store.pageForDisplay(firstID))
        let second = try XCTUnwrap(store.pageForDisplay(secondID))
        store.selectTab(firstID)
        capture.capture(page: first, store: store)
        await Task.yield()
        let oldBinding = capture.resultBinding(region: false, tab: firstID)
        XCTAssertNotNil(oldBinding.wrappedValue)
        XCTAssertNil(capture.resultBinding(region: false, tab: secondID).wrappedValue)
        store.selectTab(secondID)
        capture.capture(page: second, store: store)
        XCTAssertTrue(capture.matches(store: store), "Selecting the capture's pane must not cancel its new request")
        await Task.yield()
        XCTAssertNotNil(capture.resultBinding(region: false, tab: secondID).wrappedValue)
        oldBinding.wrappedValue = nil
        XCTAssertNotNil(capture.resultBinding(region: false, tab: secondID).wrappedValue)
        second.load(try XCTUnwrap(URL(string: "http://localhost/navigated")))
        XCTAssertFalse(capture.matches(store: store))
    }
}
