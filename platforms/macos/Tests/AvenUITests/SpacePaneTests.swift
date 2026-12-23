import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class SpacePaneTests: XCTestCase {
    func testPicturesRequireMatchingViewportAndContentAndAreEvicted() throws {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let cache = SpacePaneCache()
        let profile = UUID()
        let size = CGSize(width: 300, height: 500)
        let space = AvenSpace(name: "Original", profileID: profile)
        func remember(_ item: AvenSpace) {
            cache.remember(image, for: item, size: size, scale: 2, scroll: .zero)
        }
        func lookup(_ item: AvenSpace) -> CGImage? {
            cache.image(for: item, size: size, scale: 2, scroll: .zero)
        }
        cache.updateAppearance(.light)
        remember(space)
        cache.updateAppearance(.light)
        XCTAssertTrue(lookup(space) === image)
        let fractional = CGPoint(x: 0.120789, y: 0)
        XCTAssertTrue(cache.image(for: space, size: size, scale: 2, scroll: fractional) === image)
        cache.remember(image, for: space, size: size, scale: 2, scroll: fractional)
        XCTAssertTrue(lookup(space) === image)
        cache.updateAppearance(.dark)
        XCTAssertNil(lookup(space))
        remember(space)
        XCTAssertNil(cache.image(for: space, size: size, scale: 1, scroll: .zero))
        XCTAssertNil(cache.image(for: space, size: .zero, scale: 2, scroll: .zero))
        XCTAssertNil(cache.image(for: space, size: size, scale: 2, scroll: CGPoint(x: 0, y: 40)))
        var changed = space
        changed.name = "Changed"
        XCTAssertNil(lookup(changed))
        cache.prune([changed])
        XCTAssertNil(lookup(space))
        remember(space)
        let recent = AvenSpace(name: "Recent", profileID: profile)
        remember(recent)
        cache.trim()
        XCTAssertNil(lookup(space))
        XCTAssertTrue(lookup(recent) === image)
        changed.protection = .init(method: .password)
        remember(changed)
        XCTAssertNil(lookup(changed))
        cache.prune([changed])
        XCTAssertNil(lookup(space))
        remember(space)
        for i in 0..<4 { remember(AvenSpace(name: "Other \(i)", profileID: profile)) }
        XCTAssertNil(lookup(space))
    }

    func testHostedPreviewUsesOuterWindowAndFollowsDismissal() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
        defer { store.shutdown() }
        let session = SidebarSwipeSession()
        let positions = SidebarScrollPositions()
        var presented = false
        func root(_ visible: Bool) -> some View {
            SpacePaneHost(
                session: session, store: store, positions: positions, appearance: .light,
                content: Color.clear.frame(width: 40, height: 40)
                    .avenPopover(isPresented: .constant(visible), edge: .trailing, hover: true) {
                        Color.blue.frame(width: 200, height: 100)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            )
            .frame(width: 140)
            .frame(maxWidth: .infinity, alignment: .leading)
            .avenPopoverHost { presented = $0 }
        }
        let host = NSHostingView(rootView: root(true))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 620)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        for expected in [true, false] {
            if !expected { host.rootView = root(false) }
            for _ in 0..<20 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(15))
                if presented == expected { break }
            }
            XCTAssertEqual(presented, expected)
        }
        XCTAssertFalse(window.isVisible)
    }

    func testEdgeHoverReusesPicturesAndProtectionEvictsWhileHidden() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
        defer { store.shutdown() }
        try store.completeOnboarding()
        if store.sidebarVisible { store.toggleSidebar() }
        let original = store.space
        let profile = AvenProfile(name: "Second")
        let next = AvenSpace(name: "Next", profileID: profile.id)
        store.workspace.profiles.append(profile)
        store.workspace.spaces.append(next)
        let host = NSHostingView(rootView: AvenView(store: store, promptWindow: { nil }))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 820)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func settle() async throws {
            for _ in 0..<24 {
                host.layoutSubtreeIfNeeded()
                CATransaction.flush()
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        func hoverRegion(_ view: NSView) -> WindowHoverRegion.HoverView? {
            if let region = view as? WindowHoverRegion.HoverView, case .sidebar = region.region { return region }
            for child in view.subviews {
                if let region = hoverRegion(child) { return region }
            }
            return nil
        }
        func hover(_ inside: Bool) async throws {
            let region = try XCTUnwrap(hoverRegion(host))
            let frame = window.convertToScreen(region.convert(region.bounds, to: nil))
            region.sample(at: CGPoint(x: inside ? frame.minX + 2 : frame.maxX + 40, y: frame.minY + 24))
            for _ in 0..<70 {
                host.layoutSubtreeIfNeeded()
                if store.sidebarRevealed == inside && (inside || find(host) == nil) { break }
                try await Task.sleep(for: .milliseconds(15))
            }
            XCTAssertEqual(store.sidebarRevealed, inside)
            if inside { try await settle() }
        }
        try await settle()
        try await hover(true)
        let first = try XCTUnwrap(find(host))
        let session = try XCTUnwrap(first.session)
        session.select(next.id, store: store, reduceMotion: false)
        try checkSlide(first, direction: 1, cached: false)
        try await settle()
        for destination in [original.id, next.id, original.id] {
            try await hover(false)
            XCTAssertNil(find(host))
            try await hover(true)
            let pane = try XCTUnwrap(find(host))
            XCTAssertFalse(pane === first)
            XCTAssertTrue(pane.session === session)
            session.select(destination, store: store, reduceMotion: false)
            try checkSlide(pane, direction: destination == original.id ? -1 : 1, cached: true)
            try await settle()
            XCTAssertEqual(store.space.id, destination)
        }

        let size = try XCTUnwrap(find(host)).bounds.size
        try await hover(false)
        XCTAssertNil(find(host))
        let index = try XCTUnwrap(store.workspace.spaces.firstIndex { $0.id == next.id })
        // Invalidate the destination while the floating panel is unmounted.
        store.workspace.spaces[index].name = "Changed"
        try await hover(true)
        let changed = try XCTUnwrap(find(host))
        session.select(next.id, store: store, reduceMotion: false)
        try checkSlide(changed, direction: 1, cached: false)
        try await settle()
        session.select(original.id, store: store, reduceMotion: false)
        try checkSlide(changed, direction: -1, cached: true)
        try await settle()
        try await hover(false)
        let ordinary = store.workspace.spaces[index]
        func cached() -> CGImage? {
            session.paneCache.image(for: ordinary, size: size, scale: window.backingScaleFactor, scroll: .zero)
        }
        XCTAssertNotNil(cached())
        store.workspace.spaces[index].protection = .init(method: .password)
        try await settle()
        XCTAssertNil(cached())
        XCTAssertFalse(window.isVisible)
    }

    func testColdAndWarmPressCommitBothLayersBeforeWindowLayoutAndRestoresInput() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(
            engine: nil, stateURL: directory.appendingPathComponent("workspace.json"), monitorDownloadFiles: false)
        defer { store.shutdown() }
        try store.completeOnboarding()
        if !store.sidebarVisible { store.toggleSidebar() }
        var workspace = store.workspace
        let spaces = (1...3).map { index in
            var space = AvenSpace(name: "Space \(index)", profileID: store.space.profileID)
            space.tabs = [AvenTab(url: URL(string: "https://example.test/\(index)")!, title: "Tab \(index)")]
            space.selectedTabID = space.tabs.first?.id
            return space
        }
        workspace.spaces = spaces
        workspace.selectedSpaceID = spaces[0].id
        workspace.sidebarPosition = .right
        store.workspace = workspace
        let drag = TabDragSession()
        let host = NSHostingView(rootView: AvenView(store: store, drag: drag, promptWindow: { nil }))
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 820)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func settle(_ iterations: Int) async throws {
            for _ in 0..<iterations {
                host.layoutSubtreeIfNeeded()
                CATransaction.flush()
                try await Task.sleep(for: .milliseconds(15))
            }
        }
        try await settle(8)
        let pane = try XCTUnwrap(find(host))
        let session = try XCTUnwrap(pane.session)
        session.select(spaces[1].id, store: store, reduceMotion: false)
        XCTAssertEqual(session.nativeDestination, spaces[1].id)
        try checkSlide(pane, direction: 1, cached: false)
        try await settle(26)
        XCTAssertNil(session.nativeDestination)
        session.select(spaces[0].id, store: store, reduceMotion: false)
        XCTAssertEqual(store.space.id, spaces[0].id)
        try checkSlide(pane, direction: -1, cached: true)
        let layers = try XCTUnwrap(pane.layer?.sublayers)
        let moving = layers.filter { $0.animation(forKey: "spaceSlide") != nil }
        XCTAssertEqual(moving.count, 2)
        XCTAssertTrue(moving.allSatisfy { $0.contents != nil })
        XCTAssertNil(session.begin(selection: spaces[0].id, spaces: spaces.map(\.id)))
        try await settle(2)
        session.select(spaces[2].id, store: store, reduceMotion: false)
        XCTAssertEqual(session.nativeDestination, spaces[2].id)
        try await settle(26)
        XCTAssertEqual(store.space.id, spaces[2].id)
        XCTAssertNil(session.nativeDestination)
        XCTAssertFalse(session.selectionAnimating)
        XCTAssertTrue(moving.allSatisfy { $0.contents == nil && $0.animation(forKey: "spaceSlide") == nil })
        let rows = drag.destinations.values.filter { $0.insertion != nil }
        XCTAssertFalse(rows.isEmpty)
        let frame = host.convert(pane.bounds, from: pane)
        XCTAssertGreaterThan(frame.minX, host.bounds.midX)
        XCTAssertTrue(rows.allSatisfy { frame.intersects($0.frame) })
        let swipe = try XCTUnwrap(session.begin(selection: spaces[2].id, spaces: spaces.map(\.id)))
        XCTAssertTrue(session.update(swipe.id, amount: 0.25, finished: false, store: store, reduceMotion: false))
        try await settle(3)
        session.cancel()
        let plan = try XCTUnwrap(SidebarSpaceSlide(from: spaces[2].id, to: spaces[1].id, in: spaces))
        XCTAssertFalse(pane.start(plan), "Do not capture a swipe whose preview is still mounted")
        session.select(spaces[1].id, store: store, reduceMotion: true)
        XCTAssertNil(session.nativeDestination)
        XCTAssertFalse(window.isVisible)
    }

    private func checkSlide(_ pane: SpacePaneSurface, direction: CGFloat, cached: Bool) throws {
        let layer = try XCTUnwrap(pane.layer)
        XCTAssertNil(layer.animation(forKey: "spaceOpening"))
        let moving = (layer.sublayers ?? []).filter { $0.animation(forKey: "spaceSlide") != nil }
        XCTAssertEqual(moving.filter { $0.zPosition == 1 && $0.contents != nil }.count, cached ? 2 : 1)
        let slides = moving.compactMap { $0.animation(forKey: "spaceSlide") as? CABasicAnimation }
        XCTAssertEqual(slides.count, 2)
        var starts: [CGFloat] = []
        let distance = direction * pane.bounds.width
        for slide in slides {
            XCTAssertEqual(slide.keyPath, "transform.translation.x")
            XCTAssertEqual(slide.duration, 0.24)
            let curve = try XCTUnwrap(slide.timingFunction)
            var point = [Float](repeating: 0, count: 2)
            curve.getControlPoint(at: 1, values: &point)
            XCTAssertEqual(point, [0.32, 0.72])
            curve.getControlPoint(at: 2, values: &point)
            XCTAssertEqual(point, [0, 1])
            let start = try XCTUnwrap(slide.fromValue as? NSNumber).doubleValue
            let end = try XCTUnwrap(slide.toValue as? NSNumber).doubleValue
            starts.append(start)
            XCTAssertEqual(end - start, -distance)
        }
        XCTAssertEqual(starts.sorted(), [0, distance].sorted())
    }

    private func find(_ view: NSView) -> SpacePaneSurface? {
        if let pane = view as? SpacePaneSurface { return pane }
        for child in view.subviews {
            if let pane = find(child) { return pane }
        }
        return nil
    }
}
