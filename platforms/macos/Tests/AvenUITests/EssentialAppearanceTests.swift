import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class EssentialAppearanceTests: XCTestCase {
    @MainActor
    private func icon(_ colors: [NSColor]) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            for (index, color) in colors.enumerated() {
                color.setFill()
                NSRect(
                    x: CGFloat(index) * rect.width / CGFloat(colors.count), y: 0,
                    width: rect.width / CGFloat(colors.count), height: rect.height
                ).fill()
            }
            return true
        }
    }

    @MainActor
    func testPaletteIgnoresNeutralBackplatesAndTransparentPixels() throws {
        for neutral in [NSColor.white, .black, .clear] {
            XCTAssertTrue(EssentialIconColors.sample(icon([neutral])).isEmpty)
            let colors = EssentialIconColors.sample(icon([neutral, .red]))
            let red = try XCTUnwrap(colors.first)
            XCTAssertEqual(colors.count, 1)
            XCTAssertGreaterThan(red.redComponent, 0.9)
            XCTAssertLessThan(red.greenComponent, 0.1)
            XCTAssertLessThan(red.blueComponent, 0.1)
        }
        XCTAssertTrue(EssentialIconColors.colors(icon: nil, image: nil, data: Data([0, 1, 2])).isEmpty)
    }

    @MainActor
    func testMulticolorIconsKeepTheirColorsAndCustomIconsTakePrecedence() {
        let image = icon([.red, .yellow, .green, .blue])
        let colors = EssentialIconColors.colors(icon: nil, image: image, data: nil)
        XCTAssertEqual(colors.count, 4)
        XCTAssertEqual(EssentialIconColors.colors(icon: nil, image: image, data: nil), colors)
        XCTAssertEqual(EssentialIconColors.colors(icon: nil, image: nil, data: image.tiffRepresentation).count, 4)
        XCTAssertTrue(EssentialIconColors.colors(icon: " ", image: image, data: nil).isEmpty)
    }

    @MainActor
    func testOffscreenSelectedHoverAndCornerBadgeInBothAppearances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        defer { coordinator.shutdown(); store.shutdown() }
        let icons = [icon([.red]), icon([.red, .yellow, .green, .blue]), icon([.white])]
        var ids = [UUID]()
        for (index, image) in icons.enumerated() {
            store.openURL(URL(string: "https://example.test/\(index)")!, inSpace: store.space.id)
            let id = try XCTUnwrap(store.selectedTab?.id)
            XCTAssertTrue(store.placeTab(id, in: .essentials))
            let page = QuickViewTestPage(id.uuidString)
            page.favicon = image
            store.pages[id] = page
            ids.append(id)
        }
        store.selectTab(ids[1])
        coordinator.open(URL(string: "https://example.test/preview")!, asQuickView: true)
        let preview = try XCTUnwrap(coordinator.quickView)
        let page = QuickViewTestPage(preview.id.uuidString)
        page.favicon = icon([.blue])
        preview.page = page
        store.selectTab(ids[0])
        XCTAssertNil(coordinator.quickView)
        XCTAssertTrue(coordinator.quickView(for: ids[1]) === preview)

        for dark in [false, true] {
            for width: CGFloat in [240, 360] {
                let view = VStack(spacing: 24) {
                    EssentialsGrid(store: store, edit: { _ in })
                        .environmentObject(TabDragSession())
                        .environment(\.quickViewCoordinator, coordinator)
                    HStack(spacing: 8) {
                        ForEach(0..<3) { index in
                            ZStack {
                                EssentialTileSurface(
                                    selected: index == 2, hovered: index == 1,
                                    colors: EssentialIconColors.sample(icons[0]))
                                Image(nsImage: icons[0]).resizable().frame(width: 24, height: 24)
                            }.frame(height: 52)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(0..<3) { index in
                            ZStack {
                                EssentialTileSurface(
                                    selected: true, hovered: false,
                                    colors: EssentialIconColors.sample(icons[index]))
                                Image(nsImage: icons[index]).resizable().frame(width: 24, height: 24)
                            }.frame(height: 52)
                        }
                    }
                }.padding(16).frame(width: width, height: 240, alignment: .top)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .transaction { $0.animation = nil }
                let host = NSHostingView(rootView: view)
                host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                host.frame = NSRect(x: 0, y: 0, width: width, height: 240)
                let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = host
                defer { window.contentView = nil; window.close() }
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let scale = CGFloat(bitmap.pixelsWide) / width
                func luminance(_ x: CGFloat, _ y: CGFloat) throws -> Double {
                    let color = try XCTUnwrap(
                        bitmap.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
                    let rgb = [color.redComponent, color.greenComponent, color.blueComponent].map {
                        $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
                    }
                    return rgb[0] * 0.2126 + rgb[1] * 0.7152 + rgb[2] * 0.0722
                }
                let edge = try luminance(16 + (width - 48) / 6, 17)
                let outside = try luminance(8, 17)
                let ratio = (max(edge, outside) + 0.05) / (min(edge, outside) + 0.05)
                XCTAssertGreaterThanOrEqual(ratio, 3, "Selection outline must separate from the surrounding surface")
                XCTAssertFalse(window.isVisible)
                XCTAssertFalse(NSApp.isActive)
                XCTAssertTrue(coordinator.quickView(for: ids[1]) === preview)
                if let folder = ProcessInfo.processInfo.environment["AVEN_ESSENTIAL_RENDERS"] {
                    let output = URL(fileURLWithPath: folder)
                    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                        to: output.appendingPathComponent("\(dark ? "dark" : "light")-\(Int(width)).png"))
                }
            }
        }
    }
    @MainActor
    func testCornerBadgeIsNotClippedByTheBrowserSidebar() async throws {
        for (position, dark, count) in [
            (SidebarPosition.left, false, 2), (.right, true, 2),
            (.left, true, 6), (.right, false, 6),
        ] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
            defer { coordinator.shutdown(); store.shutdown() }
            try store.completeOnboarding()
            store.setSidebarPosition(position)
            var ids = [UUID]()
            for index in 0..<count {
                store.openURL(URL(string: "https://example.test/\(index)")!, inSpace: store.space.id)
                let id = try XCTUnwrap(store.selectedTab?.id)
                XCTAssertTrue(store.placeTab(id, in: .essentials))
                let page = QuickViewTestPage(id.uuidString)
                page.favicon = icon([.white])
                store.pages[id] = page
                ids.append(id)
            }
            // The trailing tile in the first row reaches both clipping boundaries.
            let source = ids[min(count, 3) - 1]
            store.selectTab(source)
            coordinator.open(URL(string: "https://example.test/preview")!, asQuickView: true)
            let preview = try XCTUnwrap(coordinator.quickView)
            let page = QuickViewTestPage(preview.id.uuidString)
            page.favicon = icon([.blue])
            preview.page = page
            store.selectTab(ids[0])
            let host = NSHostingView(
                rootView: AvenView(store: store, glances: coordinator)
                    .environment(\.colorScheme, dark ? .dark : .light)
                    .transaction { $0.animation = nil })
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = NSRect(x: 0, y: 0, width: 1000, height: 720)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
            for y in 0..<Int(200 * scale) {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                        color.blueComponent > 0.75, color.redComponent < 0.35, color.greenComponent < 0.35
                    else { continue }
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            XCTAssertEqual(CGFloat(maxX - minX + 1) / scale, 16, accuracy: 1, "Full badge favicon width")
            XCTAssertEqual(CGFloat(maxY - minY + 1) / scale, 16, accuracy: 1, "Full badge favicon height")
            XCTAssertFalse(window.isVisible)
            XCTAssertFalse(NSApp.isActive)
            XCTAssertTrue(coordinator.quickView(for: source) === preview)
            if let folder = ProcessInfo.processInfo.environment["AVEN_ESSENTIAL_RENDERS"] {
                let output = URL(fileURLWithPath: folder)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: output.appendingPathComponent("sidebar-\(position)-\(count)-\(dark ? "dark" : "light").png"))
            }
        }
    }

}
