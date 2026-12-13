import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

@MainActor
final class ModuleSettingsTests: XCTestCase {
    private struct Pane: View {
        let mounted: Bool
        let scheme: ColorScheme
        let navigate: () -> Void

        var body: some View {
            ScrollView {
                VStack {
                    if mounted {
                        ModuleSettingsSections(showShortcuts: navigate)
                    }
                }
            }
            .environment(\.colorScheme, scheme)
        }
    }

    private func settle(_ page: NSView) {
        for _ in 0..<5 {
            page.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.012))
        }
    }

    func testGeneralSlot() throws {
        let example = ProcessInfo.processInfo.environment["AVEN_TEST_EXAMPLE_MODULES"] == "1"
        #if AVEN_MODULES
            try XCTSkipUnless(example, "This test exercises the public module example.")
        #else
            XCTAssertFalse(example, "The requested example did not link")
        #endif
        _ = NSApplication.shared
        var navigations = 0
        func pane(_ mounted: Bool = true, _ scheme: ColorScheme = .light) -> Pane {
            Pane(mounted: mounted, scheme: scheme) { navigations += 1 }
        }
        let page = NSHostingView(rootView: pane())
        page.sizingOptions = []
        page.frame = NSRect(x: 0, y: 0, width: 550, height: 500)
        settle(page)
        XCTAssertNil(page.window)
        #if AVEN_MODULES
            let toggle = try XCTUnwrap(page.moduleButton("Show details"))
            let action = try XCTUnwrap(page.moduleButton("Open Keyboard Shortcuts"))
            XCTAssertTrue(page.hasModuleLabel("Current appearance: Light"))
            XCTAssertEqual(toggle.state, .off)
            toggle.performClick(nil)
            settle(page)
            let detail = try XCTUnwrap(page.moduleDetail)
            let height = detail.frame.height
            page.rootView = pane(true, .dark)
            page.frame.size.width = 290
            settle(page)
            XCTAssertTrue(page.hasModuleLabel("Current appearance: Dark"))
            XCTAssertTrue(toggle === page.moduleButton("Show details"))
            XCTAssertGreaterThan(detail.frame.height, height)
            action.performClick(nil)
            settle(page)
            XCTAssertEqual(navigations, 1)
            toggle.performClick(nil)
            settle(page)
            XCTAssertNil(page.moduleDetail)
            page.rootView = pane(false)
            settle(page)
            XCTAssertFalse(toggle.isDescendant(of: page))
            XCTAssertFalse(action.isDescendant(of: page))
            page.rootView = pane()
            settle(page)
            let fresh = try XCTUnwrap(page.moduleButton("Show details"))
            XCTAssertFalse(toggle === fresh)
            XCTAssertEqual(fresh.state, .off)
            XCTAssertEqual(navigations, 1)
        #else
            XCTAssertNil(page.moduleButton("Show details"))
            XCTAssertNil(page.moduleButton("Open Keyboard Shortcuts"))
            XCTAssertEqual(navigations, 0)
        #endif
    }
}

extension NSView {
    fileprivate var moduleChildren: [NSView] {
        subviews.flatMap { [$0] + $0.moduleChildren }
    }

    fileprivate func moduleButton(_ title: String) -> NSButton? {
        moduleChildren.compactMap { $0 as? NSButton }.first { $0.title == title }
    }

    fileprivate func hasModuleLabel(_ title: String) -> Bool {
        moduleChildren.compactMap { $0 as? NSTextField }.contains { $0.stringValue == title }
    }

    fileprivate var moduleDetail: NSTextField? {
        moduleChildren.compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("This example follows") }
    }
}
