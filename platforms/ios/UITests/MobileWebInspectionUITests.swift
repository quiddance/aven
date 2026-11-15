import AvenCore
import XCTest

final class MobileWebInspectionUITests: XCTestCase {
    @MainActor
    func testInspectionStatusInExpandedAndCollapsedBrowserChrome() throws {
        let app = try launch(fixture("scroll-chrome.html?feature=fixture"))
        waitForPage("Scroll fixture", in: app)
        let actions = app.buttons["Page Actions"]
        let address = app.buttons["browser-address"]
        let badge = app.buttons["collapsed-browser-address"]
        let page = app.webViews.firstMatch
        let actionsFrame = actions.frame
        let compact = address.frame.midY > app.frame.midY
        var badgeFrame: CGRect?
        captureStatus(actions, name: "Page Actions before inspection")
        if compact {
            page.swipeUp()
            XCTAssertTrue(badge.waitForExistence(timeout: 5))
            XCTAssertEqual(badge.value as? String, "127.0.0.1")
            badgeFrame = badge.frame
            captureStatus(badge, name: "Collapsed hostname before inspection")
            tap(badge)
            XCTAssertTrue(address.waitForExistence(timeout: 5))
        }

        approveInspection(in: app)
        XCTAssertEqual(actions.frame, actionsFrame)
        captureStatus(actions, name: "Page Actions with inspection on")
        page.swipeUp()
        if let badgeFrame {
            XCTAssertTrue(badge.waitForExistence(timeout: 5))
            XCTAssertEqual(badge.value as? String, "127.0.0.1, Web Inspection On")
            XCTAssertEqual(badge.frame, badgeFrame)
            XCTAssertFalse(actions.exists)
            captureStatus(badge, name: "Collapsed hostname with inspection on")
            tap(badge)
            XCTAssertTrue(address.waitForExistence(timeout: 5))
            XCTAssertFalse(app.textFields["address-input"].exists)
        } else {
            XCTAssertFalse(badge.exists)
        }
        assertInspection(true, in: app)
        action("Stop Web Inspection", in: app)
        assertInspection(false, in: app)
        XCTAssertEqual(actions.frame, actionsFrame)
        captureStatus(actions, name: "Page Actions after stopping inspection")
        if let badgeFrame {
            page.swipeUp()
            XCTAssertTrue(badge.waitForExistence(timeout: 5))
            XCTAssertEqual(badge.value as? String, "127.0.0.1")
            XCTAssertEqual(badge.frame, badgeFrame)
            captureStatus(badge, name: "Collapsed hostname after stopping inspection")
        }
    }

    @MainActor
    func testFreshWorkspaceRemainsUninspectableUntilExplicitApproval() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_SHOW_ONBOARDING"] = "1"
        app.launch()
        XCTAssertTrue(app.staticTexts["Make yourself at home on the web."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Page Actions"].isHittable)
        tap(app.buttons["Skip Setup"])
        XCTAssertTrue(app.buttons["Skip Setup"].waitForNonExistence(timeout: 8))
        openActions(in: app)
        let newTab = app.buttons["page-actions-new-tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Inspect with Safari"].exists)
        XCTAssertFalse(app.buttons["Stop Web Inspection"].exists)

        tap(newTab)
        let address = app.textFields["address-input"]
        tap(address)
        address.typeText(try fixture("first.html").url.absoluteString)
        tap(app.buttons["Submit Address"])
        waitForPage("First page", in: app)
        assertInspection(false, in: app)
        approveInspection(in: app)
        action("Stop Web Inspection", in: app)
    }

    @MainActor
    func testInspectionRequiresConsentAndStopsOnReloadAddressBackgroundAndRelaunch() throws {
        let tab = try fixture("page-actions.html")
        let app = try launch(tab)
        waitForPage("Page Actions Fixture", in: app)
        let prompt = requestInspection(in: app)
        let disclosure = prompt.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "127.0.0.1")).firstMatch
        XCTAssertTrue(disclosure.exists)
        for detail in ["view and control", "embedded content", "network requests", "signed-in content"] {
            XCTAssertTrue(disclosure.label.contains(detail))
        }
        tap(prompt.buttons["Cancel"])
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        assertInspection(false, in: app)

        approveInspection(in: app)
        action("Stop Web Inspection", in: app)
        assertInspection(false, in: app)
        approveInspection(in: app)
        tap(app.buttons["Reload"])
        waitForPage("Page Actions Fixture", in: app)
        approveInspection(in: app)
        tap(app.webViews.buttons["Change address"])
        waitForPage("History route retained the live page and cookie", in: app)
        approveInspection(in: app)

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 8))
        let background = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                app.state == .runningBackground || app.state == .runningBackgroundSuspended
            }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [background], timeout: 8), .completed)
        app.activate()
        waitForPage("History route retained the live page and cookie", in: app)
        assertInspection(false, in: app)
        tap(app.buttons["Back"])
        waitForPage("Page Actions Fixture", in: app)
        approveInspection(in: app)
        app.terminate()
        app.launch()
        waitForPage("Page Actions Fixture", in: app)
        approveInspection(in: app)
        action("Stop Web Inspection", in: app)
    }

    @MainActor
    func testNavigationExpiresTheInspectionDisclosureAndNeedsFreshConsent() throws {
        let app = try launch(fixture("website-profile-navigation.html"))
        waitForPage("Original website", in: app)
        tap(app.webViews.buttons["Open another host shortly"])
        let prompt = requestInspection(in: app)
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 28), "The old disclosure should close on navigation.")
        waitForPage("Second page", in: app)
        let replacement = requestInspection(in: app)
        let host = replacement.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "localhost")).firstMatch
        XCTAssertTrue(host.exists)
        XCTAssertFalse(
            replacement.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", "127.0.0.1")
            ).firstMatch.exists)
        tap(replacement.buttons["Allow Inspection"])
        XCTAssertTrue(replacement.waitForNonExistence(timeout: 5))
        assertInspection(true, in: app)
        tap(app.buttons["Back"])
        waitForPage("Original website", in: app)
        approveInspection(in: app)
        action("Stop Web Inspection", in: app)
    }

    @MainActor
    func testSwitchingProfileEnteringPrivateOpeningPreviewAndClosingRevokeInspection() throws {
        let source = try fixture("auxiliary.html")
        let other = try fixture("second.html")
        let app = try launch(source, separate: other)
        waitForPage("Auxiliary links", in: app)
        approveInspection(in: app)
        selectRecent(other, in: app)
        waitForPage("Second page", in: app)
        approveInspection(in: app)
        action("Close Tab", in: app)
        selectRecent(source, in: app)
        waitForPage("Auxiliary links", in: app)
        approveInspection(in: app)

        let link = app.webViews.links["Preview first page"]
        XCTAssertTrue(link.exists)
        link.press(forDuration: 0.8)
        tap(app.buttons["Quick View"].firstMatch)
        let preview = app.navigationBars["Quick View"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        waitForPage("First page", in: app)
        XCTAssertFalse(preview.buttons["Inspect with Safari"].exists)
        XCTAssertFalse(preview.buttons["Stop Web Inspection"].exists)
        tap(preview.buttons["Close"])
        tap(app.alerts["Close This Quick View?"].buttons["Close Quick View"])
        XCTAssertTrue(preview.waitForNonExistence(timeout: 5))
        waitForPage("Auxiliary links", in: app)
        approveInspection(in: app)

        action("Private Browsing", in: app)
        action("page-actions-new-tab", in: app)
        let address = app.textFields["address-input"]
        tap(address)
        address.typeText(other.url.absoluteString)
        tap(app.buttons["Submit Address"])
        waitForPage("Second page", in: app)
        openActions(in: app)
        XCTAssertTrue(app.buttons["Exit Private Browsing"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Inspect with Safari"].exists)
        XCTAssertFalse(app.buttons["Stop Web Inspection"].exists)
        tapMenuAction("Exit Private Browsing", in: app)
        waitForPage("Auxiliary links", in: app)
        approveInspection(in: app)
        action("Stop Web Inspection", in: app)
    }

    private func fixture(_ path: String) throws -> AvenTab {
        AvenTab(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/\(path)")))
    }

    @MainActor
    private func launch(_ selected: AvenTab, separate: AvenTab? = nil) throws -> XCUIApplication {
        continueAfterFailure = false
        var workspace = Workspace()
        workspace.spaces[0].tabs = [selected]
        workspace.spaces[0].selectedTabID = selected.id
        if let separate {
            let profile = AvenProfile(name: "Inspection test's other profile")
            workspace.profiles.append(profile)
            var space = AvenSpace(name: "Other profile", profileID: profile.id)
            space.tabs = [separate]
            space.selectedTabID = separate.id
            workspace.spaces.append(space)
        }
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    @MainActor
    private func waitForPage(_ heading: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts[heading].firstMatch.waitForExistence(timeout: 12))
    }

    @MainActor
    private func requestInspection(in app: XCUIApplication) -> XCUIElement {
        action("Inspect with Safari", in: app)
        let prompt = app.alerts["Allow Web Inspection?"]
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        return prompt
    }

    @MainActor
    private func approveInspection(in app: XCUIApplication) {
        let prompt = requestInspection(in: app)
        tap(prompt.buttons["Allow Inspection"])
        XCTAssertTrue(prompt.waitForNonExistence(timeout: 5))
        assertInspection(true, in: app)
    }

    @MainActor
    private func assertInspection(_ active: Bool, in app: XCUIApplication) {
        XCTAssertEqual(app.buttons["Page Actions"].value as? String == "Web Inspection On", active)
    }

    @MainActor
    private func selectRecent(_ tab: AvenTab, in app: XCUIApplication) {
        action("Recent Tabs", in: app)
        tap(app.buttons["recent-tab-\(tab.id.uuidString)"])
        XCTAssertTrue(app.navigationBars["Recent Tabs"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func action(_ label: String, in app: XCUIApplication) {
        openActions(in: app)
        tapMenuAction(label, in: app)
    }

    @MainActor
    private func tapMenuAction(_ label: String, in app: XCUIApplication) {
        let actions = app.buttons.matching(identifier: label)
        XCTAssertTrue(actions.firstMatch.waitForExistence(timeout: 5))
        // A zero-sized browser shortcut button can have the same label as the native menu item.
        guard let item = actions.allElementsBoundByIndex.first(where: { !$0.frame.isEmpty }) else {
            XCTFail("No native menu item for \(label)")
            return
        }
        item.tap()
    }

    @MainActor
    private func openActions(in app: XCUIApplication) {
        let menu = app.buttons["Page Actions"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6))
        if menu.isHittable {
            menu.tap()
        } else {
            // iOS 17 can omit the hit point for the accessibility wrapper of this visible 44-point menu.
            menu.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        }
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), element.debugDescription)
        XCTAssertTrue(element.isHittable, element.debugDescription)
        element.tap()
    }

    @MainActor
    private func captureStatus(_ element: XCUIElement, name: String) {
        let screenshot = XCTAttachment(screenshot: element.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }
}
