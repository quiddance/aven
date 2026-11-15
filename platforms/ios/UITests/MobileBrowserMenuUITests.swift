import AvenCore
import XCTest

final class MobileBrowserMenuUITests: XCTestCase {
    @MainActor
    func testNativeBrowserMenuRespectsPageAndAddressEditor() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        func item(_ title: String) -> XCUIElement {
            system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        item("New Tab…").tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("http://127.0.0.1:8769/keyboard-focus.html")
        app.buttons["Submit Address"].tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Keyboard focus fixture"].waitForExistence(timeout: 10))

        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        attachScreenshot("Browser menu on a live page")

        let back = item("Go Back")
        let find = item("Find…")
        XCTAssertTrue(back.exists, "Show unavailable commands alongside available commands.")
        XCTAssertFalse(back.isEnabled)
        XCTAssertTrue(find.isEnabled)
        find.tap()
        let nativeFind = app.searchFields["find.searchField"]
        XCTAssertTrue(nativeFind.waitForExistence(timeout: 5))
        app.buttons["find.doneButton"].tap()

        let note = page.textFields.firstMatch
        XCTAssertTrue(note.exists)
        note.tap()
        note.typeText("intact")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        find.tap()
        XCTAssertTrue(nativeFind.waitForExistence(timeout: 3))
        app.buttons["find.doneButton"].tap()
        XCTAssertEqual(note.value as? String, "intact")

        revealMenu(in: app)
        browser.tap()
        item("New Tab…").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("draft")
        XCTAssertEqual(field.value as? String, "draft")
        XCTAssertFalse(nativeFind.exists)
        app.buttons["Cancel"].tap()

        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        XCTAssertTrue(find.isEnabled)
        XCTAssertEqual(note.value as? String, "intact")
    }

    @MainActor
    func testDisablingNewTabShortcutKeepsTheMenuAction() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        workspace.mobileShortcutOverrides = ["newTab": ShortcutOverride(binding: nil)]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        let newTab = system.buttons["New Tab…"]
        XCTAssertTrue(newTab.isEnabled)
        newTab.tap()
        XCTAssertTrue(app.textFields["address-input"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func revealMenu(in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.001))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.02, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
