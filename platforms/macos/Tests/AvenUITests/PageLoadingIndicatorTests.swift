import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class PageLoadingIndicatorTests: XCTestCase {
    @MainActor
    func testBadgeKeepsItsContrastOverLightDarkAndBusyPages() async throws {
        for dark in [false, true] {
            var reference: NSColor?
            for backdrop in 0..<4 {
                let host = NSHostingView(
                    rootView:
                        Canvas { context, size in
                            for y in stride(from: 0, to: Int(size.height), by: 12) {
                                for x in stride(from: 0, to: Int(size.width), by: 12) {
                                    let colors: [Color] = [
                                        .white, .black, .orange, (x + y) % 24 == 0 ? .cyan : .purple,
                                    ]
                                    context.fill(
                                        Path(CGRect(x: x, y: y, width: 12, height: 12)), with: .color(colors[backdrop]))
                                }
                            }
                        }
                        .overlay(alignment: .topTrailing) { PageLoadingIndicator(progress: 0.65) }
                        .environment(\.colorScheme, dark ? .dark : .light))
                let window = mount(host, dark: dark)
                defer { window.contentView = nil; window.close() }
                let bitmap = try await capture(host, name: "contrast-\(dark)-\(backdrop)")
                let backing = try pixel(bitmap, x: 286, y: 34)
                let ink = try pixel(bitmap, x: 286, y: 25)
                let ratio =
                    (max(luminance(ink), luminance(backing)) + 0.05) / (min(luminance(ink), luminance(backing)) + 0.05)
                XCTAssertGreaterThan(ratio, 4.5)
                if let reference {
                    XCTAssertEqual(backing.redComponent, reference.redComponent, accuracy: 0.01)
                    XCTAssertEqual(backing.greenComponent, reference.greenComponent, accuracy: 0.01)
                    XCTAssertEqual(backing.blueComponent, reference.blueComponent, accuracy: 0.01)
                }
                reference = backing
            }
        }
    }

    @MainActor
    func testProgressAndIndeterminateStatesRenderWithoutBlockingPageInput() async throws {
        let page = QuickViewTestPage(UUID().uuidString)
        page.nativeView.wantsLayer = true
        page.nativeView.layer?.backgroundColor = NSColor.magenta.cgColor
        let button = NSButton(title: "Page action", target: nil, action: nil)
        button.frame = CGRect(x: 268, y: 128, width: 36, height: 36)
        page.nativeView.addSubview(button)
        for progress in [0.2, 0.85, 0, 1, -1, Double.nan, Double.infinity] {
            let host = NSHostingView(
                rootView:
                    PageHost(page: page, focused: false, rounded: false)
                    .overlay(alignment: .topTrailing) { PageLoadingIndicator(progress: progress) })
            let window = mount(host)
            defer { window.contentView = nil; window.close() }
            let bitmap = try await capture(host, name: "progress-\(progress)")
            let point = host.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), from: page.nativeView)
            XCTAssertTrue(
                host.hitTest(host.convert(point, to: host.superview)) === button,
                "The website control beneath the badge must remain reachable")
            if progress == 0.2 || progress == 0.85 {
                let backing = try pixel(bitmap, x: 286, y: 34)
                let left = try pixel(bitmap, x: 277, y: 34)
                XCTAssertEqual(abs(luminance(backing) - luminance(left)) > 0.4, progress == 0.85)
            }
        }
    }

    @MainActor
    func testPageAndQuickViewRemoveTheBadgeOnCompletionOrFailure() async throws {
        for quickView in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            store.navigate("https://example.test/loading")
            let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
            defer { coordinator.shutdown() }
            let id = try XCTUnwrap(store.selectedTab?.id)
            let page = QuickViewTestPage(id.uuidString)
            page.url = store.selectedTab?.url
            page.nativeView.wantsLayer = true
            page.nativeView.layer?.backgroundColor = NSColor.magenta.cgColor
            store.pages[id] = page
            if quickView {
                coordinator.open(page.url, asQuickView: true, sourceID: id)
                let session = try XCTUnwrap(coordinator.quickView)
                session.page = page; session.error = nil; session.phase = .presented; session.contentRevealed = true
            }
            let drag = TabDragSession()
            let host = NSHostingView(
                rootView: Group {
                    if quickView {
                        QuickViewHost(coordinator: coordinator, sourceID: id) { Color(nsColor: .magenta) }
                    } else {
                        SplitBoard(store: store, acceptsDrop: false).environmentObject(drag)
                    }
                }.transaction { $0.disablesAnimations = true })
            let window = mount(host)
            defer { window.contentView = nil; window.close() }
            for state in 0..<4 {
                page.loading = state != 1; page.loadingProgress = 0.65
                page.failure = state == 2 ? "Fixture failure" : state == 3 ? "net::ERR_NAME_NOT_RESOLVED" : nil
                store.objectWillChange.send(); coordinator.quickView?.objectWillChange.send()
                let bitmap = try await capture(host, name: "surface-\(quickView)-\(state)")
                XCTAssertTrue(page.nativeView.isDescendant(of: host))
                let frame = host.convert(page.nativeView.bounds, from: page.nativeView)
                let color = try pixel(bitmap, x: frame.maxX - 34, y: frame.minY + 34)
                XCTAssertEqual(color.greenComponent > 0.5, state == 0)
                let notice = try pixel(bitmap, x: frame.midX, y: frame.minY + 20)
                XCTAssertEqual(
                    notice.greenComponent > 0.5, state == 2,
                    "Only failures without a Chromium error page should overlay the page")
            }
        }
    }

    @MainActor
    private func mount(_ host: NSView, dark: Bool = false) -> NSWindow {
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.orderBack(nil)
        return window
    }

    @MainActor
    private func capture(_ host: NSView, name: String) async throws -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(140))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let folder = ProcessInfo.processInfo.environment["AVEN_LOADING_RENDERS"] {
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent(name + ".png"))
        }
        return bitmap
    }

    private func pixel(_ image: NSBitmapImageRep, x: CGFloat, y: CGFloat) throws -> NSColor {
        let scale = CGFloat(image.pixelsWide) / 320
        return try XCTUnwrap(image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
    }

    private func luminance(_ color: NSColor) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722
            * linear(color.blueComponent)
    }
}
