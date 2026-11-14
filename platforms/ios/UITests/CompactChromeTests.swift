import XCTest

final class CompactChromeTests: XCTestCase {
    @MainActor
    func testCompactChromeCollapsesToHostnameAndExpands() throws {
        try verifyCompactChrome(orientation: .portrait)
    }

    @MainActor
    func testLandscapePhoneChromeCollapsesAndExpandsAtTheBottom() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .phone, "This test exercises the landscape phone shell.")
        try verifyCompactChrome(orientation: .landscapeLeft)
    }

    @MainActor
    func testRegularWidthPadKeepsDockedAddressWhenScrolling() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This test exercises the docked iPad shell.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchFixture()
        let address = app.buttons["browser-address"]
        let page = app.webViews.firstMatch
        XCTAssertLessThan(address.frame.midX, page.frame.minX)
        page.swipeUp()
        let advanced = NSPredicate { _, _ in
            page.staticTexts["Second section"].isHittable || page.staticTexts["Third section"].isHittable
        }
        expectation(for: advanced, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        XCTAssertLessThan(address.frame.midX, page.frame.minX)
        XCTAssertFalse(app.buttons["collapsed-browser-address"].exists)
    }

    @MainActor
    private func verifyCompactChrome(orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchFixture()
        let address = app.buttons["browser-address"]
        let referenceFrame = app.frame
        if UIDevice.current.userInterfaceIdiom == .pad {
            try XCTSkipIf(address.frame.midY < referenceFrame.midY, "This test exercises the compact bottom toolbar.")
        }
        if orientation.isLandscape { XCTAssertGreaterThan(referenceFrame.width, referenceFrame.height) }

        let page = app.webViews.firstMatch
        let expandedHeight = page.frame.height
        XCTAssertGreaterThan(address.frame.midY, page.frame.midY)
        attachScreenshot("Expanded bottom toolbar")

        let badge = app.buttons["collapsed-browser-address"]
        page.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "Downward scrolling should compact the address bar.")
        XCTAssertEqual(badge.value as? String, "127.0.0.1", "The badge should expose only the site’s hostname.")
        XCTAssertGreaterThanOrEqual(badge.frame.height, 44)
        XCTAssertLessThan(badge.frame.width, referenceFrame.width / 2)
        let gainedSpace = NSPredicate { _, _ in page.frame.height >= expandedHeight + 20 }
        expectation(for: gainedSpace, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(address.exists)
        attachScreenshot("Collapsed hostname capsule")

        page.swipeDown()
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Upward scrolling should expand the address bar.")
        page.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        badge.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5), "Tapping the hostname should expand the toolbar.")
        XCTAssertFalse(app.textFields["address-input"].exists)
    }

    @MainActor
    private func launchFixture() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("http://127.0.0.1:8769/scroll-chrome.html?feature=fixture")
        app.buttons["Submit Address"].tap()
        let heading = app.webViews.firstMatch.staticTexts["Scroll fixture"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
