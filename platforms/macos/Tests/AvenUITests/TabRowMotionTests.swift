import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class TabRowMotionTests: XCTestCase {
    @MainActor
    func testRenderedRowsMoveAndFadeInBothDirections() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("state.json"))
        defer { store.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        func row(_ name: String, _ color: NSColor) -> AvenTab {
            var tab = AvenTab(url: url, title: name)
            tab.faviconData =
                NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
                    color.setFill()
                    rect.fill()
                    return true
                }.tiffRepresentation
            return tab
        }
        let source = row("Field notes", .green)
        let child = row("Trail map", .red)
        let next = row("Reading list", .blue)
        var before = store.workspace
        before.spaces[0].tabs = [source, next, AvenTab(url: url, title: "Inbox")]
        before.spaces[0].selectedTabID = source.id
        store.workspace = before
        var after = before
        after.spaces[0].insertConnectedTab(child, after: 0)

        let session = SidebarSwipeSession()
        let drag = TabDragSession()
        var reducedMotion: Bool?
        func list() -> some View {
            SidebarSpaces(store: store, swipeSession: session) { space in
                TabList(store: store, space: space, edit: { _ in })
                    .background(ReduceMotionProbe { reducedMotion = $0 })
            }
            .environmentObject(drag)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        }
        let host = SpacePaneSurface()
        func update() {
            host.update(
                AnyView(list()), store: store, appearance: .light, enabled: true,
                selection: store.space.id)
        }
        update()
        host.frame = CGRect(x: 0, y: 0, width: 270, height: 300)
        host.appearance = NSAppearance(named: .aqua)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(80))

        // Sample the actual favicon pixels. Geometry preferences alone can report the
        // final position while SwiftUI is still painting the previous frame.
        func sample() throws -> (source: Int, next: Int, child: CGFloat, image: NSBitmapImageRep) {
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            var red: CGFloat = 0
            var blue: Int?
            var green: Int?
            for y in 0..<Int(host.bounds.height) {
                let pixel = bitmap.colorAt(x: Int(26 * scale), y: Int(CGFloat(y) * scale))
                let color = try XCTUnwrap(pixel?.usingColorSpace(.sRGB))
                red = max(red, color.redComponent - max(color.greenComponent, color.blueComponent))
                if blue == nil, color.blueComponent - color.redComponent > 0.5 { blue = y }
                if green == nil, color.greenComponent - color.redComponent > 0.5 { green = y }
            }
            return (try XCTUnwrap(green), try XCTUnwrap(blue), red, bitmap)
        }
        let initial = try sample()
        let reduced = try XCTUnwrap(reducedMotion)
        for opening in [true, false] {
            store.workspace = opening ? after : before
            update()
            let start = ContinuousClock.now
            var positions = [Int]()
            var opacities = [CGFloat]()
            var image: NSBitmapImageRep?
            var distance = CGFloat.infinity
            repeat {
                let frame = try sample()
                XCTAssertEqual(frame.source, initial.source)
                positions.append(frame.next - initial.next)
                opacities.append(frame.child)
                if abs(frame.child - 0.43) < distance {
                    distance = abs(frame.child - 0.43)
                    image = frame.image
                }
                try await Task.sleep(for: .milliseconds(12))
            } while ContinuousClock.now - start < .milliseconds(380)
            if reduced {
                XCTAssertTrue(positions.allSatisfy { $0 == (opening ? 40 : 0) }, "\(positions)")
                XCTAssertTrue(opacities.allSatisfy { opening ? $0 > 0.7 : $0 < 0.05 }, "\(opacities)")
                XCTAssertNil(host.window)
                continue
            }
            if let path = ProcessInfo.processInfo.environment["AVEN_CONNECTED_TAB_EVIDENCE"] {
                let name = opening ? "opening.png" : "closing.png"
                try XCTUnwrap(image?.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: path).appendingPathComponent(name))
            }
            let full = try XCTUnwrap(opacities.max())
            XCTAssertGreaterThan(full, 0.7)
            XCTAssertEqual(positions, opening ? positions.sorted() : positions.sorted(by: >))
            XCTAssertTrue(positions.contains { (2...38).contains($0) }, "\(positions)")
            XCTAssertTrue(opacities.contains { $0 > full * 0.1 && $0 < full * 0.9 }, "\(opacities)")
            XCTAssertEqual(positions.last, opening ? 40 : 0)
            XCTAssertEqual(try XCTUnwrap(opacities.last), opening ? full : 0, accuracy: 0.05)
            XCTAssertNil(host.window)
        }
    }

    @MainActor
    func testHoverChangingDuringCloseCannotPullOneFollowerAhead() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var space = AvenSpace(name: "Test", profileID: UUID())
        let closing = AvenTab(url: url)
        let first = AvenTab(url: url)
        let second = AvenTab(url: url)
        space.tabs = [closing, first, second]

        func list(hover: Bool) -> some View {
            let snapshot = TabRowTransition.Snapshot(
                space: space, order: TabStackOrder(space: space, manager: false),
                tabs: Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) }), enabled: true)
            return RegularTabRows(snapshot: snapshot) { id in
                // The pointer stays at the closed row's X button. Only the next
                // row changes hover state when the stack updates its hit regions.
                let hovered = id == first.id && hover
                Rectangle()
                    .fill(
                        id == first.id
                            ? Color(nsColor: .blue) : id == second.id ? Color(nsColor: .green) : Color(nsColor: .red)
                    )
                    .frame(height: 10)
                    .frame(height: 37)
                    .background(Color.black.opacity(hovered ? 0.1 : 0))
                    .animation(.easeOut(duration: 0.14), value: hovered)
            } departing: { _, _ in
                Color(nsColor: .red).frame(height: 10).frame(height: 37)
            }
            .frame(width: 100, height: 150, alignment: .top)
            .background(Color.white)
        }
        let host = NSHostingView(rootView: list(hover: false))
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 150)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        space.tabs.removeFirst()
        host.rootView = list(hover: true)
        var positions = [Int]()
        let start = ContinuousClock.now
        repeat {
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / host.bounds.width
            var blue: Int?
            var green: Int?
            for y in 0..<Int(host.bounds.height) {
                let pixel = image.colorAt(x: image.pixelsWide / 2, y: Int(CGFloat(y) * scale))
                let color = try XCTUnwrap(pixel?.usingColorSpace(.sRGB))
                if blue == nil, color.blueComponent - color.greenComponent > 0.25 { blue = y }
                if green == nil, color.greenComponent - color.blueComponent > 0.25 { green = y }
            }
            let firstY = try XCTUnwrap(blue)
            XCTAssertEqual(try XCTUnwrap(green) - firstY, 40, accuracy: 1)
            positions.append(firstY)
            try await Task.sleep(for: .milliseconds(10))
        } while ContinuousClock.now - start < .milliseconds(340)
        XCTAssertEqual(positions, positions.sorted(by: >))
        XCTAssertEqual(try XCTUnwrap(positions.first), 54, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(positions.last), 14, accuracy: 1)
        XCTAssertTrue(positions.contains { (18...50).contains($0) })
        XCTAssertNil(host.window)
    }

    func testInterruptionsUseCurrentPositionsAndInactiveListsSnap() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var space = AvenSpace(name: "Test", profileID: UUID())
        let next = AvenTab(url: url)
        let child = AvenTab(url: url)
        space.tabs = [AvenTab(url: url), next]
        func snapshot(enabled: Bool = true) -> TabRowTransition.Snapshot {
            .init(
                space: space, order: TabStackOrder(space: space, manager: false),
                tabs: Dictionary(uniqueKeysWithValues: space.tabs.map { ($0.id, $0) }), enabled: enabled)
        }
        let before = snapshot()
        space.tabs.insert(child, at: 1)
        let after = snapshot()
        XCTAssertNil(TabRowTransition(from: before, to: snapshot(enabled: false), interrupting: nil))
        let opening = try XCTUnwrap(TabRowTransition(from: before, to: after, interrupting: nil))
        opening.progress = 0.6
        let closing = try XCTUnwrap(TabRowTransition(from: after, to: before, interrupting: opening))
        let follower = TabStackItem.tab(next.id)
        XCTAssertEqual(closing.position(follower).offset, 40 + opening.position(follower).offset)
        XCTAssertEqual(closing.position(.tab(child.id)).opacity, opening.position(.tab(child.id)).opacity)
        closing.progress = 1
        XCTAssertEqual(closing.position(follower).offset, 0)
        XCTAssertEqual(closing.position(.tab(child.id)).opacity, 0)
        space.tabs[1].pinned = true
        let pinned = snapshot()
        XCTAssertNil(TabRowTransition(from: after, to: pinned, interrupting: nil))
        XCTAssertNil(TabRowTransition(from: pinned, to: after, interrupting: nil))
        space.tabs[1].pinned = false
        space.tabs.reverse()
        XCTAssertNil(TabRowTransition(from: after, to: snapshot(), interrupting: nil))
    }

    func testFolderRowsAndSectionControlsKeepTheirOrder() {
        var space = AvenSpace(name: "Test", profileID: UUID())
        let pin = AvenTab(url: URL(string: "https://example.com/pin")!, pinned: true)
        let folder = AvenFolder(name: "Folder")
        var child = AvenTab(url: URL(string: "https://example.com/child")!, pinned: true); child.folderID = folder.id
        let regular = AvenTab(url: URL(string: "https://example.com/tab")!)
        space.tabs = [pin, regular, child]; space.folders = [folder]
        let order = TabStackOrder(space: space, manager: false)
        XCTAssertEqual(
            order.items,
            [.tab(pin.id), .folder(folder.id), .tab(child.id), .pinsEnd, .divider, .newTab, .tab(regular.id)])
        space.folders[0].collapsed = true
        XCTAssertFalse(TabStackOrder(space: space, manager: true).items.contains(.tab(child.id)))
        space.pinsCollapsed = true
        XCTAssertEqual(TabStackOrder(space: space, manager: false).items, [.divider, .newTab, .tab(regular.id)])
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.tab(pin.id)))
        XCTAssertTrue(TabStackOrder(space: space, manager: true).items.contains(.folder(folder.id)))
    }
}
