import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class TabDragAppearanceTests: XCTestCase {
    @MainActor
    func testSourceStaysVisibleButMutedAndReturnsAfterCancellation() async throws {
        let drag = TabDragSession(), id = UUID()
        let host = NSHostingView(
            rootView: Color.red.frame(width: 300, height: 37)
                .modifier(TabDragSource(id: id)).background(.white).environmentObject(drag)
                .transaction { $0.disablesAnimations = true })
        let window = mount(host, size: NSSize(width: 300, height: 37))
        defer { drag.cancel(); window.contentView = nil; window.close() }
        try await settle(host)
        let before = try color(host, at: CGPoint(x: 20, y: 18))
        drag.update(id, at: CGPoint(x: 500, y: 18), startingAt: .zero, sourceFrame: host.bounds)
        try await settle(host)
        let during = try color(host, at: CGPoint(x: 20, y: 18))
        XCTAssertGreaterThan(during.greenComponent, before.greenComponent)
        XCTAssertLessThan(during.greenComponent, 0.99, "The source must remain visible against white")
        drag.cancel()
        try await settle(host)
        XCTAssertEqual(try color(host, at: CGPoint(x: 20, y: 18)).greenComponent, before.greenComponent, accuracy: 0.01)
    }

    @MainActor
    func testEmptyDropAreasReserveAnItemInSidebarAndManager() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        for manager in [false, true] {
            for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
                let drag = TabDragSession()
                let host = NSHostingView(
                    rootView: VStack(spacing: 8) {
                        EssentialsGrid(store: store, edit: { _ in })
                        TabList(store: store, manager: manager, edit: { _ in })
                    }.environmentObject(drag).environment(\.colorScheme, scheme)
                        .background(Color(nsColor: .windowBackgroundColor)))
                let window = mount(host, size: NSSize(width: 300, height: 400))
                defer { drag.cancel(); window.contentView = nil; window.close() }
                try await settle(host)
                let areas = drag.destinations.values.filter { $0.priority == 0 }.map(\.frame)
                XCTAssertEqual(areas.count, 3, "Essentials, Pins and Tabs must all have area targets")
                XCTAssertTrue(areas.allSatisfy { $0.height >= 37 })
                XCTAssertEqual(try XCTUnwrap(areas.min { $0.minY < $1.minY }).height, EssentialsLayout.tileHeight)
                try render(host, name: "empty-\(manager ? "manager" : "sidebar")-\(name)")
            }
        }
    }

    @MainActor
    func testEssentialSourceAndGridGapsStayInPlaceWhileReordering() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        var first = AvenTab(url: URL(string: "https://example.test/first")!, title: "First", pinned: true)
        var second = AvenTab(url: URL(string: "https://example.test/second")!, title: "Second", pinned: true)
        first.essential = true; second.essential = true
        store.workspace.spaces[0].tabs = [first, second]
        store.workspace.spaces[0].selectedTabID = first.id
        let drag = TabDragSession()
        let host = NSHostingView(
            rootView: EssentialsGrid(store: store, edit: { _ in }).environmentObject(drag)
                .environment(\.colorScheme, .light).background(.white)
                .transaction { $0.disablesAnimations = true })
        let window = mount(host, size: NSSize(width: 300, height: 52))
        defer { drag.cancel(); window.contentView = nil; window.close() }
        try await settle(host)
        let area = try XCTUnwrap(drag.destinations.values.first).frame
        let before = store.workspace
        let source = CGPoint(x: 18, y: 26), gap = CGPoint(x: 150, y: 26)
        let peer = try color(host, at: CGPoint(x: 172, y: 26))
        for point in [CGPoint(x: area.maxX + 100, y: area.midY), CGPoint(x: area.maxX - 10, y: area.midY)] {
            drag.update(first.id, at: point, startingAt: area.origin, sourceFrame: area)
            try await settle(host)
            XCTAssertGreaterThan(try color(host, at: source).redComponent, peer.redComponent)
            XCTAssertLessThan(try color(host, at: source).redComponent, 0.99)
            XCTAssertEqual(try color(host, at: gap).redComponent, 1, accuracy: 0.01)
            XCTAssertEqual(store.workspace, before)
            try render(host, name: point.x > area.maxX ? "essential-lifted" : "essential-reorder")
        }
        drag.cancel()
        try await settle(host)
        XCTAssertEqual(store.workspace, before)
    }

    @MainActor
    private func mount(_ host: NSView, size: NSSize) -> NSWindow {
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        return window
    }

    @MainActor
    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
    }

    @MainActor
    private func bitmap(_ host: NSView) throws -> NSBitmapImageRep {
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    @MainActor
    private func color(_ host: NSView, at point: CGPoint) throws -> NSColor {
        let image = try bitmap(host)
        let x = Int(point.x * CGFloat(image.pixelsWide) / host.bounds.width)
        let y = Int(point.y * CGFloat(image.pixelsHigh) / host.bounds.height)
        return try XCTUnwrap(image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
    }

    @MainActor
    private func render(_ host: NSView, name: String) throws {
        guard let output = ProcessInfo.processInfo.environment["AVEN_TAB_DRAG_RENDERS"] else { return }
        let path = URL(fileURLWithPath: output).appendingPathComponent(name + ".png")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(bitmap(host).representation(using: .png, properties: [:])).write(to: path)
    }
}
