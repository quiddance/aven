import XCTest

final class MobileEdgesTests: XCTestCase {
    @MainActor
    func testPhoneSafeWebControlsAndKeyboardWithEdgeSurfaces() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "This test exercises compact phone chrome.")
        XCUIDevice.shared.orientation = .portrait
        let app = launchFixture()
        let page = app.webViews.firstMatch
        let top = page.buttons["Top edge"]
        XCTAssertTrue(top.isHittable)
        XCTAssertGreaterThanOrEqual(top.frame.minY, page.frame.minY)
        let address = app.buttons["browser-address"]
        assertBottomControl(page, label: "Bottom edge", before: address)
        top.tap()
        XCTAssertTrue(page.buttons["Top edge tapped"].exists)
        attach("Expanded edge surfaces")

        page.swipeUp()
        let badge = app.buttons["collapsed-browser-address"]
        XCTAssertTrue(badge.waitForExistence(timeout: 7))
        assertBottomControl(page, label: "Bottom edge", before: badge)
        page.buttons["Bottom edge"].tap()
        XCTAssertTrue(page.buttons["Bottom edge tapped"].exists)
        attach("Collapsed edge surfaces")

        badge.tap()
        app.buttons["Sidebar"].tap()
        XCTAssertTrue(app.buttons["Close Sidebar"].waitForExistence(timeout: 5))
        XCTAssertFalse(page.buttons["Bottom edge tapped"].exists)
        attach("Drawer edges")
        app.buttons["Close Sidebar"].tap()
        XCTAssertTrue(page.buttons["Bottom edge tapped"].waitForExistence(timeout: 5))

        page.swipeDown()
        let field = page.textFields["Page input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let restingY = field.frame.midY
        field.tap()
        field.typeText("Safe web input")
        XCTAssertEqual(field.value as? String, "Safe web input")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertLessThan(field.frame.midY, restingY - 50)
        XCTAssertLessThanOrEqual(field.frame.maxY, app.keyboards.firstMatch.frame.minY)
        attach("Keyboard-safe web input")
    }

    @MainActor
    func testLandscapeFixedPageContentRemainsInsideTheScreen() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .phone, "This test exercises the phone landscape inset.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchFixture(query: "?dark")
        let page = app.webViews.firstMatch
        let top = page.buttons["Top edge"]
        let bottom = page.buttons["Bottom edge"]
        XCTAssertGreaterThan(page.frame.minX, app.frame.minX + 12)
        XCTAssertLessThan(page.frame.maxX, app.frame.maxX - 12)
        XCTAssertGreaterThanOrEqual(top.frame.minX, page.frame.minX)
        XCTAssertLessThanOrEqual(bottom.frame.maxX, page.frame.maxX)
        top.tap()
        XCTAssertTrue(page.buttons["Top edge tapped"].exists)
        attach("Landscape dark website edges")
    }

    @MainActor
    func testPrivateBannerAndLightPageKeepTheirOwnContrast() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .phone, "This test exercises the phone private banner.")
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        app.buttons["Page Actions"].tap()
        let privateMode = app.buttons["Private Browsing"]
        XCTAssertTrue(privateMode.waitForExistence(timeout: 7))
        privateMode.tap()
        navigate(app, query: "?light")

        let page = app.webViews.firstMatch
        let banner = app.staticTexts["Private Browsing"].firstMatch
        XCTAssertTrue(banner.isHittable)
        XCTAssertLessThanOrEqual(banner.frame.maxY, page.frame.minY)
        page.buttons["Top edge"].tap()
        XCTAssertTrue(page.buttons["Top edge tapped"].exists)
        attach("Private banner on a light website")
    }

    @MainActor
    func testRegularIPadDockAndLivePageRemainInSafeContent() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This test exercises the iPad dock.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launchFixture()
        let page = app.webViews.firstMatch
        let address = app.buttons["browser-address"]
        XCTAssertLessThan(address.frame.midX, page.frame.minX)
        let bottom = page.buttons["Bottom edge"]
        XCTAssertLessThanOrEqual(bottom.frame.maxY, page.frame.maxY)
        bottom.tap()
        XCTAssertTrue(page.buttons["Bottom edge tapped"].exists)
        attach("Docked iPad edges")
    }

    @MainActor
    func testIPadWindowUsesSafeControlsAfterRealResize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        XCUIDevice.shared.orientation = .portrait
        let app = launchFixture()
        let page = app.webViews.firstMatch
        let address = app.buttons["browser-address"]
        let before = app.frame
        XCTAssertGreaterThan(before.width, 750, "Start with Aven at regular iPad width.")
        XCTAssertLessThan(address.frame.midX, page.frame.minX)
        attach("iPad regular before resize")
        let source = app.coordinate(
            withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
        source.press(
            forDuration: 0.3,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.70)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertLessThan(app.frame.width, before.width - 150)
        XCTAssertGreaterThan(address.frame.midY, app.frame.midY)
        let top = page.buttons["Top edge"]
        XCTAssertTrue(top.isHittable)
        top.tap()
        XCTAssertTrue(page.buttons["Top edge tapped"].exists)
        assertBottomControl(page, label: "Bottom edge", before: address)
        attach("iPad compact window edge paint")
        page.swipeUp()
        let badge = app.buttons["collapsed-browser-address"]
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        assertBottomControl(page, label: "Bottom edge", before: badge)
        page.buttons["Bottom edge"].tap()
        XCTAssertTrue(page.buttons["Bottom edge tapped"].exists)
        badge.tap()
        app.buttons["Sidebar"].tap()
        XCTAssertTrue(app.buttons["Close Sidebar"].waitForExistence(timeout: 5))
        attach("iPad compact drawer edge paint")
        app.buttons["Close Sidebar"].tap()
        XCTAssertTrue(page.buttons["Bottom edge tapped"].waitForExistence(timeout: 6))
    }

    @MainActor
    private func launchFixture(query: String = "") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        navigate(app, query: query)
        return app
    }

    @MainActor
    private func navigate(_ app: XCUIApplication, query: String) {
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 7))
        address.tap()
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.typeText("http://127.0.0.1:8769/edge-to-edge.html\(query)")
        app.buttons["Submit Address"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Edge-to-edge fixture"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func assertBottomControl(_ page: XCUIElement, label: String, before chrome: XCUIElement) {
        let button = page.buttons[label]
        XCTAssertTrue(button.isHittable)
        XCTAssertLessThanOrEqual(button.frame.maxY, chrome.frame.minY + 1)
    }

    @MainActor
    private func attach(_ name: String) {
        let evidence = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        evidence.name = name
        evidence.lifetime = .keepAlways
        add(evidence)
    }
}
