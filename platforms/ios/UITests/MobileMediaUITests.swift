import AvenCore
import XCTest

final class MobileMediaUITests: XCTestCase {
    @MainActor
    func testMediaPausesRealPlaybackAndReturnsToTheSameLivePage() throws {
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let note = page.textFields["Live media note"]
        XCTAssertTrue(note.waitForExistence(timeout: 35))
        note.tap()
        note.typeText("Keep my media note")
        page.buttons["Play fixture audio"].tap()
        XCTAssertTrue(page.staticTexts["Audio playing 1"].waitForExistence(timeout: 8))

        openMedia(app)
        let pause = app.buttons["Pause Page Media"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8), "Media should show live playback")
        XCTAssertTrue(app.staticTexts["Audible fixture"].exists)
        pause.tap()
        app.buttons["Return to Tab"].tap()
        XCTAssertTrue(page.staticTexts["Audio paused 1"].waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Keep my media note")

        page.buttons["Play fixture audio"].tap()
        XCTAssertTrue(page.staticTexts["Audio playing 2"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testMediaDropsLiveSourceWhenTheTabNavigates() throws {
        continueAfterFailure = false
        let app = try launch(path: "/media-playback.html?replace")
        let page = app.webViews.firstMatch
        let play = page.buttons["Play fixture audio"]
        XCTAssertTrue(play.waitForExistence(timeout: 35))
        openMedia(app)
        XCTAssertTrue(app.staticTexts["Page Media"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Playing"].exists)
        XCTAssertFalse(app.staticTexts["Paused"].exists)
        app.buttons["Return to Tab"].tap()
        XCTAssertTrue(page.staticTexts["Audio has not started"].waitForExistence(timeout: 8))
        play.tap()
        XCTAssertTrue(page.staticTexts["Audio playing 1"].waitForExistence(timeout: 8))

        page.buttons["Open another page shortly"].tap()
        openMedia(app)
        let pause = app.buttons["Pause Page Media"]
        XCTAssertTrue(pause.waitForExistence(timeout: 8))
        XCTAssertTrue(pause.waitForNonExistence(timeout: 25), "The original playing document has navigated")
        XCTAssertTrue(app.staticTexts["No Media Yet"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Return to Tab"].waitForNonExistence(timeout: 5))
        app.navigationBars["Media"].buttons["Done"].tap()
        XCTAssertTrue(page.links["Second fixture page"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testIdlePageAndDownloadsRemainFileOnly() throws {
        continueAfterFailure = false
        let app = try launch(path: "/first.html")
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 35))
        openMedia(app)
        XCTAssertTrue(app.staticTexts["No Media Yet"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Pause Page Media"].exists)
        app.navigationBars["Media"].buttons["Done"].tap()
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 8))

        if !app.buttons["Downloads"].isHittable { app.buttons["Sidebar"].tap() }
        let downloads = app.buttons["Downloads"]
        XCTAssertTrue(downloads.waitForExistence(timeout: 8))
        downloads.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["No Downloads Yet"].exists)
        XCTAssertFalse(app.buttons["Pause Page Media"].exists)
    }

    @MainActor private func launch(path: String = "/media-playback.html") throws -> XCUIApplication {
        var workspace = Workspace()
        let port = ProcessInfo.processInfo.environment["AVEN_UI_TEST_MEDIA_FIXTURE_PORT"] ?? "8769"
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)\(path)"))
        let tab = AvenTab(url: url, title: "Media fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    @MainActor private func openMedia(_ app: XCUIApplication) {
        if !app.buttons["Archived Tabs"].isHittable { app.buttons["Sidebar"].tap() }
        let menu = app.buttons["Spaces"]
        XCTAssertTrue(menu.waitForExistence(timeout: 8))
        menu.tap()
        let media = app.collectionViews.cells.buttons["Media"]
        let item = media.exists ? media : app.buttons["Media"]
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.tap()
        XCTAssertTrue(app.navigationBars["Media"].waitForExistence(timeout: 8))
    }
}
