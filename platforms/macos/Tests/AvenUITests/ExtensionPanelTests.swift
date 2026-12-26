import AppKit
import AvenBridge
import AvenKit
import SwiftUI
import XCTest
@testable import AvenUI

@MainActor final class ExtensionPanelTests: XCTestCase {
    private final class Panel: NSObject, AVExtensionPopup {
        let nativeView = NSView()
        let preferredSize = NSSize(width: 800, height: 600)
        let title = "Untrusted document title"
        let sidePanel = true
        var closed = false
        var stateChanged: (() -> Void)?
        func close() { closed = true; stateChanged?() }
        func setVisible(_ visible: Bool) {}
    }

    private func fixture() throws -> (AvenStore, QuickViewTestPage, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: root.appendingPathComponent("workspace.json"))
        store.navigate("https://example.test")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        store.pages[tab.id] = page
        return (store, page, root)
    }

    func testAPIOpenIsIdempotentAndCloseRequiresOwningViewAndPage() async throws {
        let (store, page, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let view = Panel()
        let other = Panel()
        let stale = QuickViewTestPage(page.identifier)
        func request(_ view: Panel, _ id: String, _ page: AVPage, open: Bool = true) -> Bool {
            store.routeExtensionPanel(view, id: id, name: "Installed name", page: page, open: open)
        }
        XCTAssertTrue(request(view, "one", page))
        XCTAssertTrue(request(view, "one", page))
        XCTAssertFalse(view.closed)
        XCTAssertEqual(store.extensionPanel?.name, "Installed name")
        XCTAssertFalse(request(other, "two", stale))
        XCTAssertFalse(request(view, "two", page, open: false))
        XCTAssertFalse(request(other, "one", page, open: false))
        XCTAssertFalse(request(view, "one", stale, open: false))
        XCTAssertTrue(store.extensionPanel?.view === view)
        XCTAssertTrue(request(view, "one", page, open: false))
        XCTAssertNil(store.extensionPanel)
        XCTAssertFalse(view.closed)
        XCTAssertTrue(request(other, "two", page))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertTrue(view.closed)
        XCTAssertTrue(store.extensionPanel?.view === other)
        XCTAssertFalse(request(view, "one", page))
        XCTAssertTrue(store.extensionPanel?.view === other)
    }

    func testToggleReplaceAndFocus() async throws {
        let (store, page, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        var focuses = 0
        page.onFocus = { focuses += 1 }
        let first = Panel()
        store.toggleExtensionPanel(first, id: "one", name: "One", from: target)
        XCTAssertTrue(store.extensionPanel?.view === first)
        let stale = first.stateChanged
        let second = Panel()
        store.toggleExtensionPanel(second, id: "two", name: "Two", from: target)
        stale?()
        await Task.yield()
        XCTAssertTrue(first.closed)
        XCTAssertTrue(store.extensionPanel?.view === second)
        XCTAssertEqual(focuses, 0)
        let repeatAction = Panel()
        store.toggleExtensionPanel(repeatAction, id: "two", name: "Two", from: target)
        XCTAssertNil(store.extensionPanel)
        XCTAssertTrue(second.closed && repeatAction.closed)
        XCTAssertEqual(focuses, 1)
    }

    func testNativeCloseReplacementAndLateResult() async throws {
        let (store, page, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let disabled = Panel()
        store.toggleExtensionPanel(disabled, id: "one", name: "One", from: target)
        disabled.close()
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertNil(store.extensionPanel)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "One", from: target)
        page.url = URL(string: "https://example.test/updated")
        store.reconcileExtensionPanel()
        XCTAssertFalse(panel.closed)
        let tab = try XCTUnwrap(store.selectedTab)
        store.pages[tab.id] = QuickViewTestPage(tab.id.uuidString)
        XCTAssertTrue(panel.closed)
        let late = Panel()
        store.toggleExtensionPanel(late, id: "one", name: "One", from: target)
        XCTAssertTrue(late.closed)
        XCTAssertNil(store.extensionPanel)
    }

    func testTabSwitchAndShutdown() throws {
        let (store, _, root) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "One", from: target)
        store.navigate("https://other.test")
        XCTAssertTrue(panel.closed)
        XCTAssertNil(store.extensionPanel)
        store.selectTab(target.tab)
        let next = Panel()
        store.toggleExtensionPanel(next, id: "one", name: "One", from: target)
        XCTAssertTrue(store.extensionPanel?.view === next)
        store.shutdown()
        XCTAssertTrue(next.closed)
    }

    func testPanelSurvivesBackgroundTabAndRetiresAfterForegroundCallback() async throws {
        let (store, _, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "One", from: target)
        func open(foreground: Bool) {
            store.didCreatePage(
                QuickViewTestPage(UUID().uuidString), profile: target.profile.uuidString,
                opener: target.tab.uuidString, foreground: foreground)
        }
        open(foreground: false)
        XCTAssertTrue(store.extensionPanel?.view === panel)
        open(foreground: true)
        XCTAssertNil(store.extensionPanel)
        XCTAssertFalse(panel.closed)
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertTrue(panel.closed)
    }

    func testOnlyTheWindowHostingTheLivePageCanKeepAPanel() throws {
        let (store, livePage, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let group = RegularWindows(primary: store)
        let other = store.makeRegularWindowStore()
        group.add(other)
        defer { group.remove(other) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "One", from: target)
        group.activate(other)
        other.navigate("https://another.example")
        XCTAssertFalse(panel.closed)
        other.selectTab(target.tab)
        XCTAssertTrue(other.pageForDisplay(target.tab) === livePage)
        XCTAssertTrue(panel.closed)
        XCTAssertNil(store.extensionPanelTarget)
        let late = Panel()
        store.toggleExtensionPanel(late, id: "one", name: "One", from: target)
        XCTAssertTrue(late.closed)
        let second = Panel()
        let secondTarget = try XCTUnwrap(other.extensionPanelTarget)
        other.toggleExtensionPanel(second, id: "one", name: "One", from: secondTarget)
        XCTAssertFalse(second.closed)
        group.activate(store)
        XCTAssertTrue(second.closed)
        XCTAssertNil(other.extensionPanelTarget)
        XCTAssertEqual(store.extensionPanelTarget, target)
    }

    func testLockedPageAndLibraryCannotRetainAPanel() throws {
        let (store, page, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "One", from: target)
        page.accessLocked = true
        store.reconcileExtensionPanel()
        XCTAssertTrue(panel.closed)
        XCTAssertNil(store.extensionPanelTarget)
        page.accessLocked = false
        let next = Panel()
        store.toggleExtensionPanel(next, id: "one", name: "One", from: target)
        XCTAssertTrue(store.extensionPanel?.view === next)
        store.librarySection = .archived
        XCTAssertTrue(next.closed)
        XCTAssertNil(store.extensionPanel)
    }

    func testDockFitsRegularAndNarrowContentWithoutPopupSizing() throws {
        let (store, _, root) = try fixture()
        defer { store.shutdown(); try? FileManager.default.removeItem(at: root) }
        let target = try XCTUnwrap(store.extensionPanelTarget)
        let panel = Panel()
        store.toggleExtensionPanel(panel, id: "one", name: "Example extension", from: target)
        let label = NSTextField(labelWithString: "Extension content")
        label.frame.origin = NSPoint(x: 20, y: 20)
        label.sizeToFit()
        panel.nativeView.addSubview(label)
        let host = NSHostingView(
            rootView: ExtensionPanelLayout(store: store) {
                ZStack {
                    Color(nsColor: .controlBackgroundColor)
                    Text("Web page").foregroundStyle(.secondary)
                }
            })
        for (width, height) in [(1000, 600), (400, 530), (560, 520), (750, 610)] {
            host.frame = NSRect(x: 0, y: 0, width: width, height: height)
            host.layoutSubtreeIfNeeded()
            if let directory = ProcessInfo.processInfo.environment["AVEN_PANEL_RENDER"] {
                let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: image)
                let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("panel-\(width).png"))
            }
            let frame = panel.nativeView.convert(panel.nativeView.bounds, to: host)
            XCTAssertTrue(panel.nativeView.isDescendant(of: host))
            XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(frame))
            XCTAssertGreaterThan(frame.width, 200)
            XCTAssertGreaterThan(frame.height, 160)
            if width >= 560 {
                XCTAssertGreaterThanOrEqual(frame.minX, 290)
            } else {
                XCTAssertLessThan(frame.height, 280)
            }
        }
    }
}
