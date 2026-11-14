import XCTest

final class CompactChromeTests: XCTestCase {
    @MainActor
    func testCompactChromeCollapsesToHostnameAndExpands() throws {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        let referenceFrame = app.frame
        try XCTSkipIf(address.frame.midY < referenceFrame.midY, "This test exercises the compact bottom toolbar.")
        address.tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("http://127.0.0.1:8769/scroll-chrome.html?feature=fixture")
        app.buttons["Submit Address"].tap()

        let page = app.webViews.firstMatch
        let heading = page.staticTexts["Scroll fixture"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(address.frame.midY, page.frame.midY)

        let badge = app.buttons["collapsed-browser-address"]
        page.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "Downward scrolling should compact the address bar.")
        XCTAssertEqual(badge.value as? String, "127.0.0.1", "The badge should expose only the site’s hostname.")
        XCTAssertFalse(address.exists)

        page.swipeDown()
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Upward scrolling should expand the address bar.")
        page.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        badge.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Tapping the hostname should expand the toolbar.")
        XCTAssertFalse(field.exists, "One tap expands the toolbar without opening the command bar.")
    }
}
