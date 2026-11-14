import AvenCore
import XCTest

final class SpaceAppearanceUITests: XCTestCase {
    @MainActor
    func testLightAndDarkChromeWithSystemReduceTransparency() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This visual check exercises the iPad dock.")
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        tapSettingRow("Accessibility", in: settings)
        tapSettingRow("Display & Text Size", in: settings)
        let transparency = settings.switches["Reduce Transparency"]
        XCTAssertTrue(transparency.waitForExistence(timeout: 8))
        let initial = try XCTUnwrap(transparency.value as? String)
        defer {
            settings.activate()
            if transparency.exists { setSwitch(transparency, to: initial) }
        }
        setSwitch(transparency, to: "0")

        let app = try launch()
        verifySpace("Saffron", in: app)
        capture("light-solid-material", app: app)
        space("Lagoon", in: app).tap()
        verifySpace("Lagoon", in: app)
        capture("dark-gradient-material", app: app)

        settings.activate()
        XCTAssertTrue(transparency.waitForExistence(timeout: 8))
        setSwitch(transparency, to: "1")
        app.activate()
        verifySpace("Lagoon", in: app)
        capture("dark-gradient-opaque", app: app)
        space("Saffron", in: app).tap()
        verifySpace("Saffron", in: app)
        capture("light-solid-opaque", app: app)
    }

    @MainActor
    func testSuccessiveSpacesKeepTheSelectedLivePage() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This check uses the docked Space controls.")
        let app = try launch()
        verifySpace("Saffron", in: app)
        let original = pageInstance(in: app)
        let input = app.webViews.textFields["Live note"]
        input.tap()
        input.typeText("Keep this Saffron note")

        let lagoon = space("Lagoon", in: app)
        let grove = space("Grove", in: app)
        let saffron = space("Saffron", in: app)
        let start = Date()
        lagoon.tap()
        grove.tap()
        saffron.tap()
        print("AVEN_SPACE_SWITCH_ELAPSED \(Date().timeIntervalSince(start))")
        verifySpace("Saffron", in: app)
        XCTAssertEqual(input.value as? String, "Keep this Saffron note")
        XCTAssertEqual(pageInstance(in: app), original)
        XCTAssertFalse(app.buttons["Lagoon probe"].exists)
        XCTAssertFalse(app.buttons["Grove probe"].exists)
        capture("selected-live-page-after-switches", app: app)

        grove.tap()
        verifySpace("Grove", in: app)
        capture("selected-reverse-space", app: app)
        saffron.tap()
        verifySpace("Saffron", in: app)
        XCTAssertEqual(input.value as? String, "Keep this Saffron note")
    }

    @MainActor
    func testLargeTypeReachableSpaceAndReorderActions() throws {
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge,
            "Set the simulator system text size to Accessibility XXXL for this check.")
        let app = try launch(extraTab: true)
        verifySpace("Saffron", in: app)
        let row = app.buttons["Saffron probe"]
        let second = app.buttons["Saffron second"]
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(second.isHittable)
        XCTAssertTrue(app.buttons["New Tab"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["Page Actions"].isHittable)
        XCTAssertTrue(app.buttons["browser-address"].isHittable)
        assertExpandedDropHints(in: app)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertGreaterThan(second.frame.minY, row.frame.minY)
        capture("accessibility-text-before-reorder", app: app)

        row.press(forDuration: 0.9)
        let move = app.buttons["Move Down"].firstMatch
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        move.tap()
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(row.frame.minY, second.frame.minY)
        XCTAssertTrue(row.isSelected)
        capture("accessibility-text-after-reorder", app: app)

        var audit = [String]()
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .dynamicType]) { issue in
            audit.append(issue.compactDescription + " | " + (issue.element?.label ?? ""))
            return true
        }
        let report = XCTAttachment(string: audit.isEmpty ? "No matching audit findings" : audit.joined(separator: "\n"))
        report.name = "native-type-and-description-audit"
        report.lifetime = .keepAlways
        add(report)

        let essentials = app.otherElements["Essentials"]
        let grip = app.images["Drag Saffron second"]
        XCTAssertTrue(grip.isHittable)
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.8,
            thenDragTo: essentials.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82)),
            withVelocity: .slow, thenHoldForDuration: 0.6
        )
        XCTAssertTrue(app.buttons["Essential Saffron second"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Drag tabs here for Essentials"].exists)
    }

    @MainActor
    private func assertExpandedDropHints(in app: XCUIApplication) {
        let essentialsHint = app.staticTexts["Drag tabs here for Essentials"]
        let pinHint = app.staticTexts["Drag tabs here to pin"]
        XCTAssertTrue(essentialsHint.isHittable)
        XCTAssertTrue(pinHint.isHittable)
        XCTAssertGreaterThan(essentialsHint.frame.height, 48)
        XCTAssertGreaterThan(pinHint.frame.height, 36)
    }

    @MainActor
    private func setSwitch(_ element: XCUIElement, to value: String) {
        if element.value as? String != value {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        let expected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 5), .completed)
    }

    @MainActor
    private func tapSettingRow(_ label: String, in settings: XCUIApplication) {
        let row = settings.cells.containing(.staticText, identifier: label).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        row.tap()
    }

    @MainActor
    private func launch(extraTab: Bool = false) throws -> XCUIApplication {
        continueAfterFailure = false
        var seed = Workspace()
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = false
        preferences.contentBlocking.blockTrackers = false
        seed.preferences = preferences
        let profile = seed.spaces[0].profileID
        var gradient = SpaceGradient(hue: 0.51, spread: 0.25, hasThirdColor: true)
        gradient.moveColor(at: 0, saturation: 1)
        var light = SpaceTheme()
        light.appearance = .light
        light.opacity = 0.0
        light.grain = 1
        var dark = SpaceTheme()
        dark.appearance = .dark
        dark.opacity = 0.90
        dark.grain = 1
        dark.gradient = gradient
        var automatic = SpaceTheme()
        automatic.appearance = .automatic
        automatic.opacity = 0.60
        for (name, theme, tint, symbol) in [
            ("Saffron", light, "#FFD600", "sun.max.fill"),
            ("Lagoon", dark, nil, "water.waves"),
            ("Grove", automatic, "#09CC6B", "leaf.fill"),
        ] {
            let url = try XCTUnwrap(
                URL(string: "http://127.0.0.1:8769/workspace-live-transfer.html?role=\(name)&stage=note"))
            var tab = AvenTab(url: url, title: "\(name) probe")
            tab.customTitle = tab.title
            var space = AvenSpace(name: name, profileID: profile)
            space.symbol = symbol
            space.theme = theme
            space.themeColor = tint
            space.tabs = [tab]
            if extraTab && name == "Saffron" {
                var second = AvenTab(url: url, title: "Saffron second")
                second.customTitle = second.title
                space.tabs.append(second)
            }
            space.selectedTabID = tab.id
            if name == "Saffron" { seed.spaces = [space] } else { seed.spaces.append(space) }
        }
        seed.selectedSpaceID = seed.spaces[0].id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(seed).base64EncodedString()
        app.launch()
        try XCTSkipUnless(app.buttons["Spaces"].isHittable, "Use a regular-width iPad window with its sidebar docked.")
        XCTAssertTrue(space("Saffron", in: app).waitForExistence(timeout: 8))
        return app
    }

    @MainActor
    private func space(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons["Space \(name)"]
    }

    @MainActor
    private func verifySpace(_ name: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts["\(name) Note"].waitForExistence(timeout: 10))
        XCTAssertTrue(space(name, in: app).isSelected)
        XCTAssertTrue(app.buttons["\(name) probe"].isHittable)
        XCTAssertTrue(app.buttons["browser-address"].isHittable)
    }

    @MainActor
    private func pageInstance(in app: XCUIApplication) -> String {
        app.webViews.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Page instance ")).firstMatch
            .label
    }

    @MainActor
    private func capture(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = name + "-accessibility"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
    }
}
