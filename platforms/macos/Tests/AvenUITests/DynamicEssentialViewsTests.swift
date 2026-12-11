import AppKit
import AvenCore
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

final class DynamicEssentialViewsTests: XCTestCase {
    @MainActor
    func testOpenEditorClosesWhenItsProfileChangesEvenIfTheTabIdentityIsRetained() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true); tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let other = AvenProfile(name: "Other"); store.workspace.profiles.append(other)
        var closed = false
        let host = NSHostingView(rootView: ProfileEditorFixture(store: store, tabID: tab.id) { closed = true })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: .titled, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(80))
        host.layoutSubtreeIfNeeded()
        store.workspace.spaces[0].profileID = other.id
        for _ in 0..<30 where !closed { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(closed)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(NSApplication.shared.isActive)
        XCTAssertNil(store.tab(tab.id)?.essentialPreview)
    }

    private struct ProfileEditorFixture: View {
        @ObservedObject var store: AvenStore
        let tabID: UUID
        let close: () -> Void
        var body: some View {
            if let tab = store.tab(tabID) { EssentialPreviewEditor(store: store, tab: tab, close: close) }
        }
    }

    @MainActor
    func testSharedPopoverPanelsSettingsAndEditorsRenderWithContentAndExceptionalStates() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown(); try? FileManager.default.removeItem(at: directory) }
        var tab = AvenTab(url: URL(string: "https://mail.google.com/mail/u/0/")!, title: "Work mail", pinned: true)
        tab.essential = true
        store.workspace.spaces[0].tabs = [tab]
        let source = try XCTUnwrap(EssentialSource(tab: tab))
        var preview = DynamicEssentials.Preview()
        preview.items = [
            EssentialPreviewItem(
                url: URL(string: "https://mail.google.com/mail/u/0/#inbox/abc")!, title: "Review the launch checklist",
                detail: "Morgan · 10 minutes ago"),
            EssentialPreviewItem(
                url: URL(string: "https://mail.google.com/mail/u/0/#inbox/def")!, title: "Design notes for next week",
                detail: "A long subject and a longer sender name should wrap naturally without moving the actions."),
        ]
        for scheme in [ColorScheme.light, .dark] {
            try await render(
                AvenPopoverSurface {
                    EssentialPreviewPanel(
                        store: store, tabID: tab.id, source: source, preview: preview, close: {}, customize: {})
                }, size: NSSize(width: 380, height: 490), scheme: scheme, name: "mail-\(scheme)")
        }
        preview.stale = true
        preview.checked = Date().addingTimeInterval(-1800)
        preview.message = "Couldn’t update. Showing the saved preview. Open the service or try Refresh."
        try await render(
            AvenPopoverSurface {
                EssentialPreviewPanel(
                    store: store, tabID: tab.id, source: source, preview: preview, close: {}, customize: {})
            }, size: NSSize(width: 380, height: 490), scheme: .dark, name: "stale")
        preview.items = []
        preview.checked = nil
        preview.stale = false
        preview.message = "Sign in to Gmail to see your preview."
        try await render(
            AvenPopoverSurface {
                EssentialPreviewPanel(
                    store: store, tabID: tab.id, source: source, preview: preview, close: {}, customize: {})
            }, size: NSSize(width: 380, height: 310), scheme: .dark, name: "signed-out")
        try await render(
            AvenPopoverSurface {
                EssentialPreviewEditor(store: store, tab: tab, close: {})
            }, size: NSSize(width: 400, height: 470), scheme: .dark, name: "editor")
        try await render(
            DynamicEssentialSettings(store: store), size: NSSize(width: 640, height: 620), scheme: .light,
            name: "settings")
        XCTAssertTrue(store.pages.isEmpty)
    }

    @MainActor
    private func render<V: View>(_ view: V, size: NSSize, scheme: ColorScheme, name: String) async throws {
        let host = NSHostingView(
            rootView: view.environment(\.colorScheme, scheme).frame(width: size.width, height: size.height)
                .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.appearance = NSAppearance(named: scheme == .light ? .aqua : .darkAqua)
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(180))
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(host.fittingSize.width.isFinite)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(NSApplication.shared.isActive)
        if let path = ProcessInfo.processInfo.environment["AVEN_ESSENTIAL_RENDERS"] {
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent(name + ".png"))
        }
    }
}
