import AppKit
import AvenCore
@testable import AvenKit
import SwiftUI
import XCTest

@testable import AvenUI

final class FeedbackViewTests: XCTestCase {
    @MainActor
    func testOffscreenForm() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        XCTAssertTrue(FeedbackSheet.available(store))
        for dark in [false, true] {
            let form = try render(FeedbackSheet(store: store, close: {}), dark: dark, name: "form")
            XCTAssertEqual(form.width, 510)
            XCTAssertLessThan(form.height, 570)
            var draft = PublicFeedback(version: "1.2.3", platform: .macos)
            draft.kind = .suggestion
            draft.title = "Remember the last folder"
            draft.details = "When I save a second file, start in the folder I just used."
            draft.consent = true
            let filled = try render(FeedbackSheet(store: store, initial: draft, close: {}), dark: dark, name: "ready")
            XCTAssertEqual(filled, form)
            XCTAssertNotNil(draft.begin())
            draft.finish(status: 201, body: Data(#"{"number":123}"#.utf8))
            let receipt = try render(
                FeedbackSheet(store: store, initial: draft, close: {}), dark: dark, name: "receipt")
            XCTAssertLessThan(receipt.height, form.height)
        }
    }

    @MainActor
    func testRowUnderMediaCollapsesPermanentlyAndAnnouncesAlternateEntryPoints() throws {
        let suite = "AvenFeedbackTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        let updates = BrowserUpdates(distribution: false, defaults: defaults)
        let browser = AvenView(store: store, updates: updates)
        func stack(_ width: CGFloat, defaults: UserDefaults) -> some View {
            VStack(spacing: 8) {
                browser.sidebarBottomRows(defaults: defaults)
                browser.sidebarFooter
            }
            .padding(.top, 8).frame(width: width)
        }
        let row = SidebarFeedback(store: store, defaults: defaults) { XCTFail("Dismissal must not open the form") }
        for dark in [false, true] {
            let size = try render(stack(256, defaults: defaults), dark: dark, name: "sidebar")
            XCTAssertEqual(size, NSSize(width: 256, height: 90))
        }
        store.navigate("https://example.test/media")
        let id = try XCTUnwrap(store.selectedTab?.id)
        let page = QuickViewTestPage(id.uuidString)
        page.title = "Design notes"
        page.mediaKind = .video
        page.canTogglePlayback = true
        store.pages[id] = page
        store.pageDidChange(id.uuidString)
        XCTAssertEqual(store.mediaTabs.count, 1)
        var heights: [Int: CGFloat] = [:]
        for width in [256, 340] {
            for dark in [false, true] {
                let size = try render(stack(CGFloat(width), defaults: defaults), dark: dark, name: "media-\(width)")
                XCTAssertGreaterThan(size.height, 90)
                heights[width] = size.height
            }
        }
        updates.preview()
        let allRows = try render(stack(256, defaults: defaults), dark: true, name: "media-update")
        XCTAssertGreaterThan(allRows.height, try XCTUnwrap(heights[256]))
        row.dismiss()
        XCTAssertTrue(defaults.bool(forKey: PublicFeedback.sidebarDismissalKey))
        let hint = try XCTUnwrap(store.toast)
        XCTAssertTrue(hint.message.contains("Help"))
        XCTAssertTrue(hint.message.contains("About Aven"))
        let narrow = AvenView.minimumWindowSize.width
        let contentWidth = narrow - AvenView.toastInset(windowWidth: narrow, panelWidth: 480) - 40
        XCTAssertEqual(contentWidth, 320)
        XCTAssertEqual(AvenView.toastInset(windowWidth: 1240, panelWidth: 320), 326)
        let toast = ToastView(store: store).frame(width: contentWidth).padding(12)
        let size = try render(toast, dark: false, name: "sidebar-hint")
        XCTAssertLessThanOrEqual(size.width, contentWidth + 24)
        XCTAssertTrue(FeedbackSheet.available(store))
        row.dismiss()
        XCTAssertEqual(store.toast?.id, hint.id)
        store.dismissToast(hint.id)
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        let after = try render(stack(256, defaults: reopened), dark: true, name: "media-update-dismissed")
        XCTAssertEqual(after.height, allRows.height - 38)
        updates.stop()
        for width in [256, 340] {
            let size = try render(stack(CGFloat(width), defaults: reopened), dark: false, name: "dismissed-\(width)")
            XCTAssertEqual(size.height, try XCTUnwrap(heights[width]) - 38)
        }
        XCTAssertNil(store.toast)
    }

    @MainActor
    private func render(_ view: some View, dark: Bool, name: String) throws -> NSSize {
        let content = view.background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, dark ? .dark : .light)
            .transaction { $0.disablesAnimations = true }
        let host = NSHostingView(rootView: content)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        if let output = ProcessInfo.processInfo.environment["AVEN_FEEDBACK_RENDERS"] {
            let url = URL(fileURLWithPath: output).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png")
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
        }
        return host.frame.size
    }
}
