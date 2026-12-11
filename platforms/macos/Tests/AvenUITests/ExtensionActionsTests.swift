import AppKit
import AvenBridge
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class ExtensionActionsTests: XCTestCase {
    @MainActor
    func testPinnedActionUsesSidebarVisibilityWithoutMovingTheAddressLayout() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        let id = String(repeating: "a", count: 32)
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.black.setFill()
            rect.fill()
            return true
        }
        page.extensionActions = [["id": id, "name": "Fixture", "enabled": true, "icon": icon]]
        store.pages[tab.id] = page
        store.updateProfilePreferences(store.selectedProfileID) { $0.toggleExtensionPin(id, availableIDs: [id]) }
        for hovered in [false, true] {
            let host = NSHostingView(
                rootView: PinnedExtensionActions(store: store)
                    .environment(\.sidebarControlsVisible, hovered)
                    .transaction { $0.disablesAnimations = true }
                    .background(.white))
            XCTAssertEqual(host.fittingSize, NSSize(width: 26, height: 28))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            host.layoutSubtreeIfNeeded()
            let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            let color = try XCTUnwrap(
                image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            XCTAssertEqual(color.redComponent, hovered ? 0 : 1, accuracy: 0.01)
        }
    }

    @MainActor
    func testNativePopupContentStaysInsideItsClickRegionAfterResizing() async throws {
        let popup = Popup()
        let presentation = Presentation()
        let window = AvenPopoverWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 700),
            styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: PopupFixture(popup: popup, presentation: presentation))
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.contentView = nil; window.close() }
        for (index, size) in [
            NSSize(width: 360, height: 400), NSSize(width: 380, height: 580),
            NSSize(width: 380, height: 580),
        ].enumerated() {
            popup.preferredSize = size
            popup.nativeView.frame = NSRect(origin: .zero, size: size)
            popup.stateChanged?()
            if index == 2 { window.setContentSize(NSSize(width: 300, height: 260)) }
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            let region = try XCTUnwrap(window.popoverRegion)
            let content = popup.nativeView.convert(popup.nativeView.bounds, to: nil)
            let hitRegion = region.convert(region.bounds, to: nil)
            XCTAssertTrue(
                hitRegion.insetBy(dx: -1, dy: -1).contains(content),
                "Native content must remain in the popup region: \(content), \(hitRegion)")
            let click = popup.button.convert(NSPoint(x: popup.button.bounds.midX, y: popup.button.bounds.midY), to: nil)
            let down = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: click,
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
            let up = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: .leftMouseUp, location: click,
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 0))
            window.postEvent(up, atStart: true)
            window.sendEvent(down)
            XCTAssertTrue(presentation.isPresented, "An inside click must not dismiss native content")
            XCTAssertEqual(popup.clicks, index + 1, "The native popup button must receive its click")
        }
        let outside = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        window.sendEvent(outside)
        XCTAssertFalse(presentation.isPresented, "An outside click must still dismiss the popup")
    }

    @MainActor private final class Popup: NSObject, AVExtensionPopup {
        let nativeView = NSView()
        var preferredSize = NSSize(width: 360, height: 400)
        let title = "Aven native popup fixture"
        var closed = false
        var stateChanged: (() -> Void)?
        let button = NSButton(title: "Popup action", target: nil, action: nil)
        var clicks = 0
        override init() {
            super.init()
            button.target = self; button.action = #selector(clicked)
            button.frame = NSRect(x: 20, y: 20, width: 160, height: 32)
            nativeView.addSubview(button)
        }
        @objc private func clicked() { clicks += 1 }
        func setVisible(_ visible: Bool) {}
        func close() { closed = true }
    }

    @MainActor private final class Presentation: ObservableObject {
        @Published var isPresented = true
    }

    private struct PopupFixture: View {
        let popup: Popup
        @ObservedObject var presentation: Presentation
        var body: some View {
            Color.clear.frame(width: 26, height: 28)
                .avenPopover(isPresented: $presentation.isPresented) {
                    ExtensionPopupContent(popup: popup) { presentation.isPresented = false }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .avenPopoverHost()
        }
    }

    func testActionSnapshotPreservesBadgeIconAndDisabledState() throws {
        let icon = NSImage(size: NSSize(width: 20, height: 20))
        let id = String(repeating: "a", count: 32)
        let item = try XCTUnwrap(
            ExtensionActionItem([
                "id": id, "name": "Example", "title": "Run Example", "icon": icon,
                "badge": "12", "enabled": false,
            ]))
        XCTAssertEqual(item.id, id)
        XCTAssertEqual(item.title, "Run Example")
        XCTAssertTrue(item.icon === icon)
        XCTAssertEqual(item.badge, "12")
        XCTAssertFalse(item.enabled)
        let fallback = try XCTUnwrap(ExtensionActionItem(["id": id, "name": "Example"]))
        XCTAssertEqual(fallback.title, "Example")
        XCTAssertFalse(fallback.enabled)
        XCTAssertTrue(fallback.badge.isEmpty)
    }

    func testMalformedActionSnapshotsCannotCreateClickableTiles() {
        for id in ["", "abc", String(repeating: "q", count: 32), String(repeating: "é", count: 32)] {
            XCTAssertNil(ExtensionActionItem(["id": id, "name": "Example", "enabled": true]))
        }
        XCTAssertNil(ExtensionActionItem(["id": String(repeating: "a", count: 32), "name": ""]))
        XCTAssertNil(ExtensionActionItem(["id": String(repeating: "a", count: 32)]))
    }
}
