import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarSlideTests: XCTestCase {
    func testCancelledPreparationAndInterruptedDeparture() {
        var slide = SidebarSlide.preparing
        slide.cancelPreparation()
        XCTAssertEqual(slide, .idle)
        let old = UUID()
        let current = UUID()
        slide = .departing(current)
        slide.cancelPreparation()
        slide.finish(old)
        XCTAssertEqual(slide, .departing(current))
        slide.prepare()
        XCTAssertEqual(slide, .reentering(current))
        slide.cancelPreparation()
        XCTAssertEqual(slide, .departing(current))
        slide.prepare()
        slide.finish(current)
        XCTAssertEqual(slide, .preparing)
        slide = .departing(current)
        slide.finish(current)
        XCTAssertEqual(slide, .idle)
    }

    @MainActor
    func testPreparedListReusesItsScrollViewAndLimitsDropTargetsToVisibleRows() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        try store.completeOnboarding()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        var space = store.space
        space.folders = (0..<40).map { AvenFolder(name: "Folder \($0)") }
        space.tabs = (0..<400).map { index in
            var tab = AvenTab(url: url, title: "Pin \(index)", pinned: true)
            if !index.isMultiple(of: 13) {
                let folder = (index / 20) * 2 + (index % 20 < 4 ? 0 : 1)
                tab.folderID = space.folders[folder].id
            }
            return tab
        }
        let selected = space.tabs[324].id
        space.selectedTabID = selected
        store.workspace.spaces[0] = space
        if store.sidebarVisible { store.toggleSidebar() }
        let drag = TabDragSession()
        let trigger = PinScrollTrigger()
        let host = NSHostingView(rootView: PreparedList(store: store, drag: drag, trigger: trigger))
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 450)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func list(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            for child in view.subviews {
                if let scroll = list(child) { return scroll }
            }
            return nil
        }

        func settle() async throws {
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        try await settle()
        let scroll = try XCTUnwrap(list(host))
        XCTAssertTrue(drag.destinations.isEmpty)
        store.setSidebarRevealed(true)
        try await settle()
        XCTAssertTrue(scroll === list(host))
        XCTAssertFalse(drag.destinations.isEmpty)
        XCTAssertLessThan(drag.destinations.count, 25)
        XCTAssertNil(trigger.frame)
        let index = try XCTUnwrap(TabStackOrder(space: space, manager: false).pins.firstIndex(of: .tab(selected)))
        trigger.target.reveal(index: index, edge: .bottom, animated: true)
        for _ in 0..<6 {
            try await settle()
            if let frame = trigger.frame, abs(frame.maxY - scroll.contentView.bounds.height) <= 0.5 { break }
        }
        XCTAssertEqual(trigger.frame?.maxY ?? -1, scroll.contentView.bounds.height, accuracy: 0.5)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: CGFloat(index + 18) * SidebarPinTarget.pitch))
        scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
        trigger.target.reveal(index: index, edge: .top, animated: false)
        try await settle()
        XCTAssertEqual(scroll.contentView.bounds.minY, CGFloat(index) * SidebarPinTarget.pitch, accuracy: 0.5)
        XCTAssertEqual(trigger.frame?.minY ?? -1, 0, accuracy: 0.5)
        store.setSidebarRevealed(false)
        try await settle()
        XCTAssertTrue(scroll === list(host))
        XCTAssertTrue(drag.destinations.isEmpty)
        XCTAssertFalse(window.isVisible)
    }
}

@MainActor
private final class PinScrollTrigger {
    let target = SidebarPinTarget()
    var frame: CGRect?
}

private struct PreparedList: View {
    @ObservedObject var store: AvenStore
    let drag: TabDragSession
    let trigger: PinScrollTrigger
    @StateObject private var swipe = SidebarSwipeSession()

    var body: some View {
        SidebarSpaces(store: store, swipeSession: swipe) { space in
            TabList(store: store, space: space, edit: { _ in }, pinTarget: trigger.target)
                .overlayPreferenceValue(SidebarRowBounds.self) { rows in
                    if let selected = space.selectedTabID {
                        GeometryReader { viewport in
                            let frame = rows[.row(.tab(selected))].map { viewport[$0] }
                            Color.clear.onChange(of: frame, initial: true) { _, value in trigger.frame = value }
                        }.allowsHitTesting(false)
                    }
                }
        }
        .modifier(
            SidebarSlideSurface(shown: store.sidebarRevealed, edge: .leading, width: 320, phase: .constant(.idle))
        )
        .environmentObject(drag)
    }
}
