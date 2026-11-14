import AppKit
import SwiftUI
import XCTest

@testable import AvenUI

final class OnboardingTests: XCTestCase {
    @MainActor
    func testFirstRunKeepsBrowserHiddenThroughReopenAndDefersExternalLinks() throws {
        let application = NSApplication.shared
        let menus = (application.mainMenu, application.windowsMenu, application.helpMenu)
        let state = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let controller = AvenWindowController(engine: nil, stateURL: state.appendingPathComponent("workspace.json"))
        defer {
            controller.shutdown()
            (application.mainMenu, application.windowsMenu, application.helpMenu) = menus
            try? FileManager.default.removeItem(at: state)
        }
        let browser = try XCTUnwrap(controller.window)
        controller.store.updatePreferences { $0.externalLinksInGlance = false }
        controller.presentAtLaunch()
        let setup = try XCTUnwrap(application.windows.first { $0.title == "Getting Started with Aven" && $0.isVisible })
        let content = try XCTUnwrap(setup.contentView as? NSHostingView<OnboardingView>)
        XCTAssertTrue(content.safeAreaRegions.isEmpty)
        XCTAssertEqual(content.bounds.size, OnboardingView.windowSize)
        XCTAssertFalse(browser.isVisible)
        XCTAssertTrue(controller.store.onboardingIntroPresented)

        controller.store.onboardingIntroPresented = false
        controller.showFrontWindow()
        let link = try XCTUnwrap(URL(string: "https://onboarding.example/"))
        controller.openExternal(link, flags: [])
        XCTAssertTrue(setup.isVisible)
        XCTAssertFalse(browser.isVisible)
        XCTAssertTrue(controller.store.space.tabs.isEmpty)

        try controller.store.completeOnboarding()
        controller.finishOnboarding()
        XCTAssertFalse(setup.isVisible)
        XCTAssertTrue(browser.isVisible)
        XCTAssertEqual(controller.store.space.tabs.first?.url, link)

        let help = try XCTUnwrap(application.helpMenu)
        let gettingStarted = help.indexOfItem(withTitle: "Getting Started with Aven…")
        XCTAssertGreaterThanOrEqual(gettingStarted, 0)
        if gettingStarted >= 0 { help.performActionForItem(at: gettingStarted) }
        XCTAssertTrue(controller.store.onboardingPresented)
        XCTAssertFalse(browser.isVisible)
        controller.finishOnboarding()
        XCTAssertTrue(browser.isVisible)
    }

    func testDetectionChecksOnlySupportedApplicationIdentifiers() {
        var identifiers = [String]()
        let zen = URL(fileURLWithPath: "/Applications/Zen.app")
        let safari = URL(fileURLWithPath: "/Applications/Safari.app")
        let result = ImportBrowser.installed { identifier in
            identifiers.append(identifier)
            return ["app.zen-browser.zen": zen, "com.apple.Safari": safari][identifier]
        }
        XCTAssertEqual(result, [.zen: zen, .safari: safari])
        XCTAssertEqual(
            Set(identifiers),
            [
                "company.thebrowser.Browser", "app.zen-browser.zen", "com.apple.Safari", "org.mozilla.firefox",
                "com.google.Chrome",
            ])
        XCTAssertEqual(identifiers.count, 5)
    }
}
