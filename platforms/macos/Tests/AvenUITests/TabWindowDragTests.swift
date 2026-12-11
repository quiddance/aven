import AppKit
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor
final class TabWindowDragTests: XCTestCase {
    func testPreviewFillsItsOwnPageAreaForWideAndTallSourceWindows() throws {
        for size in [NSSize(width: 1600, height: 400), NSSize(width: 400, height: 1600)] {
            let image = NSImage(size: size, flipped: false) { rect in
                NSColor.red.setFill()
                rect.fill()
                return true
            }
            let renderer = ImageRenderer(
                content: DetachedTabPreview(title: "Page", image: image).frame(width: 320, height: 224))
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            XCTAssertEqual(bitmap.pixelsWide, 320)
            XCTAssertEqual(bitmap.pixelsHigh, 224)
            for point in [(8, 38), (312, 38), (8, 216), (312, 216)] {
                let color = try XCTUnwrap(bitmap.colorAt(x: point.0, y: point.1)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(color.redComponent - color.greenComponent, 0.6, "Source size: \(size)")
            }
        }
    }

    func testPreviewCapturesTheWholePageInNormalizedCoordinatesOncePerDrag() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = AvenWindowController(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer {
            root.tabDrag.cancel()
            root.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
        let window = try XCTUnwrap(root.window)
        window.setFrame(CGRect(x: 40, y: 80, width: 700, height: 600), display: true)
        root.store.navigate("https://example.test/preview")
        let id = try XCTUnwrap(root.store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        page.url = root.store.selectedTab?.url
        page.screenshotViewport = CGRect(x: 12, y: 24, width: 900, height: 600)
        let image = NSImage(size: NSSize(width: 90, height: 60), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        page.screenshotImage = image
        root.store.pages[id] = page
        let row = CGRect(x: 10, y: 100, width: 280, height: 37)
        let outside = CGPoint(x: window.frame.maxX + 120, y: window.frame.midY)
        let local = TabWindowDrag.localPoint(outside, in: window)
        root.tabDrag.update(id, at: local, startingAt: row.origin, sourceFrame: row)
        let host = try XCTUnwrap(
            root.tabDrag.windowDrag?.previewWindow?.contentView as? NSHostingView<DetachedTabPreview>)
        XCTAssertEqual(page.screenshotRegions, [CGRect(x: 0, y: 0, width: 1, height: 1)])
        XCTAssertTrue(host.rootView.image === image)
        let renderer = ImageRenderer(content: host.rootView.frame(width: 320, height: 224))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        let center = try XCTUnwrap(bitmap.colorAt(x: 160, y: 112)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(center.redComponent, 0.9)
        XCTAssertGreaterThan(center.redComponent - center.greenComponent, 0.6)
        root.tabDrag.update(id, at: CGPoint(x: local.x + 10, y: local.y), startingAt: row.origin, sourceFrame: row)
        XCTAssertEqual(page.screenshotRegions.count, 1)
        XCTAssertTrue(root.tabDrag.windowDrag?.previewWindow?.contentView === host)
    }

    func testPreviewEscapesWindowCancellationKeepsTheTabAndDropMovesItBack() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = AvenWindowController(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer {
            root.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
        let window = try XCTUnwrap(root.window)
        window.setFrame(CGRect(x: 40, y: 80, width: 700, height: 600), display: true)
        window.makeKeyAndOrderFront(nil)
        root.store.navigate("https://example.test/dragged")
        let id = try XCTUnwrap(root.store.selectedTab?.id)
        let outside = CGPoint(x: window.frame.maxX + 120, y: window.frame.midY)
        let local = TabWindowDrag.localPoint(outside, in: window)
        XCTAssertEqual(TabWindowDrag.screenPoint(local, in: window), outside)
        let row = CGRect(x: 10, y: 100, width: 280, height: 37)
        root.tabDrag.update(id, at: local, startingAt: row.origin, sourceFrame: row)
        XCTAssertTrue(root.tabDrag.outsideWindow)
        XCTAssertTrue(root.tabDrag.windowDrag?.previewWindow?.isVisible == true)
        XCTAssertTrue(root.tabDrag.windowDrag?.previewWindow?.ignoresMouseEvents == true)
        XCTAssertNotNil(root.store.tab(id))
        root.tabDrag.cancel()
        XCTAssertNil(root.tabDrag.windowDrag?.previewWindow)
        XCTAssertNotNil(root.store.tab(id))
        root.tabDrag.finish()
        root.tabDrag.update(id, at: local, startingAt: row.origin, sourceFrame: row)
        root.tabDrag.finish()
        try await Task.sleep(for: .milliseconds(120))
        let child = try XCTUnwrap(
            NSApp.windows.compactMap { $0.windowController as? AvenWindowController }
                .first { $0.store.isTabWindow && $0.store.windowTabIDs == [id] })
        XCTAssertFalse(child.store.isPrivate)
        XCTAssertFalse(root.store.space.tabs.contains { $0.id == id })
        XCTAssertEqual(child.store.space.tabs.map(\.id), [id])
        child.window?.setFrame(CGRect(x: 900, y: 80, width: 700, height: 600), display: true)
        let back = TabWindowDrag.localPoint(
            CGPoint(x: window.frame.midX, y: window.frame.midY), in: try XCTUnwrap(child.window))
        child.tabDrag.update(id, at: back, startingAt: row.origin, sourceFrame: row)
        XCTAssertTrue(child.tabDrag.outsideWindow)
        child.tabDrag.finish()
        try await Task.sleep(for: .milliseconds(160))
        XCTAssertTrue(root.store.space.tabs.contains { $0.id == id })
        XCTAssertFalse(child.window?.isVisible == true)
        XCTAssertNil(child.tabDrag.windowDrag?.previewWindow)
    }

    func testIncomingDropsUseTabInsertionAndNeverRunTheSplitOrFolderAction() {
        let drag = TabDragSession(), id = UUID(), before = UUID(), target = UUID(), space = UUID()
        let frame = CGRect(x: 0, y: 0, width: 300, height: 37)
        drag.register(
            target, frame: frame, priority: 2,
            insertion: { _, _ in CGRect(x: 0, y: 0, width: 300, height: 2) },
            cue: { _, _ in .insertion(space: space, placement: .tabs, before: before, groupWith: nil) }
        ) { _, _ in XCTFail("Foreign drops must use the window-transfer transaction") }
        XCTAssertEqual(drag.incomingTab(id, at: CGPoint(x: 10, y: 10)), before)
        XCTAssertNotNil(drag.insertionFrame)
        XCTAssertNil(drag.tabID)
        XCTAssertNil(drag.incomingTab(id, at: nil))
        XCTAssertNil(drag.insertionFrame)
    }
}
