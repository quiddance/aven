import AppKit
import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class GlanceStartTests: XCTestCase {
    @MainActor
    func testEmptyStateAppliesOnlyToUnoccupiedBrowserCreatedGlances() throws {
        try withSession { store, popup, page, board in
            let blank = try XCTUnwrap(URL(string: "about:blank"))
            popup.record.url = blank
            page.url = blank
            XCTAssertFalse(popup.showsEmptyState)
            let session = GlanceSession(
                record: popup.record, quickView: false, lifecycle: store.auxiliarySessions, browserCreated: true)
            session.page = page
            XCTAssertTrue(session.showsEmptyState)
            XCTAssertNil(session.copyableURL(in: store))
            board.setString("unchanged", forType: .string)
            session.copyLink(.copyURL, in: store)
            XCTAssertEqual(board.string(forType: .string), "unchanged")
            XCTAssertNil(session.copyFeedback)
            page.failure = "Unavailable"
            XCTAssertFalse(session.showsEmptyState)
            page.failure = nil
            session.record.url = try XCTUnwrap(URL(string: "https://example.test/"))
            XCTAssertFalse(session.showsEmptyState)
        }
    }

    @MainActor
    func testShortcutCopiesGlanceURLAndKeepsFeedbackLocal() throws {
        try withSession { store, session, page, board in
            store.navigate("https://main.test/")
            store.showToast("Main window")
            let copy = ShortcutBinding("c", [.command, .shift])
            session.editingAddress = true
            XCTAssertFalse(session.handleCopyShortcut(.init("c", .command), in: store, repeating: false))
            XCTAssertTrue(session.handleCopyShortcut(copy, in: store, repeating: false))
            XCTAssertEqual(board.string(forType: .string), "https://glance.test/next?q=one#part")
            XCTAssertEqual(session.copyFeedback?.message, "Link copied")
            XCTAssertEqual(store.toast?.message, "Main window")
            XCTAssertTrue(session.editingAddress)
            let markdown = try XCTUnwrap(store.shortcuts(for: .copyMarkdown).first)
            XCTAssertTrue(session.handleCopyShortcut(markdown, in: store, repeating: false))
            XCTAssertEqual(board.string(forType: .string), "[Test](https://glance.test/next?q=one#part)")
            let change = board.changeCount
            XCTAssertTrue(session.handleCopyShortcut(copy, in: store, repeating: true))
            page.accessLocked = true
            XCTAssertNil(session.copyableURL(in: store))
            session.copyLink(.copyURL, in: store)
            XCTAssertEqual(board.changeCount, change)
        }
    }

    @MainActor
    func testCleanAndExactGlanceLinksUseLivePageAndIndependentBindings() throws {
        try withSession { store, session, page, board in
            let original = "https://glance.test/next?utm_source=ad&q=one#part"
            page.url = try XCTUnwrap(URL(string: original))
            let clean = try XCTUnwrap(store.shortcuts(for: .copyURL).first)
            XCTAssertTrue(store.shortcuts(for: .copyExactURL).isEmpty)
            let exact = ShortcutBinding("j", [.control, .option, .command])
            try store.setShortcut(.copyExactURL, binding: exact)
            XCTAssertTrue(session.handleCopyShortcut(clean, in: store, repeating: false))
            XCTAssertEqual(board.string(forType: .string), "https://glance.test/next?q=one#part")
            XCTAssertEqual(session.copyFeedback?.message, "Clean link copied")
            XCTAssertTrue(session.handleCopyShortcut(exact, in: store, repeating: false))
            XCTAssertEqual(board.string(forType: .string), original)
            XCTAssertEqual(session.copyFeedback?.message, "Exact URL copied")
            let change = board.changeCount
            page.accessLocked = true
            session.copyLink(.copyExactURL, in: store)
            XCTAssertEqual(board.changeCount, change)
        }
    }

    @MainActor
    func testPendingWebNavigationCannotReplaceClipboardBeforeCommit() throws {
        try withSession { store, session, page, board in
            let destination = try XCTUnwrap(page.url)
            session.record.pendingWebNavigation = true
            board.setString("unchanged", forType: .string)
            for action in [BrowserCommand.copyURL, .copyExactURL, .copyMarkdown] {
                session.copyLink(action, in: store)
                XCTAssertEqual(board.string(forType: .string), "unchanged")
                XCTAssertNil(session.copyFeedback)
            }
            session.record.pageChanged(
                url: destination, title: "Test", committedURL: destination, loading: false, failed: false)
            session.copyLink(.copyExactURL, in: store)
            XCTAssertEqual(board.string(forType: .string), destination.absoluteString)
        }
    }

    @MainActor
    func testQuickViewCopiesAfterCommitAndReportsToItsOwnWindow() throws {
        try withSession { store, parent, _, board in
            let destination = try XCTUnwrap(URL(string: "https://child.test/path?gclid=ad#part"))
            var record = GlanceRecord(url: destination, title: "Child", profileID: store.space.profileID)
            record.pendingWebNavigation = true
            let preview = GlanceSession(
                record: record, quickView: true, sourceID: parent.id, lifecycle: store.auxiliarySessions)
            let page = QuickViewTestPage(preview.id.uuidString)
            page.url = destination
            preview.page = page
            store.showToast("Main window")
            let count = board.changeCount
            preview.copyLink(.copyURL, in: store, source: parent)
            XCTAssertEqual(board.changeCount, count)
            XCTAssertNil(parent.copyFeedback)
            preview.record.pageChanged(
                url: destination, title: "Child", committedURL: destination, loading: false, failed: false)
            preview.copyLink(.copyURL, in: store, source: parent)
            XCTAssertEqual(board.string(forType: .string), "https://child.test/path#part")
            XCTAssertEqual(parent.copyFeedback?.message, "Clean link copied")
            XCTAssertNil(preview.copyFeedback)
            XCTAssertEqual(store.toast?.message, "Main window")
            preview.copyLink(.copyExactURL, in: store)
            XCTAssertEqual(store.toast?.message, "Exact URL copied")
            XCTAssertEqual(board.string(forType: .string), destination.absoluteString)
        }
    }

    @MainActor
    func testShortcutFollowsSettingsAndRecording() throws {
        try withSession { store, session, _, board in
            let original = try XCTUnwrap(store.shortcuts(for: .copyURL).first)
            let custom = ShortcutBinding("j", [.control, .option, .command])
            try store.setShortcut(.copyURL, binding: custom)
            XCTAssertFalse(session.handleCopyShortcut(original, in: store, repeating: false))
            XCTAssertTrue(session.handleCopyShortcut(custom, in: store, repeating: false))
            XCTAssertEqual(board.string(forType: .string), "https://glance.test/next?q=one#part")
            let change = board.changeCount
            store.shortcutRecording = true
            XCTAssertFalse(session.handleCopyShortcut(custom, in: store, repeating: false))
            store.shortcutRecording = false
            try store.setShortcut(.copyURL, binding: nil)
            XCTAssertFalse(session.handleCopyShortcut(custom, in: store, repeating: false))
            XCTAssertFalse(session.handleCopyShortcut(original, in: store, repeating: false))
            XCTAssertEqual(board.changeCount, change)
        }
    }

    @MainActor
    func testIllustrationRendersInBothAppearancesWithoutAWindow() throws {
        for scheme in [ColorScheme.light, .dark] {
            let renderer = ImageRenderer(
                content: GlanceEmptyState().frame(width: 480, height: 320).environment(\.colorScheme, scheme))
            renderer.scale = 2
            let image = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            let sky = try XCTUnwrap(image.colorAt(x: 480, y: 188)?.usingColorSpace(.sRGB))
            XCTAssertGreaterThan(sky.blueComponent, sky.redComponent)
            if let output = ProcessInfo.processInfo.environment["AVEN_GLANCE_ARTWORK_OUTPUT"] {
                let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("\(scheme).png"))
            }
        }
    }

    @MainActor
    private func withSession(
        _ run: (AvenStore, GlanceSession, QuickViewTestPage, NSPasteboard) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard.withUniqueName()
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("state.json"), pasteboard: board)
        defer {
            store.shutdown()
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: root)
        }
        let record = GlanceRecord(
            url: try XCTUnwrap(URL(string: "https://glance.test/")), title: "Test", profileID: store.space.profileID)
        let session = GlanceSession(record: record, quickView: false, lifecycle: store.auxiliarySessions)
        let page = QuickViewTestPage(session.id.uuidString)
        page.url = try XCTUnwrap(URL(string: "https://glance.test/next?q=one#part"))
        session.page = page
        try run(store, session, page, board)
    }
}
