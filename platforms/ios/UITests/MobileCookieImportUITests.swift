import AvenCore
import XCTest

final class MobileCookieImportUITests: XCTestCase {
    private let fixture = "http://127.0.0.1:8899"

    @MainActor
    func testCookieFilesCreateAnIsolatedProfileOnlyAfterConfirmation() throws {
        let app = try launch()
        tap(app.webViews.links["Check profile cookie"])
        assertPage("Original cookie received", app: app)
        openWorkspaceData(app)
        chooseFile("Aven Test Portable Cookies", in: app)
        verifyCount("cookie-import-ready", 1, in: app)
        verifyCount("cookie-import-unsupported", 4, in: app)
        verifyCount("cookie-import-duplicates", 1, in: app)
        typeName("Cancelled Cookie Profile", in: app)
        tap(app.buttons["Cancel"])

        chooseFile("Aven Test Portable Cookies", in: app)
        typeName("Imported Cookie Profile", in: app)
        tap(app.buttons["import-cookies-confirm"])
        XCTAssertTrue(
            app.staticTexts["1 cookie imported into Imported Cookie Profile. 5 skipped."].waitForExistence(timeout: 12))
        tap(app.buttons["Done"])
        tap(app.webViews.links["Check profile cookie"])
        assertPage("Original cookie received", app: app)

        createSpace(profile: "Imported Cookie Profile", missing: "Cancelled Cookie Profile", in: app)
        openFixture(in: app)
        assertPage("Imported cookie received", app: app)
        XCTAssertTrue(app.webViews.staticTexts["Cookie hidden from JavaScript"].exists)
        tap(app.webViews.links["Check path boundary"])
        assertPage("No profile cookie received", app: app)
        tap(app.webViews.links["Check profile cookie"])
        assertPage("Imported cookie received", app: app)
        app.terminate()
        app.launch()
        assertPage("Imported cookie received", app: app)

        tap(app.buttons["Page Actions"])
        tap(app.buttons["Private Browsing"])
        tap(app.buttons["Page Actions"])
        XCTAssertFalse(app.buttons["Workspace Data"].exists)
        tap(app.buttons["page-actions-new-tab"])
        submitFixture(in: app)
        assertPage("No profile cookie received", app: app)
    }

    @MainActor
    func testCookieBackupCanRetryAfterAProfileSaveFailure() throws {
        let app = try launch(failFirstSave: true)
        tap(app.webViews.links["Check profile cookie"])
        assertPage("Original cookie received", app: app)
        openWorkspaceData(app)
        chooseFile("Aven Test Firefox Cookies", in: app)
        verifyCount("cookie-import-ready", 1, in: app)
        typeName("Failed Cookie Profile", in: app)
        tap(app.buttons["import-cookies-confirm"])
        let failure = app.staticTexts["Aven couldn’t save your changes. The previous settings are still in use."]
        XCTAssertTrue(failure.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["import-cookies-confirm"].exists)
        chooseFile("Aven Test Firefox Cookies", in: app)
        typeName("Firefox Cookie Profile", in: app)
        tap(app.buttons["import-cookies-confirm"])
        XCTAssertTrue(
            app.staticTexts["1 cookie imported into Firefox Cookie Profile. 0 skipped."].waitForExistence(timeout: 12))
        tap(app.buttons["Done"])
        assertPage("Original cookie received", app: app)
        createSpace(profile: "Firefox Cookie Profile", missing: "Failed Cookie Profile", in: app)
        openFixture(in: app)
        assertPage("Imported cookie received", app: app)
        XCTAssertTrue(app.webViews.staticTexts["Cookie hidden from JavaScript"].exists)
    }

    @MainActor
    private func launch(failFirstSave: Bool = false) throws -> XCUIApplication {
        continueAfterFailure = false
        var workspace = Workspace()
        let address = try XCTUnwrap(URL(string: fixture + "/scope/seed"))
        let tab = AvenTab(url: address, title: "Cookie import fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        if failFirstSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once" }
        app.launch()
        return app
    }

    @MainActor
    private func openWorkspaceData(_ app: XCUIApplication) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["Workspace Data"])
    }

    @MainActor
    private func chooseFile(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["choose-cookie-file"])
        let item = document(name, in: app)
        if !item.waitForExistence(timeout: 2) {
            let location = app.staticTexts[UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"]
            if !location.exists {
                let browse = app.buttons["Browse"].firstMatch
                if browse.waitForExistence(timeout: 3) { browse.tap() }
            }
            if location.isHittable { location.tap() }
            let folder = document("Aven Cookie Import Fixtures", in: app)
            let parent = app.navigationBars.buttons["Aven"].firstMatch
            if !folder.exists && parent.isHittable { parent.tap() }
            if !folder.exists { tap(document("Aven", in: app)) }
            if !item.exists { tap(folder) }
        }
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        item.tap()
    }

    @MainActor
    private func document(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.cells.matching(
            NSPredicate(
                format: "label == %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@", name, name + ",", name + ".")
        ).firstMatch
    }

    @MainActor
    private func verifyCount(_ id: String, _ expected: Int, in app: XCUIApplication) {
        let row = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(row.value as? String, expected.formatted())
    }

    @MainActor
    private func typeName(_ text: String, in app: XCUIApplication) {
        let name = app.textFields["cookie-profile-name"]
        tap(name)
        name.typeText(text)
        if app.buttons["Hide keyboard"].isHittable { tap(app.buttons["Hide keyboard"]) }
    }

    @MainActor
    private func createSpace(profile: String, missing: String, in app: XCUIApplication) {
        if !app.buttons["Spaces"].isHittable { tap(app.buttons["Sidebar"]) }
        tap(app.buttons["Spaces"])
        tap(app.buttons["New Space"])
        let name = app.textFields["workspace-name"]
        tap(name)
        name.typeText("Cookie Space")
        if app.buttons["Hide keyboard"].isHittable { tap(app.buttons["Hide keyboard"]) }
        tap(app.buttons["Create"])
        if !app.buttons["Space Settings"].firstMatch.isHittable { tap(app.buttons["Sidebar"]) }
        tap(app.buttons["Space Settings"].firstMatch)
        tap(app.buttons["Set Profile"].firstMatch)
        XCTAssertFalse(app.buttons[missing].exists)
        tap(app.buttons[profile].firstMatch)
    }

    @MainActor
    private func openFixture(in app: XCUIApplication) {
        let start = app.buttons["Search or enter a URL"]
        if UIDevice.current.userInterfaceIdiom == .phone, app.buttons["Space Settings"].firstMatch.exists {
            let close = app.buttons["Close Sidebar"]
            if close.isHittable {
                tap(close)
            } else {
                app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.96, dy: 0.5)).tap()
            }
            XCTAssertTrue(app.buttons["Space Settings"].firstMatch.waitForNonExistence(timeout: 5))
        }
        XCTAssertTrue(start.isHittable)
        tap(start)
        submitFixture(in: app)
    }

    @MainActor
    private func submitFixture(in app: XCUIApplication) {
        let address = app.textFields["address-input"]
        tap(address)
        address.typeText(fixture + "/scope/read")
        tap(app.buttons["Submit Address"])
    }

    @MainActor
    private func assertPage(_ text: String, app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts[text].waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), element.debugDescription, file: file, line: line)
        element.tap()
    }
}
