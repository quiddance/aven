import AppKit
import SwiftUI
import XCTest
@testable import AvenKit
@testable import AvenUI

final class MediaPanelTests: XCTestCase {
    @MainActor
    func testClipboardQuickViewRendersOffscreenAndReopensAfterDismissal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("state.json"), pasteboard: board)
        defer { store.shutdown() }
        let image = NSImage(size: NSSize(width: 80, height: 80))
        image.lockFocus()
        NSColor(srgbRed: 0.96, green: 0.08, blue: 0.72, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 80, height: 80).fill()
        image.unlockFocus()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        store.clipboard.activate(for: store)
        board.clearContents()
        board.setData(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), forType: .png)
        store.clipboard.capture()
        let entry = try XCTUnwrap(store.clipboard.entries.first)
        let library = store.mediaLibrary
        let host = NSHostingView(
            rootView: Color.white.overlay { MediaPreview(store: store) }
                .transaction {
                    $0.animation = nil
                    $0.disablesAnimations = true
                })
        host.frame = CGRect(x: 0, y: 0, width: 720, height: 500)
        host.layoutSubtreeIfNeeded()
        for _ in 0..<2 {
            library.openPreview(MediaItem(clipboard: entry))
            for _ in 0..<5 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertEqual(library.preview?.id, entry.id.uuidString)
            host.displayIfNeeded()
            XCTAssertTrue(try previewPinkAtCenter(host))
            library.closePreview()
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(40))
        }
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(try previewPinkAtCenter(host))
        let stale = MediaItem(clipboard: entry)
        store.clipboard.remove(entry.id)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(stale.isAvailable(in: store))
        library.openPreview(stale)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
        XCTAssertNil(library.preview)
        XCTAssertFalse(try previewPinkAtCenter(host))
    }

    @MainActor
    func testMediaRetainsAndResizesThePageAndRendersMixedContent() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let svg = root.appendingPathComponent("Color study.svg")
        try Data(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"300\" height=\"220\"><rect width=\"300\" height=\"220\" fill=\"#dce8f1\"/><circle cx=\"150\" cy=\"110\" r=\"65\" fill=\"#376c91\"/></svg>"
                .utf8
        ).write(to: svg)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let image = NSImage(size: NSSize(width: 80, height: 80))
        image.lockFocus()
        NSColor(srgbRed: 0.96, green: 0.08, blue: 0.72, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 80, height: 80).fill()
        image.unlockFocus()
        let pink = try XCTUnwrap(
            NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
        let library = MediaLibrary(roots: [root])
        let store = AvenStore(
            engine: nil, stateURL: root.appendingPathComponent("workspace.json"), pasteboard: board,
            mediaLibrary: library)
        defer { store.shutdown() }
        store.navigate("https://example.test/editor")
        let tab = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(tab.uuidString)
        page.nativeView.wantsLayer = true
        let label = NSTextField(labelWithString: "Synthetic page fixture — content stays visible")
        label.frame = NSRect(x: 24, y: 250, width: 600, height: 28)
        page.nativeView.addSubview(label)
        store.pages[tab] = page
        store.clipboard.activate(for: store)
        for text in [
            "Notes for the website: keep the original draft and add a short introduction.", "123456",
            "https://example.test/reference",
        ] {
            board.clearContents(); board.setString(text, forType: .string); store.clipboard.capture()
        }
        await library.refresh()
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            page.nativeView.layer?.backgroundColor =
                (scheme == .light
                ? NSColor(srgbRed: 0.94, green: 0.96, blue: 0.98, alpha: 1)
                : NSColor(srgbRed: 0.08, green: 0.11, blue: 0.15, alpha: 1)).cgColor
            label.textColor = scheme == .light ? .black : .white
            let host = NSHostingView(
                rootView: AvenView(store: store).environment(\.colorScheme, scheme))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760), styleMask: [.titled, .resizable],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
            window.orderFront(nil)
            defer { window.contentView = nil; window.close() }
            store.librarySection = nil
            try await Task.sleep(for: .milliseconds(350))
            let container = try XCTUnwrap(page.nativeView.superview)
            let originalWidth = page.nativeView.frame.width
            store.performCommand(.media)
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(page.nativeView.superview === container)
            XCTAssertTrue(page.visible)
            XCTAssertLessThan(page.nativeView.frame.width, originalWidth)
            try snapshot(host, name: "media-wide-\(name)")
            window.setContentSize(NSSize(width: 800, height: 620))
            try await Task.sleep(for: .milliseconds(250))
            host.layoutSubtreeIfNeeded()
            try snapshot(host, name: "media-narrow-\(name)")
            let item = try XCTUnwrap(library.files.first)
            library.openPreview(item, screenPoint: window.convertPoint(toScreen: NSPoint(x: 90, y: 180)))
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            try snapshot(host, name: "media-preview-\(name)")
            library.closePreview()
            try await Task.sleep(for: .milliseconds(40))
            library.openPreview(item)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(library.preview?.id, item.id, "Reopening during exit must keep the new preview")
            board.clearContents(); board.setData(pink, forType: .png); store.clipboard.capture()
            let entry = try XCTUnwrap(store.clipboard.entries.first)
            library.openPreview(MediaItem(clipboard: entry))
            try await Task.sleep(for: .milliseconds(300))
            try snapshot(host, name: "media-clipboard-check-\(name)")
            XCTAssertTrue(try previewPinkAtCenter(host), "The fixture must first be visibly presented")
            library.closePreview()
            try await Task.sleep(for: .milliseconds(40))
            let reset = library.previewResetID
            store.clipboard.remove(entry.id)
            try await Task.sleep(for: .milliseconds(40))
            XCTAssertNotEqual(library.previewResetID, reset)
            XCTAssertFalse(try previewPinkAtCenter(host), "Removing history must discard the painted outgoing image")
            library.openPreview(item)
            try await Task.sleep(for: .milliseconds(300))
            if scheme == .dark {
                let original = root.appendingPathComponent("original.svg")
                try FileManager.default.moveItem(at: svg, to: original)
                try Data("replacement fixture".utf8).write(to: svg)
                try await Task.sleep(for: .milliseconds(1300))
                XCTAssertNil(library.preview, "An open preview must retire when its file identity changes")
                XCTAssertFalse(library.previewDismissalAnimated, "Replaced content must disappear immediately")
                try FileManager.default.removeItem(at: svg)
                try FileManager.default.moveItem(at: original, to: svg)
                library.preview = try XCTUnwrap(library.files.first)
            }
            XCTAssertTrue(store.dismissActiveFeature())
            XCTAssertEqual(store.librarySection, .media)
            store.performCommand(.media)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertTrue(page.nativeView.superview === container)
            XCTAssertEqual(page.loadCount, 0)
        }
    }

    @MainActor
    private func previewPinkAtCenter(_ host: NSView) throws -> Bool {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let color = try XCTUnwrap(
            bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        return color.redComponent > 0.8 && color.greenComponent < 0.45 && color.blueComponent > 0.6
    }

    @MainActor
    private func snapshot(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["AVEN_MEDIA_RENDERS"] else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let url = URL(fileURLWithPath: directory).appendingPathComponent("\(name).png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
}
