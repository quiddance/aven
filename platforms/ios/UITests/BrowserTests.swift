import AvenCore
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
        if !app.buttons["Spaces"].isHittable { sidebar.tap() }
        let newTab = app.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5), "Sidebar did not show New Tab")
        open("second.html", in: app, from: newTab)
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Second page"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testTouchingWebContentSelectsTheSplitPane() throws {
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.showFullURL = true
        workspace.preferences = preferences

        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        open("second.html", in: app)
        let field = app.webViews.textFields["Second pane note"].firstMatch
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
    func testPageActionsPinsAndUnpinsTheSelectedLiveSplitPane() throws {
        continueAfterFailure = false
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = false
        preferences.contentBlocking.blockTrackers = false
        preferences.showFullURL = true
        workspace.preferences = preferences
        let firstURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html"))
        let secondURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html"))
        let left = AvenTab(url: firstURL, title: "First page")
        let right = AvenTab(url: secondURL, title: "Second page")
        workspace.spaces[0].tabs = [left, right]
        workspace.spaces[0].selectedTabID = right.id
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [left.id, right.id], layout: .stacked, anchor: left.id)
        ]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()

        let first = app.webViews.staticTexts["First page"]
        let second = app.webViews.staticTexts["Second page"]
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        note.typeText("Keep in this pane")
        func assertLiveSplit() {
            XCTAssertTrue(first.exists)
            XCTAssertTrue(second.exists)
            XCTAssertEqual(note.value as? String, "Keep in this pane")
            XCTAssertEqual(app.buttons["browser-address"].value as? String, secondURL.absoluteString)
        }

        let actions = app.buttons["Page Actions"]
        let pin = app.buttons["page-actions-pin-tab"]
        actions.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Pin Tab")
        pin.tap()
        assertLiveSplit()

        actions.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Unpin Tab")
        pin.tap()
        assertLiveSplit()

        actions.tap()
        XCTAssertTrue(pin.waitForExistence(timeout: 5))
        XCTAssertEqual(pin.label, "Pin Tab")
        app.buttons["Private Browsing"].tap()
        open("first.html", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        actions.tap()
        open("second.html", in: app, from: app.buttons["Add Split"])
        XCTAssertTrue(second.waitForExistence(timeout: 8))
        XCTAssertTrue(first.exists)
        actions.tap()
        XCTAssertTrue(app.buttons["Exit Private Browsing"].exists)
        XCTAssertFalse(pin.exists)
    }

    @MainActor
    func testOverlayDrawerPreservesTheLivePage() throws {
        try verifyDrawer("overlay")
    }

    @MainActor
    func testPushDrawerPreservesTheLivePage() throws {
        try verifyDrawer("push")
    }

    @MainActor
    private func verifyDrawer(_ mode: String) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_COMPACT_SIDEBAR"] = mode
        app.launch()
        if UIDevice.current.userInterfaceIdiom == .pad, app.buttons["Spaces"].isHittable {
            throw XCTSkip("A compact width is required")
        }
        open("first.html", in: app)
        let firstLink = app.links["Second fixture page"]
        XCTAssertTrue(firstLink.waitForExistence(timeout: 10))
        firstLink.tap()
        let field = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let viewport = app.webViews.firstMatch.frame
        field.tap()
        field.typeText("Keep this note")
        let sidebar = app.buttons["Sidebar"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        sidebar.tap()
        let close = app.buttons["Close Sidebar"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Compact sidebar – \(mode)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(
            field.waitForNonExistence(timeout: 5), "Web content is hidden from accessibility while choosing a tab")
        XCTAssertTrue(app.buttons["Second page"].isSelected)

        let screen = app.frame
        app.coordinate(withNormalizedOffset: CGVector(dx: 1 - 20 / screen.width, dy: 0.45)).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5), "Tapping the exposed strip should dismiss the drawer")
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Keep this note")
        XCTAssertEqual(app.webViews.firstMatch.frame, viewport)

        sidebar.tap()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertTrue(field.waitForNonExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Keep this note")
        XCTAssertEqual(app.webViews.firstMatch.frame, viewport)
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        app.buttons["Back"].tap()
        XCTAssertTrue(firstLink.waitForExistence(timeout: 5))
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
