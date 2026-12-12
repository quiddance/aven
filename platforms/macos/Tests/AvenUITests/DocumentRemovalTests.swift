import AppKit
import XCTest

@testable import AvenUI

final class DocumentRemovalTests: XCTestCase {
    @MainActor
    func testFileMenuOmitsDocumentCreationWithoutPresentingAWindow() throws {
        let app = NSApplication.shared
        let menus = (app.mainMenu, app.windowsMenu, app.helpMenu)
        let policy = app.activationPolicy()
        app.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            (app.mainMenu, app.windowsMenu, app.helpMenu) = menus
            app.setActivationPolicy(policy)
            try? FileManager.default.removeItem(at: directory)
        }
        let menu = try XCTUnwrap(app.mainMenu?.items.first(where: { $0.title == "File" })?.submenu)
        XCTAssertTrue(menu.items.contains { $0.identifier?.rawValue == "newTab" })
        XCTAssertFalse(menu.items.contains { $0.identifier?.rawValue == "newDocument" })
        XCTAssertFalse(controller.window?.isVisible == true)
        XCTAssertFalse(controller.window?.isKeyWindow == true)
    }
}
