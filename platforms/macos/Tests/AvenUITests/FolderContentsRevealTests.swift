import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor
private final class FolderRevealSample {
    var height: CGFloat = -1
    var drops: Bool?
    var following: CGRect?
    var rows = [AvenCore.TabStackItem: CGRect]()
}

private struct FolderDropProbe: View {
    let sample: FolderRevealSample
    @Environment(\.sidebarDropEnabled) private var enabled
    var body: some View {
        Color.clear.onChange(of: enabled, initial: true) { _, value in sample.drops = value }
    }
}

private struct FolderFocusProbe: View {
    @Environment(\.isFocusEffectEnabled) private var enabled
    let report: (Bool) -> Void

    var body: some View {
        Color.clear.onChange(of: enabled, initial: true) { _, value in report(value) }
    }
}

final class FolderContentsRevealTests: XCTestCase {
    @MainActor
    func testControlsInsideFolderHeaderKeepInheritedFocusEffects() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.addFolder(name: "Projects")
        let folder = try XCTUnwrap(store.space.folders.first)
        for inherited in [false, true] {
            var enabled: Bool?
            let host = NSHostingView(
                rootView: FolderFocusProbe { enabled = $0 }
                    .modifier(
                        FolderOrganization(
                            store: store, space: store.space, folder: folder, editing: false, dismiss: {})
                    )
                    .environment(\.isFocusEffectEnabled, inherited))
            let window = mount(host, width: 240, height: 37)
            defer { window.contentView = nil; window.close() }
            host.layoutSubtreeIfNeeded()
            await Task.yield()
            XCTAssertEqual(enabled, inherited)
        }
    }

    func testDisclosureStartsQuicklyAndSettlesWithoutOvershoot() {
        let curve = FolderDisclosureMotion.curve
        let progress = (0...100).map { curve.value(at: Double($0) / 100) }
        XCTAssertEqual(progress[0], 0, accuracy: 0.001)
        XCTAssertGreaterThan(progress[25], 0.6)
        XCTAssertGreaterThan(progress[50], 0.85)
        XCTAssertEqual(progress[100], 1, accuracy: 0.001)
        for (start, end) in zip(progress, progress.dropFirst()) {
            XCTAssertLessThanOrEqual(start, end)
        }
    }

    func testDisclosureClosesFasterAndSkipsStructuralEditsAndReducedMotion() {
        let parent = UUID(), child = UUID()
        let closed = [parent: true, child: true]
        let open = [parent: false, child: false]
        let curve = FolderDisclosureMotion.curve
        XCTAssertEqual(
            FolderDisclosureMotion.animation(from: closed, to: open, reduceMotion: false),
            .timingCurve(curve, duration: 0.22))
        XCTAssertEqual(
            FolderDisclosureMotion.animation(from: open, to: closed, reduceMotion: false),
            .timingCurve(curve, duration: 0.18))
        XCTAssertNil(FolderDisclosureMotion.animation(from: closed, to: open, reduceMotion: true))
        XCTAssertNil(FolderDisclosureMotion.animation(from: open, to: closed, reduceMotion: true))
        XCTAssertNil(FolderDisclosureMotion.animation(from: open, to: [parent: false], reduceMotion: false))
    }

    @MainActor
    func testBottomAlignedPinsAreClippedExactlyBelowTheHeader() async throws {
        for progress: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
            let sample = FolderRevealSample()
            let host = NSHostingView(
                rootView:
                    VStack(spacing: 0) {
                        Color.white.frame(height: 37)
                        VStack(spacing: 3) {
                            Color(red: 1, green: 0, blue: 0).frame(height: 37)
                            Color(red: 0, green: 1, blue: 0).frame(height: 37)
                            Color(red: 0, green: 0, blue: 1).frame(height: 37)
                        }
                        .padding(.top, 3)
                        .background(FolderDropProbe(sample: sample))
                        .modifier(FolderContentsReveal(progress: progress, height: 120))
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.height
                        } action: {
                            sample.height = $0
                        }
                        Color(red: 1, green: 0.5, blue: 0).frame(height: 37)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Color(red: 1, green: 0, blue: 1)))
            let window = mount(host, width: 160, height: 240)
            defer { window.contentView = nil; window.close() }
            let image = try await capture(host, name: "depth-\(progress)")
            XCTAssertEqual(sample.height, 120 * progress, accuracy: 0.5)
            XCTAssertEqual(sample.drops, progress == 0 ? nil : progress == 1)
            for y: CGFloat in [4, 20, 36] {
                let color = try pixel(image, host: host, x: 80, y: y)
                XCTAssertGreaterThan(color.redComponent, 0.95)
                XCTAssertGreaterThan(color.greenComponent, 0.95)
                XCTAssertGreaterThan(color.blueComponent, 0.95)
            }
            let footer = try pixel(image, host: host, x: 80, y: 40 + 120 * progress)
            XCTAssertGreaterThan(footer.redComponent, 0.8)
            XCTAssertGreaterThan(footer.redComponent - footer.blueComponent, 0.5)
            if progress > 0 {
                let first = try pixel(image, host: host, x: 80, y: 42)
                switch progress {
                case 0.25: XCTAssertGreaterThan(first.blueComponent - first.redComponent, 0.5)
                case 0.5: XCTAssertGreaterThan(first.greenComponent - first.redComponent, 0.4)
                default: XCTAssertGreaterThan(first.redComponent - first.greenComponent, 0.4)
                }
            }
        }
    }

    @MainActor
    func testFolderReversalMovesFollowingRowsAndPreservesPinsAndPages() async throws {
        try XCTSkipIf(
            NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "The timed reversal probe needs system animations")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.addFolder(name: "A"); store.addFolder(name: "B")
        let a = store.space.folders[0].id, b = store.space.folders[1].id
        for index in 0..<3 {
            store.navigate("https://example.test/child-\(index)")
            store.placeTab(try XCTUnwrap(store.selectedTab?.id), in: .folder(a))
        }
        let children = store.space.tabs.map(\.id)
        store.navigate("https://example.test/root")
        let root = try XCTUnwrap(store.selectedTab?.id)
        store.placeTab(root, in: .pins)
        store.workspace.spaces[0].pinnedOrder = [.folder(a), .tab(root), .folder(b)]
        let page = QuickViewTestPage(root.uuidString)
        store.pages[root] = page
        let originalOrder = store.space.pinnedOrder
        let drag = TabDragSession(), sample = FolderRevealSample()
        let host = NSHostingView(
            rootView:
                TabList(store: store, edit: { _ in }).environmentObject(drag)
                .overlayPreferenceValue(SidebarRowBounds.self) { rows in
                    GeometryReader { geometry in
                        let frame = rows[.row(.folder(b))].map { geometry[$0] }
                        Color.clear.onChange(of: frame, initial: true) { _, value in sample.following = value }
                    }.allowsHitTesting(false)
                })
        let window = mount(host, width: 300, height: 560)
        defer { window.contentView = nil; window.close() }
        _ = try await capture(host, name: "open")
        let opened = try XCTUnwrap(sample.following).minY
        XCTAssertFalse(drag.destinations.isEmpty)
        store.toggleFolder(a)
        try await Task.sleep(for: .milliseconds(60))
        host.layoutSubtreeIfNeeded()
        let closing = try XCTUnwrap(sample.following).minY
        XCTAssertLessThan(closing, opened)
        XCTAssertGreaterThan(closing, opened - 120)
        XCTAssertTrue(drag.destinations.isEmpty, "Moving rows must not advertise stale drop positions")
        let reopening = ContinuousClock.now
        store.toggleFolder(a)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(drag.destinations.isEmpty, "A retired close completion must not enable drops during reopening")
        store.renameFolder(b, name: "Renamed B")
        try await Task.sleep(for: .milliseconds(20))
        // Hidden-window rendering can delay the task beyond the entire animation interval.
        let afterMetadata = try XCTUnwrap(sample.following).minY
        let settled =
            reopening.duration(to: .now) >= .milliseconds(220)
            && abs(afterMetadata - opened) < 0.5
        XCTAssertTrue(drag.destinations.isEmpty || settled, "Metadata must not enable drops on moving rows")
        try await Task.sleep(for: .milliseconds(300))
        _ = try await capture(host, name: "reopened")
        XCTAssertEqual(try XCTUnwrap(sample.following).minY, opened, accuracy: 0.5)
        XCTAssertFalse(drag.destinations.isEmpty)
        store.toggleFolder(a)
        try await Task.sleep(for: .milliseconds(300))
        _ = try await capture(host, name: "closed")
        XCTAssertEqual(try XCTUnwrap(sample.following).minY, opened - 120, accuracy: 0.5)
        let childTargets = drag.destinations.values.filter { $0.priority == 2 && $0.frame.minX > 20 }
        XCTAssertTrue(childTargets.isEmpty)
        XCTAssertEqual(store.space.pinnedOrder, originalOrder)
        XCTAssertEqual(store.space.tabs.filter { $0.folderID == a }.map(\.id), children)
        XCTAssertEqual(store.selectedTab?.id, root)
        XCTAssertTrue(store.selectedPage === page)
        XCTAssertEqual(page.loadCount, 0)
        let restored = try WorkspaceSnapshot.decode(Data(contentsOf: store.workspaceURL)).workspace
        XCTAssertTrue(restored.spaces[0].folders[0].collapsed)
        XCTAssertEqual(restored.spaces[0].pinnedOrder, originalOrder)
    }

    @MainActor
    func testPartialFolderRowsKeepTheirHeightAndInteractionAcrossDisclosure() async throws {
        for live in [false, true] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
            defer { store.shutdown() }
            var folder = AvenFolder(name: live ? "Reviews" : "Projects")
            folder.collapsed = true
            if live { folder.live = LiveFolderSource(service: .github) }
            let following = AvenFolder(name: "Following")
            store.workspace.spaces[0].folders = [folder, following]
            let children = (0..<5).map { index in
                var tab = AvenTab(url: URL(string: "https://example.test/child-\(index)")!, pinned: true)
                tab.folderID = folder.id
                return tab
            }
            store.workspace.spaces[0].tabs = children
            store.workspace.spaces[0].selectedTabID = children[3].id
            let openIDs: Set<UUID> = [children[1].id, children[3].id]
            for id in openIDs { store.pages[id] = QuickViewTestPage(id.uuidString) }
            let pages = store.pages.mapValues(ObjectIdentifier.init)
            let sample = FolderRevealSample(), drag = TabDragSession()
            let host = NSHostingView(
                rootView:
                    TabList(store: store, edit: { _ in }).environmentObject(drag)
                    .overlayPreferenceValue(SidebarRowBounds.self) { rows in
                        GeometryReader { geometry in
                            let frames = rows.reduce(into: [AvenCore.TabStackItem: CGRect]()) { result, row in
                                if case .row(let item) = row.key { result[item] = geometry[row.value] }
                            }
                            Color.clear.onChange(of: frames, initial: true) { _, value in sample.rows = value }
                        }.allowsHitTesting(false)
                    })
            let window = mount(host, width: 300, height: 560)
            defer { window.contentView = nil; window.close() }
            _ = try await capture(host, name: live ? "live-partial" : "regular-partial")
            let header = try XCTUnwrap(sample.rows[.folder(folder.id)])
            let partialEnd = try XCTUnwrap(sample.rows[.folder(following.id)]).minY
            XCTAssertEqual(partialEnd - header.minY, 120, accuracy: 0.5)
            for (offset, index) in [1, 3].enumerated() {
                let row = try XCTUnwrap(sample.rows[.tab(children[index].id)])
                XCTAssertEqual(row.height, 37, accuracy: 0.5)
                XCTAssertEqual(row.minY - header.minY, CGFloat(offset + 1) * 40, accuracy: 0.5)
            }
            for index in [0, 2, 4] { XCTAssertNil(sample.rows[.tab(children[index].id)]) }
            XCTAssertFalse(drag.destinations.isEmpty)
            store.toggleFolder(folder.id)
            try await Task.sleep(for: .milliseconds(300))
            _ = try await capture(host, name: live ? "live-expanded" : "regular-expanded")
            XCTAssertEqual(try XCTUnwrap(sample.rows[.folder(following.id)]).minY, partialEnd + 120, accuracy: 0.5)
            for tab in children { XCTAssertNotNil(sample.rows[.tab(tab.id)]) }
            store.toggleFolder(folder.id)
            try await Task.sleep(for: .milliseconds(300))
            _ = try await capture(host, name: live ? "live-collapsed" : "regular-collapsed")
            XCTAssertEqual(try XCTUnwrap(sample.rows[.folder(following.id)]).minY, partialEnd, accuracy: 0.5)
            XCTAssertEqual(store.pages.mapValues(ObjectIdentifier.init), pages)
            store.pages.removeValue(forKey: children[1].id)
            _ = try await capture(host, name: live ? "live-one-open" : "regular-one-open")
            XCTAssertNil(sample.rows[.tab(children[1].id)])
            XCTAssertNotNil(sample.rows[.tab(children[3].id)])
            XCTAssertEqual(try XCTUnwrap(sample.rows[.folder(following.id)]).minY, partialEnd - 40, accuracy: 0.5)
            XCTAssertFalse(window.isVisible)
            XCTAssertFalse(NSApplication.shared.isActive)
        }
    }

    @MainActor
    private func mount(_ host: NSView, width: CGFloat, height: CGFloat) -> NSWindow {
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(NSApplication.shared.isActive)
        return window
    }

    @MainActor
    private func capture(_ host: NSView, name: String) async throws -> NSBitmapImageRep {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        if let folder = ProcessInfo.processInfo.environment["AVEN_FOLDER_RENDERS"] {
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent(name + ".png"))
        }
        return image
    }

    @MainActor
    private func pixel(_ image: NSBitmapImageRep, host: NSView, x: CGFloat, y: CGFloat) throws -> NSColor {
        let scale = CGFloat(image.pixelsWide) / host.bounds.width
        return try XCTUnwrap(image.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB))
    }
}
