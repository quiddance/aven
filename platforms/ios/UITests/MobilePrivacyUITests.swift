import UIKit
import XCTest

final class MobilePrivacyUITests: XCTestCase {
    private let port = 8775

    @MainActor
    func testPinnedListsBlockIndependentlyAndExactHostExceptionPreservesSiteState() {
        let app = launch()
        openFixture(app)
        verifyExactHostException(app)
    }

    @MainActor
    func testExceptionIsReachableAfterResizingIPadWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        openFixture(app)
        let address = app.buttons["browser-address"]
        if address.frame.midY < app.frame.midY {
            let before = app.frame
            let source = app.coordinate(
                withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
            source.press(
                forDuration: 0.3,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.70)),
                withVelocity: .slow, thenHoldForDuration: 0.5)
            XCTAssertLessThan(app.frame.width, before.width - 150)
        }
        XCTAssertGreaterThan(address.frame.midY, app.frame.midY)
        openPrivacy(app)
        let site = addHostException(app)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "Privacy exception visible in compact iPad window"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        flip(site)
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        return app
    }

    @MainActor
    private func verifyExactHostException(_ app: XCUIApplication) {
        assertPage(app, ad: "blocked", tracker: "blocked")
        openPrivacy(app)
        let trackerSetting = app.switches["settings-block-trackers"]
        XCTAssertTrue(trackerSetting.waitForExistence(timeout: 5))
        flip(trackerSetting)
        waitForBlocking(app)
        app.buttons["Done"].tap()
        reload(app)
        assertPage(app, ad: "blocked", tracker: "loaded")

        openPrivacy(app)
        flip(trackerSetting)
        waitForBlocking(app)
        flip(addHostException(app))
        waitForBlocking(app)
        app.buttons["Done"].tap()
        reload(app)
        assertPage(app, ad: "loaded", tracker: "blocked")
        app.webViews.links["Visit the other host"].tap()
        assertPage(app, ad: "blocked", tracker: "blocked")

        app.terminate()
        app.launch()
        assertPage(app, ad: "blocked", tracker: "blocked")
        app.webViews.links["Visit the other host"].tap()
        assertPage(app, ad: "loaded", tracker: "blocked")
    }

    @MainActor
    private func addHostException(_ app: XCUIApplication) -> XCUIElement {
        let address = app.textFields["privacy-site-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("127.0.0.1:\(port)")
        app.buttons["Add Site"].tap()
        let trackers = app.switches["privacy-allow-trackers"].firstMatch
        XCTAssertTrue(trackers.waitForExistence(timeout: 5))
        XCTAssertTrue(trackers.isHittable)
        return trackers
    }

    @MainActor
    func testColdFailurePausesRequestsUntilRetry() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "initial"
        app.launch()
        let retry = app.buttons["Retry Content Blocking"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        submitFixture(app, path: "?blocked-startup=1")
        XCTAssertTrue(retry.isHittable)
        XCTAssertFalse(app.webViews.staticTexts["Content blocking fixture"].exists)
        retry.tap()
        XCTAssertTrue(app.webViews.staticTexts["Content blocking fixture"].waitForExistence(timeout: 35))
        assertPage(app, ad: "blocked", tracker: "blocked")
    }

    @MainActor
    func testDisablingBothFiltersRecoversFromUnavailableLists() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "every"
        app.launch()
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 8))
        submitFixture(app, path: "?explicitly-disabled=1")
        XCTAssertFalse(app.webViews.staticTexts["Content blocking fixture"].exists)

        openPrivacy(app)
        flip(app.switches["settings-block-ads"])
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 5))
        flip(app.switches["settings-block-trackers"])
        waitForBlocking(app)
        app.buttons["Done"].tap()
        assertPage(app, ad: "loaded", tracker: "loaded")
    }

    @MainActor
    func testFailedStrongerPolicyPreservesPageAndPausesNavigation() {
        let workspace = UUID().uuidString
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = workspace
        app.launch()
        openFixture(app)
        openPrivacy(app)
        let address = app.textFields["privacy-site-address"]
        address.tap()
        address.typeText("127.0.0.1")
        app.buttons["Add Site"].tap()
        waitForBlocking(app)
        app.buttons["Done"].tap()
        reload(app)
        assertPage(app, ad: "loaded", tracker: "loaded")

        app.terminate()
        app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "update"
        app.launch()
        assertPage(app, ad: "loaded", tracker: "loaded")
        openPrivacy(app)
        let allowTrackers = app.switches["privacy-allow-trackers"]
        let settingsForm = app.collectionViews.firstMatch
        if !allowTrackers.isHittable { settingsForm.swipeUp() }
        flip(allowTrackers)
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()

        let reload = app.buttons["Reload"]
        XCTAssertTrue(reload.exists)
        XCTAssertFalse(reload.isEnabled)
        app.webViews.links["Visit the other host"].tap()
        XCTAssertTrue(app.buttons["Retry Content Blocking"].isHittable)
        assertPage(app, ad: "loaded", tracker: "loaded")
        app.buttons["Retry Content Blocking"].tap()
        waitForBlocking(app)
        reload.tap()
        assertPage(app, ad: "loaded", tracker: "blocked")
    }

    @MainActor
    func testTrackersBlockFetchAndLinkPingWithoutBlockingScript() {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        openFixture(app)
        app.webViews.links["Check request types"].tap()
        assertTransports(app, trackers: "blocked")

        openPrivacy(app)
        flip(app.switches["settings-block-trackers"])
        waitForBlocking(app)
        app.buttons["Done"].tap()
        reload(app)
        assertTransports(app, trackers: "loaded")
    }

    @MainActor
    private func flip(_ toggle: XCUIElement) {
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        let previous = toggle.value as? String
        let offset: CGFloat
        if #available(iOS 26, *) {
            offset = 0.95
        } else {
            // The older form exposes the entire row, with the switch inset from its trailing edge.
            offset = toggle.frame.width > 100 ? 0.88 : 0.5
        }
        toggle.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
        let changed = NSPredicate { _, _ in (toggle.value as? String) != previous }
        expectation(for: changed, evaluatedWith: nil)
        waitForExpectations(timeout: 5)
    }

    @MainActor
    private func openFixture(_ app: XCUIApplication) {
        submitFixture(app)
        XCTAssertTrue(app.webViews.staticTexts["Content blocking fixture"].waitForExistence(timeout: 35))
    }

    @MainActor
    private func submitFixture(_ app: XCUIApplication, path: String = "") {
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText("http://127.0.0.1:\(port)/\(path)")
        app.buttons["Submit Address"].tap()
    }

    @MainActor
    private func openPrivacy(_ app: XCUIApplication) {
        app.buttons["Page Actions"].tap()
        app.buttons["Settings"].tap()
        let privacy = app.buttons["settings-privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 8))
        privacy.tap()
    }

    @MainActor
    private func reload(_ app: XCUIApplication) {
        let reload = app.buttons["Reload"]
        XCTAssertTrue(reload.waitForExistence(timeout: 8))
        reload.tap()
    }

    @MainActor
    private func waitForBlocking(_ app: XCUIApplication) {
        let updating = app.staticTexts["Preparing content blocking…"]
        let completed = NSPredicate { _, _ in !updating.exists }
        expectation(for: completed, evaluatedWith: nil)
        waitForExpectations(timeout: 35)
        XCTAssertFalse(app.buttons["Retry Content Blocking"].exists)
    }

    @MainActor
    private func assertPage(_ app: XCUIApplication, ad: String, tracker: String) {
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Ad \(ad)"].waitForExistence(timeout: 18))
        XCTAssertTrue(page.staticTexts["Tracker \(tracker)"].waitForExistence(timeout: 15))
        XCTAssertTrue(page.staticTexts["Clean loaded"].exists)
        XCTAssertTrue(page.staticTexts["Same-origin cookie available"].exists)
    }

    @MainActor
    private func assertTransports(_ app: XCUIApplication, trackers: String) {
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Request type fixture"].waitForExistence(timeout: 8))
        XCTAssertTrue(page.staticTexts["fetch \(trackers)"].waitForExistence(timeout: 8))
        XCTAssertTrue(page.staticTexts["script loaded"].waitForExistence(timeout: 8))
        page.links["Send a link ping"].tap()
        XCTAssertTrue(page.staticTexts["ping \(trackers)"].waitForExistence(timeout: 8))
    }
}
