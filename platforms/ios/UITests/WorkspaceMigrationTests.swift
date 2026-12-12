import XCTest

final class WorkspaceMigrationTests: XCTestCase {
    @MainActor
    func testFilesBackupRestoresWorkspaceAndKeepsRecovery() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()

        openWorkspaceData(app)
        app.buttons["Export Aven Data"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "Move"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10), "Files export picker did not appear")
        let exportName = "Aven Backup \(UUID().uuidString.prefix(8))"
        let filename = app.textFields.firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 5), app.debugDescription)
        filename.tap()
        if let value = filename.value as? String {
            filename.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        filename.typeText(exportName)
        save.tap()
        XCTAssertTrue(app.staticTexts["Aven backup exported."].waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Done"].tap()

        app.buttons["browser-address"].tap()
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.typeText("about:blank")
        app.buttons["Submit Address"].tap()
        let tabOpened = NSPredicate(format: "value == %@", "about:blank")
        expectation(for: tabOpened, evaluatedWith: app.buttons["browser-address"])
        waitForExpectations(timeout: 10)

        openWorkspaceData(app)
        app.buttons["Restore Aven Backup"].tap()
        let backup = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", exportName)).firstMatch
        if !backup.waitForExistence(timeout: 3) {
            let recents = app.descendants(matching: .any)["DOC.sidebar.item.Recents"].firstMatch
            if recents.exists { recents.tap() }
        }
        guard backup.waitForExistence(timeout: 8) else {
            return XCTFail("Files did not show \(exportName).json in Recents")
        }
        backup.tap()
        let restore = app.buttons["Restore Workspace"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), app.debugDescription)
        let preview = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Restore Preview")).firstMatch
        XCTAssertTrue(preview.exists)
        app.buttons["Cancel"].tap()
        XCTAssertFalse(restore.exists, "Cancelling should leave the workspace intact")
        app.buttons["Restore Aven Backup"].tap()
        XCTAssertTrue(backup.waitForExistence(timeout: 5))
        backup.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(
            app.staticTexts["Workspace restored. The previous workspace is in Recovery Backups."].waitForExistence(
                timeout: 5))
        let recoveries = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Recovery Backups")).firstMatch
        XCTAssertTrue(recoveries.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Search or enter a URL"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Search or enter a URL"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func openWorkspaceData(_ app: XCUIApplication) {
        app.buttons["Page Actions"].tap()
        let workspace = app.buttons["Workspace Data"]
        XCTAssertTrue(workspace.waitForExistence(timeout: 5))
        workspace.tap()
        XCTAssertTrue(app.buttons["Export Aven Data"].waitForExistence(timeout: 5))
    }
}
