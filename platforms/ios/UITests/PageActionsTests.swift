import XCTest

final class PageActionsTests: XCTestCase {
    @MainActor
    func testSameDocumentRoutesKeepConnectionShareAndPrintableExports() {
        let app = launchFixture()
        let page = app.webViews.firstMatch
        page.links["Set fragment"].tap()
        openActions(app)
        XCTAssertTrue(app.buttons["Save Page"].isEnabled)
        app.buttons["Connection"].tap()
        let connection = app.navigationBars["Connection"]
        XCTAssertTrue(connection.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Connection is not secure"].exists)
        let website = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "127.0.0.1")).firstMatch
        XCTAssertTrue(website.exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts["Certificate Chain"].exists)
        connection.buttons["Done"].tap()

        page.buttons["Change address"].tap()
        XCTAssertTrue(page.staticTexts["History route retained the live page and cookie"].waitForExistence(timeout: 8))
        openActions(app)
        XCTAssertTrue(app.buttons["Print"].isEnabled)
        XCTAssertTrue(app.buttons["square.and.arrow.up"].isEnabled)
        let savePage = app.buttons["Save Page"]
        XCTAssertTrue(savePage.waitForExistence(timeout: 6))
        savePage.tap()
        let pdf = app.buttons["PDF"]
        XCTAssertTrue(pdf.waitForExistence(timeout: 6))
        pdf.tap()
        saveExport(app, name: "Aven Page Actions PDF Sample")

        openActions(app)
        app.buttons["Save Page"].tap()
        app.buttons["Web Archive"].tap()
        saveExport(app, name: "Aven Page Actions Archive Sample")

        openActions(app)
        app.buttons["Capture Visible Page"].tap()
        saveExport(app, name: "Aven Page Actions Capture Sample")

        openActions(app)
        app.buttons["Print"].tap()
        XCTAssertTrue(app.staticTexts["Printer"].waitForExistence(timeout: 8), app.debugDescription)
    }

    @MainActor
    func testConnectionDismissesWhenTheInspectedPageChangesOrigin() {
        let app = launchFixture("website-profile-navigation.html", heading: "Original website")
        let page = app.webViews.firstMatch
        page.buttons["Open another host shortly"].tap()
        let original = inspectConnection("127.0.0.1", in: app)
        if !original.waitForNonExistence(timeout: 28) {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Connection after cross-origin navigation"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            XCTFail("Connection remained open. Current host row: \(website("localhost", in: app).exists)")
            return
        }

        XCTAssertTrue(page.staticTexts["Second page"].waitForExistence(timeout: 8))
        let replacement = inspectConnection("localhost", in: app)
        XCTAssertFalse(website("127.0.0.1", in: app).exists)
        replacement.buttons["Done"].tap()
    }

    @MainActor
    func testConnectionStaysOpenDuringAnInPageAddressChange() {
        let app = launchFixture(
            "workspace-live-transfer.html?role=Trust&stage=note&round-trip=1", heading: "Trust Note")
        let page = app.webViews.firstMatch
        page.buttons["Schedule same-page navigation"].tap()
        let started = Date()
        let connection = inspectConnection("127.0.0.1", in: app)
        RunLoop.current.run(until: started.addingTimeInterval(19))
        XCTAssertTrue(connection.exists)
        XCTAssertTrue(website("127.0.0.1", in: app).exists)
        connection.buttons["Done"].tap()
        XCTAssertTrue(connection.waitForNonExistence(timeout: 5))

        let pinnedHeader = app.buttons["space-pins-disclosure"]
        if !pinnedHeader.exists { app.buttons["Sidebar"].tap() }
        XCTAssertTrue(app.buttons["Trust Note Returned"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func inspectConnection(_ host: String, in app: XCUIApplication) -> XCUIElement {
        openActions(app)
        let item = app.buttons["Connection"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let connection = app.navigationBars["Connection"]
        XCTAssertTrue(connection.waitForExistence(timeout: 8))
        XCTAssertTrue(website(host, in: app).exists, app.debugDescription)
        XCTAssertTrue(app.staticTexts["Connection is not secure"].exists)
        return connection
    }

    @MainActor
    private func website(_ host: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", host)).firstMatch
    }

    @MainActor
    private func launchFixture(_ path: String = "page-actions.html", heading: String = "Page Actions Fixture")
        -> XCUIApplication
    {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 6))
        input.tap()
        input.typeText("http://127.0.0.1:8769/\(path)")
        app.buttons["Submit Address"].tap()
        XCTAssertTrue(app.webViews.staticTexts[heading].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func openActions(_ app: XCUIApplication) {
        let actions = app.buttons["Page Actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        actions.tap()
    }

    @MainActor
    private func saveExport(_ app: XCUIApplication, name: String) {
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Files export picker did not appear")
        let filename = app.textFields["DOCPicker.filenameTextField"].firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 5), app.debugDescription)
        if let value = filename.value as? String {
            filename.tap()
            filename.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        filename.typeText(name)
        save.tap()
        let replace = app.buttons["Replace"]
        if replace.waitForExistence(timeout: 2) { replace.tap() }
        let closed = NSPredicate { _, _ in !save.exists && app.buttons["Page Actions"].isHittable }
        expectation(for: closed, evaluatedWith: nil)
        waitForExpectations(timeout: 8)
    }
}
