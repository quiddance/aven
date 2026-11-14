import XCTest

final class BrowserTests: XCTestCase {
    @MainActor
    func testNavigationAndPrivateWorkspace() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["Address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        let field = app.textFields["Search or enter a URL"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.clearAndType("http://127.0.0.1:8769/first.html")
        app.buttons["Submit Address"].tap()
        let firstLink = app.links["Second fixture page"]
        XCTAssertTrue(firstLink.waitForExistence(timeout: 15), "First fixture did not load")
        firstLink.tap()
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
        app.buttons["Back"].tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 10))
        app.buttons["Page Actions"].tap()
        app.buttons["Private Browsing"].tap()
        XCTAssertTrue(app.staticTexts["Private Browsing"].waitForExistence(timeout: 5))
        XCTAssertFalse(firstLink.exists)
        app.buttons["Page Actions"].tap()
        app.buttons["Exit Private Browsing"].tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 5))

        let sidebar = app.buttons["Sidebar"]
        if app.buttons["Spaces"].exists == false { sidebar.tap() }
        let newTab = app.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5), "Sidebar did not show New Tab")
        newTab.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "New Tab did not open the command bar")
        field.clearAndType("http://127.0.0.1:8769/second.html")
        app.buttons["Submit Address"].tap()
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
    }
}

private extension XCUIElement {
    func clearAndType(_ text: String) {
        tap()
        if let current = value as? String, current != placeholderValue {
            typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        typeText(text)
    }
}
