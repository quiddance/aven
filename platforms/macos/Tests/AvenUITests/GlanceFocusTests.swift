import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class GlanceFocusTests: XCTestCase {
    @MainActor
    func testGlanceRoutingKeepsBrowserHiddenAndReusesItsOwnedWindow() async throws {
        let app = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        let browser = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled],
            backing: .buffered, defer: false)
        browser.isReleasedWhenClosed = false
        coordinator.mainWindow = browser
        var mainRequests = 0
        coordinator.showMain = { mainRequests += 1 }
        defer {
            coordinator.shutdown()
            store.shutdown()
            browser.close()
            try? FileManager.default.removeItem(at: directory)
        }
        coordinator.open()
        let session = try XCTUnwrap(coordinator.sessions.values.first)
        let glance = try XCTUnwrap(app.windows.first { ($0.delegate as? GlanceWindowController)?.session === session })
        XCTAssertTrue(glance.isVisible)
        XCTAssertEqual(mainRequests, 0)
        XCTAssertEqual(glance.collectionBehavior, [.fullScreenAuxiliary, .moveToActiveSpace])
        browser.orderOut(nil)
        store.updatePreferences { $0.externalLinksInGlance = true }
        let url = try XCTUnwrap(URL(string: "https://glance.example/test"))
        coordinator.openExternal(url)
        let external = try XCTUnwrap(coordinator.sessions.values.first { $0.record.url == url })
        let externalWindow = try XCTUnwrap(
            app.windows.first {
                ($0.delegate as? GlanceWindowController)?.session === external
            })
        XCTAssertTrue(externalWindow.isVisible)
        XCTAssertFalse(browser.isVisible)
        externalWindow.miniaturize(nil)
        coordinator.openExternal(url)
        XCTAssertFalse(externalWindow.isMiniaturized)
        XCTAssertEqual(coordinator.sessions.count, 2)
        XCTAssertTrue(externalWindow.isVisible)
        XCTAssertEqual(mainRequests, 0)
        store.onboardingPresented = true
        coordinator.open()
        XCTAssertEqual(coordinator.sessions.count, 2)
        XCTAssertFalse(browser.isVisible)
        XCTAssertEqual(mainRequests, 0)
    }
}
