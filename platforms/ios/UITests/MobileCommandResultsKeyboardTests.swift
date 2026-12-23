import AvenCore
import XCTest

final class MobileCommandResultsKeyboardTests: XCTestCase {
    @MainActor
    func testKeyboardOpensCollapsedFolderAndEssentialResultsWithoutLosingLiveForm() throws {
        verifyTabResults(in: try launch())
    }

    @MainActor
    func testCompactKeyboardOpensCollapsedFolderAndEssentialResultsWithoutLosingLiveForm() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires an iPadOS window that can be resized.") }
        let app = try launch()
        resizeToCompact(app)
        verifyTabResults(in: app)
    }

    @MainActor
    private func verifyTabResults(in app: XCUIApplication) {
        continueAfterFailure = false
        let page = app.webViews.firstMatch
        let note = page.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 35))
        note.tap()
        note.typeText("before")
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Second input focused"].exists)
        let second = page.textFields.element(boundBy: 1)
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(second.value as? String, "7")

        openResult("Workshop Pin", in: app, title: "Second page", verifyReverse: true)
        openResult("Morning Essential", in: app, title: "First page")
        openResult("Keyboard fixture", in: app, title: "Keyboard focus fixture")
        XCTAssertEqual(note.value as? String, "before")
        XCTAssertEqual(second.value as? String, "7")
    }

    @MainActor
    func testFirstDownSelectsStrongPrefixAheadOfSearch() throws {
        let app = try launch()
        let field = openCommandBar(in: app)
        field.typeText("Worksh")
        let target = switchResult("Workshop Pin", in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertFalse(target.isSelected)
        field.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(target.isSelected)
        field.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 8))
        XCTAssertFalse(field.exists)
    }

    @MainActor
    func testTypingAfterSelectingResultClearsKeyboardHighlightAndReturnOpensAddress() throws {
        continueAfterFailure = false
        let app = try launch()
        XCTAssertTrue(app.webViews.staticTexts["Keyboard focus fixture"].waitForExistence(timeout: 20))
        let field = openCommandBar(in: app)
        field.typeText("Workshop Pin")
        let target = switchResult("Workshop Pin", in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        field.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(target.isSelected)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Workshop Pin".count))
        field.typeText("http://127.0.0.1:8769/first.html?keyboard-default=1")
        XCTAssertTrue(target.waitForNonExistence(timeout: 5))
        field.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(app.webViews.staticTexts["First page"].waitForExistence(timeout: 8))
        XCTAssertFalse(field.exists)
    }

    @MainActor
    private func resizeToCompact(_ app: XCUIApplication) {
        let address = app.buttons["browser-address"]
        let before = app.frame
        if address.frame.midY < before.midY {
            app.coordinate(withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
                .press(
                    forDuration: 0.3,
                    thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.70)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        print("COMPACT COMMAND BAR WINDOW \(app.frame)")
        XCTAssertLessThan(app.frame.width, 500)
        XCTAssertGreaterThan(address.frame.midY, app.frame.midY)
    }

    @MainActor
    private func openResult(_ query: String, in app: XCUIApplication, title: String, verifyReverse: Bool = false) {
        let field = openCommandBar(in: app)
        activateResult(query, in: app, field: field, title: title, verifyReverse: verifyReverse)
    }

    @MainActor
    private func activateResult(
        _ query: String, in app: XCUIApplication, field: XCUIElement, title: String, verifyReverse: Bool = false
    ) {
        field.typeText(query)
        let target = switchResult(query, in: app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        XCTAssertFalse(target.isSelected)
        field.typeKey(.downArrow, modifierFlags: [])
        XCTAssertTrue(target.isSelected)
        if verifyReverse {
            field.typeKey(.upArrow, modifierFlags: [])
            XCTAssertFalse(target.isSelected)
            field.typeKey(.downArrow, modifierFlags: [])
            XCTAssertTrue(target.isSelected)
        }
        // This XCTest scalar reaches the iPad as HID Return.
        field.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 8))
        XCTAssertFalse(field.exists)
    }

    @MainActor
    private func switchResult(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["\(title), Switch to Tab"]
    }

    @MainActor
    private func openCommandBar(in app: XCUIApplication) -> XCUIElement {
        app.buttons["Page Actions"].tap()
        let newTab = app.buttons["page-actions-new-tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5))
        newTab.tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        return field
    }

    @MainActor
    private func launch() throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        var workspace = Workspace()
        var preferences = ProfilePreferences()
        preferences.suggestions = false
        workspace.profiles[0].preferences = preferences
        let source = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html")), title: "Keyboard fixture")
        var folder = AvenFolder(name: "Workshop")
        folder.collapsed = true
        var child = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html")), title: "Workshop Pin", pinned: true)
        child.folderID = folder.id
        var essential = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html")), title: "Morning Essential",
            pinned: true)
        essential.essential = true
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].tabs = [source, child, essential]
        workspace.spaces[0].selectedTabID = source.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch.frame
        print("COMMAND BAR KEYBOARD WINDOW \(window), docked=\(address.frame.midY < window.midY)")
        return app
    }
}
