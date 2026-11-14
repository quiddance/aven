import AvenCore
import XCTest

final class WebKitHistoryUITests: XCTestCase {
    @MainActor
    func testHistoryPersistsSearchesAndClearsByProfileWithoutClearingLiveBack() throws {
        continueAfterFailure = false
        var workspace = Workspace()
        let other = AvenProfile(name: "History Studio")
        workspace.profiles.append(other)
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] =
            try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        open("history-citrine.html", "Citrine Ledger", app: app)
        tap(app.webViews.links["Open Topaz Journal"])
        XCTAssertTrue(app.webViews.staticTexts["Topaz Journal"].waitForExistence(timeout: 8))

        showHistory(app)
        XCTAssertTrue(visit("Citrine Ledger", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(visit("Topaz Journal", in: app).exists)
        let profile = app.buttons["history-profile"]
        tap(profile)
        tap(app.buttons["History Studio"])
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
        XCTAssertFalse(visit("Citrine Ledger", in: app).exists)
        tap(profile)
        tap(app.collectionViews.cells.buttons["Personal"])
        XCTAssertTrue(visit("Topaz Journal", in: app).waitForExistence(timeout: 8))
        tap(app.buttons["Done"])

        tap(app.buttons["Page Actions"])
        tap(app.buttons["page-actions-new-tab"])
        let input = app.textFields["address-input"]
        tap(input)
        input.typeText("citrine")
        XCTAssertEqual(input.value as? String, "citrine")
        let result = app.buttons.matching(identifier: "command-history-result").firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8), "The address field should offer the earlier visit.")
        XCTAssertTrue(result.label.contains("Citrine Ledger"))
        tap(app.buttons["Cancel"])

        showHistory(app)
        clearHistory(app)
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        tap(app.buttons["Back"])
        XCTAssertTrue(app.webViews.staticTexts["Citrine Ledger"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)
        showHistory(app)
        XCTAssertTrue(visit("Citrine Ledger", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(visit("Topaz Journal", in: app).exists)
        tap(app.buttons["Done"])

        app.terminate()
        app.launch()
        showHistory(app)
        XCTAssertTrue(visit("Citrine Ledger", in: app).waitForExistence(timeout: 8))
        let search = app.searchFields["Search History"]
        tap(search)
        search.typeText("missing")
        XCTAssertTrue(app.staticTexts["No Matching History"].waitForExistence(timeout: 8))
        replace(search, with: "citrine")
        XCTAssertTrue(visit("Citrine Ledger", in: app).waitForExistence(timeout: 8))
        tap(visit("Citrine Ledger", in: app))
        XCTAssertTrue(app.navigationBars["History"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.webViews.staticTexts["Citrine Ledger"].waitForExistence(timeout: 8))

        showHistory(app)
        clearHistory(app)
        tap(app.buttons["Done"])
        app.terminate()
        app.launch()
        showHistory(app)
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testPrivateVisitDoesNotAppearInHistory() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        open("history-citrine.html", "Citrine Ledger", app: app)
        tap(app.buttons["Page Actions"])
        tap(app.buttons["Private Browsing"])
        open("history-private.html", "Obsidian Calendar", app: app)
        tap(app.buttons["Page Actions"])
        XCTAssertFalse(app.buttons["History"].exists)
        XCTAssertFalse(app.buttons["Search Settings"].exists)
        tap(app.buttons["Exit Private Browsing"])

        showHistory(app)
        XCTAssertTrue(visit("Citrine Ledger", in: app).waitForExistence(timeout: 8))
        XCTAssertFalse(visit("Obsidian Calendar", in: app).exists)
    }

    @MainActor
    private func open(_ path: String, _ title: String, app: XCUIApplication) {
        tap(app.buttons["browser-address"])
        replace(app.textFields["address-input"], with: "http://127.0.0.1:8769/\(path)")
        tap(app.buttons["Submit Address"])
        XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 8))
    }

    @MainActor
    private func showHistory(_ app: XCUIApplication) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["History"])
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func visit(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "history-visit")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func clearHistory(_ app: XCUIApplication) {
        tap(app.buttons["Clear Browsing History…"])
        let confirmation = app.alerts["Clear Browsing History?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        tap(confirmation.buttons["Cancel"])
        XCTAssertFalse(confirmation.exists)
        tap(app.buttons["Clear Browsing History…"])
        tap(confirmation.buttons["Clear History"])
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func replace(_ field: XCUIElement, with text: String) {
        tap(field)
        if let current = field.value as? String, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), element.debugDescription, file: file, line: line)
        element.tap()
    }
}
