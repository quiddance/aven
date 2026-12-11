import AppKit
import AvenKit
import XCTest

@testable import AvenUI

final class GlanceHeaderLayoutTests: XCTestCase {
    @MainActor
    func testTrafficLightsRemainCenteredInTheirHiddenHeaderAfterResize() async throws {
        let app = NSApplication.shared
        let policy = app.activationPolicy()
        app.setActivationPolicy(.prohibited)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = AvenStore(engine: nil, stateURL: directory.appendingPathComponent("workspace.json"))
        let coordinator = GlanceCoordinator(store: store, registerGlobalShortcut: false)
        let session = GlanceSession(
            record: GlanceRecord(
                url: try XCTUnwrap(URL(string: "https://fixture.test")), title: "Fixture",
                profileID: store.space.profileID),
            quickView: false, lifecycle: store.auxiliarySessions)
        let controller = GlanceWindowController(session: session, coordinator: coordinator)
        let window = try XCTUnwrap(controller.window)
        defer {
            window.contentView = nil
            window.close()
            coordinator.shutdown()
            store.shutdown()
            app.setActivationPolicy(policy)
            try? FileManager.default.removeItem(at: directory)
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for size in [
            NSSize(width: 800, height: 620), NSSize(width: 480, height: 360), NSSize(width: 1100, height: 700),
        ] {
            window.setContentSize(size)
            try await Task.sleep(for: .milliseconds(30))
            let content = try XCTUnwrap(window.contentView)
            content.layoutSubtreeIfNeeded()
            let controls = try XCTUnwrap(descendants(content).compactMap { $0 as? WindowControlsView }.first)
            let buttons = controls.subviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 3)
            for (index, type) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                let original = try XCTUnwrap(window.standardWindowButton(type))
                let button = buttons[index]
                let visibleCopies = descendants(try XCTUnwrap(content.superview)).compactMap { $0 as? NSButton }
                    .filter {
                        $0.target === button.target && $0.action == button.action && !$0.isHiddenOrHasHiddenAncestor
                    }
                XCTAssertEqual(visibleCopies.count, 1)
                XCTAssertFalse(button.isHidden)
                XCTAssertTrue(button.target === original.target)
                XCTAssertEqual(button.action, original.action)
                XCTAssertEqual(button.frame.midY, controls.bounds.midY, accuracy: 0.5)
            }
            XCTAssertFalse(window.isVisible)
            XCTAssertFalse(window.isKeyWindow)
            XCTAssertFalse(app.isActive)
        }
    }
}
