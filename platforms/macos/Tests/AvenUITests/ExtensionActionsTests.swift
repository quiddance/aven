import AppKit
import AvenBridge
import SwiftUI
import XCTest

@testable import AvenKit
@testable import AvenUI

final class ExtensionActionsTests: XCTestCase {
    @MainActor
    private func withPinnedActions(count: Int = 3, _ body: (AvenStore) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer { store.shutdown() }
        store.navigate("https://example.test")
        let tab = try XCTUnwrap(store.selectedTab)
        let page = QuickViewTestPage(tab.id.uuidString)
        let ids = ["a", "b", "c"].map { String(repeating: $0, count: 32) }
        let icon = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        page.extensionActions = ids.map { ["id": $0, "name": "Fixture", "enabled": true, "icon": icon] }
        store.pages[tab.id] = page
        let space = store.space.id
        store.updateProfilePreferences(store.selectedProfileID) { preferences in
            for id in ids.prefix(count) { preferences.toggleExtensionPin(id, in: space, availableIDs: Set(ids)) }
        }

        try body(store)
    }

    @MainActor
    private func checkToolbar(
        _ store: AvenStore, width: Int, hovered: Bool = false, presented: Bool = false,
        pins: Int, menu: Bool, line: UInt = #line
    ) throws {
        let host = NSHostingView(
            rootView: ExtensionToolbarRow(store: store, hovered: hovered, presented: presented) {
                Color.blue.frame(width: 16, height: 16)
            }
            .frame(width: CGFloat(width))
            .environment(\.sidebarControlsVisible, !hovered)
            .transaction { $0.disablesAnimations = true }
            .background(.white))
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        let scale = image.pixelsWide / width
        let y = image.pixelsHigh / 2
        let blue = try XCTUnwrap(image.colorAt(x: (width - 14) * scale, y: y))
        XCTAssertEqual(blue.blueComponent - blue.redComponent > 0.5, menu, line: line)
        let red = (0..<image.pixelsWide).filter { x in
            guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return color.redComponent - color.greenComponent > 0.6
        }
        XCTAssertEqual(red.count, pins * 16 * scale, accuracy: pins, line: line)
        for index in 0..<pins {
            let start = (5 + index * 28) * scale
            let icon = red.filter { $0 >= start && $0 < start + 16 * scale }
            XCTAssertEqual(icon.count, 16 * scale, accuracy: 1, line: line)
        }
    }

    @MainActor
    func testToolbarKeepsSinglePinBesideSidebarToggle() throws {
        try withPinnedActions(count: 1) { store in
            try checkToolbar(store, width: 82, pins: 1, menu: false)
            try checkToolbar(store, width: 82, hovered: true, pins: 1, menu: true)
            try checkToolbar(store, width: 82, presented: true, pins: 1, menu: true)
            store.pages.removeAll()
            try checkToolbar(store, width: 82, pins: 0, menu: true)
        }
        try withPinnedActions(count: 0) { store in
            try checkToolbar(store, width: 82, pins: 0, menu: true)
        }
    }

    @MainActor
    func testToolbarReservesMenuWidthAndKeepsEveryPinInPlace() throws {
        try withPinnedActions { store in
            for (width, count) in [(28, 0), (53, 0), (54, 1), (81, 1), (82, 2), (109, 2), (110, 3), (160, 3)] {
                try checkToolbar(store, width: width, pins: count, menu: count == 0)
                try checkToolbar(store, width: width, hovered: true, pins: count, menu: true)
                try checkToolbar(store, width: width, presented: true, pins: count, menu: true)
            }
        }
    }

    @MainActor
    func testPinnedActionRemainsVisibleWithoutSidebarHover() throws {
        try withPinnedActions { store in
            for (width, count) in [(57, 0), (58, 1), (85, 1), (86, 2), (113, 2), (114, 3)] {
                for hovered in [false, true] {
                    let host = NSHostingView(
                        rootView: ExtensionToolbar(store: store, permissionPending: false)
                            .frame(width: CGFloat(width))
                            .environment(\.sidebarControlsVisible, hovered)
                            .environment(\.colorScheme, hovered ? .dark : .light)
                            .transaction { $0.disablesAnimations = true }
                            .background(.white))
                    XCTAssertEqual(host.fittingSize, NSSize(width: CGFloat(width), height: 28))
                    host.frame = NSRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: image)
                    let red = (0..<image.pixelsWide).filter { x in
                        guard let color = image.colorAt(x: x, y: image.pixelsHigh / 2)?.usingColorSpace(.sRGB)
                        else { return false }
                        return color.redComponent - color.greenComponent > 0.6
                    }
                    XCTAssertEqual(red.count, count * 16 * image.pixelsWide / width, accuracy: count, "width \(width)")
                }
            }
        }
    }

    @MainActor
    func testToolbarOnlyAdmitsWholeExtensionButtons() {
        for (width, count) in [(0, 0), (25, 0), (26, 1), (53, 1), (54, 2), (81, 2), (82, 3)] {
            XCTAssertEqual(ExtensionToolbarLayout.capacity(width: CGFloat(width)), count)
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
