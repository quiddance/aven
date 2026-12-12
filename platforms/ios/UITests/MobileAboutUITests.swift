import AvenCore
import XCTest

final class MobileAboutUITests: XCTestCase {
    @MainActor
    func testAboutShowsBuildIdentityOfflineReleaseNotesAndBundledLicense() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "initial"
        app.launch()
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 8))
        openAbout(app)
        verifyRow("about-version", contains: "1.0.0", in: app)
        verifyRow("about-build", contains: "1", in: app)
        verifyRow("about-engine", contains: "WebKit", in: app)
        let system = UIDevice.current.userInterfaceIdiom == .pad ? "iPadOS" : "iOS"
        verifyRow("about-system", contains: "\(system) \(UIDevice.current.systemVersion)", in: app)
        screenshot("About and operating system identity")

        tap(app.buttons["What’s New"])
        XCTAssertTrue(app.staticTexts["Aven on iPhone and iPad"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Aven 1.0.0"].exists)
        XCTAssertTrue(app.staticTexts["Spaces and tabs"].exists)
        tap(app.navigationBars["What’s New"].buttons["About Aven"])
        tap(app.buttons["Open Source Acknowledgments"])
        XCTAssertTrue(app.navigationBars["Open Source Acknowledgments"].waitForExistence(timeout: 5))
        XCTAssertTrue(heading("WebKit and Apple Frameworks", in: app).exists)
        XCTAssertTrue(heading("EasyList and EasyPrivacy", in: app).exists)
        tap(app.buttons["Filter List License"])
        let license = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Creative Commons Legal Code'"))
            .firstMatch
        XCTAssertTrue(license.waitForExistence(timeout: 5))
        XCTAssertTrue(license.label.contains("Attribution-ShareAlike 3.0 Unported"))
        screenshot("Bundled filter license with network navigation paused")
        tap(app.navigationBars["Filter List License"].buttons["Done"])
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testAboutDismissalPreservesTheSameLiveDocumentAndBackHistory() throws {
        continueAfterFailure = false
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/workspace-live-transfer.html?role=About"))
        let tab = AvenTab(url: url, title: "About fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        tap(app.webViews.links["Open live note"])
        XCTAssertTrue(app.webViews.staticTexts["About Note"].waitForExistence(timeout: 8))
        let pageMarker = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page instance '"))
            .firstMatch
        XCTAssertTrue(pageMarker.exists)
        let before = pageMarker.label
        let note = app.webViews.textFields["Live note"]
        tap(note)
        note.typeText("Keep this note")
        if app.buttons["Hide keyboard"].isHittable { tap(app.buttons["Hide keyboard"]) }
        openAbout(app)
        tap(app.buttons["What’s New"])
        tap(app.navigationBars["What’s New"].buttons["Done"])
        XCTAssertTrue(app.webViews.staticTexts["About Note"].waitForExistence(timeout: 8))
        XCTAssertEqual(pageMarker.label, before)
        XCTAssertEqual(note.value as? String, "Keep this note")
        tap(app.buttons["Back"])
        XCTAssertTrue(app.webViews.staticTexts["About Start"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func openAbout(_ app: XCUIApplication) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["browser-settings"])
        tap(app.buttons["settings-about"])
        XCTAssertTrue(app.navigationBars["About Aven"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func verifyRow(_ id: String, contains value: String, in app: XCUIApplication) {
        let row = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(row.exists)
        XCTAssertTrue(row.debugDescription.contains(value), row.debugDescription)
    }

    @MainActor
    private func heading(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", title)).firstMatch
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), element.debugDescription)
        element.tap()
    }

    @MainActor
    private func screenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
