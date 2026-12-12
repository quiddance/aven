import AvenCore
import XCTest

final class MobileHistoryImportUITests: XCTestCase {
    @MainActor
    func testFilesHistoryImportPreviewsCancelsAndKeepsTheDestinationProfile() throws {
        let app = try launch()
        openWorkspaceData(app)
        chooseFile("Aven Test Portable History", in: app)
        verifyCount("history-import-ready", 2, in: app)
        verifyCount("history-import-skipped", 3, in: app)
        chooseStudioForImport(in: app)
        tap(app.buttons["Cancel"])
        tap(app.buttons["Done"])

        openHistory(in: app)
        chooseProfile("Import Studio", using: "history-profile", in: app)
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
        tap(app.buttons["Done"])

        openWorkspaceData(app)
        chooseFile("Aven Test Portable History", in: app)
        chooseStudioForImport(in: app)
        tap(app.buttons["import-history-confirm"])
        XCTAssertTrue(app.staticTexts["2 destinations imported. 3 entries skipped."].waitForExistence(timeout: 10))
        chooseFile("Aven Test Portable History", in: app)
        chooseStudioForImport(in: app)
        tap(app.buttons["import-history-confirm"])
        XCTAssertTrue(app.staticTexts["No browsing history changed. 5 entries skipped."].waitForExistence(timeout: 10))
        tap(app.buttons["Done"])

        app.terminate()
        app.launch()
        openHistory(in: app)
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
        chooseProfile("Import Studio", using: "history-profile", in: app)
        let violet = visit("Portable Violet Atlas", in: app)
        XCTAssertTrue(violet.waitForExistence(timeout: 8))
        XCTAssertFalse(visit("Sensitive Blue Title", in: app).exists)
        XCTAssertFalse(visit("Rejected Userinfo", in: app).exists)
        XCTAssertFalse(visit("Expired Visit", in: app).exists)
        let search = app.searchFields["Search History"]
        tap(search)
        search.typeText("violet atlas")
        XCTAssertTrue(violet.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "history-visit").count, 1)
        if app.buttons["Hide keyboard"].isHittable { tap(app.buttons["Hide keyboard"]) }
        tap(app.buttons["Clear Browsing History…"])
        tap(app.alerts["Clear Browsing History?"].buttons["Clear History"])
        XCTAssertTrue(violet.waitForNonExistence(timeout: 8))
    }

    @MainActor
    func testFilesHistoryImportRejectsMalformedAndExpiredFilesAndLeavesPrivateBrowsingWithoutTheAction() throws {
        let app = try launch()
        openWorkspaceData(app)
        chooseFile("Aven Test Malformed History", in: app)
        XCTAssertTrue(
            app.staticTexts["This file does not match a supported browser export."].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["import-history-confirm"].exists)
        chooseFile("Aven Test Expired History", in: app)
        verifyCount("history-import-ready", 0, in: app)
        verifyCount("history-import-skipped", 1, in: app)
        XCTAssertFalse(app.buttons["import-history-confirm"].isEnabled)
        tap(app.buttons["Cancel"])
        tap(app.buttons["Done"])

        openHistory(in: app)
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
        tap(app.buttons["Done"])
        tap(app.buttons["Page Actions"])
        tap(app.buttons["Private Browsing"])
        tap(app.buttons["Page Actions"])
        XCTAssertFalse(app.buttons["Workspace Data"].exists)
        XCTAssertFalse(app.buttons["History"].exists)
    }

    @MainActor
    func testFilesHistoryImportReadsCopiedFirefoxAndExtensionlessChromiumDatabases() throws {
        let app = try launch()
        openWorkspaceData(app)
        for filename in ["Aven Test Firefox History", "Aven Test Chromium History"] {
            chooseFile(filename, in: app)
            verifyCount("history-import-ready", 1, in: app)
            verifyCount("history-import-skipped", 0, in: app)
            tap(app.buttons["import-history-confirm"])
            XCTAssertTrue(app.staticTexts["1 destination imported. 0 entries skipped."].waitForExistence(timeout: 10))
        }
        tap(app.buttons["Done"])
        openHistory(in: app)
        XCTAssertTrue(visit("Copied Firefox Elm", in: app).waitForExistence(timeout: 8))
        XCTAssertTrue(visit("Copied Chromium Ash", in: app).exists)
    }

    @MainActor
    func testFilesHistoryImportRejectsExpandedDestinationsAndStillPreviewsRepeatedVisits() throws {
        let app = try launch()
        openWorkspaceData(app)
        chooseFile("Aven Test Expanded History", in: app)
        XCTAssertTrue(app.staticTexts["This file exceeds Aven’s import size limit."].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["import-history-confirm"].exists)

        chooseFile("Aven Test Repeated History", in: app)
        verifyCount("history-import-ready", 1, in: app)
        verifyCount("history-import-skipped", 11_999, in: app)
        tap(app.buttons["Cancel"])
        tap(app.buttons["Done"])
        openHistory(in: app)
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func launch() throws -> XCUIApplication {
        continueAfterFailure = false
        var workspace = Workspace()
        workspace.profiles.append(AvenProfile(name: "Import Studio"))
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] =
            try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    @MainActor
    private func openWorkspaceData(_ app: XCUIApplication) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["Workspace Data"])
        XCTAssertTrue(app.buttons["choose-history-file"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func chooseFile(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["choose-history-file"])
        let item = document(name, in: app)
        if !item.waitForExistence(timeout: 2) {
            let location = app.staticTexts[UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"]
            if !location.exists {
                let browse = app.buttons["Browse"].firstMatch
                if browse.waitForExistence(timeout: 3) { browse.tap() }
            }
            if location.waitForExistence(timeout: 3) { location.tap() }
            let folder = document("Aven History Import Fixtures", in: app)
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
    private func verifyCount(_ id: String, _ count: Int, in app: XCUIApplication) {
        let row = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertEqual(row.value as? String, count.formatted())
    }

    @MainActor
    private func chooseStudioForImport(in app: XCUIApplication) {
        chooseProfile("Import Studio", using: "history-import-profile", in: app)
    }

    @MainActor
    private func chooseProfile(_ name: String, using id: String, in app: XCUIApplication) {
        tap(app.buttons[id])
        let menu = app.collectionViews.cells.buttons[name].firstMatch
        tap(menu.exists ? menu : app.buttons[name].firstMatch)
    }

    @MainActor
    private func openHistory(in app: XCUIApplication) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["History"])
        XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func visit(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(identifier: "history-visit")
            .matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), element.debugDescription, file: file, line: line)
        element.tap()
    }
}
