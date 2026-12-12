import AppKit
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class SidebarMediaControlsTests: XCTestCase {
    @MainActor
    func testCompactAndExpandedMediaFitNarrowSidebarsInBothAppearances() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test/media")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        page.title = "A long media title — useful context without pushing playback controls out of the sidebar"
        page.mediaKind = .video
        page.mediaPlaying = false
        page.canTogglePlayback = true
        page.favicon = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)
        store.pages[id] = page
        store.pageDidChange(id.uuidString)
        let tab = try XCTUnwrap(store.tab(id))
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            for width in [CGFloat(220), 340] {
                var compactHeight: CGFloat = 0
                for expanded in [false, true] {
                    let card = TabMediaControls(tab: tab, store: store, hovered: expanded)
                        .frame(width: width).fixedSize(horizontal: false, vertical: true)
                        .environment(\.colorScheme, scheme)
                    let sizing = NSHostingView(rootView: card)
                    let height = sizing.fittingSize.height
                    XCTAssertGreaterThan(height, 28)
                    XCTAssertLessThan(height, 96, "A long title must stay on one line")
                    if expanded { XCTAssertGreaterThan(height, compactHeight) } else { compactHeight = height }
                    let host = NSHostingView(
                        rootView: card.padding(12).frame(width: width + 24, height: 130, alignment: .bottom)
                            .background(scheme == .dark ? Color(white: 0.12) : Color(white: 0.94)))
                    let window = NSWindow(
                        contentRect: NSRect(x: 0, y: 0, width: width + 24, height: 130),
                        styleMask: [.titled], backing: .buffered, defer: false)
                    window.isReleasedWhenClosed = false
                    window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                    window.contentView = host
                    window.orderFront(nil)
                    defer { window.contentView = nil; window.close() }
                    try await Task.sleep(for: .milliseconds(100))
                    host.layoutSubtreeIfNeeded()
                    if let output = ProcessInfo.processInfo.environment["AVEN_SIDEBAR_MEDIA_RENDERS"] {
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        let path = URL(fileURLWithPath: output).appendingPathComponent(
                            "sidebar-media-\(name)-\(Int(width))-\(expanded ? "hover" : "compact").png")
                        try FileManager.default.createDirectory(
                            at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: path)
                    }
                    XCTAssertEqual(page.loadCount, 0)
                }
            }
        }
    }
}
