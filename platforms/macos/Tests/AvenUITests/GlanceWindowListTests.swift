import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class GlanceWindowListTests: XCTestCase {
    @MainActor
    func testHiddenGlanceRegistersCurrentTitleAndHonorsMenuExclusion() throws {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        app.setActivationPolicy(.prohibited)
        let menu = app.windowsMenu
        app.windowsMenu = NSMenu(title: "Window")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        let session = GlanceSession(
            record: GlanceRecord(
                url: try XCTUnwrap(URL(string: "https://fixture.test")), title: "First page",
                profileID: store.space.profileID),
            quickView: false, lifecycle: store.auxiliarySessions)
        let controller = GlanceWindowController(session: session, coordinator: coordinator)
        let window = try XCTUnwrap(controller.window)
        defer {
            NSApp.removeWindowsItem(window)
            window.close()
            coordinator.shutdown()
            store.shutdown()
            app.windowsMenu = menu
            app.setActivationPolicy(policy)
            try? FileManager.default.removeItem(at: directory)
        }
        controller.updateWindowTitle()
        XCTAssertEqual(window.title, "First page — Glance")
        XCTAssertTrue(app.windowsMenu?.items.contains { $0.title == window.title } == true)
        session.record.title = "Second page"
        controller.updateWindowTitle()
        XCTAssertEqual(window.title, "Second page — Glance")
        XCTAssertFalse(app.windowsMenu?.items.contains { $0.title == "First page — Glance" } == true)
        NSApp.removeWindowsItem(window)
        window.isExcludedFromWindowsMenu = true
        window.title = "Locked Private Space"
        session.record.title = "Sensitive page"
        controller.updateWindowTitle()
        XCTAssertEqual(window.title, "Locked Private Space")
        XCTAssertFalse(app.windowsMenu?.items.contains { $0.title.contains("Sensitive") } == true)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isKeyWindow)
    }
}
