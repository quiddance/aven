import XCTest

final class DownloadsTests: XCTestCase {
    @MainActor
    func testDownloadPreviewPrivateCleanupAndRelaunch() {
        let app = launchBrowser()
        let link = app.webViews.links["Download report"]
        XCTAssertTrue(link.waitForExistence(timeout: 12))
        link.tap()
        openDownloads(in: app)
        let report = app.buttons.containing(.staticText, identifier: "Aven Report.txt").firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 12))
        report.tap()
        let preview = app.navigationBars["Aven Report"]
        guard preview.waitForExistence(timeout: 10) else {
            XCTFail("Quick Look did not display the downloaded report")
            return
        }
        let close = preview.buttons.matching(NSPredicate(format: "label IN %@", ["close", "Done"])).firstMatch
        XCTAssertTrue(close.exists)
        close.tap()
        app.navigationBars["Downloads"].buttons["Done"].tap()

        privateBrowsing(in: app, action: "Private Browsing")
        openFixture(in: app)
        let privateLink = app.webViews.links["Download private report"]
        XCTAssertTrue(privateLink.waitForExistence(timeout: 10))
        privateLink.tap()
        openDownloads(in: app)
        XCTAssertTrue(app.staticTexts["Private Report.txt"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Aven Report.txt"].exists)
        app.navigationBars["Downloads"].buttons["Done"].tap()
        privateBrowsing(in: app, action: "Exit Private Browsing")

        app.terminate()
        app.launch()
        openDownloads(in: app)
        XCTAssertTrue(app.staticTexts["Aven Report.txt"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.staticTexts["Private Report.txt"].exists)
    }

    @MainActor
    func testDownloadCanPauseResumeAndCancel() {
        let app = launchBrowser()
        let link = app.webViews.links["Start slow download"]
        XCTAssertTrue(link.waitForExistence(timeout: 12))
        link.tap()
        openDownloads(in: app)
        let progress = app.progressIndicators["Download Progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 12))
        let pause = app.buttons["Pause Download"]
        XCTAssertTrue(pause.waitForExistence(timeout: 6))
        pause.tap()
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Paused")).firstMatch
                .waitForExistence(timeout: 8))
        let resume = app.buttons["Resume Download"]
        XCTAssertTrue(resume.waitForExistence(timeout: 6))
        resume.tap()
        XCTAssertTrue(progress.waitForExistence(timeout: 8))
        app.buttons["Cancel Download"].tap()
        XCTAssertTrue(app.staticTexts["Cancelled"].waitForExistence(timeout: 8))
        XCTAssertFalse(progress.exists)
    }

    @MainActor
    private func launchBrowser() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        openFixture(in: app)
        return app
    }

    @MainActor
    private func openFixture(in app: XCUIApplication) {
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText("http://127.0.0.1:8771/")
        app.buttons["Submit Address"].tap()
    }

    @MainActor
    private func openDownloads(in app: XCUIApplication) {
        let button = app.buttons["Downloads"]
        if !button.exists { app.buttons["Sidebar"].tap() }
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func privateBrowsing(in app: XCUIApplication, action: String) {
        app.buttons["Page Actions"].tap()
        let button = app.buttons[action]
        XCTAssertTrue(button.waitForExistence(timeout: 6))
        button.tap()
    }
}
