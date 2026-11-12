import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class SettingsWindowTests: XCTestCase {
    @MainActor
    func testFixedWindowKeepsItsFrameAndContentWhenSelectingPanes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let controller = SettingsWindowController(
            store: store, updates: BrowserUpdates(distribution: false), openGlance: {})
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        XCTAssertFalse(window.styleMask.contains(.resizable))
        XCTAssertEqual(window.contentMinSize, window.contentMaxSize)
        XCTAssertEqual(window.titleVisibility, .hidden)
        controller.showWindow(nil)
        let frame = window.frame
        XCTAssertEqual(frame.size, window.contentMinSize)

        for section in SettingsSection.allCases {
            controller.select(section)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            window.displayIfNeeded()
            XCTAssertTrue(window.contentView === content)
            XCTAssertEqual(window.frame, frame, "Selecting \(section.rawValue) changed the Settings frame")
        }
    }

    @MainActor
    func testCenteringUsesTheFullDisplayIncludingItsOrigin() {
        let screen = NSRect(x: -1920, y: 120, width: 1920, height: 1080)
        let size = NSSize(width: 880, height: 670)
        let origin = SettingsWindowController.centeredOrigin(for: size, in: screen)
        XCTAssertEqual(origin, NSPoint(x: -1400, y: 325))
    }
}
