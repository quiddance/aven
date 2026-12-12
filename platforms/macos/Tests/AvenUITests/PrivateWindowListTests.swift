import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class PrivateWindowListTests: XCTestCase {
    @MainActor
    func testPrivateWindowPresentationRegistersGenericTitleAndShutdownRemovesIt() throws {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        let menu = app.windowsMenu
        app.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(
            engine: nil, privateProfile: AvenProfile(name: "Fixture"),
            stateURL: directory.appendingPathComponent("workspace.json"))
        let original = try XCTUnwrap(controller.window)
        let window = HiddenWindow(
            contentRect: original.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = original.title
        window.isExcludedFromWindowsMenu = false
        controller.window = window
        original.contentView = nil
        original.close()
        let fixtureMenu = NSMenu(title: "Window")
        app.windowsMenu = fixtureMenu
        defer {
            controller.shutdown()
            app.windowsMenu = menu
            app.setActivationPolicy(policy)
            try? FileManager.default.removeItem(at: directory)
        }
        controller.store.navigate("https://private.example.test/sensitive")
        controller.showWindow(nil)
        XCTAssertEqual(app.windowsMenu?.items.map(\.title), ["Aven — Private Browsing"])
        controller.showFrontWindow()
        XCTAssertEqual(app.windowsMenu?.items.map(\.title), ["Aven — Private Browsing"])
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
        controller.shutdown()
        XCTAssertTrue(app.windowsMenu?.items.isEmpty == true)
    }

    @MainActor
    private final class HiddenWindow: NSWindow {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }

        override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
            if place == .out { super.order(place, relativeTo: otherWin) }
        }
    }
}
