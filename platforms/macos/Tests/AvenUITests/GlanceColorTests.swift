import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
private final class PageColorFixture: NSView {
    let colors: [NSColor] = [.red, .green, .blue, .cyan, .white, .black]
    override var isOpaque: Bool { true }
    // Chromium WebContentsViewCocoa opts into vibrancy when its host supplies it.
    override var allowsVibrancy: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for (index, color) in colors.enumerated() {
            color.setFill()
            NSRect(x: CGFloat(index) * bounds.width / 6, y: 0, width: bounds.width / 6, height: bounds.height).fill()
        }
    }
}

final class GlanceColorTests: XCTestCase {
    @MainActor
    func testGlancePreservesNativePageColorsComparedWithRegularTabs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        try store.completeOnboarding()
        store.navigate("https://example.test/colors")
        let id = try XCTUnwrap(store.selectedTab?.id)
        for dark in [false, true] {
            var samples = [[NSColor]]()
            for glance in [false, true] {
                let native = PageColorFixture()
                let page = QuickViewTestPage(UUID().uuidString, nativeView: native)
                page.url = URL(string: "https://example.test/colors")!
                let window: NSWindow
                var controller: GlanceWindowController?
                if glance {
                    let session = GlanceSession(
                        record: GlanceRecord(url: page.url!, title: "Colors", profileID: store.space.profileID),
                        quickView: false, lifecycle: store.auxiliarySessions)
                    session.page = page
                    controller = GlanceWindowController(session: session, coordinator: coordinator)
                    window = try XCTUnwrap(controller?.window)
                } else {
                    store.pages[id] = page
                    window = NSWindow(
                        contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720), styleMask: .borderless,
                        backing: .buffered, defer: false)
                    window.isOpaque = false
                    window.backgroundColor = .clear
                    window.contentView = NSHostingView(rootView: AvenView(store: store, glances: coordinator))
                }
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                defer { window.contentView = nil; window.close(); _ = controller }
                let host = try XCTUnwrap(window.contentView)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(150))
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(native.bounds.width, 100)
                XCTAssertFalse(native.isHiddenOrHasHiddenAncestor)
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
                var colors = [NSColor]()
                for index in 0..<6 {
                    let point = host.convert(
                        NSPoint(x: (CGFloat(index) + 0.5) * native.bounds.width / 6, y: native.bounds.midY),
                        from: native)
                    colors.append(
                        try XCTUnwrap(
                            bitmap.colorAt(
                                x: Int(point.x * scale),
                                y: Int((host.isFlipped ? point.y : host.bounds.height - point.y) * scale))?
                                .usingColorSpace(.sRGB)))
                }
                samples.append(colors)
                if let folder = ProcessInfo.processInfo.environment["AVEN_ESSENTIAL_RENDERS"] {
                    let output = URL(fileURLWithPath: folder)
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: output.appendingPathComponent(
                            "\(glance ? "glance" : "regular")-\(dark ? "dark" : "light").png"))
                }
                XCTAssertFalse(window.isVisible)
                XCTAssertFalse(NSApp.isActive)
            }
            for index in 0..<6 {
                let regular = samples[0][index], glance = samples[1][index]
                XCTAssertEqual(regular.redComponent, glance.redComponent, accuracy: 0.02, "Red channel \(index)")
                XCTAssertEqual(regular.greenComponent, glance.greenComponent, accuracy: 0.02, "Green channel \(index)")
                XCTAssertEqual(regular.blueComponent, glance.blueComponent, accuracy: 0.02, "Blue channel \(index)")
            }
        }
    }
}
