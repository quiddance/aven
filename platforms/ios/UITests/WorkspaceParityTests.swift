import AvenCore
import XCTest

final class WorkspaceParityTests: XCTestCase {
    @MainActor
    func testSpaceEditorAndFolderPlacementPersist() throws {
        let app = launch()
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Space", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        let studio = app.buttons["Space Studio"]
        XCTAssertTrue(studio.waitForExistence(timeout: 10))
        XCTAssertTrue(studio.isSelected)

        tap("Space Settings", in: app)
        tap("Edit Space", in: app)
        let editor = app.textFields["space-editor-name"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        replaceText(editor, with: "Projects")
        tap("Star", in: app)
        tap("Theme", in: app)
        tap("Dark", in: app)
        tap("Save", in: app)
        showSidebar(app)
        let projects = app.buttons["Space Projects"]
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
        app.buttons["Space Personal"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        projects.tap()

        tap("Space Settings", in: app)
        tap("New Folder", in: app)
        enterName("Reference", accept: "Create", app: app)
        showSidebar(app)
        let folder = app.buttons["Folder Reference"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        open("second.html", app: app)
        showSidebar(app)
        let tab = app.buttons["Second page"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.press(forDuration: 0.9)
        tap("Move to Folder", in: app)
        tap("Reference", in: app)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(tab.waitForNonExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 5))

        folder.press(forDuration: 0.9)
        tap("Edit Folder", in: app)
        enterName("Research", accept: "Save", app: app)
        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
        let research = app.buttons["Folder Research"]
        XCTAssertTrue(research.waitForExistence(timeout: 5))
        research.press(forDuration: 0.9)
        tap("Remove Folder, Keep Pins", in: app)
        XCTAssertFalse(research.exists)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
    }

    @MainActor
    func testTouchDragAndEssentialPlacement() throws {
        let app = launch()
        open("first.html", app: app)
        showSidebar(app)
        let newTab = app.buttons["New Tab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 5))
        open("second.html", app: app, from: newTab)
        showSidebar(app)
        let first = app.buttons["First page"]
        let second = app.buttons["Second page"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        let grip = app.descendants(matching: .any)["Drag Second page"].firstMatch
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.8,
                thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.25)),
                withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(waitUntil { second.frame.midY < first.frame.midY }, "Touch drag must reorder the tabs")

        second.press(forDuration: 0.9)
        tap("Add to Essentials", in: app)
        let essential = app.buttons["Essential Second page"]
        XCTAssertTrue(essential.waitForExistence(timeout: 5))
        essential.press(forDuration: 0.9)
        tap("Remove from Essentials", in: app)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertTrue(essential.waitForNonExistence(timeout: 5))

        second.press(forDuration: 0.9)
        tap("Unpin Tab", in: app)
        XCTAssertTrue(waitUntil { second.frame.midY > first.frame.midY })
        second.press(forDuration: 0.9)
        tap("Move Up", in: app)
        XCTAssertTrue(waitUntil { second.frame.midY < first.frame.midY })

        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
    }

    @MainActor
    func testCrossProfileMoveRequiresConsentAndKeepsCookieStoresSeparate() throws {
        let app = launch()
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Profile", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        tap("Space Personal", in: app)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        open("first.html?write", app: app)
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 5))
        app.webViews.links["Read fixture cookies"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 5))

        func proposeTransfer() {
            showSidebar(app)
            app.buttons["First page"].press(forDuration: 0.9)
            tap("Move to Space", in: app)
            tap("Studio", in: app)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        }

        proposeTransfer()
        app.alerts.firstMatch.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].exists)
        proposeTransfer()
        app.alerts.firstMatch.buttons["Move Tab"].tap()
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.webViews.staticTexts["Regular cookie"].exists)
    }

    @MainActor
    func testCrossProfileMoveExpiresWhenTabNavigatesBeforeApproval() throws {
        var seed = Workspace()
        let profile = AvenProfile(name: "Studio")
        seed.profiles.append(profile)
        seed.spaces.append(AvenSpace(name: "Studio", profileID: profile.id))
        let app = launch(seed)
        tap("browser-address", in: app)
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(field, with: "http://127.0.0.1:8769/workspace-navigation.html")
        tap("Submit Address", in: app)
        let start = app.webViews.buttons["Open another page shortly"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()

        func propose(_ title: String) {
            showSidebar(app)
            app.buttons[title].press(forDuration: 0.9)
            tap("Move to Space", in: app)
            tap("Studio", in: app)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        }

        propose("Pending navigation")
        XCTAssertTrue(
            app.alerts.firstMatch.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", "Pending navigation")
            ).firstMatch.exists)
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 30))
        app.alerts.firstMatch.buttons["Move Tab"].tap()
        XCTAssertTrue(app.alerts["Confirmation Expired"].waitForExistence(timeout: 5))
        app.alerts["Confirmation Expired"].buttons["OK"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 5))

        propose("Second page")
        app.alerts.firstMatch.buttons["Move Tab"].tap()
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.textFields["Second pane note"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testClearTabsExpiresWhenLiveDocumentChanges() {
        let app = launch()
        tap("browser-address", in: app)
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(field, with: "http://127.0.0.1:8769/workspace-navigation.html")
        tap("Submit Address", in: app)
        let start = app.webViews.buttons["Open another page shortly"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        showSidebar(app)
        tap("Clear Tabs in Personal", in: app)
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pending navigation"].exists)
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 30))
        confirmation.buttons["Archive Tabs"].tap()
        let expired = app.alerts["Confirmation Expired"]
        XCTAssertTrue(expired.waitForExistence(timeout: 5))
        expired.buttons["OK"].tap()
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 5))
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(app.webViews.textFields["Second pane note"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testClearTabsKeepsLiveFormOnCancelAndArchivesOnConfirm() {
        let app = launch()
        open("second.html", app: app)
        let note = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        note.typeText("Keep the unsaved note")

        showSidebar(app)
        tap("Clear Tabs in Personal", in: app)
        let confirmation = app.alerts.firstMatch
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        XCTAssertTrue(
            confirmation.staticTexts.containing(
                NSPredicate(format: "label CONTAINS %@", "unsaved changes")
            ).firstMatch.exists)
        confirmation.buttons["Cancel"].tap()
        if app.buttons["Close Sidebar"].isHittable { tap("Close Sidebar", in: app) }
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "Keep the unsaved note")

        showSidebar(app)
        tap("Clear Tabs in Personal", in: app)
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Archive Tabs"].tap()
        XCTAssertTrue(app.buttons["Second page"].waitForNonExistence(timeout: 5))
        tap("Archived Tabs", in: app)
        tap("Second page", in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
    }

    @MainActor
    func testDragOntoLoosePinCreatesFolderOnlyAfterNaming() {
        let app = launch()
        open("first.html", app: app)
        showSidebar(app)
        let first = app.buttons["First page"]
        first.press(forDuration: 0.9)
        tap("Pin Tab", in: app)
        open("second.html", app: app, from: app.buttons["New Tab"])
        showSidebar(app)

        func dropOntoPin() {
            let grip = app.images["Drag Second page"]
            XCTAssertTrue(grip.waitForExistence(timeout: 5))
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 0.8, thenDragTo: first.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
            XCTAssertTrue(app.textFields["workspace-name"].waitForExistence(timeout: 5))
        }

        dropOntoPin()
        tap("Cancel", in: app)
        showSidebar(app)
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(app.buttons["Second page"].isHittable)
        dropOntoPin()
        enterName("Reading", accept: "Create", app: app)
        showSidebar(app)
        let folder = app.buttons["Folder Reading"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Second page"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testSpaceManagerReordersAndDeletesSelectedSpace() {
        let app = launch()
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Space", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let move = app.buttons["Move Studio Left"]
        XCTAssertTrue(move.waitForExistence(timeout: 5))
        if !move.isHittable { app.swipeLeft() }
        XCTAssertTrue(move.isEnabled)
        move.tap()
        XCTAssertTrue(waitUntil { !move.isEnabled })
        tap("Done", in: app)

        showSidebar(app)
        let studio = app.buttons["Space Studio"]
        let personal = app.buttons["Space Personal"]
        XCTAssertTrue(studio.isSelected)
        XCTAssertLessThan(studio.frame.midX, personal.frame.midX)
        tap("Space Settings", in: app)
        tap("Delete Space", in: app)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Delete Space"].tap()
        XCTAssertTrue(studio.waitForNonExistence(timeout: 5))
        XCTAssertTrue(personal.isSelected)
        tap("Space Settings", in: app)
        XCTAssertFalse(app.buttons["Delete Space"].isEnabled)
    }

    @MainActor
    func testSelectedTabRevealAndDraggingScrollsLongSidebar() throws {
        var seed = fixtureWorkspace(tabCount: 32)
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[31].id
        let app = launch(seed)
        showSidebar(app)
        let reveal = app.buttons["Scroll to Selected Tab"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(app.buttons["Fixture 32"].isHittable)
        XCTAssertTrue(reveal.waitForNonExistence(timeout: 5))

        let list = app.scrollViews.containing(.button, identifier: "Fixture 32").firstMatch
        XCTAssertTrue(list.exists)
        let grip = app.images["Drag Fixture 32"]
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.8, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: 0.015)),
                withVelocity: .slow, thenHoldForDuration: 2.8)
        XCTAssertFalse(app.buttons["Fixture 7"].frame.isEmpty)
        XCTAssertTrue(app.buttons["Fixture 7"].isHittable, "Holding near the top must reveal preceding rows")
    }

    @MainActor
    func testManagerDragAcrossProfilesCreatesFolderOnlyAfterConsent() throws {
        var seed = fixtureWorkspace(tabCount: 2)
        let source = seed.spaces[0].tabs.removeFirst()
        seed.spaces[0].tabs = [source]
        seed.spaces[0].selectedTabID = source.id
        let profile = AvenProfile(name: "Work")
        var target = AvenSpace(name: "Work", profileID: profile.id)
        var pin = AvenTab(url: source.url, title: "Destination pin", pinned: true)
        pin.customTitle = pin.title
        target.tabs = [pin]
        seed.profiles.append(profile)
        seed.spaces.append(target)
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires two manager columns visible together")
        }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch(seed)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let destination = app.buttons["Destination pin"]
        let personalColumn = app.otherElements["Personal Space"]
        let grip = personalColumn.images["Drag Fixture 1"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        XCTAssertTrue(destination.isHittable, "Destination pin at \(destination.frame)")
        XCTAssertTrue(grip.isHittable, "Source grip at \(grip.frame)")

        func propose(_ name: String) {
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(
                    forDuration: 0.8,
                    thenDragTo: destination.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
            enterName(name, accept: "Create", app: app)
            XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        }

        propose("Cancelled")
        app.alerts.firstMatch.buttons["Cancel"].tap()
        tap("Cancel", in: app)
        XCTAssertTrue(grip.isHittable)
        XCTAssertTrue(destination.isHittable)
        XCTAssertFalse(app.buttons["Folder Cancelled"].exists)
        propose("Research")
        app.alerts.firstMatch.buttons["Move Tab and Create Folder"].tap()
        XCTAssertTrue(app.buttons["Folder Research"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["Work Space"].buttons["Fixture 1"].isHittable)
    }

    @MainActor
    func testManagerDragScrollsToAnOffscreenSpace() {
        var seed = fixtureWorkspace(tabCount: 1)
        let profile = seed.spaces[0].profileID
        for name in ["Study", "Studio", "Research"] {
            var space = AvenSpace(name: name, profileID: profile)
            let url = seed.spaces[0].tabs[0].url
            var pin = AvenTab(url: url, title: "\(name) pin", pinned: true)
            pin.customTitle = pin.title
            space.tabs = [pin]
            seed.spaces.append(space)
        }
        let app = launch(seed)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let grip = app.otherElements["Personal Space"].images["Drag Fixture 1"]
        let destination = app.otherElements["Research Space"].buttons["Research pin"]
        XCTAssertTrue(grip.waitForExistence(timeout: 5))
        XCTAssertTrue(grip.isHittable)
        XCTAssertFalse(destination.isHittable)
        let columns = app.scrollViews.containing(.other, identifier: "Research Space").firstMatch
        XCTAssertTrue(columns.exists)
        let pin = app.otherElements["Study Space"].buttons["Study pin"]
        let y = (pin.frame.midY - columns.frame.minY) / columns.frame.height
        let width = columns.frame.width
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(
                forDuration: 0.8,
                thenDragTo: columns.coordinate(withNormalizedOffset: CGVector(dx: 1 - 37 / width, dy: y)),
                withVelocity: .slow, thenHoldForDuration: 7.2)
        guard app.textFields["workspace-name"].waitForExistence(timeout: 5) else {
            XCTFail("Research pin at \(destination.frame); release at \(columns.frame.maxX - 37), \(pin.frame.midY)")
            return
        }
        enterName("Reading", accept: "Create", app: app)
        let folder = app.otherElements["Research Space"].buttons["Folder Reading"]
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        if !folder.isHittable {
            columns.swipeLeft()
            columns.swipeLeft()
        }
        XCTAssertTrue(folder.isHittable)
        let moved = app.otherElements["Research Space"].buttons["Fixture 1"]
        XCTAssertTrue(moved.isHittable)
        moved.tap()
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Research"].isSelected)
    }

    @MainActor
    func testEssentialsCapacityRetainsTwelveAndCanReorder() throws {
        var seed = fixtureWorkspace(tabCount: 13)
        for index in 0..<12 {
            seed.spaces[0].tabs[index].pinned = true
            seed.spaces[0].tabs[index].essential = true
        }
        let app = launch(seed)
        showSidebar(app)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Essential Fixture ")).count, 12)
        app.buttons["Fixture 13"].press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Add to Essentials"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Add to Essentials"].isEnabled)
        let viewport = app.frame
        app.coordinate(withNormalizedOffset: CGVector(dx: (viewport.width - 15) / viewport.width, dy: 0.18)).tap()
        let first = app.buttons["Essential Fixture 1"]
        let second = app.buttons["Essential Fixture 2"]
        XCTAssertTrue(first.isHittable)
        first.press(forDuration: 0.9)
        tap("Move Down", in: app)
        XCTAssertLessThan(second.frame.minX, first.frame.minX)
    }

    private func fixtureWorkspace(tabCount: Int) -> Workspace {
        var workspace = Workspace()
        let url = URL(string: "http://127.0.0.1:8769/second.html")!
        workspace.spaces[0].tabs = (1...tabCount).map {
            var tab = AvenTab(url: url, title: "Fixture \($0)")
            tab.customTitle = tab.title
            return tab
        }
        return workspace
    }

    @MainActor
    func testSpaceSwitchRemainsInteractiveWithSystemReduceMotion() throws {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let accessibility = settings.cells.containing(.staticText, identifier: "Accessibility").firstMatch
        XCTAssertTrue(accessibility.waitForExistence(timeout: 5))
        accessibility.tap()
        let motion = settings.cells.containing(.staticText, identifier: "Motion").firstMatch
        XCTAssertTrue(motion.waitForExistence(timeout: 5))
        motion.tap()
        let setting = settings.switches["Reduce Motion"]
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        let initial = setting.value as? String
        func toggle() {
            setting.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        if initial != "1" { toggle() }
        defer {
            settings.activate()
            if setting.exists, setting.value as? String != initial { toggle() }
        }
        XCTAssertTrue(waitUntil { setting.value as? String == "1" })

        var seed = fixtureWorkspace(tabCount: 1)
        let profile = seed.spaces[0].profileID
        let studio = AvenSpace(name: "Studio", profileID: profile)
        let research = AvenSpace(name: "Research", profileID: profile)
        seed.spaces.append(contentsOf: [studio, research])
        let app = launch(seed)
        showSidebar(app)
        for name in ["Studio", "Research", "Personal"] {
            let button = app.buttons["Space \(name)"]
            button.tap()
            XCTAssertTrue(button.isSelected)
        }
        XCTAssertTrue(app.buttons["Fixture 1"].isHittable)
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let until = Date().addingTimeInterval(5)
        while Date() < until {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }

    @MainActor
    private func launch(_ seed: Workspace? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        if let seed, let encoded = try? JSONEncoder().encode(seed) {
            app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = encoded.base64EncodedString()
        }
        app.launch()
        return app
    }

    @MainActor
    private func showSidebar(_ app: XCUIApplication) {
        if !app.buttons["Spaces"].isHittable { tap("Sidebar", in: app) }
        XCTAssertTrue(app.buttons["Spaces"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func open(_ path: String, app: XCUIApplication, from button: XCUIElement? = nil) {
        if let button { button.tap() } else { tap("browser-address", in: app) }
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("http://127.0.0.1:8769/\(path)")
        tap("Submit Address", in: app)
        let heading = path.hasPrefix("first") ? "First page" : "Second page"
        XCTAssertTrue(app.webViews.staticTexts[heading].waitForExistence(timeout: 10))
    }

    @MainActor
    private func enterName(_ name: String, accept: String, app: XCUIApplication) {
        let field = app.textFields["workspace-name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        replaceText(field, with: name)
        tap(accept, in: app)
    }

    @MainActor
    private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        if let old = field.value as? String, old != field.placeholderValue, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        field.typeText(text)
    }

    @MainActor
    private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected \(title)")
        button.tap()
    }
}
