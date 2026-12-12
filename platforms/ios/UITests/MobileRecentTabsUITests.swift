import AvenCore
import XCTest

final class MobileRecentTabsUITests: XCTestCase {
    @MainActor
    func testTouchSelectionClosingAndPinResetPreserveLivePagesAcrossSpaces() throws {
        var workspace = Workspace()
        let origin = tab("Personal", stage: "note")
        let spare = tab("Spare")
        let pin = tab("Studio", pinned: true)
        var studio = AvenSpace(name: "Studio", profileID: workspace.profiles[0].id)
        studio.tabs = [pin]
        studio.selectedTabID = pin.id
        workspace.spaces[0].tabs = [origin, spare]
        workspace.spaces[0].selectedTabID = origin.id
        workspace.spaces.append(studio)
        let app = try launch(workspace)

        let originMarker = pageMarker("Personal Note", app: app)
        switchSpace("Studio", app: app)
        let studioPin = app.buttons.matching(
            NSPredicate(format: "label == 'Studio' AND identifier != 'space-pins-disclosure'")
        ).firstMatch
        if !studioPin.isHittable { tap(app.buttons["Sidebar"]) }
        tap(studioPin)
        XCTAssertTrue(app.webViews.links["Open live note"].waitForExistence(timeout: 10))
        app.webViews.links["Open live note"].tap()
        let studioMarker = pageMarker("Studio Note", app: app)
        let note = app.webViews.textFields["Live note"]
        note.tap()
        note.typeText("Studio draft")
        switchSpace("Personal", app: app)

        let panel = app.navigationBars["Recent Tabs"]
        showRecentTabs(app)
        let source = row(origin, app: app)
        let destination = row(pin, app: app)
        let other = row(spare, app: app)
        XCTAssertTrue(destination.isSelected, app.debugDescription)
        XCTAssertTrue((source.value as? String)?.contains("Current Tab") == true)
        XCTAssertEqual(destination.value as? String, "Studio")
        XCTAssertLessThan(source.frame.minY, destination.frame.minY)
        XCTAssertLessThan(destination.frame.minY, other.frame.minY)
        tap(app.buttons["Previous Recent Tab"])
        XCTAssertTrue(source.isSelected)
        tap(app.buttons["Previous Recent Tab"])
        XCTAssertTrue(other.isSelected)
        tap(panel.buttons["Cancel"])
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertEqual(pageMarker("Personal Note", app: app), originMarker)

        showRecentTabs(app)
        tap(app.buttons["Reset Pin"])
        let reset = app.alerts["Reset Pin?"]
        tap(reset.buttons["Cancel"])
        XCTAssertTrue(destination.isSelected, app.debugDescription)
        tap(app.buttons["Next Recent Tab"])
        XCTAssertTrue(other.isSelected)
        tap(app.buttons["Close Tab"])
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
        XCTAssertTrue(panel.exists)
        tap(destination)
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertEqual(pageMarker("Studio Note", app: app), studioMarker)
        XCTAssertEqual(note.value as? String, "Studio draft")
        tap(app.buttons["Back"])
        XCTAssertTrue(app.webViews.staticTexts["Studio Start"].waitForExistence(timeout: 8))

        showRecentTabs(app)
        tap(app.buttons["Previous Recent Tab"])
        XCTAssertTrue(destination.isSelected)
        tap(app.buttons["Reset Pin"])
        tap(reset.buttons["Reset Pin"])
        XCTAssertTrue(reset.waitForNonExistence(timeout: 5))
        XCTAssertTrue(destination.waitForNonExistence(timeout: 5))
        tap(panel.buttons["Cancel"])
        if !studioPin.isHittable { tap(app.buttons["Sidebar"]) }
        XCTAssertTrue(studioPin.exists)
    }

    @MainActor
    func testRecentTabsStaysInsidePrivateBrowsingAndDismissesWhenEmpty() throws {
        var workspace = Workspace()
        let regular = tab("Regular")
        workspace.spaces[0].tabs = [regular]
        workspace.spaces[0].selectedTabID = regular.id
        let app = try launch(workspace)
        XCTAssertTrue(app.webViews.staticTexts["Regular Start"].waitForExistence(timeout: 10))
        pageAction("Private Browsing", app: app)
        pageAction("Recent Tabs", app: app, enabled: false)
        tap(app.buttons["page-actions-new-tab"])
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.typeText(tab("Only Private").url.absoluteString)
        tap(app.buttons["Submit Address"])
        XCTAssertTrue(app.webViews.staticTexts["Only Private Start"].waitForExistence(timeout: 10))
        showRecentTabs(app)
        XCTAssertTrue(app.buttons["Only Private Start"].exists)
        XCTAssertFalse(row(regular, app: app).exists)
        tap(app.buttons["Close Tab"])
        XCTAssertTrue(app.navigationBars["Recent Tabs"].waitForNonExistence(timeout: 5))
        pageAction("Exit Private Browsing", app: app)
        showRecentTabs(app)
        XCTAssertTrue(row(regular, app: app).exists)
        XCTAssertFalse(app.buttons["Only Private Start"].exists)
    }

    @MainActor
    func testIPadBrowserMenuExposesRecentTabsWhenAnOlderShortcutOwnsTheDefault() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS menu bar.")
        }
        var workspace = Workspace()
        let current = tab("Current")
        let recent = tab("Recent")
        workspace.spaces[0].tabs = [current, recent]
        workspace.spaces[0].selectedTabID = current.id
        workspace.mobileShortcutOverrides = [
            "newTab": ShortcutOverride(
                binding: ShortcutBinding("u", modifiers: UInt(UIKeyModifierFlags([.shift, .command]).rawValue)))
        ]
        let app = try launch(workspace)
        XCTAssertTrue(app.webViews.staticTexts["Current Start"].waitForExistence(timeout: 10))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.001))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.1)
        let browser = springboard.buttons["Browser"]
        try XCTSkipUnless(browser.waitForExistence(timeout: 5), "Run in Windowed Apps or Stage Manager.")
        browser.tap()
        let recentMenu = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Recent Tabs…'")).firstMatch
        tap(recentMenu)
        XCTAssertTrue(app.navigationBars["Recent Tabs"].waitForExistence(timeout: 5))
        XCTAssertTrue(row(recent, app: app).isSelected)
        tap(app.navigationBars["Recent Tabs"].buttons["Open"])
        XCTAssertTrue(app.webViews.staticTexts["Recent Start"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launch(_ workspace: Workspace) throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    private func tab(_ title: String, stage: String = "start", pinned: Bool = false) -> AvenTab {
        var url = URLComponents(string: "http://127.0.0.1:8769/workspace-live-transfer.html")!
        url.queryItems = [.init(name: "role", value: title), .init(name: "stage", value: stage)]
        return AvenTab(url: url.url!, title: title, pinned: pinned)
    }

    @MainActor
    private func showRecentTabs(_ app: XCUIApplication) {
        pageAction("Recent Tabs", app: app)
        XCTAssertTrue(app.navigationBars["Recent Tabs"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func pageAction(_ action: String, app: XCUIApplication, enabled: Bool = true) {
        tap(app.buttons["Page Actions"])
        let item = app.buttons[action].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertEqual(item.isEnabled, enabled)
        if enabled { item.tap() }
    }

    @MainActor
    private func row(_ tab: AvenTab, app: XCUIApplication) -> XCUIElement {
        app.buttons["recent-tab-\(tab.id.uuidString)"]
    }

    @MainActor
    private func pageMarker(_ title: String, app: XCUIApplication) -> String {
        XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 10))
        let marker = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Page instance '"))
            .firstMatch
        XCTAssertTrue(marker.exists)
        return marker.label
    }

    @MainActor
    private func switchSpace(_ space: String, app: XCUIApplication) {
        let item = app.buttons["Space \(space)"]
        if !item.isHittable { tap(app.buttons["Sidebar"]) }
        tap(item)
        XCTAssertTrue(item.isSelected)
        let close = app.buttons["Close Sidebar"]
        if close.isHittable { tap(close) }
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5), element.debugDescription)
        element.tap()
    }
}
