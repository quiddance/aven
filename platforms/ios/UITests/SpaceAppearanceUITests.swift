import AvenCore
import GameController
import XCTest

final class SpaceAppearanceUITests: XCTestCase {
    @MainActor
    func testCompactGradientGesturesPreviewAndPersistOnlyTheirSpace() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "Use the compact iPhone editor.")
        let app = try launch(dockRequired: false)
        print("AVEN_THEME_WORKSPACE \(app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] ?? "?")")
        print("AVEN_THEME_TYPE \(UIApplication.shared.preferredContentSizeCategory.rawValue)")
        let saffron = keepLiveNote("Saffron", app: app)
        showThemeDrawer(app)
        space("Lagoon", in: app).tap()
        press("Close Sidebar", in: app)
        let lagoon = keepLiveNote("Lagoon", app: app)
        showThemeDrawer(app)
        space("Saffron", in: app).tap()
        press("Close Sidebar", in: app)
        verifyThemeLiveNote("Saffron", marker: saffron, app: app)

        openInactiveLagoonEditor(app)
        let name = app.textFields["space-editor-name"]
        XCTAssertEqual(name.value as? String, "Lagoon")
        press("Star", in: app)
        press("Theme", in: app)
        let draft = moveCompactGradientHandles(app)
        let editor = app.scrollViews["space-editor-content"]
        let opacity = editor.sliders["Opacity"]
        let grain = editor.sliders["Grain"]
        for _ in 0..<3 where !grain.isHittable { editor.swipeUp(velocity: .slow) }
        XCTAssertTrue(grain.isHittable)
        XCTAssertTrue(opacity.isHittable)
        let previousOpacity = opacity.value as? String
        let previousGrain = grain.value as? String
        opacity.adjust(toNormalizedSliderPosition: 0.39)
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            for _ in 0..<4 where !editor.frame.contains(grain.frame) { editor.swipeUp(velocity: .slow) }
            let track = grain.frame
            let window = app.windows.firstMatch
            let bounds = window.frame
            func onTrack(_ x: CGFloat) -> XCUICoordinate {
                window.coordinate(
                    withNormalizedOffset: CGVector(
                        dx: (x - bounds.minX) / bounds.width, dy: (track.midY - bounds.minY) / bounds.height))
            }
            onTrack(track.maxX - 18).press(
                forDuration: 0.15, thenDragTo: onTrack(track.minX + track.width * 0.28),
                withVelocity: .slow, thenHoldForDuration: 0.1)
        } else {
            grain.adjust(toNormalizedSliderPosition: 0.28)
        }
        let savedOpacity = try XCTUnwrap(opacity.value as? String)
        let savedGrain = try XCTUnwrap(grain.value as? String)
        XCTAssertNotEqual(savedOpacity, previousOpacity)
        XCTAssertNotEqual(savedGrain, previousGrain)
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            XCTAssertGreaterThan(grain.frame.width, editor.frame.width - 10)
        }
        capture("compact-theme-sliders-adjusted", app: app)
        print("AVEN_THEME_DRAFT handles=\(draft) opacity=\(savedOpacity) grain=\(savedGrain)")
        showWheel(app)
        capture("compact-theme-edited-preview", app: app)
        XCTAssertTrue(app.buttons["Save"].isHittable)
        press("Save", in: app)
        XCTAssertTrue(app.navigationBars["Manage Spaces"].waitForExistence(timeout: 8))
        press("Done", in: app)
        verifyThemeLiveNote("Saffron", marker: saffron, app: app)
        showThemeDrawer(app)
        space("Lagoon", in: app).tap()
        press("Close Sidebar", in: app)
        verifyThemeLiveNote("Lagoon", marker: lagoon, app: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Lagoon Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Lagoon")
        XCTAssertTrue(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertEqual(gradientHandles(app).compactMap { $0.value as? String }, draft)
        for _ in 0..<3 where !grain.isHittable { editor.swipeUp(velocity: .slow) }
        XCTAssertEqual(opacity.value as? String, savedOpacity)
        XCTAssertEqual(grain.value as? String, savedGrain)
        press("Cancel", in: app)
        showThemeDrawer(app)
        space("Saffron", in: app).tap()
        press("Close Sidebar", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Saffron")
        XCTAssertFalse(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Light"].isSelected)
        XCTAssertFalse(app.buttons["Gradient"].isSelected)
        for _ in 0..<3 where !grain.isHittable { editor.swipeUp(velocity: .slow) }
        XCTAssertEqual(opacity.value as? String, "0%")
        XCTAssertEqual(grain.value as? String, "100%")
        press("Cancel", in: app)
    }

    @MainActor
    func testAccessibilityGradientHandlesRemainReachableInNarrowIPadWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Use an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        let app = try launch(dockRequired: false)
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory,
            "Choose an accessibility text size before running this check.")
        resizeThemeIPad(app)
        print("AVEN_THEME_WORKSPACE \(app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] ?? "?")")
        print("AVEN_THEME_TYPE \(UIApplication.shared.preferredContentSizeCategory.rawValue)")
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))
        let saffron = pageInstance(in: app)

        openInactiveLagoonEditor(app)
        press("Theme", in: app)
        let draft = moveCompactGradientHandles(app)
        press("Save", in: app)
        XCTAssertTrue(app.navigationBars["Manage Spaces"].waitForExistence(timeout: 8))
        press("Done", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))
        XCTAssertEqual(pageInstance(in: app), saffron)
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Light"].isSelected)
        XCTAssertFalse(app.buttons["Gradient"].isSelected)
        press("Cancel", in: app)

        showThemeDrawer(app)
        space("Lagoon", in: app).tap()
        press("Close Sidebar", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Lagoon Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Lagoon")
        press("Theme", in: app)
        XCTAssertEqual(gradientHandles(app).compactMap { $0.value as? String }, draft)
        press("Cancel", in: app)
    }

    @MainActor
    private func resizeThemeIPad(_ app: XCUIApplication) {
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        let window = app.windows.firstMatch
        let before = window.frame
        if address.frame.midY < before.midY {
            window.coordinate(withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
                .press(
                    forDuration: 0.3,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.70)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        XCTAssertLessThan(window.frame.width, 500)
        XCTAssertGreaterThan(address.frame.midY, window.frame.midY)
    }

    @MainActor
    private func showThemeDrawer(_ app: XCUIApplication) {
        if !app.buttons["Close Sidebar"].isHittable { press("Sidebar", in: app) }
        XCTAssertTrue(app.buttons["Close Sidebar"].isHittable)
    }

    @MainActor
    private func keepLiveNote(_ name: String, app: XCUIApplication) -> String {
        let page = app.webViews.staticTexts["\(name) Note"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let marker = pageInstance(in: app)
        XCTAssertTrue(marker.hasPrefix("Page instance "))
        let note = app.webViews.textFields["Live note"]
        note.tap()
        note.typeText("\(name) live note")
        page.tap()
        return marker
    }

    @MainActor
    private func verifyThemeLiveNote(_ name: String, marker: String, app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts["\(name) Note"].waitForExistence(timeout: 10))
        XCTAssertEqual(pageInstance(in: app), marker)
        XCTAssertEqual(app.webViews.textFields["Live note"].value as? String, "\(name) live note")
    }

    @MainActor
    private func openInactiveLagoonEditor(_ app: XCUIApplication) {
        showThemeDrawer(app)
        XCTAssertTrue(space("Saffron", in: app).isSelected)
        press("Space Settings", in: app)
        press("Manage Spaces", in: app)
        XCTAssertTrue(app.navigationBars["Manage Spaces"].waitForExistence(timeout: 8))
        tapManagedSpaceEditor("Lagoon", in: app)
        XCTAssertTrue(app.navigationBars["Edit Space"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func tapManagedSpaceEditor(_ title: String, in app: XCUIApplication) {
        let edit = app.buttons["Edit \(title)"]
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        let window = app.windows.firstMatch
        if !window.frame.contains(midpoint(of: edit)) || !edit.isHittable {
            let columns = app.scrollViews.containing(.other, identifier: "\(title) Space").firstMatch
            XCTAssertTrue(columns.exists)
            for _ in 0..<3 where !columns.frame.contains(midpoint(of: edit)) {
                columns.swipeLeft(velocity: .slow)
            }
            XCTAssertTrue(columns.frame.contains(midpoint(of: edit)))
        }
        edit.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    @MainActor
    private func midpoint(of element: XCUIElement) -> CGPoint {
        let frame = element.frame
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    @MainActor
    private func moveCompactGradientHandles(_ app: XCUIApplication) -> [String] {
        let editor = app.scrollViews["space-editor-content"]
        let preset = app.buttons["Dusk, 2-color gradient"]
        for _ in 0..<3 where !preset.isHittable { editor.swipeUp(velocity: .slow) }
        XCTAssertTrue(preset.isHittable)
        preset.tap()
        XCTAssertTrue(preset.isSelected)
        showWheel(app)
        let handles = gradientHandles(app)
        XCTAssertFalse(handles[2].exists)
        let original = handles.prefix(2).compactMap { $0.value as? String }
        XCTAssertEqual(original.count, 2)
        let primaryFrame = handles[0].frame
        let otherFrame = handles[1].frame
        let center = CGPoint(x: (primaryFrame.midX + otherFrame.midX) / 2, y: (primaryFrame.midY + otherFrame.midY) / 2)
        capture("compact-theme-pair-before-drag", app: app)
        dragThemeHandle(handles[0], center: center, angle: .pi / 3, radiusScale: 1.25, app: app)
        let movedPair = handles.prefix(2).compactMap { $0.value as? String }
        XCTAssertNotEqual(movedPair[0], original[0])
        XCTAssertNotEqual(movedPair[1], original[1])
        dragThemeHandle(handles[1], center: center, angle: .pi / 12, app: app)
        XCTAssertEqual(handles.prefix(2).compactMap { $0.value as? String }, movedPair)
        capture("compact-theme-pair-after-drag", app: app)

        let primaryBeforeAdd = midpoint(of: handles[0])
        let add = app.buttons["Add Color"]
        let viewport = editor.frame.insetBy(dx: 5, dy: 28)
        for _ in 0..<3 where !viewport.contains(midpoint(of: add)) {
            let direction = midpoint(of: add).y > viewport.midY ? -1.0 : 1.0
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
                .press(
                    forDuration: 0.1,
                    thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5 + direction * 0.18)),
                    withVelocity: .slow, thenHoldForDuration: 0.4)
        }
        XCTAssertTrue(viewport.contains(midpoint(of: add)))
        capture("compact-theme-palette-controls-reached", app: app)
        add.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(handles[2].waitForExistence(timeout: 6))
        XCTAssertFalse(add.isEnabled)
        if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
            editor.swipeDown(velocity: .slow)
            let gradientButton = app.buttons["Gradient"]
            for handle in handles { XCTAssertFalse(gradientButton.frame.intersects(handle.frame)) }
        }
        showWheel(app)
        let primaryAfterAdd = midpoint(of: handles[0])
        let currentCenter = CGPoint(
            x: center.x + primaryAfterAdd.x - primaryBeforeAdd.x, y: center.y + primaryAfterAdd.y - primaryBeforeAdd.y)
        let movedFirst = handles.compactMap { $0.value as? String }
        dragThemeHandle(handles[1], center: currentCenter, angle: .pi / 9, app: app)
        let movedSecond = handles.compactMap { $0.value as? String }
        XCTAssertEqual(movedSecond[0], movedFirst[0])
        XCTAssertNotEqual(movedSecond[1], movedFirst[1])
        XCTAssertNotEqual(movedSecond[2], movedFirst[2])
        dragThemeHandle(handles[2], center: currentCenter, angle: .pi / 12, app: app)
        let movedThird = handles.compactMap { $0.value as? String }
        XCTAssertEqual(movedThird[0], movedSecond[0])
        XCTAssertNotEqual(movedThird[1], movedSecond[1])
        XCTAssertNotEqual(movedThird[2], movedSecond[2])
        capture("compact-theme-trio-after-drag", app: app)
        return movedThird
    }

    @MainActor
    private func showWheel(_ app: XCUIApplication) {
        let editor = app.scrollViews["space-editor-content"]
        let primary = gradientHandles(app)[0]
        for _ in 0..<3 where !primary.isHittable { editor.swipeDown(velocity: .slow) }
        XCTAssertTrue(primary.isHittable)
    }

    @MainActor
    private func gradientHandles(_ app: XCUIApplication) -> [XCUIElement] {
        ["Primary Color", "Complementary Color", "Bottom Color"].map { name in
            app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
        }
    }

    @MainActor
    private func dragThemeHandle(
        _ handle: XCUIElement, center: CGPoint, angle: CGFloat, radiusScale: CGFloat = 1, app: XCUIApplication
    ) {
        XCTAssertTrue(handle.isHittable)
        let x = (handle.frame.midX - center.x) * radiusScale
        let y = (handle.frame.midY - center.y) * radiusScale
        let point = CGPoint(
            x: center.x + x * cos(angle) - y * sin(angle),
            y: center.y + x * sin(angle) + y * cos(angle))
        let window = app.windows.firstMatch
        let frame = window.frame
        XCTAssertTrue(frame.insetBy(dx: 3, dy: 3).contains(point))
        let target = window.coordinate(
            withNormalizedOffset: CGVector(
                dx: (point.x - frame.minX) / frame.width, dy: (point.y - frame.minY) / frame.height))
        handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.12)
    }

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
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "This check uses the docked iPad controls.")
        let app = try launch(extraTab: true, dockRequired: false)
        let pinsHeader = app.buttons["space-pins-disclosure"]
        try XCTSkipUnless(
            pinsHeader.waitForExistence(timeout: 8) && !app.buttons["Close Sidebar"].exists,
            "Use a regular-width iPad window with its sidebar docked.")
        verifySpace("Saffron", in: app)
        let row = app.buttons["Saffron probe"]
        let second = app.buttons["Saffron second"]
        XCTAssertTrue(row.isHittable)
        XCTAssertTrue(second.isHittable)
        XCTAssertTrue(app.buttons["New Tab"].firstMatch.isHittable)
        let originalPage = pageInstance(in: app)
        let pageActions = app.buttons["Page Actions"]
        XCTAssertTrue(pageActions.exists)
        XCTAssertGreaterThanOrEqual(pageActions.frame.width, 44)
        XCTAssertGreaterThanOrEqual(pageActions.frame.height, 44)
        // The outer accessibility button reports no hit point on iPadOS 17.
        pageActions.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        let newTabAction = app.buttons["page-actions-new-tab"]
        XCTAssertTrue(newTabAction.waitForExistence(timeout: 5))
        capture("accessibility-text-page-actions-menu", app: app)
        newTabAction.tap()
        let addressInput = app.textFields["address-input"]
        XCTAssertTrue(addressInput.waitForExistence(timeout: 5))
        press("Cancel", in: app)
        XCTAssertTrue(addressInput.waitForNonExistence(timeout: 5))
        XCTAssertEqual(pageInstance(in: app), originalPage)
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
    func testSpaceDraftRemainsIsolatedAfterBackgroundInterruption() throws {
        let app = try launch(dockRequired: false)
        let saffron = keepLiveNote("Saffron", app: app)
        openSpaceEditor(app, space: "Saffron")
        let name = app.textFields["space-editor-name"]
        let editor = app.navigationBars["Edit Space"]
        press("Star", in: app)
        press("Theme", in: app)
        press("Dark", in: app)
        press("Identity", in: app)
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        name.typeText(" Unsaved")
        XCTAssertEqual(name.value as? String, "Saffron Unsaved")
        XCTAssertTrue(app.buttons["Star"].isSelected)

        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let homeIcon = springboard.icons["Aven"].firstMatch
        let leftBrowser = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                app.state == .runningBackground || app.state == .runningBackgroundSuspended || homeIcon.isHittable
            }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [leftBrowser], timeout: 8), .completed)
        app.activate()
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Saffron Unsaved")
        XCTAssertTrue(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        press("Cancel", in: app)
        XCTAssertTrue(editor.waitForNonExistence(timeout: 8))
        verifyThemeLiveNote("Saffron", marker: saffron, app: app)

        selectSpace("Lagoon", in: app)
        let lagoon = keepLiveNote("Lagoon", app: app)
        openSpaceEditor(app, space: "Lagoon")
        XCTAssertEqual(name.value as? String, "Lagoon")
        XCTAssertFalse(app.buttons["Star"].isSelected)
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        name.typeText(" Reference")
        XCTAssertEqual(name.value as? String, "Lagoon Reference")
        let emoji = app.textFields["Custom Emoji"]
        emoji.tap()
        emoji.typeText("🌿")
        XCTAssertEqual(emoji.value as? String, "🌿")
        press("Theme", in: app)
        press("Light", in: app)
        press("Save", in: app)
        verifyThemeLiveNote("Lagoon", marker: lagoon, app: app)
        selectSpace("Saffron", in: app)
        verifyThemeLiveNote("Saffron", marker: saffron, app: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Saffron")
        XCTAssertEqual(name.value as? String, "Saffron")
        XCTAssertFalse(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Light"].isSelected)
        press("Cancel", in: app)
        selectSpace("Lagoon Reference", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Lagoon Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Lagoon Reference")
        XCTAssertEqual(name.value as? String, "Lagoon Reference")
        XCTAssertEqual(emoji.value as? String, "🌿")
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Light"].isSelected)
        press("Cancel", in: app)
    }

    @MainActor
    private func selectSpace(_ name: String, in app: XCUIApplication) {
        let space = space(name, in: app)
        if !space.isHittable { press("Sidebar", in: app) }
        XCTAssertTrue(space.waitForExistence(timeout: 8))
        space.tap()
        XCTAssertTrue(space.isSelected)
        if app.buttons["Close Sidebar"].isHittable { press("Close Sidebar", in: app) }
    }

    @MainActor
    func testKeyboardEntryAndSubmitKeepTheActiveSpaceWhileEditingAnother() throws {
        try verifySpaceEditorKeyboard()
    }

    @MainActor
    func testCompactIPadKeyboardEntryAndSubmitKeepTheActiveSpaceWhileEditingAnother() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try verifySpaceEditorKeyboard(compact: true)
    }

    @MainActor
    private func verifySpaceEditorKeyboard(compact: Bool = false) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Use an iPad workspace.")
        let app = try launch(dockRequired: false)
        if compact {
            resizeThemeIPad(app)
            print("AVEN_SPACE_KEYBOARD_WINDOW \(app.windows.firstMatch.frame)")
        }
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))

        let manager = app.navigationBars["Manage Spaces"]
        let editor = app.navigationBars["Edit Space"]
        let name = app.textFields["space-editor-name"]
        let closeSidebar = app.buttons["Close Sidebar"]
        func openManager() {
            if !app.buttons["space-pins-disclosure"].isHittable { showThemeDrawer(app) }
            press("Space Settings", in: app)
            press("Manage Spaces", in: app)
            XCTAssertTrue(manager.waitForExistence(timeout: 7))
        }
        func closeManager() {
            manager.buttons["Done"].tap()
            XCTAssertTrue(manager.waitForNonExistence(timeout: 7))
            if closeSidebar.isHittable { closeSidebar.tap() }
        }
        func edit(_ title: String) {
            tapManagedSpaceEditor(title, in: app)
            XCTAssertTrue(editor.waitForExistence(timeout: 7))
            XCTAssertEqual(name.value as? String, title)
        }
        func enter(_ digit: String, after title: String) {
            let hasKeyboard = GCKeyboard.coalesced != nil
            app.typeKey(digit, modifierFlags: [])
            let enteredWithoutTap = name.value as? String == title + digit
            print("AVEN_SPACE_KEYBOARD_CONTROL connected=\(hasKeyboard) noTap=\(enteredWithoutTap) digit=\(digit)")
            // The runner's keyboard state can differ from the browser's before its first key event.
            if !enteredWithoutTap && !hasKeyboard {
                XCTAssertEqual(name.value as? String, title)
                name.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
                app.typeKey(digit, modifierFlags: [])
            }
            XCTAssertEqual(name.value as? String, title + digit)
        }

        openManager()
        edit("Lagoon")
        enter("7", after: "Lagoon")
        editor.buttons["Cancel"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 7))
        closeManager()

        let document = keepLiveNote("Saffron", app: app)
        openManager()
        edit("Lagoon")
        enter("8", after: "Lagoon")
        name.typeText("\n")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 7))
        edit("Lagoon8")
        if GCKeyboard.coalesced == nil { name.tap() }
        name.typeText("\n")
        XCTAssertTrue(editor.waitForNonExistence(timeout: 7))
        XCTAssertEqual(app.buttons.matching(identifier: "Edit Lagoon8").count, 1)
        XCTAssertFalse(app.buttons["Edit Lagoon"].exists)
        closeManager()
        verifyThemeLiveNote("Saffron", marker: document, app: app)
        if !space("Saffron", in: app).isHittable { showThemeDrawer(app) }
        XCTAssertTrue(space("Saffron", in: app).isSelected)
    }

    @MainActor
    func testActiveSpaceDraftPreviewCancelAndRelaunch() throws {
        try verifyActiveSpaceDraft(previewsDock: true)
    }

    @MainActor
    func testActiveSpaceDraftPreviewWithSystemReduceMotion() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        let control = motionSetting(in: settings)
        let initial = try XCTUnwrap(control.value as? String)
        defer {
            let restored = motionSetting(in: settings)
            setMotionSetting(restored, to: initial)
            capture("active-draft-motion-restored", app: settings)
            print("AVEN_REDUCE_MOTION_RESTORED \(restored.value ?? "unknown")")
        }
        setMotionSetting(control, to: "1")
        capture("active-draft-motion-enabled", app: settings)
        try verifyActiveSpaceDraft(previewsDock: false)
    }

    @MainActor
    private func motionSetting(in settings: XCUIApplication) -> XCUIElement {
        settings.launch()
        let motion = settings.cells.containing(.staticText, identifier: "Motion").firstMatch
        let control = settings.switches["Reduce Motion"]
        if !control.exists {
            if !motion.exists { tapSettingRow("Accessibility", in: settings) }
            XCTAssertTrue(motion.waitForExistence(timeout: 8))
            motion.tap()
        }
        XCTAssertTrue(control.waitForExistence(timeout: 8))
        return control
    }

    @MainActor
    private func setMotionSetting(_ control: XCUIElement, to value: String) {
        for position in [0.88, 0.94] {
            if control.value as? String != value {
                control.coordinate(withNormalizedOffset: CGVector(dx: position, dy: 0.5)).tap()
            }
            let expected = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "value == %@", value), object: control)
            if XCTWaiter.wait(for: [expected], timeout: 3) == .completed { return }
        }
        XCTAssertEqual(control.value as? String, value)
    }

    @MainActor
    private func verifyActiveSpaceDraft(previewsDock: Bool) throws {
        let app = try launch(dockRequired: previewsDock)
        if !previewsDock {
            try XCTSkipIf(space("Saffron", in: app).isHittable, "Use the compact browser drawer.")
        }
        let page = app.webViews.staticTexts["Saffron Note"]
        let input = app.webViews.textFields["Live note"]
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        let initialPage = pageInstance(in: app)
        XCTAssertTrue(initialPage.hasPrefix("Page instance "))
        input.tap()
        input.typeText("Live Space draft note")
        app.webViews.staticTexts["Saffron Note"].tap()

        openSpaceEditor(app, space: "Saffron", captureBefore: true)
        editSpaceDraft(app, previewsDock: previewsDock)
        capture("active-draft-dark", app: app)
        press("Cancel", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        XCTAssertEqual(pageInstance(in: app), initialPage)
        XCTAssertEqual(input.value as? String, "Live Space draft note")
        capture("active-draft-cancelled", app: app)

        openSpaceEditor(app, space: "Saffron")
        let field = app.textFields["space-editor-name"]
        XCTAssertEqual(field.value as? String, "Saffron")
        XCTAssertFalse(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Light"].isSelected)
        XCTAssertFalse(app.buttons["Dusk, 2-color gradient"].isSelected)
        press("Identity", in: app)
        editSpaceDraft(app, previewsDock: previewsDock)
        press("Save", in: app)
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        XCTAssertEqual(pageInstance(in: app), initialPage)
        XCTAssertEqual(input.value as? String, "Live Space draft note")
        capture("active-draft-saved", app: app)

        app.terminate()
        app.launch()
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        openSpaceEditor(app, space: "Saffron Draft")
        XCTAssertEqual(field.value as? String, "Saffron Draft")
        XCTAssertTrue(app.buttons["Star"].isSelected)
        press("Theme", in: app)
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        XCTAssertTrue(app.buttons["Dusk, 2-color gradient"].isSelected)
        capture("active-draft-relaunched", app: app)
        press("Cancel", in: app)
    }

    @MainActor
    private func openSpaceEditor(_ app: XCUIApplication, space name: String, captureBefore: Bool = false) {
        let space = space(name, in: app)
        if !space.isHittable { press("Sidebar", in: app) }
        XCTAssertTrue(space.waitForExistence(timeout: 8))
        XCTAssertTrue(space.isSelected)
        if captureBefore { capture("active-draft-before", app: app) }
        press("Space Settings", in: app)
        press("Edit Space", in: app)
        XCTAssertTrue(app.navigationBars["Edit Space"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func editSpaceDraft(_ app: XCUIApplication, previewsDock: Bool) {
        let name = app.textFields["space-editor-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "Saffron".count))
        name.typeText("Saffron Draft")
        XCTAssertEqual(name.value as? String, "Saffron Draft")
        press("Star", in: app)
        XCTAssertTrue(app.buttons["Star"].isSelected)
        let header = app.buttons["space-pins-disclosure"]
        if previewsDock {
            XCTAssertTrue(header.exists)
            XCTAssertEqual(header.label, "Saffron Draft")
            XCTAssertTrue(space("Saffron Draft", in: app).isSelected)
        } else {
            XCTAssertFalse(header.exists)
        }
        capture("active-draft-identity", app: app)

        press("Theme", in: app)
        press("Dark", in: app)
        capture("active-draft-dark-solid", app: app)
        let gradient = app.buttons["Dusk, 2-color gradient"]
        let editor = app.scrollViews["space-editor-content"]
        if !gradient.isHittable { editor.swipeUp(velocity: .slow) }
        XCTAssertTrue(gradient.isHittable)
        gradient.tap()
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        XCTAssertTrue(gradient.isSelected)
    }

    @MainActor
    private func press(_ name: String, in app: XCUIApplication) {
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected \(name)")
        button.tap()
    }

    @MainActor
    func testNarrowIPadOpacityDragPersistsOnlyItsSpace() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Use a compact iPad window.")
        let app = try launch(dockRequired: false)
        let window = app.windows.firstMatch
        let bounds = window.frame
        try XCTSkipUnless(bounds.width < 500, "Use an existing compact iPad window.")
        XCTAssertGreaterThan(app.buttons["browser-address"].frame.midY, bounds.midY)
        let page = keepLiveNote("Saffron", app: app)
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        capture("Opacity preview before the drag", app: app)
        let editor = app.scrollViews["space-editor-content"]
        let opacity = editor.sliders["Opacity"]
        func revealOpacity() {
            for _ in 0..<3 where !editor.frame.contains(opacity.frame) { editor.swipeUp(velocity: .slow) }
            XCTAssertTrue(opacity.isHittable)
        }
        revealOpacity()
        XCTAssertEqual(opacity.value as? String, "0%")
        let track = opacity.frame
        opacity.coordinate(withNormalizedOffset: CGVector(dx: 18 / track.width, dy: 0.5))
            .press(
                forDuration: 0.15,
                thenDragTo: opacity.coordinate(withNormalizedOffset: CGVector(dx: 0.73, dy: 0.5)),
                withVelocity: .slow, thenHoldForDuration: 0.1)
        let changed = try XCTUnwrap(opacity.value as? String)
        XCTAssertNotEqual(changed, "0%")
        XCTAssertEqual(window.frame, bounds)
        capture("Opacity readout after the drag", app: app)
        editor.swipeDown(velocity: .slow)
        capture("Opacity preview after the drag", app: app)
        press("Save", in: app)
        verifyThemeLiveNote("Saffron", marker: page, app: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Saffron Note"].waitForExistence(timeout: 10))
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        revealOpacity()
        XCTAssertEqual(opacity.value as? String, changed)
        press("Cancel", in: app)

        selectSpace("Lagoon", in: app)
        openSpaceEditor(app, space: "Lagoon")
        press("Theme", in: app)
        revealOpacity()
        XCTAssertEqual(opacity.value as? String, "90%")
        press("Cancel", in: app)
    }

    @MainActor
    func testNarrowIPadGrainThumbDoesNotResizeWindow() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Use an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory,
            "Choose an accessibility text size before running this check.")
        let app = try launch(dockRequired: false)
        resizeThemeIPad(app)
        let original = keepLiveNote("Saffron", app: app)
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        let editor = app.scrollViews["space-editor-content"]
        let grain = editor.sliders["Grain"]
        for _ in 0..<3 where !editor.frame.contains(grain.frame) { editor.swipeUp(velocity: .slow) }
        XCTAssertTrue(grain.isHittable)
        XCTAssertEqual(grain.value as? String, "100%")
        let track = grain.frame
        let window = app.windows.firstMatch
        let before = window.frame
        func onTrack(_ x: CGFloat) -> XCUICoordinate {
            window.coordinate(
                withNormalizedOffset: CGVector(
                    dx: (x - before.minX) / before.width, dy: (track.midY - before.minY) / before.height))
        }
        capture("Narrow iPad Grain thumb before dragging", app: app)
        onTrack(track.maxX - 18).press(
            forDuration: 0.15, thenDragTo: onTrack(track.minX + track.width * 0.32),
            withVelocity: .slow, thenHoldForDuration: 0.1)
        let changed = try XCTUnwrap(grain.value as? String)
        let after = window.frame
        print("AVEN_NARROW_GRAIN changed=\(changed) track=\(track) before=\(before) after=\(after)")
        capture("Narrow iPad Grain after dragging the maximum thumb", app: app)
        XCTAssertEqual(before, after)
        XCTAssertNotEqual(changed, "100%")

        press("Save", in: app)
        verifyThemeLiveNote("Saffron", marker: original, app: app)
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        for _ in 0..<3 where !editor.frame.contains(grain.frame) { editor.swipeUp(velocity: .slow) }
        XCTAssertEqual(grain.value as? String, changed)
        press("Cancel", in: app)
    }

    @MainActor
    func testGrainKeepsFullWidthAndReadoutAtMaximum() throws {
        let app = try launch(dockRequired: false)
        openSpaceEditor(app, space: "Saffron")
        press("Theme", in: app)
        let editor = app.scrollViews["space-editor-content"]
        let grain = editor.sliders["Grain"]
        let dark = editor.buttons["Dark"]
        let accessibilitySize = UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory
        print("AVEN_GRAIN_SYSTEM_TYPE \(UIApplication.shared.preferredContentSizeCategory.rawValue)")

        for darkMode in [false, true] {
            if darkMode {
                for _ in 0..<3 where !dark.isHittable { editor.swipeDown(velocity: .slow) }
                XCTAssertTrue(dark.isHittable)
                dark.tap()
                XCTAssertTrue(dark.isSelected)
            }
            for _ in 0..<3 where !grain.isHittable { editor.swipeUp(velocity: .slow) }
            XCTAssertTrue(grain.isHittable)
            XCTAssertEqual(grain.value as? String, "100%")
            if accessibilitySize {
                XCTAssertGreaterThan(grain.frame.width, editor.frame.width - 10)
            }
            capture(darkMode ? "grain-dark-maximum" : "grain-light-maximum", app: app)
        }
        press("Cancel", in: app)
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
    private func launch(extraTab: Bool = false, dockRequired: Bool = true) throws -> XCUIApplication {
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
        if dockRequired {
            try XCTSkipUnless(
                app.buttons["Spaces"].isHittable, "Use a regular-width iPad window with its sidebar docked.")
            XCTAssertTrue(space("Saffron", in: app).waitForExistence(timeout: 8))
        }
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
