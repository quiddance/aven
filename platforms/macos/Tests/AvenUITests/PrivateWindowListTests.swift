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
        let fixtureMenu = menu ?? NSMenu(title: "Window")
        app.windowsMenu = fixtureMenu
        app.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            app.windowsMenu = menu
            app.setActivationPolicy(policy)
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = AvenWindowController(
            engine: nil, privateProfile: AvenProfile(name: "Fixture"),
            stateURL: directory.appendingPathComponent("workspace.json"))
        defer { controller.shutdown() }
        let original = try XCTUnwrap(controller.window)
        let window = HiddenWindow(
            contentRect: original.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = original.title
        window.isExcludedFromWindowsMenu = false
        controller.window = window
        original.contentView = nil
        original.close()
        // A private controller inherits the regular Window menu, including its commands.
        func titles() throws -> [String] {
            let active = try XCTUnwrap(app.windowsMenu)
            XCTAssertTrue(active === fixtureMenu)
            return active.items.filter { !$0.isSeparatorItem }.map(\.title)
        }
        let commands = try titles()
        let genericTitle = "Aven — Private Browsing"
        XCTAssertFalse(commands.contains(genericTitle))
        controller.store.navigate("https://private.example.test/sensitive")
        XCTAssertEqual(controller.store.selectedTab?.url.path, "/sensitive")
        controller.showWindow(nil)
        XCTAssertEqual(try titles(), commands + [genericTitle])
        controller.showFrontWindow()
        XCTAssertEqual(try titles(), commands + [genericTitle])
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
        controller.shutdown()
        XCTAssertEqual(try titles(), commands)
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
