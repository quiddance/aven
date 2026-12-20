import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class SidebarScrollPositionTests: XCTestCase {
    @MainActor
    func testOverlayRestoresScrollPerSpaceAndClampsAfterRemovingTabs() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        try store.completeOnboarding()
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let first = store.space.id
        var second = AvenSpace(name: "Other", profileID: store.space.profileID)
        second.tabs = (0..<36).map { AvenTab(url: url, title: "Other \($0)") }
        store.workspace.spaces[0].tabs = (0..<40).map { AvenTab(url: url, title: "Tab \($0)", pinned: $0 < 8) }
        store.workspace.spaces.append(second)
        store.toggleSidebar()
        let host = NSHostingView(rootView: SidebarOverlay(store: store))
        host.frame = NSRect(x: 0, y: 0, width: 1000, height: 640)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.contentView = host
        defer { window.contentView = nil; window.close() }

        func list(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView {
                return scroll
            }
            for child in view.subviews {
                if let scroll = list(child) { return scroll }
            }
            return nil
        }

        func settle(until ready: () -> Bool = { true }) async throws {
            for pass in 0..<50 {
                host.layoutSubtreeIfNeeded()
                if pass >= 3, ready() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("The sidebar did not finish updating")
        }

        func reveal(line: UInt = #line) async throws -> NSScrollView {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.95)) { store.setSidebarRevealed(true) }
            try await settle { list(host) != nil }
            XCTAssertTrue(store.sidebarRevealed, line: line)
            return try XCTUnwrap(list(host), line: line)
        }

        func scrollAndHide(_ scroll: NSScrollView, _ offset: CGFloat) async throws {
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await settle()
            XCTAssertEqual(scroll.contentView.bounds.minY, offset, accuracy: 0.5)
            withAnimation(.spring(response: 0.22, dampingFraction: 0.95)) { store.setSidebarRevealed(false) }
            try await settle { list(host) == nil }
            XCTAssertNil(list(host))
        }

        try await settle()
        let left = try await reveal()
        XCTAssertEqual(left.contentView.bounds.minY, 0)
        try await scrollAndHide(left, 523)
        let reopened = try await reveal()
        XCTAssertEqual(reopened.contentView.bounds.minY, 523, accuracy: 0.5)
        let bottom = try XCTUnwrap(reopened.documentView).frame.height - reopened.contentView.bounds.height
        try await scrollAndHide(reopened, bottom)
        store.setSidebarPosition(.right)
        store.selectSpace(second.id)
        try await settle()
        let other = try await reveal()
        XCTAssertEqual(other.contentView.bounds.minY, 0)
        try await scrollAndHide(other, 197)
        store.selectSpace(first)
        try await settle()
        let right = try await reveal()
        XCTAssertEqual(right.contentView.bounds.minY, bottom, accuracy: 0.5)
        try await scrollAndHide(right, 0)
        let top = try await reveal()
        XCTAssertEqual(top.contentView.bounds.minY, 0, accuracy: 0.5)
        try await scrollAndHide(top, 523)
        store.workspace.spaces[0].tabs.removeLast(23)
        let shorter = try await reveal()
        let limit = try XCTUnwrap(shorter.documentView).frame.height - shorter.contentView.bounds.height
        XCTAssertGreaterThan(limit, 0)
        XCTAssertLessThan(limit, 523)
        XCTAssertEqual(shorter.contentView.bounds.minY, limit, accuracy: 0.5)
        try await scrollAndHide(shorter, limit)
        store.workspace.spaces[0].tabs.removeLast(13)
        let short = try await reveal()
        XCTAssertEqual(short.contentView.bounds.minY, 0, accuracy: 0.5)
        XCTAssertFalse(window.isVisible)
    }
}

/// Exercise the real Space panes and tab list without the app-wide focus and
/// editing notifications that dismiss a browser overlay in a background window.
private struct SidebarOverlay: View {
    @ObservedObject var store: AvenStore
    @StateObject private var drag = TabDragSession()
    @StateObject private var swipe = SidebarSwipeSession()
    @State private var positions = SidebarScrollPositions()

    var body: some View {
        let left = store.sidebarPosition == .left
        Color.clear.overlay(alignment: left ? .leading : .trailing) {
            if store.sidebarRevealed {
                SidebarSpaces(store: store, swipeSession: swipe) { space in
                    TabList(store: store, space: space, scrollPositions: positions, edit: { _ in })
                }
                .frame(width: 320, height: 450)
                .transition(.move(edge: left ? .leading : .trailing))
            }
        }
        .environmentObject(drag)
    }
}
