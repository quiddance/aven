import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
private final class SidebarRevealSample {
    var frame: CGRect?
    var edge: VerticalEdge?
}

final class SidebarTabRevealTests: XCTestCase {
    private let viewport = CGRect(x: 0, y: 0, width: 300, height: 200)

    func testMeasuredTabOnlyShowsAnArrowWhenOutsideTheViewport() {
        let target = TabStackItem.tab(UUID())
        func edge(y: CGFloat) -> VerticalEdge? {
            SidebarTabReveal.edge(of: target, in: [target], viewport: viewport) { _ in
                CGRect(x: 8, y: y, width: 284, height: 37)
            }
        }
        XCTAssertEqual(edge(y: -37), .top)
        XCTAssertEqual(edge(y: 200), .bottom)
        XCTAssertNil(edge(y: 90))
        XCTAssertNil(edge(y: -12))
        XCTAssertNil(edge(y: 184))
    }

    func testUnmeasuredTabUsesTheOrderOfMeasuredRows() {
        let first = TabStackItem.tab(UUID())
        let target = TabStackItem.tab(UUID())
        let last = TabStackItem.tab(UUID())
        let order = [first, target, last]
        let row = CGRect(x: 8, y: 40, width: 284, height: 37)

        XCTAssertEqual(
            SidebarTabReveal.edge(of: target, in: order, viewport: viewport) { $0 == first ? row : nil }, .bottom)
        XCTAssertEqual(
            SidebarTabReveal.edge(of: target, in: order, viewport: viewport) { $0 == last ? row : nil }, .top)
        XCTAssertNil(SidebarTabReveal.edge(of: target, in: [first, last], viewport: viewport) { _ in row })
        XCTAssertNil(SidebarTabReveal.edge(of: target, in: order, viewport: viewport) { _ in nil })
    }

    @MainActor
    func testArrowAlignsTheSelectedRowToTheScrollViewport() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let tabs = (0..<40).map { AvenTab(url: url, title: "Tab \($0)") }
        let folders = (0..<30).map { AvenFolder(name: "Folder \($0)") }
        var pin = AvenTab(url: url, title: "Selected Pin", pinned: true)
        pin.folderID = folders[10].id
        store.workspace.spaces[0].folders = folders
        store.workspace.spaces[0].tabs = [pin] + tabs
        store.workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [tabs[24].id, tabs[25].id], layout: .sideBySide, anchor: tabs[24].id)
        ]
        store.selectTab(tabs[25].id)
        let sample = SidebarRevealSample()
        let host = NSHostingView(
            rootView: TabList(store: store, edit: { _ in })
                .environmentObject(TabDragSession())
                .overlayPreferenceValue(SidebarRowBounds.self) { rows in
                    GeometryReader { viewport in
                        let selected = store.space.activeSplit?.anchor ?? store.space.selectedTabID
                        let frame = selected.flatMap { rows[.row(.tab($0))] }.map { viewport[$0] }
                        let edge = selected.flatMap {
                            let item = TabStackItem.tab($0)
                            let order = TabStackOrder(space: store.space, manager: false)
                            let pinned = order.pins.contains(item)
                            return SidebarTabReveal.edge(
                                of: item, in: pinned ? order.pins : order.regular,
                                viewport: CGRect(origin: .zero, size: viewport.size),
                                sectionFrame: rows[pinned ? .pins : .tabs].map { viewport[$0] },
                                frame: { item in rows[.row(item)].map { viewport[$0] } })
                        }
                        Color.clear.onChange(of: frame, initial: true) { _, frame in sample.frame = frame }
                            .onChange(of: edge, initial: true) { _, edge in sample.edge = edge }
                    }.allowsHitTesting(false)
                })
        host.frame = viewport
        let window = NSWindow(contentRect: viewport, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0.01
        window.orderBack(nil)
        defer { window.contentView = nil; window.close() }

        func waitFor(_ condition: () -> Bool) async throws -> Bool {
            for _ in 0..<30 {
                host.layoutSubtreeIfNeeded()
                if condition() { return true }
                try await Task.sleep(for: .milliseconds(25))
            }
            return false
        }

        func reveal(at edge: VerticalEdge) async throws {
            let appeared = try await waitFor { sample.edge == edge }
            XCTAssertTrue(appeared)
            let y = edge == .top ? viewport.height - 15 : 15
            let local = NSPoint(x: viewport.midX, y: host.isFlipped ? viewport.height - y : y)
            let point = host.convert(local, to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            let aligned = try await waitFor {
                guard let frame = sample.frame, sample.edge == nil else { return false }
                return edge == .top ? abs(frame.minY) <= 0.5 : abs(frame.maxY - viewport.height) <= 0.5
            }
            XCTAssertTrue(aligned, "Row did not align to \(edge). Frame: \(String(describing: sample.frame))")
        }

        try await reveal(at: .bottom)
        store.selectTab(tabs[5].id)
        try await reveal(at: .top)

        store.selectTab(pin.id)
        try await reveal(at: .top)
    }
}
