import XCTest

final class BrowserTests: XCTestCase {
    @MainActor
    func testNavigationAndPrivateWorkspace() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        open("first.html?write", in: app)
        XCTAssertTrue(app.webViews.staticTexts["WebKit renderer"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].exists)
        let firstLink = app.links["Second fixture page"]
        XCTAssertTrue(firstLink.waitForExistence(timeout: 15), "First fixture did not load")
        firstLink.tap()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 10))
        let back = app.buttons["Back"]
        let goBack = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [goBack], timeout: 10), .completed, "History did not enable Back")
        back.tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 10), "Back should restore the first page")
        address.tap()
        XCTAssertTrue(app.textFields["address-input"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Forward"].isEnabled, "Cancelling the command bar should retain live history")
        app.buttons["Reload"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 10))
        app.buttons["Page Actions"].tap()
        app.buttons["Private Browsing"].tap()
        XCTAssertTrue(app.staticTexts["Private Browsing"].waitForExistence(timeout: 5))
        XCTAssertFalse(firstLink.exists)
        open("first.html", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.staticTexts["Regular cookie"].exists)
        app.buttons["Page Actions"].tap()
        app.buttons["Exit Private Browsing"].tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].exists)

        let sidebar = app.buttons["Sidebar"]
        if app.buttons["Spaces"].exists == false { sidebar.tap() }
        let newTab = app.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5), "Sidebar did not show New Tab")
        open("second.html", in: app, from: newTab)
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testTouchingWebContentSelectsTheSplitPane() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        open("second.html", in: app)
        let field = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.buttons["Page Actions"].tap()
        open("first.html", in: app, from: app.buttons["Add Split"])
        let address = app.buttons["browser-address"]
        let first = NSPredicate(format: "value ENDSWITH %@", "first.html")
        expectation(for: first, evaluatedWith: address)
        waitForExpectations(timeout: 10)

        field.tap()
        field.typeText("Keep this text")
        XCTAssertEqual(field.value as? String, "Keep this text")
        let second = NSPredicate(format: "value ENDSWITH %@", "second.html")
        expectation(for: second, evaluatedWith: address)
        waitForExpectations(timeout: 10)
    }

    @MainActor
    private func open(_ path: String, in app: XCUIApplication, from button: XCUIElement? = nil) {
        (button ?? app.buttons["browser-address"]).tap()
        let field = app.textFields["address-input"]
        guard field.waitForExistence(timeout: 5) else {
            XCTFail("The address field did not appear for \(path)")
            return
        }
        field.clearAndType("http://127.0.0.1:8769/\(path)")
        app.buttons["Submit Address"].tap()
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
