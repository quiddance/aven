import AvenCore
import XCTest

final class MobileOnboardingUITests: XCTestCase {
    @MainActor
    func testFreshSetupDefersIncomingLinksUntilSkipAndKeepsOrder() {
        let app = firstRunApp(incoming: ["first.html", "second.html"])
        app.launch()
        let welcome = app.staticTexts["Make yourself at home on the web."]
        XCTAssertTrue(welcome.waitForExistence(timeout: 10))
        capture(app, name: "Welcome")
        XCTAssertFalse(app.buttons["browser-address"].isHittable)
        XCTAssertFalse(app.webViews.staticTexts["First page"].exists)
        XCTAssertFalse(app.webViews.staticTexts["Second page"].exists)
        tap("Skip Setup", in: app)
        assertDeferredGlances(in: app)

        app.terminate()
        app.launchEnvironment["AVEN_UI_TEST_INCOMING_URL"] = nil
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Skip Setup"].exists)
    }

    @MainActor
    func testTargetedLinkDuringSetupWaitsForSkip() {
        let app = firstRunApp()
        app.launch()
        let skip = app.buttons["Skip Setup"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))

        app.open(fixture("second.html"))
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["browser-address"].isHittable)
        XCTAssertFalse(app.webViews.staticTexts["Second page"].exists)
        skip.tap()

        XCTAssertTrue(app.navigationBars["Glance"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 20))
    }

    @MainActor
    func testFirstRunRestoresAFileResumesAndCompletesTour() {
        let app = firstRunApp()
        app.launch()
        tap("Start", in: app)
        XCTAssertTrue(app.staticTexts["Bring your browser data"].waitForExistence(timeout: 5))
        tap("Import or Restore from Files", in: app)
        XCTAssertTrue(app.navigationBars["Workspace Data"].waitForExistence(timeout: 5))
        let exportName = "Setup Backup \(UUID().uuidString.prefix(8))"
        tap("Export Aven Data", in: app)
        let save = app.buttons.matching(NSPredicate(format: "label IN %@", ["Save", "Move"])).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        let filename = app.textFields.firstMatch
        XCTAssertTrue(filename.waitForExistence(timeout: 5))
        filename.tap()
        if let value = filename.value as? String {
            filename.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        filename.typeText(exportName)
        save.tap()
        XCTAssertTrue(app.staticTexts["Aven backup exported."].waitForExistence(timeout: 10))
        tap("Restore Aven Backup", in: app)
        let backup = app.cells.matching(NSPredicate(format: "label BEGINSWITH %@", exportName)).firstMatch
        if !backup.waitForExistence(timeout: 3) {
            let recents = app.descendants(matching: .any)["DOC.sidebar.item.Recents"].firstMatch
            if recents.exists { recents.tap() }
        }
        XCTAssertTrue(backup.waitForExistence(timeout: 8))
        backup.tap()
        let preview = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Restore Preview")).firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 10))
        tap("Restore Workspace", in: app)
        XCTAssertTrue(
            app.staticTexts["Workspace restored. The previous workspace is in Recovery Backups."].waitForExistence(
                timeout: 10))
        tap("Done", in: app)
        XCTAssertTrue(app.staticTexts["Bring your browser data"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Bring your browser data"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Start"].exists)
        tap("Continue to Tour", in: app)
        XCTAssertTrue(app.staticTexts["Spaces and profiles"].waitForExistence(timeout: 5))
        capture(app, name: "Spaces tour")
        tap("onboarding-back", in: app)
        XCTAssertTrue(app.staticTexts["Bring your browser data"].waitForExistence(timeout: 5))
        tap("Continue to Tour", in: app)
        for title in ["Spaces and profiles", "Essentials and pins", "Command bar", "Split view", "Glance"] {
            XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5))
            tap("Continue", in: app)
        }
        XCTAssertTrue(app.staticTexts["Ready to browse"].waitForExistence(timeout: 5))
        tap("Start Browsing", in: app)
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Skip Setup"].exists)
    }

    @MainActor
    func testLegacyWorkspaceReopensTheTourAndKeepsTheLivePage() throws {
        var legacy = Workspace()
        let tab = AvenTab(url: fixture("second.html"))
        legacy.spaces[0].tabs = [tab]
        legacy.spaces[0].selectedTabID = tab.id
        let app = firstRunApp()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(legacy).base64EncodedString()
        app.launch()
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 45))
        XCTAssertFalse(app.buttons["Skip Setup"].exists)
        note.tap()
        note.typeText("Live before Getting Started")
        tap("Page Actions", in: app)
        tap("Getting Started with Aven", in: app)
        XCTAssertTrue(app.staticTexts["Bring your browser data"].waitForExistence(timeout: 5))
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))
        tap("Skip Setup", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertEqual(note.value as? String, "Live before Getting Started")
    }

    @MainActor
    func testSaveFailureLeavesSetupOpenAndRetainsTheDeferredLink() throws {
        let app = firstRunApp(incoming: ["second.html"])
        let workspace = try JSONEncoder().encode(Workspace())
        var seed = try XCTUnwrap(JSONSerialization.jsonObject(with: workspace) as? [String: Any])
        seed["onboardingPending"] = true
        seed["onboardingIntroSeen"] = true
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONSerialization.data(withJSONObject: seed)
            .base64EncodedString()
        app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once"
        app.launch()
        tap("Skip Setup", in: app)
        XCTAssertTrue(app.staticTexts["Aven couldn’t save setup. Try again."].waitForExistence(timeout: 5))
        let page = app.webViews.staticTexts["Second page"].firstMatch
        XCTAssertFalse(page.exists)
        tap("Skip Setup", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 45))
    }

    @MainActor
    func testSkippingSetupKeepsDeferredGlancesUntilContentBlockingRetrySucceeds() {
        let app = firstRunApp(incoming: ["first.html", "second.html"])
        app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "initial"
        app.launch()
        tap("Skip Setup", in: app)
        let retry = app.buttons["Retry Content Blocking"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.isHittable)
        XCTAssertFalse(app.buttons["Skip Setup"].exists)
        XCTAssertFalse(app.navigationBars["Glance"].exists)
        XCTAssertFalse(app.webViews.staticTexts["Second page"].exists)
        retry.tap()
        assertDeferredGlances(in: app)
    }

    @MainActor
    private func assertDeferredGlances(in app: XCUIApplication) {
        let last = app.webViews.staticTexts["Second page"].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 45), app.debugDescription)
        XCTAssertTrue(app.navigationBars["Glance"].exists)
        tap("Done", in: app)
        tap("Page Actions", in: app)
        tap("Glances", in: app)
        XCTAssertTrue(app.navigationBars["Glances"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["First page"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Second page"].exists)
    }

    @MainActor
    private func firstRunApp(incoming: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_SHOW_ONBOARDING"] = "1"
        if !incoming.isEmpty {
            app.launchEnvironment["AVEN_UI_TEST_INCOMING_URL"] = incoming.map { fixture($0).absoluteString }.joined(
                separator: "\n")
        }
        return app
    }

    private func fixture(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:8769/\(path)")!
    }

    @MainActor
    private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), app.debugDescription)
        button.tap()
    }

    @MainActor
    private func capture(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
