import XCTest

final class WorkspaceParityTests: XCTestCase {
    @MainActor
    func testSpaceEditorAndFolderPlacementPersist() throws {
        let app = launch()
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Space", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        let studio = app.buttons["Space Studio"]
        XCTAssertTrue(studio.waitForExistence(timeout: 10))
        XCTAssertTrue(studio.isSelected)

        tap("Space Settings", in: app)
        tap("Edit Space", in: app)
        let editor = app.textFields["space-editor-name"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        replaceText(editor, with: "Projects")
        tap("Star", in: app)
        tap("Theme", in: app)
        tap("Dark", in: app)
        tap("Save", in: app)
        showSidebar(app)
        let projects = app.buttons["Space Projects"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
        app.buttons["Space Personal"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        projects.tap()

        tap("Space Settings", in: app)
        tap("New Folder", in: app)
        enterName("Reference", accept: "Create", app: app)
        showSidebar(app)
        let folder = app.buttons["Folder Reference"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        open("second.html", app: app)
        showSidebar(app)
        let tab = app.buttons["Second page"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.press(forDuration: 0.9)
        tap("Move to Folder", in: app)
        tap("Reference", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(tab.waitForNonExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 5))

        folder.press(forDuration: 0.9)
        tap("Edit Folder", in: app)
        enterName("Research", accept: "Save", app: app)
        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
        let research = app.buttons["Folder Research"]
        XCTAssertTrue(research.waitForExistence(timeout: 5))
        research.press(forDuration: 0.9)
        tap("Remove Folder, Keep Pins", in: app)
        XCTAssertFalse(research.exists)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
    }

    @MainActor
    func testTouchDragAndEssentialPlacement() throws {
        let app = launch()
        open("first.html", app: app)
        showSidebar(app)
        let newTab = app.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5))
        open("second.html", app: app, from: newTab)
        showSidebar(app)
        let first = app.buttons["First page"]
        let second = app.buttons["Second page"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        let grip = app.descendants(matching: .any)["Drag Second page"].firstMatch
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.8,
                thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.25)),
                withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(waitUntil { second.frame.midY < first.frame.midY }, "Touch drag must reorder the tabs")

        second.press(forDuration: 0.9)
        tap("Add to Essentials", in: app)
        let essential = app.buttons["Essential Second page"]
        XCTAssertTrue(essential.waitForExistence(timeout: 5))
        essential.press(forDuration: 0.9)
        tap("Remove from Essentials", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(essential.waitForNonExistence(timeout: 5))

        second.press(forDuration: 0.9)
        tap("Unpin Tab", in: app)
        XCTAssertTrue(waitUntil { second.frame.midY > first.frame.midY })
        second.press(forDuration: 0.9)
        tap("Move Up", in: app)
        XCTAssertTrue(waitUntil { second.frame.midY < first.frame.midY })

        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
    }

    @MainActor
    func testCrossProfileMoveRequiresConsentAndKeepsCookieStoresSeparate() throws {
        let app = launch()
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Profile", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        tap("Space Personal", in: app)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        open("first.html?write", app: app)
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 5))
        app.webViews.links["Read fixture cookies"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 5))

        func proposeTransfer() {
            showSidebar(app)
            app.buttons["First page"].press(forDuration: 0.9)
            tap("Move to Space", in: app)
            tap("Studio", in: app)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        }

        proposeTransfer()
        app.alerts.firstMatch.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].exists)
        proposeTransfer()
        app.alerts.firstMatch.buttons["Move Tab"].tap()
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.staticTexts["Regular cookie"].exists)
    }

    @MainActor
    func testClearTabsKeepsLiveFormOnCancelAndArchivesOnConfirm() {
        let app = launch()
        open("second.html", app: app)
        let note = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        note.typeText("Keep the unsaved note")

        showSidebar(app)
        tap("Clear Tabs in Personal", in: app)
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(
            confirmation.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", "unsaved changes")
            ).firstMatch.exists)
        confirmation.buttons["Cancel"].tap()
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Keep the unsaved note")

        showSidebar(app)
        tap("Clear Tabs in Personal", in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Archive Tabs"].tap()
        XCTAssertTrue(app.buttons["Second page"].waitForNonExistence(timeout: 5))
        tap("Archived Tabs", in: app)
        tap("Second page", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(5)
        while Date() < until {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func showSidebar(_ app: XCUIApplication) {
        if !app.buttons["Spaces"].isHittable { tap("Sidebar", in: app) }
        XCTAssertTrue(app.buttons["Spaces"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func open(_ path: String, app: XCUIApplication, from button: XCUIElement? = nil) {
        if let button { button.tap() } else { tap("browser-address", in: app) }
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("http://127.0.0.1:8769/\(path)")
        tap("Submit Address", in: app)
        let heading = path.hasPrefix("first") ? "First page" : "Second page"
        XCTAssertTrue(app.webViews.staticTexts[heading].waitForExistence(timeout: 10))
    }

    @MainActor
    private func enterName(_ name: String, accept: String, app: XCUIApplication) {
        let field = app.textFields["workspace-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(field, with: name)
        tap(accept, in: app)
    }

    @MainActor
    private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        if let old = field.value as? String, old != field.placeholderValue, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected \(title)")
        button.tap()
    }
}
