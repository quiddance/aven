import AvenCore
import XCTest

final class MobileFindEditorUITests: XCTestCase {
    @MainActor
    func testDoneReturnsEditor() throws {
        continueAfterFailure = false
        let app = try launch()
        let (page, note) = focusEditor(in: app)
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "before7")
        let expected = try expectedAfterTypingAtInteriorCaret(in: note, app: app)
        openFind(in: app, page: page)
        app.searchFields["find.searchField"].typeText("glacier")
        app.buttons["find.doneButton"].tap()
        XCTAssertTrue(app.searchFields["find.searchField"].waitForNonExistence(timeout: 5))
        app.typeKey("8", modifierFlags: [])
        XCTAssertEqual(note.value as? String, expected, "Typing resumes at the original caret.")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    private func expectedAfterTypingAtInteriorCaret(in note: XCUIElement, app: XCUIApplication) throws -> String {
        // Observe an interior edit first because Simulator can miss an arrow event.
        for marker: Character in ["6", "5", "4"] {
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeKey(String(marker), modifierFlags: [])
            guard var value = note.value as? String, let marked = value.firstIndex(of: marker) else { continue }
            let after = value.index(after: marked)
            if after < value.endIndex {
                value.insert("8", at: after)
                return value
            }
        }
        throw XCTSkip("Simulator did not deliver an arrow to put the web caret inside its text.")
    }

    @MainActor
    func testDoesNotRestoreDismissedEditor() throws {
        try verifyRace("dismiss", expected: "Site dismissed editing")
    }

    @MainActor
    func testFindDoesNotTakeFocusFromDownloadsSearch() throws {
        continueAfterFailure = false
        let app = try launch()
        let (page, note) = focusEditor(in: app)
        openFind(in: app, page: page)
        app.buttons["Downloads"].tap()
        let downloads = app.navigationBars["Downloads"]
        XCTAssertTrue(downloads.waitForExistence(timeout: 7))
        let search = app.searchFields["Search Downloads"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("unrelated")
        XCTAssertEqual(search.value as? String, "unrelated")
        downloads.buttons["Done"].tap()
        XCTAssertTrue(downloads.waitForNonExistence(timeout: 5))
        let find = app.searchFields["find.searchField"]
        if find.exists { app.buttons["find.doneButton"].tap() }
        XCTAssertEqual(note.value as? String, "before")
        XCTAssertFalse(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    func testDoesNotRestoreRemovedEditor() throws {
        try verifyRace("replace", expected: "Site replaced first field")
    }

    @MainActor
    func testDoesNotDisplaceNewEditor() throws {
        try verifyRace("move", expected: "Site focused second field")
    }

    @MainActor
    func testDoesNotRestorePreviousDocument() throws {
        try verifyRace("navigate", expected: "Second page")
    }

    @MainActor
    private func verifyRace(_ mode: String, expected: String) throws {
        continueAfterFailure = false
        let app = try launch(race: mode)
        let (page, _) = focusEditor(in: app)
        openFind(in: app, page: page)
        let search = app.searchFields["find.searchField"]
        search.typeText("glacier")
        let marker = page.staticTexts[expected]
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        if !search.waitForNonExistence(timeout: 2) {
            let done = app.buttons["find.doneButton"]
            if done.isHittable { done.tap() }
        }
        XCTAssertTrue(search.waitForNonExistence(timeout: 6))
        XCTAssertFalse(page.staticTexts["Page input focused"].exists)
        if mode == "move" {
            XCTAssertTrue(page.staticTexts["Second input focused"].exists)
        }
        XCTAssertTrue(marker.exists)
    }

    @MainActor
    private func launch(race: String? = nil) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires the iPad WebKit Find interaction.")
        var workspace = Workspace()
        let port = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WEBSITE_FIXTURE_PORT"] ?? "8769"
        let suffix = race.map { "?during-find=\($0)" } ?? ""
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/keyboard-focus.html\(suffix)"))
        let tab = AvenTab(url: url, title: "Keyboard fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    @MainActor
    private func focusEditor(in app: XCUIApplication) -> (XCUIElement, XCUIElement) {
        let page = app.webViews.firstMatch
        let note = page.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 45))
        note.tap()
        note.typeText("before")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        return (page, note)
    }

    @MainActor
    private func openFind(in app: XCUIApplication, page: XCUIElement) {
        app.buttons["Page Actions"].tap()
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        app.buttons["Find in Page"].tap()
        XCTAssertTrue(app.searchFields["find.searchField"].waitForExistence(timeout: 7))
    }
}
