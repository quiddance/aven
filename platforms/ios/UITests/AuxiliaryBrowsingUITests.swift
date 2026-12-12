import AvenCore
import XCTest

final class AuxiliaryBrowsingUITests: XCTestCase {
    @MainActor
    func testQuickViewRetainsTheSourceAndPromotesItsLivePage() throws {
        let app = launch()
        open("auxiliary.html", app: app)
        let source = app.webViews.textFields["Source note"]
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        source.tap()
        source.typeText("The source remains")
        app.webViews.links["Preview first page"].press(forDuration: 0.8)
        tap("Quick View", in: app)
        let preview = app.navigationBars["Quick View"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 10))
        preview.buttons["Close"].tap()
        approveAuxiliaryClose("Close Quick View", in: app)
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertEqual(source.value as? String, "The source remains")

        app.webViews.links["Preview first page"].press(forDuration: 0.8)
        tap("Quick View", in: app)
        let link = app.webViews.links["Second fixture page"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("The preview becomes a tab")
        tap("Open Quick View in Space", in: app)
        tap("Open in Personal", in: app)
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "The preview becomes a tab")
        tap("Back", in: app)
        XCTAssertTrue(link.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLiveQuickViewSwipeAndCancelKeepFormUntilExplicitClose() throws {
        var workspace = Workspace()
        var pin = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/auxiliary.html")),
            title: "Auxiliary links", pinned: true)
        pin.pinnedURL = pin.url
        workspace.spaces[0].tabs = [pin]
        workspace.spaces[0].selectedTabID = pin.id
        let app = try launch(workspace)
        let popup = app.webViews.links["Open first in a new page"]
        XCTAssertTrue(popup.waitForExistence(timeout: 40))
        popup.tap()
        let preview = app.navigationBars["Quick View"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let link = app.webViews.links["Second fixture page"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("Keep the unsaved preview")
        preview.swipeDown()
        XCTAssertTrue(preview.exists)
        XCTAssertEqual(note.value as? String, "Keep the unsaved preview")
        preview.buttons["Close"].tap()
        let warning = app.alerts["Close This Quick View?"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        warning.buttons["Keep Page"].tap()
        XCTAssertEqual(note.value as? String, "Keep the unsaved preview")
        preview.buttons["Close"].tap()
        approveAuxiliaryClose("Close Quick View", in: app)
        XCTAssertTrue(popup.waitForExistence(timeout: 5))
        XCTAssertFalse(preview.exists)
    }

    @MainActor
    func testGlanceCanHideReopenAndArchive() throws {
        var workspace = Workspace()
        let source = AvenTab(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/auxiliary.html")))
        workspace.spaces[0].tabs = [source]
        workspace.spaces[0].selectedTabID = source.id
        let app = try launch(workspace, incoming: "first.html")
        let link = app.webViews.links["Preview first page"]
        let glance = app.navigationBars["Glance"]
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        let destination = app.webViews.links["Second fixture page"].firstMatch
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        destination.tap()
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("My live Glance")
        glance.buttons["Done"].tap()
        XCTAssertTrue(link.waitForExistence(timeout: 5))

        tap("Page Actions", in: app)
        tap("Glances", in: app)
        XCTAssertTrue(app.navigationBars["Glances"].waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "Second page").firstMatch.tap()
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertEqual(note.value as? String, "My live Glance")
        tap("Open Glance in Space", in: app)
        tap("Close and Archive Glance", in: app)
        approveAuxiliaryClose("Archive Glance", in: app)
        XCTAssertTrue(glance.waitForNonExistence(timeout: 5))
        XCTAssertTrue(link.waitForExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_INCOMING_URL")
        app.launch()
        if !app.buttons["Spaces"].waitForExistence(timeout: 4) { tap("Sidebar", in: app) }
        tap("Archived Tabs", in: app)
        XCTAssertTrue(app.navigationBars["Archived Tabs"].waitForExistence(timeout: 5))
        tap("Second page", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        XCTAssertNotEqual(note.value as? String, "My live Glance")
    }

    @MainActor
    func testNestedQuickViewsReturnToLiveGlanceUnlessOpeningATab() throws {
        let app = try launch(Workspace(), incoming: "auxiliary.html")
        let glance = app.navigationBars["Glance"]
        let preview = app.navigationBars["Quick View"]
        let source = app.webViews.textFields["Source note"].firstMatch
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        XCTAssertTrue(source.waitForExistence(timeout: 10))
        source.tap()
        source.typeText("Keep the parent Glance")
        let firstPage = app.webViews.links["Preview first page"].firstMatch
        firstPage.press(forDuration: 0.8)
        tap("Quick View", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let secondPage = app.webViews.links["Second fixture page"].firstMatch
        XCTAssertTrue(secondPage.waitForExistence(timeout: 10))
        secondPage.press(forDuration: 0.8)
        tap("Quick View", in: app)
        approveAuxiliaryClose("Open Next Quick View", in: app)
        XCTAssertTrue(app.webViews.textFields["Second pane note"].firstMatch.waitForExistence(timeout: 10))
        preview.buttons["Close"].tap()
        approveAuxiliaryClose("Close Quick View", in: app)
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        XCTAssertEqual(source.value as? String, "Keep the parent Glance")

        firstPage.press(forDuration: 0.8)
        tap("Quick View", in: app)
        XCTAssertTrue(secondPage.waitForExistence(timeout: 10))
        secondPage.press(forDuration: 0.8)
        tap("Open Link in New Tab", in: app)
        approveAuxiliaryClose("Open Link in New Tab", in: app)
        XCTAssertTrue(app.webViews.textFields["Second pane note"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(preview.exists)
        XCTAssertFalse(glance.exists)
        tap("Page Actions", in: app)
        tap("Glances", in: app)
        XCTAssertTrue(app.navigationBars["Glances"].waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "Auxiliary links").firstMatch.tap()
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        XCTAssertEqual(source.value as? String, "Keep the parent Glance")
    }

    @MainActor
    func testSiteClosingReplacementQuickViewReturnsToTheLiveGlance() throws {
        let port = ProcessInfo.processInfo.environment["AVEN_UI_TEST_AUXILIARY_FIXTURE_PORT"] ?? "8769"
        let app = try launch(Workspace(), incoming: "auxiliary-site-close.html", incomingPort: port)
        let glance = app.navigationBars["Glance"]
        let preview = app.navigationBars["Quick View"]
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        let start = app.webViews.links["Continue in Glance"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let note = app.webViews.textFields["Parent note"]
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("Keep this Glance")
        let document = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Parent document ")
        ).firstMatch
        XCTAssertTrue(document.exists)
        let identity = document.label

        app.webViews.links["Preview middle page"].press(forDuration: 0.8)
        tap("Quick View", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        let closingPage = app.webViews.links["Preview closing page"]
        XCTAssertTrue(closingPage.waitForExistence(timeout: 10))
        closingPage.press(forDuration: 0.8)
        tap("Quick View", in: app)
        approveAuxiliaryClose("Open Next Quick View", in: app)
        let close = app.webViews.buttons["Close from the website"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()

        XCTAssertTrue(preview.waitForNonExistence(timeout: 5), "WebKit should accept the site's close")
        XCTAssertTrue(glance.waitForExistence(timeout: 8), "A site close should reveal the still-live Glance")
        XCTAssertFalse(app.alerts["Close This Quick View?"].exists)
        XCTAssertEqual(note.value as? String, "Keep this Glance")
        XCTAssertEqual(document.label, identity)
        let back = try XCTUnwrap(
            app.buttons.matching(identifier: "Back").allElementsBoundByIndex.first(where: \.isEnabled))
        back.tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
    }

    @MainActor
    func testGlancePromotionRequiresNewProfileConsentAndIsolatesCookies() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Studio")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Studio", profileID: profile.id))
        workspace.preferences = BrowserPreferences()
        let app = try launch(workspace, incoming: "first.html?write")
        XCTAssertTrue(app.navigationBars["Glance"].waitForExistence(timeout: 40))
        let glanceProfile = app.descendants(matching: .any).matching(identifier: "auxiliary-profile")
        XCTAssertEqual(glanceProfile.count, 1)
        XCTAssertEqual(glanceProfile.firstMatch.label, "Personal")
        let read = app.webViews.links["Read fixture cookies"]
        XCTAssertTrue(read.waitForExistence(timeout: 10))
        read.tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 10))
        tap("Open Glance in Space", in: app)
        tap("Studio", in: app)
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(
            confirm.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Unsaved changes")).firstMatch
                .exists)
        confirm.buttons["Cancel"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].exists)
        tap("Open Glance in Space", in: app)
        tap("Studio", in: app)
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.buttons["Open in Space"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.webViews.staticTexts["Regular cookie"].exists)
        XCTAssertFalse(app.navigationBars["Glance"].exists)
    }

    @MainActor
    func testFailedPromotionRetainsLiveGlanceAndSavedSource() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Studio")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Studio", profileID: profile.id))
        let app = try launch(workspace, incoming: "second.html", failSettingsSave: true)
        let glance = app.navigationBars["Glance"]
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        let note = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10))
        note.tap()
        note.typeText("Keep this unsaved form")
        tap("Open Glance in Space", in: app)
        tap("Studio", in: app)
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.buttons["Open in Space"].tap()
        XCTAssertTrue(app.buttons["Dismiss Message"].waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Keep this unsaved form")
        tap("Dismiss Message", in: app)
        tap("Open Glance in Space", in: app)
        tap("Open in Personal", in: app)
        XCTAssertTrue(app.buttons["Dismiss Message"].waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Keep this unsaved form")
        tap("Dismiss Message", in: app)
        tap("Open Glance in Space", in: app)
        tap("Close and Archive Glance", in: app)
        approveAuxiliaryClose("Archive Glance", in: app)
        let failedArchive = app.alerts["Couldn’t Close Page"]
        XCTAssertTrue(failedArchive.waitForExistence(timeout: 5))
        failedArchive.buttons["OK"].tap()
        XCTAssertEqual(note.value as? String, "Keep this unsaved form")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_INCOMING_URL")
        app.launch()
        tap("Page Actions", in: app)
        tap("Glances", in: app)
        XCTAssertTrue(app.navigationBars["Glances"].waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "Second page").firstMatch.tap()
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        XCTAssertTrue(note.waitForExistence(timeout: 10))
    }

    @MainActor
    func testPromotionConsentExpiresAfterSameDocumentURLRoundTrip() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Studio")
        workspace.profiles.append(profile)
        workspace.spaces.append(AvenSpace(name: "Studio", profileID: profile.id))
        let app = try launch(workspace, incoming: "auxiliary-history.html")
        let glance = app.navigationBars["Glance"]
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        let schedule = app.webViews.buttons["Schedule same-page navigation"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 10))
        schedule.tap()
        tap("Open Glance in Space", in: app)
        tap("Studio", in: app)
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let returned = app.webViews.staticTexts["Returned to the original address"]
        XCTAssertFalse(returned.exists)
        XCTAssertTrue(returned.waitForExistence(timeout: 20))
        confirm.buttons["Open in Space"].tap()
        XCTAssertTrue(app.buttons["Dismiss Message"].waitForExistence(timeout: 5))
        XCTAssertTrue(glance.exists)
        XCTAssertTrue(returned.exists)
    }

    @MainActor
    func testIncomingLinkKeepsPrivateTabsAndHiddenRegularGlance() throws {
        let app = try launch(
            Workspace(), incoming: "second.html", privateIncoming: ["first.html", "first.html"])
        let glance = app.navigationBars["Glance"]
        XCTAssertTrue(glance.waitForExistence(timeout: 40))
        let glanceNote = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(glanceNote.waitForExistence(timeout: 10))
        glanceNote.tap()
        glanceNote.typeText("Keep my regular Glance")
        glance.buttons["Done"].tap()

        tap("Page Actions", in: app)
        tap("Private Browsing", in: app)
        open("auxiliary.html", app: app)
        let privateNote = app.webViews.textFields["Source note"].firstMatch
        XCTAssertTrue(privateNote.waitForExistence(timeout: 10))
        privateNote.tap()
        privateNote.typeText("Keep my private draft")
        XCUIDevice.shared.press(.home)
        app.activate()
        let prompt = app.alerts["Open Link in Private Browsing?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.buttons["Cancel"].tap()
        XCTAssertEqual(privateNote.value as? String, "Keep my private draft")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(prompt.waitForExistence(timeout: 10))
        prompt.buttons["Open in Private Browsing"].tap()
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 10))
        XCTAssertFalse(glance.exists)
        let privateTab = app.buttons["Auxiliary links"].firstMatch
        if !privateTab.waitForExistence(timeout: 4) { tap("Sidebar", in: app) }
        XCTAssertTrue(privateTab.waitForExistence(timeout: 5))
        privateTab.tap()
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(privateNote.waitForExistence(timeout: 5))
        XCTAssertEqual(privateNote.value as? String, "Keep my private draft")

        tap("Page Actions", in: app)
        tap("Exit Private Browsing", in: app)
        XCTAssertFalse(glance.exists)
        tap("Page Actions", in: app)
        tap("Glances", in: app)
        XCTAssertTrue(app.navigationBars["Glances"].waitForExistence(timeout: 5))
        app.buttons.containing(.staticText, identifier: "Second page").firstMatch.tap()
        XCTAssertTrue(glance.waitForExistence(timeout: 5))
        XCTAssertEqual(glanceNote.value as? String, "Keep my regular Glance")
    }

    @MainActor
    func testPinnedNewPagePreviewsButExplicitOpenUsesATab() throws {
        var workspace = Workspace()
        var pin = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/auxiliary.html")),
            title: "Auxiliary links", pinned: true)
        pin.pinnedURL = pin.url
        workspace.spaces[0].tabs = [pin]
        workspace.spaces[0].selectedTabID = pin.id
        let app = try launch(workspace)
        let popup = app.webViews.links["Open first in a new page"]
        XCTAssertTrue(popup.waitForExistence(timeout: 40))
        popup.tap()
        let preview = app.navigationBars["Quick View"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 10))
        preview.buttons["Close"].tap()
        approveAuxiliaryClose("Close Quick View", in: app)
        XCTAssertTrue(popup.waitForExistence(timeout: 5))
        popup.press(forDuration: 0.8)
        tap("Open Link in New Tab", in: app)
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 10))
        XCTAssertFalse(preview.exists)
    }

    @MainActor
    func testSystemDeliveryHandlerRoutesTrafficBeforeGlanceFallback() throws {
        var workspace = Workspace()
        let target = AvenSpace(name: "Work", profileID: workspace.spaces[0].profileID)
        workspace.spaces.append(target)
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = true
        preferences.trafficRules = [TrafficRule(pattern: "/second.html", spaceID: target.id)]
        workspace.preferences = preferences

        let app = try launch(workspace)
        app.open(try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html")))
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 40))
        XCTAssertFalse(app.navigationBars["Glance"].exists)
        if !app.buttons["Spaces"].isHittable { tap("Sidebar", in: app) }
        XCTAssertTrue(app.buttons["Space Work"].isSelected)
        app.terminate()

        app.open(try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html")))
        XCTAssertTrue(app.navigationBars["Glance"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.webViews.links["Second fixture page"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testTrafficEditorCreatesReordersCancelsAndSavesFirstMatch() throws {
        var workspace = Workspace()
        let work = AvenSpace(name: "Work", profileID: workspace.spaces[0].profileID)
        workspace.spaces.append(work)
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = false
        preferences.defaultLinkSpaceID = work.id
        preferences.trafficRules = [TrafficRule(pattern: "/second.html", spaceID: work.id)]
        workspace.preferences = preferences
        let app = try launch(workspace)
        tap("Page Actions", in: app)
        tap("browser-settings", in: app)
        tap("settings-links", in: app)

        func editor() {
            tap("Traffic Control", in: app)
            XCTAssertTrue(app.navigationBars["Traffic Control"].waitForExistence(timeout: 5))
        }

        func insertRule() {
            tap("Add Rule", in: app)
            let fields = app.textFields.matching(identifier: "Pattern")
            XCTAssertEqual(fields.count, 2)
            XCTAssertFalse(app.buttons["Save"].isEnabled)
            fields.element(boundBy: 1).tap()
            fields.element(boundBy: 1).typeText("/second.html")
            XCTAssertTrue(app.buttons["Save"].isEnabled)
        }

        func preview(_ destination: String) {
            let field = app.textFields["Test a URL"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText("http://127.0.0.1:8769/second.html\n")
            let form = app.collectionViews.containing(.textField, identifier: "Test a URL").firstMatch
            let result = form.cells.containing(.staticText, identifier: "Opens in").firstMatch
            for _ in 0..<2 where !result.isHittable { form.swipeUp() }
            XCTAssertTrue(result.waitForExistence(timeout: 5))
            XCTAssertTrue(result.staticTexts["Opens in, \(destination)"].exists, result.debugDescription)
        }

        func moveNewRuleFirst() {
            let up = app.buttons.matching(identifier: "Move Rule Up")
            let down = app.buttons.matching(identifier: "Move Rule Down")
            XCTAssertFalse(up.firstMatch.isEnabled)
            XCTAssertFalse(down.element(boundBy: 1).isEnabled)
            up.element(boundBy: 1).tap()
        }

        editor()
        insertRule()
        moveNewRuleFirst()
        preview("Personal")
        tap("Cancel", in: app)
        editor()
        XCTAssertEqual(app.textFields.matching(identifier: "Pattern").count, 1)
        insertRule()
        moveNewRuleFirst()
        tap("Save", in: app)
        app.terminate()
        app.launchEnvironment["AVEN_UI_TEST_INCOMING_URL"] = "http://127.0.0.1:8769/second.html"
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["Glance"].exists)
        if !app.buttons["Spaces"].isHittable { tap("Sidebar", in: app) }
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
    }

    @MainActor
    private func launch(
        _ workspace: Workspace, incoming: String? = nil, failSettingsSave: Bool = false, privateIncoming: [String] = [],
        incomingPort: String = "8769"
    ) throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        if let incoming {
            app.launchEnvironment["AVEN_UI_TEST_INCOMING_URL"] = "http://127.0.0.1:\(incomingPort)/\(incoming)"
        }
        if failSettingsSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "1" }
        if !privateIncoming.isEmpty {
            app.launchEnvironment["AVEN_UI_TEST_PRIVATE_INCOMING_URLS"] = privateIncoming.map {
                "http://127.0.0.1:8769/\($0)"
            }.joined(separator: "\n")
        }
        app.launch()
        return app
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
    private func open(_ path: String, app: XCUIApplication) {
        tap("browser-address", in: app)
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("http://127.0.0.1:8769/\(path)")
        tap("Submit Address", in: app)
    }

    @MainActor
    private func approveAuxiliaryClose(_ action: String, in app: XCUIApplication) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons[action].tap()
    }

    @MainActor
    private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected \(title)")
        button.tap()
    }
}
