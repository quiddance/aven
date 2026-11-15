import AvenCore
import XCTest

final class WorkspaceParityTests: XCTestCase {
    @MainActor
    func testMoveSelectedTabWithKeyboardKeepsTypingAndStopsAtBoundary() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad.")
        var seed = fixtureWorkspace(tabCount: 3)
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html"))
        let edited = AvenTab(url: url, title: "Keyboard fixture")
        seed.spaces[0].tabs[1] = edited
        seed.spaces[0].selectedTabID = edited.id
        let app = launch(seed)
        let page = app.webViews.firstMatch
        let note = page.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        showSidebar(app)
        let docked = !app.buttons["Close Sidebar"].isHittable
        let editedRow = app.buttons["Keyboard fixture"]
        let lastRow = app.buttons["Fixture 3"]
        XCTAssertLessThan(editedRow.frame.midY, lastRow.frame.midY)
        closeDrawer(app)
        note.tap()
        note.typeText("Replace this note")
        for _ in 0..<3 where note.value as? String != "a" {
            note.typeKey("a", modifierFlags: .command)
            note.typeKey("a", modifierFlags: [])
        }
        try XCTSkipUnless(
            note.value as? String == "a", "The simulator did not deliver the focused Command-A control.")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        note.typeKey("j", modifierFlags: [.option, .shift, .command])
        app.typeKey("b", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "ab")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        showSidebar(app)
        XCTAssertTrue(waitUntil { lastRow.frame.midY < editedRow.frame.midY })
        XCTAssertTrue(editedRow.isSelected)
        closeDrawer(app)
        if !page.staticTexts["Page input focused"].exists { note.tap() }
        note.typeKey("j", modifierFlags: [.option, .shift, .command])
        XCTAssertEqual(note.value as? String, "ab")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        if docked {
            XCTAssertLessThan(lastRow.frame.midY, editedRow.frame.midY)
            XCTAssertTrue(editedRow.isSelected)
        }
        note.typeKey("k", modifierFlags: [.option, .shift, .command])
        app.typeKey("c", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "abc")
        showSidebar(app)
        XCTAssertTrue(waitUntil { editedRow.frame.midY < lastRow.frame.midY })
        XCTAssertTrue(editedRow.isSelected)
    }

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
        let folderName = app.textFields["workspace-name"]
        XCTAssertTrue(folderName.waitForExistence(timeout: 5))
        replaceText(folderName, with: "Research")
        let folderEmoji = app.textFields["Folder Emoji"]
        replaceText(folderEmoji, with: "🗂️")
        tap("Save", in: app)
        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(projects.waitForExistence(timeout: 5))
        XCTAssertTrue(projects.isSelected)
        let research = app.buttons["Folder Research"]
        XCTAssertTrue(research.waitForExistence(timeout: 5))
        research.press(forDuration: 0.9)
        tap("Edit Folder", in: app)
        XCTAssertTrue(folderEmoji.waitForExistence(timeout: 5))
        XCTAssertEqual(folderEmoji.value as? String, "🗂️")
        tap("Cancel", in: app)
        showSidebar(app)
        tab.press(forDuration: 0.9)
        tap("Move to Folder", in: app)
        tap("Remove from Folder", in: app)
        XCTAssertTrue(waitUntil { tab.frame.minX < research.frame.minX + 2 })
        research.tap()
        XCTAssertTrue(tab.isHittable, "A loose pin stays visible when the folder closes.")
        research.press(forDuration: 0.9)
        tap("Remove Folder, Keep Pins", in: app)
        XCTAssertFalse(research.exists)
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
    }

    @MainActor
    func testCompactIPadFolderEditSaveFailureKeepsLiveChildAndAllowsRetry() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        var reading = AvenFolder(name: "Reading")
        reading.icon = "📚"
        var seed = Workspace()
        var child = try transferTab("Live", stage: "write")
        child.customTitle = "Live"
        child.pinned = true
        child.folderID = reading.id
        seed.spaces[0].folders = [reading]
        seed.spaces[0].tabs = [child]
        seed.spaces[0].selectedTabID = child.id
        let app = launch(seed, failFirstSettingsSave: true)
        resizeIPadWindow(app)
        let window = app.windows.firstMatch
        XCTAssertLessThan(window.frame.width, 500)
        print("Compact folder edit save refusal window: \(window.frame)")
        let draft = "Keep this note through a folder edit"
        let marker = openLiveNote("Live", text: draft, in: app)
        let original = app.buttons["Folder Reading"]
        let edited = app.buttons["Folder Research"]
        let selected = app.buttons["Live"]
        let name = app.textFields["workspace-name"]
        let emoji = app.textFields["Folder Emoji"]
        let failure = app.alerts["Couldn’t Save Workspace Changes"]

        func openEditor(for folder: XCUIElement, name expectedName: String, icon: String) {
            showSidebar(app)
            XCTAssertTrue(folder.isHittable)
            folder.press(forDuration: 0.9)
            tap("Edit Folder", in: app)
            XCTAssertTrue(name.waitForExistence(timeout: 5))
            XCTAssertTrue(waitUntil { name.value as? String == expectedName && emoji.value as? String == icon })
        }

        func editAndSave() {
            replaceText(name, with: "Research")
            replaceText(emoji, with: "🗂️")
            XCTAssertEqual(name.value as? String, "Research")
            XCTAssertEqual(emoji.value as? String, "🗂️")
            tap("Save", in: app)
        }

        openEditor(for: original, name: "Reading", icon: "📚")
        tap("Save", in: app)
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        XCTAssertFalse(failure.exists, "An unchanged draft should leave the one-shot failure pending.")

        openEditor(for: original, name: "Reading", icon: "📚")
        editAndSave()
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        XCTAssertTrue(waitUntil { name.value as? String == "Research" && emoji.value as? String == "🗂️" })
        tap("Cancel", in: app)
        showSidebar(app)
        XCTAssertFalse(edited.exists)
        XCTAssertEqual(original.value as? String, "Expanded")
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("Live", original: marker, text: draft, in: app)

        openEditor(for: original, name: "Reading", icon: "📚")
        editAndSave()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        showSidebar(app)
        XCTAssertTrue(edited.waitForExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("Live", original: marker, text: draft, in: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        resizeIPadWindow(app)
        XCTAssertLessThan(window.frame.width, 500)
        openEditor(for: edited, name: "Research", icon: "🗂️")
        tap("Cancel", in: app)
        showSidebar(app)
        XCTAssertFalse(original.exists)
        XCTAssertTrue(selected.isSelected)
        XCTAssertGreaterThan(selected.frame.minX, edited.frame.minX + 8)
    }

    @MainActor
    func testCompactIPadFolderRemovalSaveFailureKeepsLiveChildAndAllowsRetry() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        let reading = AvenFolder(name: "Reading")
        var seed = Workspace()
        var child = try transferTab("Live", stage: "write")
        child.customTitle = "Live"
        child.pinned = true
        child.folderID = reading.id
        seed.spaces[0].folders = [reading]
        seed.spaces[0].tabs = [child]
        seed.spaces[0].selectedTabID = child.id
        let app = launch(seed, failFirstSettingsSave: true)
        resizeIPadWindow(app)
        let window = app.windows.firstMatch
        XCTAssertLessThan(window.frame.width, 500)
        print("Compact folder save refusal window: \(window.frame)")
        let draft = "Keep the child note after refusal"
        let marker = openLiveNote("Live", text: draft, in: app)
        let folder = app.buttons["Folder Reading"]
        let selected = app.buttons["Live"]
        func removeFolder() {
            showSidebar(app)
            XCTAssertTrue(folder.isHittable)
            folder.press(forDuration: 0.9)
            tap("Remove Folder, Keep Pins", in: app)
        }

        removeFolder()
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        showSidebar(app)
        XCTAssertEqual(folder.value as? String, "Expanded")
        XCTAssertTrue(selected.isSelected)
        XCTAssertGreaterThan(selected.frame.minX, folder.frame.minX + 8)
        closeDrawer(app)
        verifyLiveNote("Live", original: marker, text: draft, in: app)

        removeFolder()
        XCTAssertTrue(folder.waitForNonExistence(timeout: 5))
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("Live", original: marker, text: draft, in: app)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        showSidebar(app)
        XCTAssertFalse(folder.exists)
        XCTAssertTrue(selected.isSelected)
        selected.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Reset Pin"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPinnedPageReplacementResetAndUnloadedRemovalPreserveWorkspace() throws {
        var seed = Workspace()
        var pin = try transferTab("Notebook", stage: "write")
        pin.pinned = true
        pin.pinnedURL = pin.url
        pin.pinnedTitle = pin.title
        pin.customTitle = "Notebook Pin"
        seed.spaces[0].tabs = [pin]
        seed.spaces[0].selectedTabID = pin.id

        let app = launch(seed, failFirstSettingsSave: true)
        print("AVEN_PIN_RESET_WORKSPACE \(app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] ?? "")")
        let noteText = "Keep the live note"
        XCTAssertTrue(app.webViews.staticTexts["Notebook Start"].waitForExistence(timeout: 30))
        let original = openLiveNote("Notebook", text: noteText, in: app)
        let row = app.buttons["Notebook Pin"]
        func pinMenu() {
            showSidebar(app)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.press(forDuration: 0.9)
        }
        func reset() -> XCUIElement {
            pinMenu()
            XCTAssertFalse(app.buttons["Close Pinned Tab"].exists)
            tap("Reset Pin", in: app)
            let prompt = app.alerts["Reset Pin?"]
            XCTAssertTrue(prompt.waitForExistence(timeout: 5))
            return prompt
        }

        reset().buttons["Cancel"].tap()
        closeDrawer(app)
        verifyLiveNote("Notebook", original: original, text: noteText, in: app)

        reset().buttons["Reset Pin"].tap()
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        closeDrawer(app)
        verifyLiveNote("Notebook", original: original, text: noteText, in: app)

        pinMenu()
        tap("Edit Pinned Page", in: app)
        tap("Replace Pinned URL with Current", in: app)
        XCTAssertTrue(
            waitUntil {
                app.buttons["Close Sidebar"].isHittable || app.webViews.staticTexts["Notebook Note"].exists
            })
        closeDrawer(app)
        verifyLiveNote("Notebook", original: original, text: noteText, in: app)

        reset().buttons["Reset Pin"].tap()
        XCTAssertTrue(app.alerts["Reset Pin?"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(row.isSelected)
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launch()
        showSidebar(app)
        XCTAssertFalse(row.isSelected)
        row.tap()
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Notebook Note"].waitForExistence(timeout: 10))
        XCTAssertNotEqual(livePageMarker(app).label, original)
        XCTAssertNotEqual(app.webViews.textFields["Live note"].value as? String, noteText)
        XCTAssertFalse(app.buttons["Back"].isEnabled)

        reset().buttons["Reset Pin"].tap()
        XCTAssertTrue(app.alerts["Reset Pin?"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(row.isSelected)
        pinMenu()
        tap("Close Pinned Tab", in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertFalse(row.exists)
        tap("Archived Tabs", in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 8))
    }

    @MainActor
    func testSiteClosingItsPinnedPageKeepsTheUnloadedPinWithoutAResetPrompt() throws {
        var seed = Workspace()
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/auxiliary-site-close.html?close"))
        var pin = AvenTab(url: address, title: "Site Closing Pin", pinned: true)
        pin.customTitle = pin.title
        seed.spaces[0].tabs = [pin]
        seed.spaces[0].selectedTabID = pin.id
        let app = launch(seed)

        let close = app.webViews.buttons["Close from the website"]
        XCTAssertTrue(close.waitForExistence(timeout: 30))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.alerts["Reset Pin?"].exists)

        showSidebar(app)
        let row = app.buttons["Site Closing Pin"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertFalse(row.isSelected)
        row.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Close Pinned Tab"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testPinnedAddressEditorValidatesCancelsAndPersistsWithoutNavigating() throws {
        var seed = Workspace()
        let pin = AvenTab(url: try XCTUnwrap(URL(string: "about:blank")), title: "Bookmark Pin", pinned: true)
        let regular = try transferTab("Current", stage: "write")
        seed.spaces[0].tabs = [pin, regular]
        seed.spaces[0].selectedTabID = regular.id

        let app = launch(seed)
        print("AVEN_PIN_EDITOR_WORKSPACE \(app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] ?? "")")
        XCTAssertTrue(app.webViews.staticTexts["Current Start"].waitForExistence(timeout: 30))
        let original = openLiveNote("Current", text: "Keep the selected page", in: app)
        let row = app.buttons["Bookmark Pin"]
        let address = app.textFields["pinned-url"]
        func showEditor() {
            showSidebar(app)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.press(forDuration: 0.9)
            tap("Edit Pinned Page", in: app)
            tap("Edit Pinned URL", in: app)
            XCTAssertTrue(address.waitForExistence(timeout: 5))
            XCTAssertEqual(address.value as? String, "about:blank")
        }

        showEditor()
        overwriteShortValue(address, with: "not an address")
        tap("Save", in: app)
        XCTAssertTrue(app.staticTexts["Enter an HTTP or HTTPS address, or about:blank."].waitForExistence(timeout: 5))
        tap("Cancel", in: app)
        closeDrawer(app)
        verifyLiveNote("Current", original: original, text: "Keep the selected page", in: app)

        showEditor()
        overwriteShortValue(address, with: "http://127.0.0.1:8769/second.html")
        tap("Save", in: app)
        XCTAssertTrue(address.waitForNonExistence(timeout: 5))
        closeDrawer(app)
        verifyLiveNote("Current", original: original, text: "Keep the selected page", in: app)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Current Note"].waitForExistence(timeout: 30))
        showSidebar(app)
        row.press(forDuration: 0.9)
        tap("Back to Pinned URL", in: app)
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func overwriteShortValue(_ field: XCUIElement, with text: String) {
        let existing = field.value as? String ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count))
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text)
    }

    @MainActor
    func testNoncurrentSpaceIdentityAndThemeSurviveSaveCancelAndRelaunch() {
        var seed = fixtureWorkspace(tabCount: 2)
        let id = seed.spaces[0].profileID
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[0].id
        let secondTab = seed.spaces[0].tabs.removeLast()
        var studio = AvenSpace(name: "Studio", profileID: id)
        studio.tabs = [secondTab]
        studio.selectedTabID = secondTab.id
        seed.spaces.append(studio)

        let app = launch(seed)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let manage = app.navigationBars["Manage Spaces"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        let columns = app.scrollViews.containing(.other, identifier: "Personal Space").firstMatch
        XCTAssertTrue(columns.exists)
        if columns.frame.width < 620 { columns.swipeLeft() }
        tap("Edit Studio", in: app)
        let editor = app.navigationBars["Edit Space"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let emoji = app.textFields["Custom Emoji"]
        replaceText(emoji, with: "🌿")
        tap("Theme", in: app)
        tap("Dark", in: app)
        tap("Gradient", in: app)
        tap("Add Color", in: app)
        XCTAssertFalse(app.buttons["Add Color"].isEnabled)
        let theme = app.scrollViews.containing(.slider, identifier: "Opacity").firstMatch
        let opacity = app.sliders["Opacity"]
        let grain = app.sliders["Grain"]
        if !grain.isHittable { theme.swipeUp(velocity: .slow) }
        XCTAssertTrue(opacity.isHittable)
        XCTAssertTrue(grain.isHittable)
        opacity.adjust(toNormalizedSliderPosition: 0.31)
        grain.adjust(toNormalizedSliderPosition: 0.63)
        let savedOpacity = opacity.value as? String
        let savedGrain = grain.value as? String
        XCTAssertNotNil(savedOpacity)
        XCTAssertNotNil(savedGrain)
        tap("Save", in: app)
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.buttons["Done"].tap()

        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Fixture 1"].isSelected)
        tap("Space Studio", in: app)
        XCTAssertTrue(app.buttons["Fixture 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture 2"].isSelected)
        tap("Space Settings", in: app)
        tap("Edit Space", in: app)
        XCTAssertEqual(emoji.value as? String, "🌿")
        let editedName = app.textFields["space-editor-name"]
        XCTAssertTrue(editedName.waitForExistence(timeout: 5))
        replaceText(editedName, with: "Temporary name")
        tap("Star", in: app)
        tap("Theme", in: app)
        tap("Light", in: app)
        tap("Cancel", in: app)

        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
        XCTAssertTrue(app.buttons["Fixture 2"].isSelected)
        tap("Space Settings", in: app)
        tap("Edit Space", in: app)
        XCTAssertEqual(emoji.value as? String, "🌿")
        let name = app.textFields["space-editor-name"]
        XCTAssertEqual(name.value as? String, "Studio")
        replaceText(name, with: "")
        tap("Theme", in: app)
        XCTAssertTrue(app.buttons["Dark"].isSelected)
        XCTAssertTrue(app.buttons["Gradient"].isSelected)
        XCTAssertFalse(app.buttons["Add Color"].isEnabled)
        if !grain.isHittable { theme.swipeUp(velocity: .slow) }
        XCTAssertEqual(opacity.value as? String, savedOpacity)
        XCTAssertEqual(grain.value as? String, savedGrain)
        tap("Save", in: app)
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
        tap("Space Personal", in: app)
        XCTAssertTrue(app.buttons["Fixture 1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Fixture 1"].isSelected)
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

        let dropTarget = app.staticTexts["Drag tabs here for Essentials"]
        XCTAssertTrue(dropTarget.waitForExistence(timeout: 5))
        grip.press(forDuration: 0.8, thenDragTo: dropTarget, withVelocity: .slow, thenHoldForDuration: 0.5)
        let essential = app.buttons["Essential Second page"]
        XCTAssertTrue(essential.waitForExistence(timeout: 5))
        essential.tap()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 5))
        showSidebar(app)
        XCTAssertTrue(essential.waitForExistence(timeout: 5))
        XCTAssertTrue(essential.isSelected)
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
    func testLiveTransfersKeepDocumentForSameProfileAndExplicitBinding() throws {
        var seed = Workspace()
        let original = seed.profiles[0].id
        let separate = AvenProfile(name: "Separate Container")
        seed.profiles.append(separate)
        seed.spaces.append(AvenSpace(name: "Shared Space", profileID: original))
        seed.spaces.append(AvenSpace(name: "Separate Space", profileID: separate.id))

        let normal = try transferTab("Inherited", stage: "write")
        var bound = try transferTab("Bound", stage: "start")
        bound.profileID = original
        let source = try transferTab("Remaining", stage: "start")
        let target = try transferTab("Independent", stage: "start")
        seed.spaces[0].tabs = [source, bound, normal]
        seed.spaces[0].selectedTabID = normal.id
        seed.spaces[2].tabs = [target]
        seed.spaces[2].selectedTabID = target.id
        let app = launch(seed)

        let before = openLiveNote("Inherited", text: "Keep inherited input", in: app)
        moveLiveTab("Inherited Note", to: "Shared Space", in: app)
        XCTAssertTrue(app.buttons["Space Shared Space"].isSelected)
        XCTAssertTrue(app.buttons["Inherited Note"].isSelected)
        closeDrawer(app)
        verifyLiveNote("Inherited", original: before, text: "Keep inherited input", in: app)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Inherited Start"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)

        showSidebar(app)
        tap("Space Personal", in: app)
        XCTAssertTrue(app.buttons["Inherited Note"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Bound Start"].isSelected, "The source falls back to its last remaining tab.")
        closeDrawer(app)
        let boundDocument = openLiveNote("Bound", text: "Keep bound input", in: app)
        moveLiveTab("Bound Note", to: "Separate Space", in: app)
        XCTAssertTrue(app.buttons["Space Separate Space"].isSelected)
        XCTAssertTrue(app.buttons["Bound Note"].isSelected)
        closeDrawer(app)
        verifyLiveNote("Bound", original: boundDocument, text: "Keep bound input", in: app)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Bound Start"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)

        showSidebar(app)
        tap("Independent Start", in: app)
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Fresh profile"].waitForExistence(timeout: 8))
        showSidebar(app)
        tap("Space Personal", in: app)
        XCTAssertTrue(app.buttons["Remaining Start"].isSelected)
        XCTAssertTrue(app.buttons["Bound Start"].waitForNonExistence(timeout: 5))
        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Remaining Start"].isSelected)
        tap("Space Separate Space", in: app)
        XCTAssertTrue(app.buttons["Bound Start"].isHittable)
        XCTAssertTrue(app.buttons["Independent Start"].isSelected)
    }

    @MainActor
    func testDockedSidebarSelectsTabsAndPinsWithoutLosingTheLiveForm() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires the docked iPad sidebar.")
        var seed = Workspace()
        let folder = AvenFolder(name: "Research")
        let note = try transferTab("Inherited", stage: "write")
        let other = try transferTab("Other Tab", stage: "start")
        var loosePin = try transferTab("Loose Pin", stage: "start")
        var child = try transferTab("Folder Child", stage: "start")
        var sibling = try transferTab("Folder Sibling", stage: "start")
        loosePin.pinned = true
        child.pinned = true
        child.folderID = folder.id
        sibling.pinned = true
        sibling.folderID = folder.id
        seed.spaces[0].folders = [folder]
        seed.spaces[0].tabs = [loosePin, child, sibling, note, other]
        seed.spaces[0].selectedTabID = note.id
        let app = launch(seed)
        let text = "Keep the sidebar form"
        let document = openLiveNote("Inherited", text: text, in: app)
        app.webViews.textFields["Live note"].coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        showSidebar(app)
        try XCTSkipIf(app.buttons["Close Sidebar"].isHittable, "Requires a regular-width iPad window.")
        for title in ["Other Tab Start", "Loose Pin Start", "Folder Child Start"] {
            let row = app.buttons[title]
            XCTAssertTrue(row.isHittable)
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(waitUntil { row.isSelected }, "Select \(title)")
            XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 8))
        }

        let selected = app.buttons["Folder Child Start"]
        let siblingRow = app.buttons["Folder Sibling Start"]
        selected.press(forDuration: 0.9)
        tap("Move Down", in: app)
        XCTAssertTrue(waitUntil { selected.frame.midY > siblingRow.frame.midY })
        XCTAssertTrue(selected.isSelected)
        dragWorkspaceRow("Folder Sibling Start", to: selected, y: 0.9, in: app)
        XCTAssertTrue(waitUntil { siblingRow.frame.midY > selected.frame.midY })
        XCTAssertTrue(selected.isSelected)

        tap("Inherited Note", in: app)
        verifyLiveNote("Inherited", original: document, text: text, in: app)
        XCTAssertTrue(app.buttons["Inherited Note"].isSelected)
    }

    @MainActor
    func testSpaceProfileChangePreservesExplicitLiveTabAndReopensOnlyInheritedTab() throws {
        var seed = Workspace()
        let original = seed.profiles[0].id
        let separate = AvenProfile(name: "Reassigned Container")
        seed.profiles.append(separate)
        seed.spaces.append(AvenSpace(name: "Original Space", profileID: original))

        let inherited = try transferTab("Inherited", stage: "write")
        var bound = try transferTab("Bound", stage: "start")
        bound.profileID = original
        seed.spaces[0].tabs = [inherited, bound]
        seed.spaces[0].selectedTabID = inherited.id
        let app = launch(seed, failFirstSettingsSave: true)
        let inheritedDocument = openLiveNote("Inherited", text: "Discard only on approval", in: app)
        showSidebar(app)
        tap("Bound Start", in: app)
        closeDrawer(app)
        let boundDocument = openLiveNote("Bound", text: "Keep my bound input", in: app)
        showSidebar(app)
        tap("Inherited Note", in: app)
        closeDrawer(app)

        func requestReassignment() -> XCUIElement {
            showSidebar(app)
            tap("Space Settings", in: app)
            tap("Set Profile", in: app)
            tap(separate.name, in: app)
            let confirmation = app.alerts["Change Profile for “Personal”?"]
            XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
            return confirmation
        }

        requestReassignment().buttons["Cancel"].tap()
        closeDrawer(app)
        verifyLiveNote("Inherited", original: inheritedDocument, text: "Discard only on approval", in: app)

        requestReassignment().buttons["Change Profile"].tap()
        dismissWorkspaceSaveFailure(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        let inheritedRow = app.buttons.matching(identifier: "Inherited Note")
        XCTAssertTrue(waitUntil { inheritedRow.count == 1 && inheritedRow.firstMatch.isSelected })
        closeDrawer(app)
        verifyLiveNote("Inherited", original: inheritedDocument, text: "Discard only on approval", in: app)
        showSidebar(app)
        tap("Bound Note", in: app)
        closeDrawer(app)
        verifyLiveNote("Bound", original: boundDocument, text: "Keep my bound input", in: app)
        showSidebar(app)
        tap("Inherited Note", in: app)
        closeDrawer(app)

        requestReassignment().buttons["Change Profile"].tap()
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(waitUntil { inheritedRow.count == 1 && inheritedRow.firstMatch.isSelected })
        closeDrawer(app)
        verifyReopenedInFreshProfile("Inherited", replacing: inheritedDocument, in: app)

        showSidebar(app)
        tap("Bound Note", in: app)
        closeDrawer(app)
        verifyLiveNote("Bound", original: boundDocument, text: "Keep my bound input", in: app)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Bound Start"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)
        tap("Forward", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Bound Note"].waitForExistence(timeout: 8))

        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Bound Note"].waitForExistence(timeout: 30))
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Bound Note"].isSelected)
        tap("Inherited Note", in: app)
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Inherited Note"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testMixedProfileChangeExpiresAfterSameDocumentURLRoundTrip() throws {
        var seed = Workspace()
        let original = seed.profiles[0].id
        let separate = AvenProfile(name: "Destination Container")
        seed.profiles.append(separate)
        seed.spaces.append(AvenSpace(name: "Original Space", profileID: original))
        var inherited = try transferTab("Inherited", stage: "write")
        inherited.url = try XCTUnwrap(URL(string: inherited.url.absoluteString + "&round-trip=1"))
        var bound = try transferTab("Bound", stage: "start")
        bound.profileID = original
        seed.spaces[0].tabs = [inherited, bound]
        seed.spaces[0].selectedTabID = inherited.id
        let app = launch(seed)
        let inheritedDocument = openLiveNote("Inherited", text: "Keep the unapproved form", in: app)
        showSidebar(app)
        tap("Bound Start", in: app)
        closeDrawer(app)
        let boundDocument = openLiveNote("Bound", text: "Keep the bound form", in: app)
        showSidebar(app)
        tap("Inherited Note", in: app)
        closeDrawer(app)

        func requestReassignment() -> XCUIElement {
            showSidebar(app)
            tap("Space Settings", in: app)
            tap("Set Profile", in: app)
            tap(separate.name, in: app)
            let confirmation = app.alerts["Change Profile for “Personal”?"]
            XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
            return confirmation
        }

        let schedule = app.webViews.buttons["Schedule same-page navigation"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 5))
        schedule.tap()
        let confirmation = requestReassignment()
        let returned = app.buttons["Inherited Note Returned"]
        XCTAssertFalse(returned.exists)
        XCTAssertTrue(returned.waitForExistence(timeout: 25))
        confirmation.buttons["Change Profile"].tap()
        let expired = app.alerts["Confirmation Expired"]
        XCTAssertTrue(expired.waitForExistence(timeout: 5))
        expired.buttons["OK"].tap()
        closeDrawer(app)
        verifyLiveNote("Inherited", original: inheritedDocument, text: "Keep the unapproved form", in: app)

        requestReassignment().buttons["Change Profile"].tap()
        closeDrawer(app)
        let note = app.webViews.textFields["Live note"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertNotEqual(note.value as? String, "Keep the unapproved form")
        XCTAssertTrue(app.webViews.staticTexts["Fresh profile"].waitForExistence(timeout: 8))
        XCTAssertNotEqual(livePageMarker(app).label, inheritedDocument)
        showSidebar(app)
        tap("Bound Note", in: app)
        closeDrawer(app)
        verifyLiveNote("Bound", original: boundDocument, text: "Keep the bound form", in: app)
    }

    private func transferTab(_ role: String, stage: String) throws -> AvenTab {
        let encoded = try XCTUnwrap(role.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        let url = try XCTUnwrap(
            URL(string: "http://127.0.0.1:8769/workspace-live-transfer.html?role=\(encoded)&stage=\(stage)"))
        return AvenTab(url: url, title: "\(role) Start")
    }

    @MainActor
    private func openLiveNote(_ role: String, text: String, in app: XCUIApplication) -> String {
        XCTAssertTrue(app.webViews.staticTexts["\(role) Start"].waitForExistence(timeout: 8))
        let page = app.webViews.firstMatch
        page.links["Open live note"].tap()
        let note = page.textFields["Live note"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        note.typeText(text)
        page.staticTexts["\(role) Note"].tap()
        XCTAssertEqual(note.value as? String, text)
        XCTAssertTrue(page.staticTexts["Original cookie"].exists)
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        return livePageMarker(app).label
    }

    @MainActor
    private func verifyLiveNote(_ role: String, original: String, text: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts["\(role) Note"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.webViews.textFields["Live note"].value as? String, text)
        XCTAssertEqual(livePageMarker(app).label, original, "The move should keep the existing page instance.")
        XCTAssertTrue(app.webViews.staticTexts["Original cookie"].exists)
        XCTAssertTrue(app.buttons["Back"].isEnabled)
    }

    @MainActor
    private func livePageMarker(_ app: XCUIApplication) -> XCUIElement {
        let marker = app.webViews.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Page instance "))
            .firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 8))
        return marker
    }

    @MainActor
    private func moveLiveTab(_ title: String, to destination: String, in app: XCUIApplication) {
        showSidebar(app)
        let tab = app.buttons[title]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.press(forDuration: 0.9)
        tap("Move to Space", in: app)
        tap(destination, in: app)
        XCTAssertTrue(waitUntil { app.buttons["Space \(destination)"].isSelected })
        XCTAssertFalse(app.alerts["Move “\(title)” to \(destination)?"].exists)
        showSidebar(app)
    }

    @MainActor
    private func closeDrawer(_ app: XCUIApplication) {
        let close = app.buttons["Close Sidebar"]
        if close.isHittable {
            close.tap()
        } else if close.exists {
            // The deployment-floor drawer can publish its close button with no XCTest hit point.
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.45)).tap()
        }
    }

    @MainActor
    func testSpaceFooterNamesAndSelectsEveryTile() {
        var workspace = Workspace()
        let work = AvenSpace(name: "Studio", profileID: workspace.spaces[0].profileID)
        workspace.spaces.append(work)
        let app = launch(workspace)
        showWorkspaceSidebar(app)
        let personal = app.buttons["Space Personal"]
        let studio = app.buttons["Space Studio"]
        XCTAssertTrue(personal.waitForExistence(timeout: 5))
        XCTAssertTrue(studio.waitForExistence(timeout: 5))
        XCTAssertTrue(personal.isSelected)
        studio.tap()
        XCTAssertTrue(waitUntil { studio.isSelected })
        XCTAssertFalse(personal.isSelected)
    }

    @MainActor
    func testSidebarSplitNamesAndSelectionFollowActivePane() throws {
        var seed = Workspace()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html"))
        var left = AvenTab(url: url, title: "Left pane")
        var right = AvenTab(url: url, title: "Right pane")
        left.customTitle = left.title
        right.customTitle = right.title
        seed.spaces[0].tabs = [left, right]
        seed.spaces[0].selectedTabID = left.id
        seed.spaces[0].splits = [AvenSplit(tabIDs: [left.id, right.id], layout: .sideBySide, anchor: left.id)]
        let app = launch(seed)
        showWorkspaceSidebar(app)
        let first = app.buttons["sidebar-split-pane-\(left.id.uuidString)"]
        let second = app.buttons["sidebar-split-pane-\(right.id.uuidString)"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertEqual(first.label, "Left pane")
        XCTAssertEqual(second.label, "Right pane")
        XCTAssertTrue(first.isSelected)
        XCTAssertFalse(second.isSelected)
        second.tap()
        showWorkspaceSidebar(app)
        XCTAssertTrue(second.isSelected)
        XCTAssertFalse(first.isSelected)
    }

    @MainActor
    func testSidebarUnsplitAndRegroupRefreshRowsAndKeepLivePage() throws {
        try verifyLiveSplitReorderAndRegroup(compact: false)
    }

    @MainActor
    func testCompactIPadReordersAndRegroupsBothLiveSplitPages() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try verifyLiveSplitReorderAndRegroup(compact: true)
    }

    @MainActor
    private func verifyLiveSplitReorderAndRegroup(compact: Bool) throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad.")
        var seed = Workspace()
        let roles = ["First", "Second"]
        let originals = try roles.map { try transferTab($0, stage: "write") }
        seed.spaces[0].tabs = originals + [try transferTab("Adjacent", stage: "start")]
        seed.spaces[0].selectedTabID = originals[0].id
        seed.spaces[0].folders = [AvenFolder(name: "Holding")]

        let app = launch(seed)
        if compact { resizeIPadWindow(app) }
        let window = app.windows.firstMatch
        print("Split workspace window: \(window.frame)")
        XCTAssertEqual(window.frame.width < 500, compact)
        let draft = ["First unsaved note", "Second unsaved note"]
        let first = openLiveNote(roles[0], text: draft[0], in: app)
        showSidebar(app)
        tap("Second Start", in: app)
        closeDrawer(app)
        let second = openLiveNote(roles[1], text: draft[1], in: app)
        let documents = [first, second]
        XCTAssertNotEqual(first, second)

        let split = originals.map { app.buttons["sidebar-split-pane-\($0.id.uuidString)"] }
        let splitGrip = app.images["Drag Split View"]
        let sidebarClose = app.buttons["Close Sidebar"]
        let sidebarOpen = app.buttons["Sidebar"]
        func form(_ index: Int) -> XCUIElement {
            app.webViews.containing(.staticText, identifier: "\(roles[index]) Note").firstMatch
        }
        func verifyPage(_ index: Int) {
            let page = form(index)
            XCTAssertTrue(page.waitForExistence(timeout: 8))
            XCTAssertEqual(page.textFields["Live note"].value as? String, draft[index])
            XCTAssertTrue(page.staticTexts[documents[index]].exists)
            XCTAssertTrue(page.staticTexts["Original cookie"].exists)
            XCTAssertTrue(app.buttons["Back"].isEnabled)
        }
        func addOtherPane(_ index: Int) {
            tap("Page Actions", in: app)
            tap("Add Split", in: app)
            let result = app.buttons
                .matching(NSPredicate(format: "label == %@", "\(roles[index]) Note, Add to Split"))
                .firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 8))
            result.tap()
        }
        func selectSplitPane(_ index: Int) {
            showSidebar(app)
            XCTAssertEqual(sidebarClose.isHittable, compact)
            XCTAssertTrue(split[index].isHittable)
            split[index].tap()
            if compact {
                XCTAssertTrue(sidebarClose.waitForNonExistence(timeout: 5))
                XCTAssertTrue(sidebarOpen.isHittable)
                XCTAssertTrue(app.buttons["\(roles[index]) Note"].isSelected)
            } else {
                XCTAssertTrue(split[index].isSelected)
                XCTAssertFalse(split[1 - index].isSelected)
            }
            verifyPage(index)
        }

        addOtherPane(0)
        showSidebar(app)
        XCTAssertTrue(split[0].isSelected)
        let anchor = app.buttons["Adjacent Start"]
        XCTAssertLessThan(splitGrip.frame.midY, anchor.frame.midY)
        dragWorkspaceRow("Split View", to: app.buttons["Folder Holding"], y: 0.5, in: app)
        XCTAssertLessThan(splitGrip.frame.midY, anchor.frame.midY)
        XCTAssertTrue(split[0].isSelected)
        dragWorkspaceRow("Split View", to: anchor, y: 0.8, in: app)
        XCTAssertTrue(waitUntil { anchor.frame.midY < splitGrip.frame.midY })
        XCTAssertTrue(split[0].isSelected)
        closeDrawer(app)
        for index in roles.indices { selectSplitPane(index) }

        showSidebar(app)
        split[0].press(forDuration: 0.9)
        tap("Unsplit Tabs", in: app)
        XCTAssertTrue(splitGrip.waitForNonExistence(timeout: 5))
        XCTAssertFalse(split[0].exists)
        XCTAssertFalse(split[1].exists)
        let standaloneGrips = roles.map { app.images["Drag \($0) Note"] }
        for index in roles.indices {
            showSidebar(app)
            XCTAssertTrue(standaloneGrips[index].isHittable)
            tap("\(roles[index]) Note", in: app)
            closeDrawer(app)
            verifyPage(index)
        }

        addOtherPane(0)
        showSidebar(app)
        XCTAssertTrue(splitGrip.waitForExistence(timeout: 5))
        XCTAssertTrue(split[0].isSelected)
        for grip in standaloneGrips { XCTAssertTrue(grip.waitForNonExistence(timeout: 5)) }
        closeDrawer(app)
        for index in roles.indices { selectSplitPane(index) }

        for index in roles.indices {
            selectSplitPane(index)
            tap("Back", in: app)
            XCTAssertTrue(app.webViews.staticTexts["\(roles[index]) Start"].waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons["Forward"].isEnabled)
            tap("Forward", in: app)
            XCTAssertTrue(form(index).waitForExistence(timeout: 8))
        }
    }

    @MainActor
    private func showWorkspaceSidebar(_ app: XCUIApplication) {
        let disclosure = app.buttons["space-pins-disclosure"]
        if !disclosure.isHittable { tap("Sidebar", in: app) }
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        XCTAssertTrue(disclosure.isHittable)
    }

    @MainActor
    func testInvalidDropOverWebPageKeepsSelectionFormAndBack() throws {
        try verifyInvalidDropOverWebPage()
    }

    @MainActor
    func testCompactIPadInvalidDropOverWebPageKeepsSelectionFormAndBack() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try verifyInvalidDropOverWebPage(resizeIPad: true)
    }

    @MainActor
    private func verifyInvalidDropOverWebPage(resizeIPad: Bool = false) throws {
        var seed = Workspace()
        let anchor = try transferTab("Anchor", stage: "start")
        let live = try transferTab("Drag", stage: "write")
        seed.spaces[0].tabs = [anchor, live]
        seed.spaces[0].selectedTabID = live.id
        let app = launch(seed)
        let text = "Keep this form after the drop"
        if resizeIPad { resizeIPadWindow(app) }
        let instance = openLiveNote("Drag", text: text, in: app)
        showSidebar(app)
        let compact = app.buttons["Close Sidebar"].isHittable
        if resizeIPad { XCTAssertTrue(compact) }
        let first = app.buttons["Anchor Start"]
        let selected = app.buttons["Drag Note"]
        let page = app.webViews.firstMatch
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(selected.isSelected)
        XCTAssertLessThan(first.frame.midY, selected.frame.midY)
        if compact {
            let grip = app.images["Drag Drag Note"]
            let window = app.windows.firstMatch
            let exposedPage = CGVector(dx: 0.94, dy: 0.65)
            XCTAssertTrue(grip.isHittable)
            XCTAssertLessThan(grip.frame.maxX, window.frame.minX + window.frame.width * exposedPage.dx)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Compact drawer before invalid drop, browser window \(window.frame)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.8, thenDragTo: window.coordinate(withNormalizedOffset: exposedPage),
                withVelocity: .slow, thenHoldForDuration: 0.5)
        } else {
            XCTAssertGreaterThan(page.frame.minX, selected.frame.maxX)
            dragWorkspaceRow("Drag Note", to: page, y: 0.65, in: app)
        }
        closeDrawer(app)
        XCTAssertFalse(app.alerts.firstMatch.exists)
        verifyLiveNote("Drag", original: instance, text: text, in: app)

        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(selected.isSelected)
        XCTAssertLessThan(first.frame.midY, selected.frame.midY)
        dragWorkspaceRow("Drag Note", to: first, y: 0.2, in: app)
        XCTAssertTrue(waitUntil { selected.frame.midY < first.frame.midY })
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("Drag", original: instance, text: text, in: app)
        tap("Back", in: app)
        XCTAssertTrue(page.staticTexts["Drag Start"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)
        tap("Forward", in: app)
        XCTAssertTrue(page.staticTexts["Drag Note"].waitForExistence(timeout: 8))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        XCTAssertTrue(page.staticTexts["Drag Note"].waitForExistence(timeout: 8))
        showSidebar(app)
        XCTAssertTrue(selected.isSelected)
        XCTAssertLessThan(selected.frame.midY, first.frame.midY)
    }

    @MainActor
    private func resizeIPadWindow(_ app: XCUIApplication) {
        let address = app.buttons["browser-address"]
        let before = app.frame
        guard address.frame.midY < before.midY else { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
            .press(
                forDuration: 0.3,
                thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.70)),
                withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertLessThan(app.frame.width, before.width - 150)
        XCTAssertGreaterThan(address.frame.midY, app.frame.midY)
    }

    @MainActor
    func testCollapsedFolderSearchReopensItsLiveChild() throws {
        var workspace = Workspace()
        let folder = AvenFolder(name: "Research")
        var archive = try transferTab("Archive", stage: "write")
        archive.pinned = true
        archive.folderID = folder.id
        archive.customTitle = "Archive Pin"
        var index = try transferTab("Index", stage: "start")
        index.pinned = true
        index.folderID = folder.id
        index.customTitle = "Index Pin"
        var loose = try transferTab("Loose", stage: "start")
        loose.pinned = true
        loose.customTitle = "Loose Pin"
        let source = try transferTab("Source", stage: "write")
        workspace.spaces[0].tabs = [archive, index, loose, source]
        workspace.spaces[0].folders = [folder]
        workspace.spaces[0].selectedTabID = archive.id
        let app = launch(workspace)

        let archivedText = "Preserve the selected child"
        let archiveDocument = openLiveNote("Archive", text: archivedText, in: app)
        showSidebar(app)
        tap("Source Start", in: app)
        closeDrawer(app)
        let sourceText = "Preserve the previous page"
        let sourceDocument = openLiveNote("Source", text: sourceText, in: app)

        showSidebar(app)
        let folderRow = app.buttons["Folder Research"]
        XCTAssertTrue(folderRow.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(folderRow.frame.height, 44)
        let chevron = folderRow.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        let title = folderRow.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        XCTAssertEqual(folderRow.value as? String, "Expanded")
        chevron.tap()
        XCTAssertTrue(app.buttons["Archive Pin"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(folderRow.value as? String, "Collapsed")
        title.tap()
        XCTAssertTrue(app.buttons["Archive Pin"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Index Pin"].exists)
        XCTAssertEqual(folderRow.value as? String, "Expanded")
        tap("Folder Research", in: app)
        XCTAssertTrue(app.buttons["Archive Pin"].waitForNonExistence(timeout: 8))
        XCTAssertEqual(folderRow.value as? String, "Collapsed")
        title.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Edit Folder"].firstMatch.waitForExistence(timeout: 5))
        tap("Search Folder", in: app)
        let search = app.textFields["Search Research"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        let noResults = "No result"
        search.typeText(noResults)
        XCTAssertTrue(app.staticTexts["No matching tabs"].waitForExistence(timeout: 8))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: noResults.count) + "Archive")
        let results = app.collectionViews.cells.buttons
        let result = results.matching(NSPredicate(format: "label BEGINSWITH %@", "Archive Pin")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 8))
        XCTAssertFalse(results.matching(NSPredicate(format: "label BEGINSWITH %@", "Index Pin")).firstMatch.exists)
        result.tap()
        verifyLiveNote("Archive", original: archiveDocument, text: archivedText, in: app)

        showSidebar(app)
        XCTAssertEqual(folderRow.value as? String, "Collapsed")
        tap("Source Note", in: app)
        closeDrawer(app)
        verifyLiveNote("Source", original: sourceDocument, text: sourceText, in: app)

        showSidebar(app)
        let loosePin = app.buttons["Loose Pin"]
        dragWorkspaceRow("Loose Pin", to: folderRow, y: 0.5, in: app)
        XCTAssertTrue(loosePin.waitForNonExistence(timeout: 8))
        XCTAssertEqual(folderRow.value as? String, "Collapsed")
        chevron.tap()
        XCTAssertTrue(loosePin.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(loosePin.frame.minX, folderRow.frame.minX + 8)
        XCTAssertEqual(folderRow.value as? String, "Expanded")
    }

    @MainActor
    func testConsecutiveFolderMenuMovesRespectBoundaryAndKeepLiveSelection() throws {
        var seed = Workspace()
        let folder = AvenFolder(name: "Research")
        let pins = try ["Alpha", "Bravo", "Charlie"].map { name in
            var tab = try transferTab(name, stage: "write")
            tab.pinned = true
            tab.folderID = folder.id
            tab.customTitle = "\(name) Pin"
            return tab
        }
        seed.spaces[0].folders = [folder]
        seed.spaces[0].tabs = pins
        seed.spaces[0].selectedTabID = pins[0].id
        let app = launch(seed)
        let draft = "Keep the selected folder tab live"
        let document = openLiveNote("Alpha", text: draft, in: app)
        showSidebar(app)
        let selected = app.buttons["Alpha Pin"]
        let bravo = app.buttons["Bravo Pin"]
        let charlie = app.buttons["Charlie Pin"]
        XCTAssertTrue(selected.isSelected)
        XCTAssertLessThan(selected.frame.midY, bravo.frame.midY)
        XCTAssertLessThan(bravo.frame.midY, charlie.frame.midY)

        for neighbor in [bravo, charlie] {
            selected.press(forDuration: 0.9)
            tap("Move Down", in: app)
            XCTAssertTrue(waitUntil { neighbor.frame.midY < selected.frame.midY })
            XCTAssertTrue(selected.isSelected)
        }
        XCTAssertLessThan(bravo.frame.midY, charlie.frame.midY)
        selected.press(forDuration: 0.9)
        XCTAssertTrue(app.buttons["Move Up"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Move Down"].exists)
        tap("Move Up", in: app)
        XCTAssertTrue(waitUntil { selected.frame.midY < charlie.frame.midY })
        XCTAssertLessThan(bravo.frame.midY, selected.frame.midY)
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("Alpha", original: document, text: draft, in: app)
    }

    @MainActor
    func testSidebarMoveSaveFailureKeepsLiveTabAndRetryPersists() throws {
        var seed = Workspace()
        let first = try transferTab("First", stage: "write")
        var next = try transferTab("Next", stage: "start")
        next.customTitle = "Next sidebar tab"
        seed.spaces[0].tabs = [first, next]
        seed.spaces[0].selectedTabID = first.id

        let app = launch(seed, failFirstSettingsSave: true)
        let draft = "Keep this form while retrying"
        let document = openLiveNote("First", text: draft, in: app)
        let selected = app.buttons["First Note"]
        let neighbor = app.buttons["Next sidebar tab"]

        func moveDown() {
            showSidebar(app)
            selected.press(forDuration: 0.9)
            tap("Move Down", in: app)
        }

        moveDown()
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        XCTAssertLessThan(selected.frame.midY, neighbor.frame.midY)
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("First", original: document, text: draft, in: app)

        moveDown()
        XCTAssertTrue(waitUntil { neighbor.frame.midY < selected.frame.midY })
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("First", original: document, text: draft, in: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launch()
        showSidebar(app)
        XCTAssertTrue(selected.waitForExistence(timeout: 5))
        XCTAssertLessThan(neighbor.frame.midY, selected.frame.midY)
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    func testNativeDragReordersFolderChildrenPinsAndSplitWithoutInvalidDropChangingWorkspace() throws {
        var seed = Workspace()
        let folder = AvenFolder(name: "Research")
        let empty = AvenFolder(name: "Holding")
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html"))

        func tab(_ name: String, pinned: Bool = false, folderID: UUID? = nil) -> AvenTab {
            var result = AvenTab(url: address, title: name, pinned: pinned)
            result.customTitle = name
            result.folderID = folderID
            return result
        }
        let folderFirst = tab("Folder First", pinned: true, folderID: folder.id)
        let folderSecond = tab("Folder Second", pinned: true, folderID: folder.id)
        let pinFirst = tab("Pin First", pinned: true)
        let pinSecond = tab("Pin Second", pinned: true)
        let regular = tab("Regular Anchor")
        let splitFirst = tab("Split First")
        let splitSecond = tab("Split Second")
        seed.spaces[0].tabs = [folderFirst, folderSecond, pinFirst, pinSecond, regular, splitFirst, splitSecond]
        seed.spaces[0].folders = [folder, empty]
        seed.spaces[0].selectedTabID = splitFirst.id
        seed.spaces[0].splits = [
            AvenSplit(tabIDs: [splitFirst.id, splitSecond.id], layout: .sideBySide, anchor: splitFirst.id)
        ]
        let app = launch(seed)
        let note = app.webViews.firstMatch.textFields["Second pane note"]
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.tap()
        note.typeText("Keep the split document")
        app.webViews.firstMatch.staticTexts["Second page"].tap()
        showSidebar(app)

        func row(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
        let firstChild = row("Folder First")
        let secondChild = row("Folder Second")
        let firstPin = row("Pin First")
        let secondPin = row("Pin Second")
        let regularRow = row("Regular Anchor")
        let splitGrip = app.images["Drag Split View"]
        let emptyFolder = row("Folder Holding")
        XCTAssertTrue(firstChild.waitForExistence(timeout: 8))
        XCTAssertGreaterThan(firstChild.frame.minX, firstPin.frame.minX + 8)
        XCTAssertLessThan(firstChild.frame.midY, secondChild.frame.midY)
        XCTAssertLessThan(firstPin.frame.midY, secondPin.frame.midY)
        XCTAssertLessThan(regularRow.frame.midY, splitGrip.frame.midY)

        dragWorkspaceRow("Split View", to: emptyFolder, y: 0.5, in: app)
        XCTAssertTrue(splitGrip.exists, "A split cannot be moved into a pin folder.")
        XCTAssertFalse(app.textFields["workspace-name"].exists)
        XCTAssertLessThan(regularRow.frame.midY, splitGrip.frame.midY)

        dragWorkspaceRow("Folder Second", to: firstChild, y: 0.2, in: app)
        XCTAssertTrue(waitUntil { secondChild.frame.midY < firstChild.frame.midY })
        dragWorkspaceRow("Pin Second", to: firstPin, y: 0.2, in: app)
        XCTAssertTrue(waitUntil { secondPin.frame.midY < firstPin.frame.midY })
        dragWorkspaceRow("Split View", to: regularRow, y: 0.2, in: app)
        XCTAssertTrue(waitUntil { splitGrip.frame.midY < regularRow.frame.midY })
        closeDrawer(app)
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Keep the split document")

        showSidebar(app)
        let research = row("Folder Research")
        research.press(forDuration: 0.9)
        tap("Search Folder", in: app)
        let search = app.textFields["Search Research"]
        XCTAssertTrue(search.waitForExistence(timeout: 8))
        search.typeText("Folder Second")
        XCTAssertTrue(app.navigationBars["Research"].waitForExistence(timeout: 8))
        let matches = app.collectionViews.cells.buttons
        XCTAssertTrue(
            matches.matching(NSPredicate(format: "label BEGINSWITH %@", "Folder Second"))
                .firstMatch.waitForExistence(timeout: 8))
        XCTAssertFalse(matches.matching(NSPredicate(format: "label BEGINSWITH %@", "Folder First")).firstMatch.exists)
        tap("Done", in: app)
        showSidebar(app)
        XCTAssertTrue(waitUntil { splitGrip.frame.midY < regularRow.frame.midY })

        app.terminate()
        app.launch()
        showSidebar(app)
        XCTAssertTrue(firstChild.waitForExistence(timeout: 8))
        XCTAssertLessThan(secondChild.frame.midY, firstChild.frame.midY)
        XCTAssertLessThan(secondPin.frame.midY, firstPin.frame.midY)
        XCTAssertLessThan(splitGrip.frame.midY, regularRow.frame.midY)
    }

    @MainActor
    func testCompactIPadMovesLivePinAcrossSidebarSectionsAtLargestTextSize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge,
            "Choose Accessibility XXXL before running the check.")

        var red = AvenFolder(name: "Quarterly release briefing RED")
        red.collapsed = true
        var blue = AvenFolder(name: "Quarterly release briefing BLUE")
        blue.collapsed = true
        func tab(_ role: String, essential: Bool = false, folder: UUID? = nil) throws -> AvenTab {
            var tab = try transferTab(role, stage: role == "Live" ? "write" : "start")
            tab.customTitle = role
            tab.pinned = true
            tab.essential = essential ? true : nil
            tab.folderID = folder
            return tab
        }

        var seed = Workspace()
        seed.spaces[0].folders = [blue, red]
        let live = try tab("Live")
        seed.spaces[0].tabs = [
            try tab("One", essential: true), try tab("Two", essential: true), live,
            try tab("Peer", folder: blue.id),
        ]
        seed.spaces[0].selectedTabID = live.id
        let app = launch(seed)
        resizeIPadWindow(app)
        let window = app.windows.firstMatch
        print("Native Reduce Motion is \(UIAccessibility.isReduceMotionEnabled)")
        XCTAssertLessThan(window.frame.width, 500)
        let draft = "Keep this note through all placements"
        let marker = openLiveNote("Live", text: draft, in: app)
        showSidebar(app)
        let list = app.scrollViews.firstMatch
        let viewport = list.frame
        let liveRow = app.buttons["Live"]
        let peer = app.buttons["Peer"]
        let first = app.buttons["Essential One"]
        let second = app.buttons["Essential Two"]
        let redRow = app.buttons["Folder \(red.name)"]
        let blueRow = app.buttons["Folder \(blue.name)"]

        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        func scroll(_ distance: CGFloat) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.50))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func drag(_ title: String, onto target: XCUIElement, at y: CGFloat, earlier: Bool, atTop: Bool = false) {
            let grip = app.images["Drag \(title)"]
            let clearance: CGFloat = atTop ? 0 : 50
            for _ in 0..<7 {
                if !target.exists {
                    scroll(earlier ? 95 : -95)
                } else if !grip.exists {
                    scroll(earlier ? -85 : 85)
                } else {
                    let gripY = grip.frame.midY
                    let dropY = target.frame.minY + target.frame.height * y
                    let lowerShift = max(viewport.minY + 8 - gripY, viewport.minY + clearance + 3 - dropY)
                    let upperShift = min(viewport.maxY - 8 - gripY, viewport.maxY - 53 - dropY)
                    if lowerShift <= 0, upperShift >= 0, grip.isHittable, target.isHittable { break }
                    let shift = lowerShift > 0 ? lowerShift + 6 : upperShift - 6
                    scroll(min(max(shift, -80), 80))
                }
            }
            XCTAssertTrue(grip.isHittable)
            XCTAssertEqual(grip.frame.size, CGSize(width: 44, height: 44))
            XCTAssertTrue(target.isHittable)
            XCTAssertTrue(viewport.contains(CGPoint(x: grip.frame.midX, y: grip.frame.midY)))
            let dropY = target.frame.minY + target.frame.height * y
            XCTAssertGreaterThanOrEqual(dropY, viewport.minY + clearance)
            XCTAssertLessThanOrEqual(dropY, viewport.maxY - 50)
            let destination = target.coordinate(withNormalizedOffset: CGVector(dx: 0.60, dy: y))
            print(
                "Section drag \(title): window=\(window.frame) viewport=\(viewport) source=\(grip.frame) target=\(target.frame) dropY=\(dropY)"
            )
            capture("Before \(title) placement")
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.8, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 1.1)
        }

        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(second.isHittable)
        XCTAssertLessThan(first.frame.minX, second.frame.minX)
        drag("Two", onto: first, at: 0.85, earlier: true, atTop: true)
        XCTAssertTrue(waitUntil { first.exists && second.exists && second.frame.minX < first.frame.minX })
        capture("Essentials after logical reorder")

        drag("Live", onto: blueRow, at: 0.35, earlier: false)
        XCTAssertTrue(liveRow.waitForNonExistence(timeout: 5))
        for _ in 0..<4 {
            if blueRow.exists, redRow.exists {
                let top = blueRow.frame.minY
                if top >= viewport.minY && redRow.frame.maxY <= viewport.maxY { break }
                scroll(max(min(viewport.minY + 7 - top, 65), -65))
            } else {
                scroll(blueRow.exists ? -65 : 65)
            }
        }
        XCTAssertEqual(redRow.value as? String, "Collapsed")
        XCTAssertEqual(blueRow.value as? String, "Collapsed")
        XCTAssertTrue(redRow.isHittable)
        XCTAssertTrue(blueRow.isHittable)
        capture("Collapsed folders after native drop")
        blueRow.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.5)).tap()
        XCTAssertEqual(blueRow.value as? String, "Expanded")

        // Bring the appended child into view before checking its original relative order.
        for _ in 0..<5 where !liveRow.isHittable || !peer.isHittable { scroll(-75) }
        XCTAssertTrue(liveRow.isSelected)
        XCTAssertLessThan(peer.frame.minY, liveRow.frame.minY)
        drag("Live", onto: peer, at: 0.25, earlier: true)
        XCTAssertTrue(waitUntil { liveRow.exists && peer.exists && liveRow.frame.minY < peer.frame.minY })
        XCTAssertTrue(liveRow.isSelected)
        capture("Folder after child reorder")
        closeDrawer(app)
        verifyLiveNote("Live", original: marker, text: draft, in: app)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Live Start"].waitForExistence(timeout: 8))
        tap("Forward", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Live Note"].waitForExistence(timeout: 8))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        showSidebar(app)
        XCTAssertLessThan(second.frame.minX, first.frame.minX)
        for _ in 0..<7 where !liveRow.isHittable || !peer.isHittable { scroll(-80) }
        XCTAssertTrue(liveRow.isSelected)
        XCTAssertLessThan(liveRow.frame.minY, peer.frame.minY)
        XCTAssertEqual(blueRow.value as? String, "Expanded")
    }

    @MainActor
    func testCompactIPadReordersALivePinAtLargestTextSize() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge,
            "Set the simulator system text size to Accessibility XXXL for this check.")

        let redTitle = "Quarterly release briefing RED"
        let blueTitle = "Quarterly release briefing BLUE"
        var red = try transferTab("Red", stage: "start")
        red.customTitle = redTitle
        red.pinned = true
        var blue = try transferTab("Blue", stage: "write")
        blue.customTitle = blueTitle
        blue.pinned = true
        var seed = Workspace()
        seed.spaces[0].tabs = [red, blue]
        seed.spaces[0].selectedTabID = blue.id
        let app = launch(seed)
        resizeIPadWindow(app)
        let window = app.windows.firstMatch
        XCTAssertLessThan(window.frame.width, 500)
        let text = "Keep the blue note"
        let original = openLiveNote("Blue", text: text, in: app)
        showSidebar(app)

        let destination = app.buttons[redTitle]
        let selected = app.buttons[blueTitle]
        let grip = app.images["Drag \(blueTitle)"]
        let list = app.scrollViews.firstMatch
        let viewport = list.frame
        let fraction = 0.30
        func scrollList(by distance: CGFloat) {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.26, dy: 0.5))
            start.press(
                forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        for _ in 0..<5 {
            if !selected.exists {
                scrollList(by: -85)
            } else if !destination.exists {
                scrollList(by: 85)
            } else {
                let dropY = destination.frame.minY + destination.frame.height * fraction
                let gap = viewport.minY + 70 - dropY
                if grip.isHittable, abs(gap) < 16 { break }
                scrollList(by: min(max(gap, -90), 90))
            }
        }
        XCTAssertTrue(destination.isHittable)
        XCTAssertTrue(selected.isHittable)
        XCTAssertTrue(selected.isSelected)
        XCTAssertTrue(grip.isHittable)
        XCTAssertGreaterThanOrEqual(grip.frame.width, 44)
        XCTAssertGreaterThanOrEqual(grip.frame.height, 44)
        XCTAssertGreaterThan(destination.frame.height, grip.frame.height * 2)
        XCTAssertGreaterThan(selected.frame.height, grip.frame.height * 2)
        let dropY = destination.frame.minY + destination.frame.height * fraction
        XCTAssertGreaterThanOrEqual(dropY, viewport.minY + 50)
        XCTAssertLessThanOrEqual(dropY, viewport.maxY - 50)
        print(
            "Largest text native pin drag: window \(window.frame), viewport \(viewport), grip \(grip.frame), drop y \(dropY)"
        )
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "Compact largest-text pin titles and grip"
        before.lifetime = .keepAlways
        add(before)
        dragWorkspaceRow(blueTitle, to: destination, y: fraction, in: app)
        XCTAssertTrue(
            waitUntil {
                destination.exists && selected.exists && selected.frame.minY < destination.frame.minY
            })
        XCTAssertTrue(selected.isSelected)
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "Compact largest-text reordered pins"
        after.lifetime = .keepAlways
        add(after)
        closeDrawer(app)
        verifyLiveNote("Blue", original: original, text: text, in: app)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Blue Start"].waitForExistence(timeout: 8))
        tap("Forward", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Blue Note"].waitForExistence(timeout: 8))

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        showSidebar(app)
        if !destination.isHittable { scrollList(by: -75) }
        XCTAssertTrue(selected.isHittable)
        XCTAssertTrue(destination.isHittable)
        XCTAssertLessThan(selected.frame.minY, destination.frame.minY)
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    func testPinGripSaveFailureKeepsLiveTabAndRetryPersists() throws {
        var seed = Workspace()
        var north = try transferTab("North", stage: "write")
        north.customTitle = "North"
        north.pinned = true
        var south = try transferTab("South", stage: "start")
        south.customTitle = "South"
        south.pinned = true
        seed.spaces[0].tabs = [north, south]
        seed.spaces[0].selectedTabID = north.id
        let app = launch(seed, failFirstSettingsSave: true)
        let draft = "Keep the live pinned note"
        let document = openLiveNote("North", text: draft, in: app)
        let selected = app.buttons["North"]
        let neighbor = app.buttons["South"]
        func moveDown() {
            showSidebar(app)
            dragWorkspaceRow("North", to: neighbor, y: 0.84, in: app)
        }

        moveDown()
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        showSidebar(app)
        XCTAssertLessThan(selected.frame.midY, neighbor.frame.midY)
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("North", original: document, text: draft, in: app)

        moveDown()
        XCTAssertTrue(waitUntil { neighbor.frame.midY < selected.frame.midY })
        XCTAssertTrue(selected.isSelected)
        closeDrawer(app)
        verifyLiveNote("North", original: document, text: draft, in: app)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        showSidebar(app)
        XCTAssertLessThan(neighbor.frame.midY, selected.frame.midY)
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    private func dragWorkspaceRow(_ name: String, to destination: XCUIElement, y: Double, in app: XCUIApplication) {
        let grip = app.images["Drag \(name)"]
        XCTAssertTrue(grip.waitForExistence(timeout: 8))
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.8,
            thenDragTo: destination.coordinate(withNormalizedOffset: CGVector(dx: 0.65, dy: y)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
    }

    @MainActor
    func testCrossProfileMoveSaveFailureKeepsLivePageAndRetryUsesTargetProfile() throws {
        var seed = Workspace()
        let moving = try transferTab("Moving", stage: "write")
        let source = try transferTab("Source", stage: "note")
        seed.spaces[0].tabs = [source, moving]
        seed.spaces[0].selectedTabID = moving.id
        let profile = AvenProfile(name: "Studio")
        seed.profiles.append(profile)
        seed.spaces.append(AvenSpace(name: "Studio", profileID: profile.id))
        let app = launch(seed, failFirstSettingsSave: true)
        let text = "Keep this layout and draft"
        let document = openLiveNote("Moving", text: text, in: app)

        func approveMove() {
            showSidebar(app)
            app.buttons["Moving Note"].press(forDuration: 0.9)
            tap("Move to Space", in: app)
            tap("Studio", in: app)
            let approve = app.alerts.firstMatch.buttons["Move Tab"]
            XCTAssertTrue(approve.waitForExistence(timeout: 8))
            approve.tap()
        }

        approveMove()
        dismissWorkspaceSaveFailure(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Moving Note"].isSelected)
        XCTAssertTrue(app.buttons["Source Start"].exists)
        closeDrawer(app)
        verifyLiveNote("Moving", original: document, text: text, in: app)

        approveMove()
        XCTAssertTrue(waitUntil { app.buttons["Space Studio"].isSelected })
        let moved = app.buttons.matching(identifier: "Moving Note")
        XCTAssertTrue(waitUntil { moved.count == 1 && moved.firstMatch.isSelected })
        closeDrawer(app)
        verifyReopenedInFreshProfile("Moving", replacing: document, in: app)
        showSidebar(app)
        tap("Space Personal", in: app)
        XCTAssertTrue(moved.firstMatch.waitForNonExistence(timeout: 5))
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Source Note"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.webViews.staticTexts["Original cookie"].exists)
    }

    @MainActor
    func testCrossProfileGroupingSaveFailureKeepsBothTabsAndRetryCreatesFolder() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires both manager columns") }
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        var seed = Workspace()
        let moving = try transferTab("Grouping", stage: "write")
        seed.spaces[0].tabs = [moving]
        seed.spaces[0].selectedTabID = moving.id
        let profile = AvenProfile(name: "Studio")
        var destination = AvenSpace(name: "Studio", profileID: profile.id)
        var pin = try transferTab("Target", stage: "start")
        pin.pinned = true
        pin.customTitle = "Destination pin"
        destination.tabs = [pin]
        seed.profiles.append(profile)
        seed.spaces.append(destination)
        let app = launch(seed, failFirstSettingsSave: true)
        let text = "Keep this note until grouping saves"
        let document = openLiveNote("Grouping", text: text, in: app)
        let personal = app.otherElements["Personal Space"]
        let studio = app.otherElements["Studio Space"]
        let grip = personal.images["Drag Grouping Note"]
        let destinationPin = studio.buttons["Destination pin"]
        let folder = studio.buttons["Folder Reading"]

        func openManager() {
            showSidebar(app)
            tap("Spaces", in: app)
            tap("Manage Spaces", in: app)
        }

        func approveGrouping() {
            XCTAssertTrue(grip.waitForExistence(timeout: 8))
            XCTAssertTrue(grip.isHittable)
            XCTAssertTrue(destinationPin.isHittable)
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.8,
                thenDragTo: destinationPin.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5)),
                withVelocity: .slow, thenHoldForDuration: 0.5)
            enterName("Reading", accept: "Create", app: app)
            let approve = app.alerts.firstMatch.buttons["Move Tab and Create Folder"]
            XCTAssertTrue(approve.waitForExistence(timeout: 8))
            approve.tap()
        }

        openManager()
        approveGrouping()
        dismissWorkspaceSaveFailure(app)
        XCTAssertTrue(app.textFields["workspace-name"].isHittable)
        tap("Cancel", in: app)
        XCTAssertTrue(grip.isHittable)
        XCTAssertTrue(destinationPin.isHittable)
        XCTAssertFalse(folder.exists)
        tap("Done", in: app)
        XCTAssertTrue(app.buttons["Grouping Note"].isSelected)
        verifyLiveNote("Grouping", original: document, text: text, in: app)

        openManager()
        approveGrouping()
        XCTAssertTrue(folder.waitForExistence(timeout: 8))
        XCTAssertTrue(destinationPin.isHittable)
        XCTAssertFalse(grip.exists)
        let moved = studio.buttons["Grouping Note"]
        XCTAssertTrue(moved.isHittable)
        moved.tap()
        verifyReopenedInFreshProfile("Grouping", replacing: document, in: app)
        XCTAssertTrue(app.buttons["Space Studio"].isSelected)
    }

    @MainActor
    func testWebsiteProfileAssignmentInTheCurrentProfileKeepsTheLivePage() throws {
        var seed = Workspace()
        seed.profiles[0].name = "Original Website Container"
        let note = try transferTab("Website", stage: "write")
        seed.spaces[0].tabs = [note]
        seed.spaces[0].selectedTabID = note.id
        let app = launch(seed)
        let original = openLiveNote("Website", text: "Keep my website form", in: app)
        chooseWebsiteProfile(seed.profiles[0].name, tab: "Website Note", in: app)
        closeDrawer(app)
        verifyLiveNote("Website", original: original, text: "Keep my website form", in: app)
    }

    @MainActor
    func testWebsiteProfileAssignmentRequiresConsentAndCommitsBeforeReopening() throws {
        var seed = Workspace()
        let note = try transferTab("Website", stage: "write")
        let target = AvenProfile(name: "Website Container")
        seed.profiles.append(target)
        seed.spaces[0].tabs = [note]
        seed.spaces[0].selectedTabID = note.id
        let app = launch(seed, failFirstSettingsSave: true)
        let text = "Keep until assigning is saved"
        let original = openLiveNote("Website", text: text, in: app)

        func requestAssignment() -> XCUIElement {
            chooseWebsiteProfile(target.name, tab: "Website Note", in: app)
            let approval = app.alerts["Change Website Profile for “127.0.0.1”?"]
            if !approval.waitForExistence(timeout: 5) {
                closeDrawer(app)
                let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                screenshot.name = "Page after picking a Website Profile without an alert"
                screenshot.lifetime = .keepAlways
                add(screenshot)
                XCTFail("Expected consent before reopening an active website in another profile")
            }
            return approval
        }

        requestAssignment().buttons["Cancel"].tap()
        closeDrawer(app)
        verifyLiveNote("Website", original: original, text: text, in: app)

        requestAssignment().buttons["Change Profile"].tap()
        dismissWorkspaceSaveFailure(app)
        closeDrawer(app)
        verifyLiveNote("Website", original: original, text: text, in: app)

        requestAssignment().buttons["Change Profile"].tap()
        closeDrawer(app)
        verifyReopenedInFreshProfile("Website", replacing: original, in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Fresh profile"].waitForExistence(timeout: 30))
    }

    @MainActor
    func testWebsiteProfileMenuCannotAssignTheHostOfAReplacementPage() throws {
        try verifyStaleWebsiteProfileMenu(assigningCurrentProfile: false)
    }

    @MainActor
    func testWebsiteProfileMenuCannotBindTheReplacementHostToItsCurrentProfile() throws {
        try verifyStaleWebsiteProfileMenu(assigningCurrentProfile: true)
    }

    @MainActor
    private func verifyStaleWebsiteProfileMenu(assigningCurrentProfile: Bool) throws {
        let (app, target) = try launchWebsiteHostChange(assigningCurrentProfile: assigningCurrentProfile)
        openWebsiteProfileMenu(tab: "Original website", in: app)
        let choice = app.buttons[target.name]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 26))
        if choice.exists {
            choice.tap()
            let expired = app.alerts["Confirmation Expired"]
            XCTAssertTrue(expired.waitForExistence(timeout: 5))
            expired.buttons["OK"].tap()
        } else if app.buttons["Website Profile"].exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.2)).tap()
        }
        XCTAssertFalse(app.alerts["Change Website Profile for “localhost”?"].exists)
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Back"].isEnabled, "The old menu must keep the replacement page in its live profile")
    }

    @MainActor
    func testWebsiteProfileConfirmationExpiresAfterHostNavigation() throws {
        let (app, target) = try launchWebsiteHostChange()
        chooseWebsiteProfile(target.name, tab: "Original website", in: app)
        let approval = app.alerts["Change Website Profile for “127.0.0.1”?"]
        XCTAssertTrue(approval.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Second page"].waitForExistence(timeout: 30))
        approval.buttons["Change Profile"].tap()
        let expired = app.alerts["Confirmation Expired"]
        XCTAssertTrue(expired.waitForExistence(timeout: 5))
        expired.buttons["OK"].tap()
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        tap("Back", in: app)
        XCTAssertTrue(app.webViews.buttons["Open another host shortly"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testWebsiteProfileReopeningRespectsAPausedPrivacyPolicy() throws {
        var seed = Workspace()
        let note = try transferTab("Blocking", stage: "write")
        let target = AvenProfile(name: "Blocked Website Container")
        seed.profiles.append(target)
        seed.spaces[0].tabs = [note]
        seed.spaces[0].selectedTabID = note.id
        let app = launch(seed, failBlockingUpdate: true)
        let text = "Keep during Privacy failure"
        let original = openLiveNote("Blocking", text: text, in: app)
        tap("Page Actions", in: app)
        tap("browser-settings", in: app)
        tap("settings-privacy", in: app)
        let trackers = app.switches["settings-block-trackers"]
        XCTAssertTrue(trackers.waitForExistence(timeout: 5))
        let previous = trackers.value as? String
        let offset: CGFloat
        if #available(iOS 26, *) {
            offset = 0.95
        } else {
            offset = trackers.frame.width > 100 ? 0.88 : 0.5
        }
        trackers.coordinate(withNormalizedOffset: CGVector(dx: offset, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil { (trackers.value as? String) != previous })
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForExistence(timeout: 12))
        tap("Done", in: app)

        chooseWebsiteProfile(target.name, tab: "Blocking Note", in: app)
        let paused = app.alerts["Navigation Paused"]
        XCTAssertTrue(paused.waitForExistence(timeout: 5))
        paused.buttons["OK"].tap()
        closeDrawer(app)
        XCTAssertEqual(app.webViews.textFields["Live note"].value as? String, text)
        XCTAssertEqual(livePageMarker(app).label, original)
        XCTAssertTrue(app.webViews.staticTexts["Original cookie"].exists)
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        tap("Retry Content Blocking", in: app)
        XCTAssertTrue(app.buttons["Retry Content Blocking"].waitForNonExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        XCTAssertEqual(livePageMarker(app).label, original)
    }

    @MainActor
    private func launchWebsiteHostChange(assigningCurrentProfile: Bool = false) throws -> (XCUIApplication, AvenProfile)
    {
        var seed = Workspace()
        let port = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WEBSITE_FIXTURE_PORT"] ?? "8769"
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/website-profile-navigation.html"))
        let note = AvenTab(url: url, title: "Original website")
        let target: AvenProfile
        if assigningCurrentProfile {
            seed.profiles[0].name = "Stale Website Current Container"
            target = seed.profiles[0]
        } else {
            target = AvenProfile(name: "Stale Website Container")
            seed.profiles.append(target)
        }
        seed.spaces[0].tabs = [note]
        seed.spaces[0].selectedTabID = note.id
        let app = launch(seed)
        let schedule = app.webViews.buttons["Open another host shortly"]
        XCTAssertTrue(schedule.waitForExistence(timeout: 30))
        schedule.tap()
        return (app, target)
    }

    @MainActor
    private func chooseWebsiteProfile(_ profile: String, tab title: String, in app: XCUIApplication) {
        openWebsiteProfileMenu(tab: title, in: app)
        tap(profile, in: app)
    }

    @MainActor
    private func openWebsiteProfileMenu(tab title: String, in app: XCUIApplication) {
        showSidebar(app)
        let tab = app.buttons[title].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        tab.press(forDuration: 0.9)
        tap("Website Profile", in: app)
    }

    @MainActor
    private func dismissWorkspaceSaveFailure(_ app: XCUIApplication) {
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 8))
        XCTAssertTrue(failure.staticTexts["Your tabs and Spaces are still in place. Try again."].exists)
        failure.buttons["OK"].tap()
    }

    @MainActor
    private func verifyReopenedInFreshProfile(_ role: String, replacing document: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts["\(role) Note"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.webViews.staticTexts["Fresh profile"].exists)
        XCTAssertNotEqual(livePageMarker(app).label, document)
        let note = app.webViews.textFields["Live note"]
        XCTAssertTrue(note.isHittable)
        XCTAssertTrue((note.value as? String ?? "").isEmpty)
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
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
        verifySpaceManagerReordersAndDeletesSelectedSpace(in: launch())
    }

    @MainActor
    func testCompactIPadSpaceManagerReordersAndDeletesSelectedSpace() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires an iPad window.")
        guard #available(iOS 26, *) else { throw XCTSkip("Use iPadOS 26 with Windowed Apps.") }
        let app = launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
        resizeIPadWindow(app)
        verifySpaceManagerReordersAndDeletesSelectedSpace(in: app)
    }

    @MainActor
    private func verifySpaceManagerReordersAndDeletesSelectedSpace(in app: XCUIApplication) {
        showSidebar(app)
        tap("Spaces", in: app)
        tap("New Space", in: app)
        enterName("Studio", accept: "Create", app: app)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let left = app.buttons["Move Studio Left"]
        let right = app.buttons["Move Studio Right"]
        let columns = app.scrollViews.containing(.other, identifier: "Studio Space").firstMatch
        XCTAssertTrue(left.waitForExistence(timeout: 5))
        XCTAssertTrue(columns.exists)
        for _ in 0..<3 where !left.isHittable { columns.swipeLeft(velocity: .slow) }
        XCTAssertFalse(right.isEnabled)
        XCTAssertTrue(left.isEnabled)
        left.tap()
        XCTAssertTrue(waitUntil { !left.isEnabled })
        for _ in 0..<3 where !right.isHittable { columns.swipeRight(velocity: .slow) }
        right.tap()
        XCTAssertTrue(waitUntil { !right.isEnabled })
        for _ in 0..<3 where !left.isHittable { columns.swipeLeft(velocity: .slow) }
        left.tap()
        XCTAssertTrue(waitUntil { !left.isEnabled })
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
    func testSpaceExportSaveFailureKeepsBothLivePagesAndRetryCopiesOnce() throws {
        var workspace = Workspace()
        let live = try transferTab("Source", stage: "write")
        let savedPin = try transferTab("SavedPin", stage: "start")
        var pin = try transferTab("CurrentPin", stage: "note")
        pin.pinned = true
        pin.pinnedURL = savedPin.url
        pin.customTitle = "Source Pin"
        workspace.spaces[0].tabs = [live, pin]
        workspace.spaces[0].selectedTabID = live.id
        let existing = try transferTab("Existing", stage: "write")
        var destination = AvenSpace(name: "Exports", profileID: workspace.spaces[0].profileID)
        destination.tabs = [existing]
        destination.selectedTabID = existing.id
        workspace.spaces.append(destination)
        try workspace.validate()
        let app = launch(workspace, failFirstSettingsSave: true)
        let sourceText = "Keep original source form"
        let targetText = "Keep existing destination form"
        let sourceDocument = openLiveNote("Source", text: sourceText, in: app)
        let sourceSpace = app.buttons["Space Personal"]
        let targetSpace = app.buttons["Space Exports"]
        let folders = app.buttons.matching(identifier: "Folder Personal")

        func switchSpace(_ name: String) {
            showSidebar(app)
            tap(name, in: app)
            closeDrawer(app)
        }
        func export() {
            showSidebar(app)
            tap("Space Settings", in: app)
            tap("Export into Folder", in: app)
            tap("Exports", in: app)
        }

        switchSpace("Space Exports")
        let targetDocument = openLiveNote("Existing", text: targetText, in: app)
        switchSpace("Space Personal")
        export()
        dismissWorkspaceSaveFailure(app)
        XCTAssertTrue(sourceSpace.isSelected)
        closeDrawer(app)
        verifyLiveNote("Source", original: sourceDocument, text: sourceText, in: app)
        switchSpace("Space Exports")
        verifyLiveNote("Existing", original: targetDocument, text: targetText, in: app)
        showSidebar(app)
        XCTAssertEqual(folders.count, 0)
        switchSpace("Space Personal")

        export()
        XCTAssertTrue(waitUntil { targetSpace.isSelected })
        XCTAssertTrue(folders.firstMatch.waitForExistence(timeout: 8))
        XCTAssertEqual(folders.count, 1)
        closeDrawer(app)
        verifyLiveNote("Existing", original: targetDocument, text: targetText, in: app)
        switchSpace("Space Personal")
        verifyLiveNote("Source", original: sourceDocument, text: sourceText, in: app)
        switchSpace("Space Exports")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Existing Note"].waitForExistence(timeout: 10))
        showSidebar(app)
        XCTAssertTrue(targetSpace.isSelected)
        XCTAssertEqual(folders.count, 1)
        XCTAssertTrue(app.buttons["Existing Note"].exists)
        let copiedPin = app.buttons["Source Pin"]
        if !copiedPin.isHittable { tap("Folder Personal", in: app) }
        XCTAssertEqual(app.buttons.matching(identifier: "Source Pin").count, 1)
        XCTAssertEqual(app.buttons.matching(identifier: "Source Note").count, 1)
        copiedPin.tap()
        XCTAssertTrue(app.webViews.staticTexts["SavedPin Start"].waitForExistence(timeout: 8))
        showSidebar(app)
        tap("Source Note", in: app)
        XCTAssertTrue(app.webViews.staticTexts["Source Note"].waitForExistence(timeout: 8))
        showSidebar(app)
        XCTAssertTrue(app.buttons["Existing Note"].exists)
    }

    @MainActor
    func testSpaceDeletionSaveFailureKeepsBothLivePagesAndRetryPersists() throws {
        var seed = Workspace()
        let original = seed.profiles[0].id
        let survivorProfile = AvenProfile(name: "Survivor Container")
        var bound = try transferTab("Survivor", stage: "start")
        bound.profileID = original
        seed.profiles.append(survivorProfile)
        seed.spaces[0].profileID = survivorProfile.id
        seed.spaces[0].tabs = [bound]
        seed.spaces[0].selectedTabID = bound.id
        var retiring = AvenSpace(name: "Retire Draft", profileID: original)
        let doomed = try transferTab("Retire", stage: "write")
        retiring.tabs = [doomed]
        retiring.selectedTabID = doomed.id
        seed.spaces.append(retiring)
        seed.selectedSpaceID = retiring.id
        var prefs = BrowserPreferences()
        prefs.defaultLinkSpaceID = retiring.id
        prefs.trafficRules = [TrafficRule(pattern: "/retiring", spaceID: retiring.id)]
        seed.preferences = prefs
        let app = launch(seed, failFirstSettingsSave: true)
        let retiringText = "Keep this until deletion saves"
        let retiringDocument = openLiveNote("Retire", text: retiringText, in: app)
        showSidebar(app)
        tap("Space Personal", in: app)
        closeDrawer(app)
        let survivorText = "Keep my surviving bound note"
        let survivorDocument = openLiveNote("Survivor", text: survivorText, in: app)
        showSidebar(app)
        tap("Space Retire Draft", in: app)
        closeDrawer(app)

        func approveDeletion() {
            showSidebar(app)
            tap("Space Settings", in: app)
            tap("Delete Space", in: app)
            let confirmation = app.alerts["Delete “Retire Draft”?"]
            XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
            confirmation.buttons["Delete Space"].tap()
        }

        approveDeletion()
        dismissWorkspaceSaveFailure(app)
        XCTAssertTrue(app.buttons["Space Retire Draft"].isSelected)
        XCTAssertTrue(app.buttons["Retire Note"].isSelected)
        closeDrawer(app)
        verifyLiveNote("Retire", original: retiringDocument, text: retiringText, in: app)
        showSidebar(app)
        tap("Space Personal", in: app)
        closeDrawer(app)
        verifyLiveNote("Survivor", original: survivorDocument, text: survivorText, in: app)
        showSidebar(app)
        tap("Space Retire Draft", in: app)
        closeDrawer(app)

        approveDeletion()
        XCTAssertTrue(app.buttons["Space Retire Draft"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        closeDrawer(app)
        verifyLiveNote("Survivor", original: survivorDocument, text: survivorText, in: app)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Survivor Note"].waitForExistence(timeout: 30))
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Survivor Note"].isSelected)
        XCTAssertFalse(app.buttons["Space Retire Draft"].exists)
        XCTAssertFalse(app.buttons["Retire Note"].exists)
    }

    @MainActor
    func testPrivateSidebarOnlyOffersSessionLocalTabPlacement() throws {
        var seed = Workspace()
        let regular = try transferTab("Regular", stage: "write")
        seed.spaces[0].tabs = [regular]
        seed.spaces[0].selectedTabID = regular.id
        seed.spaces.append(AvenSpace(name: "Studio", profileID: seed.profiles[0].id))
        let app = launch(seed)
        let text = "Keep this regular form outside Private Browsing"
        let instance = openLiveNote("Regular", text: text, in: app)
        showSidebar(app)
        let close = app.buttons["Close Sidebar"]
        let compact = close.isHittable
        let pinHint = app.staticTexts["Drag tabs here to pin"]
        XCTAssertTrue(pinHint.isHittable)
        XCTAssertTrue(app.buttons["Space Settings"].isHittable)
        XCTAssertTrue(app.buttons["Spaces"].isHittable)
        let studio = app.buttons["Space Studio"]
        XCTAssertTrue(studio.isHittable)
        let regularDestination = studio.frame
        closeDrawer(app)

        tap("Page Actions", in: app)
        tap("Private Browsing", in: app)
        open("first.html", app: app)
        tap("Page Actions", in: app)
        open("second.html", app: app, from: app.buttons["page-actions-new-tab"])
        if compact {
            tap("Sidebar", in: app)
            XCTAssertTrue(close.waitForExistence(timeout: 5))
        }
        let first = app.buttons["First page"]
        let second = app.buttons["Second page"]
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(second.isSelected)
        for title in ["Spaces", "Space Settings", "Space Personal", "Space Studio", "Regular Note"] {
            XCTAssertFalse(app.buttons[title].exists, "Private sidebar exposed \(title)")
        }

        XCTAssertLessThan(first.frame.midY, second.frame.midY)
        second.press(forDuration: 0.9)
        let earlier = app.buttons["Move Up"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 5))
        for title in [
            "Pin Tab", "Add to Essentials", "Move to Folder", "Move to Space", "Website Profile",
            "Edit Pinned Page", "Close Pinned Tab", "Reset Pin",
        ] {
            XCTAssertFalse(app.buttons[title].exists, "Private tab menu exposed \(title)")
        }
        if compact {
            earlier.tap()
        } else {
            let window = app.frame
            let formerSpace = CGVector(
                dx: (regularDestination.midX - window.minX) / window.width,
                dy: (regularDestination.midY - window.minY) / window.height)
            let grip = app.images["Drag Second page"]
            app.webViews.staticTexts["Second page"].tap()
            XCTAssertTrue(earlier.waitForNonExistence(timeout: 5))
            XCTAssertTrue(grip.isHittable)
            grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
                forDuration: 0.8, thenDragTo: app.coordinate(withNormalizedOffset: formerSpace),
                withVelocity: .slow, thenHoldForDuration: 0.5)
            XCTAssertTrue(second.isSelected)
            XCTAssertLessThan(first.frame.midY, second.frame.midY)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            dragWorkspaceRow("Second page", to: first, y: 0.2, in: app)
        }
        XCTAssertTrue(waitUntil { second.frame.midY < first.frame.midY })
        XCTAssertTrue(second.isSelected)
        let privateSidebar = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        privateSidebar.name = "Private sidebar after session-local reorder"
        privateSidebar.lifetime = .keepAlways
        add(privateSidebar)
        XCTAssertFalse(pinHint.exists, "Private Browsing offers a pin destination that cannot accept the tab")
        closeDrawer(app)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 5))

        tap("Page Actions", in: app)
        tap("Exit Private Browsing", in: app)
        verifyLiveNote("Regular", original: instance, text: text, in: app)
        showSidebar(app)
        XCTAssertTrue(app.buttons["Regular Note"].isSelected)
        XCTAssertFalse(first.exists)
        XCTAssertFalse(second.exists)
        XCTAssertTrue(pinHint.isHittable)
        XCTAssertTrue(studio.isHittable)
        studio.tap()
        XCTAssertTrue(studio.isSelected)
        XCTAssertFalse(first.exists)
        XCTAssertFalse(second.exists)
    }

    @MainActor
    func testDeletingSpaceRemovesItsIncomingRoutesAndPreservesRemainingSpaces() throws {
        var seed = Workspace()
        let workProfile = AvenProfile(name: "Work Container")
        let removedProfile = AvenProfile(name: "Retired Container")
        seed.profiles += [workProfile, removedProfile]
        var work = AvenSpace(name: "Work", profileID: workProfile.id)
        let removed = AvenSpace(name: "Retire", profileID: removedProfile.id)
        let start = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/auxiliary.html"))
        var personalTab = AvenTab(url: start, title: "Personal note")
        personalTab.customTitle = personalTab.title
        seed.spaces[0].tabs = [personalTab]
        seed.spaces[0].selectedTabID = personalTab.id
        var workTab = AvenTab(url: start, title: "Work note")
        workTab.customTitle = workTab.title
        work.tabs = [workTab]
        work.selectedTabID = workTab.id
        seed.spaces += [work, removed]
        var prefs = BrowserPreferences()
        prefs.externalLinksInGlance = false
        prefs.defaultLinkSpaceID = removed.id
        prefs.trafficRules = [
            TrafficRule(pattern: "/second.html", spaceID: removed.id),
            TrafficRule(pattern: "/second.html", spaceID: work.id),
        ]
        seed.preferences = prefs
        let app = launch(seed)
        showSidebar(app)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        let personalLeft = app.buttons["Move Personal Left"]
        XCTAssertTrue(personalLeft.waitForExistence(timeout: 5))
        XCTAssertFalse(personalLeft.isEnabled)
        XCTAssertTrue(app.buttons["Move Personal Right"].isEnabled)
        let removedRight = app.buttons["Move Retire Right"]
        let columns = app.scrollViews.containing(.other, identifier: "Retire Space").firstMatch
        XCTAssertTrue(columns.exists)
        for _ in 0..<3 where !removedRight.isHittable { columns.swipeLeft(velocity: .slow) }
        XCTAssertTrue(removedRight.waitForExistence(timeout: 5))
        XCTAssertFalse(removedRight.isEnabled)
        XCTAssertTrue(app.buttons["Move Retire Left"].isEnabled)
        tap("Done", in: app)

        showSidebar(app)
        tap("Space Retire", in: app)
        tap("Space Settings", in: app)
        tap("Delete Space", in: app)
        let confirmation = app.alerts["Delete “Retire”?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 5))
        confirmation.buttons["Delete Space"].tap()
        XCTAssertTrue(app.buttons["Space Retire"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Space Work"].isSelected)
        XCTAssertTrue(app.buttons["Work note"].isSelected)
        tap("Space Personal", in: app)
        XCTAssertTrue(app.buttons["Personal note"].isSelected)

        func deliver(_ path: String) {
            app.terminate()
            app.launchEnvironment["AVEN_UI_TEST_INCOMING_URL"] = "http://127.0.0.1:8769/\(path)"
            app.launch()
        }

        deliver("second.html")
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["Glance"].exists)
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Work"].isSelected)
        XCTAssertTrue(app.buttons["Work note"].exists)
        tap("Space Personal", in: app)
        XCTAssertTrue(app.buttons["Personal note"].isSelected)
        closeDrawer(app)

        deliver("first.html")
        XCTAssertTrue(app.webViews.staticTexts["First page"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.navigationBars["Glance"].exists)
        showSidebar(app)
        XCTAssertTrue(app.buttons["Space Personal"].isSelected)
        XCTAssertTrue(app.buttons["Personal note"].exists)
        XCTAssertFalse(app.buttons["Space Retire"].exists)
        tap("Spaces", in: app)
        tap("Manage Spaces", in: app)
        XCTAssertTrue(app.otherElements["Work Space"].staticTexts["Work Container"].exists)
    }

    @MainActor
    func testSelectedTabCanBeRevealedBeyondCollapsedFolders() throws {
        var seed = Workspace()
        let live = try transferTab("Carry", stage: "write")
        seed.spaces[0].tabs = [live]
        seed.spaces[0].selectedTabID = live.id
        seed.spaces[0].folders = (1...30).map { index in
            var folder = AvenFolder(name: "Shelf \(index)")
            folder.collapsed = true
            return folder
        }
        let app = launch(seed)
        XCTAssertTrue(app.webViews.staticTexts["Carry Start"].waitForExistence(timeout: 12))
        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()

        let draft = "Preserve the selected row's live form"
        let document = openLiveNote("Carry", text: draft, in: app)
        let hideKeyboard = app.buttons["Hide keyboard"].firstMatch
        let done = app.toolbars.buttons["Done"].firstMatch
        if hideKeyboard.isHittable {
            hideKeyboard.tap()
        } else if app.keyboards.firstMatch.exists, done.isHittable {
            done.tap()
        }
        showSidebar(app)
        let firstFolder = app.buttons["Folder Shelf 1"]
        let lastFolder = app.buttons["Folder Shelf 30"]
        let selected = app.buttons["Carry Note"]
        XCTAssertTrue(firstFolder.isHittable)
        XCTAssertEqual(firstFolder.value as? String, "Collapsed")
        XCTAssertFalse(lastFolder.isHittable)
        XCTAssertFalse(selected.isHittable)

        let reveal = app.buttons["Scroll to Selected Tab"]
        guard reveal.waitForExistence(timeout: 5) else {
            XCTFail("A selected tab beyond the collapsed folders should have a reveal action.")
            return
        }
        let list = app.scrollViews.containing(.button, identifier: "Folder Shelf 1").firstMatch
        XCTAssertTrue(list.exists)
        XCTAssertGreaterThan(reveal.frame.midY, list.frame.midY)
        reveal.tap()
        XCTAssertTrue(waitUntil { selected.isHittable && selected.isSelected })
        XCTAssertTrue(reveal.waitForNonExistence(timeout: 5))

        closeDrawer(app)
        verifyLiveNote("Carry", original: document, text: draft, in: app)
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
    func testEmptyEssentialsAcceptsDropNearLowerEdgeAtAccessibilityMedium() throws {
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory == .accessibilityMedium,
            "Set the simulator system text size to Accessibility Medium for this check.")
        var seed = fixtureWorkspace(tabCount: 2)
        seed.spaces[0].tabs[0].url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html"))
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[0].id
        let app = launch(seed)
        showSidebar(app)
        let hint = app.staticTexts["Drag tabs here for Essentials"]
        XCTAssertTrue(hint.waitForExistence(timeout: 5))
        let dropFrame = hint.frame
        XCTAssertGreaterThanOrEqual(dropFrame.height, 88, "Empty Essentials surface: \(dropFrame)")
        let grip = app.images["Drag Fixture 2"]
        XCTAssertTrue(grip.isHittable)
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.8,
            thenDragTo: hint.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1 - 6 / dropFrame.height)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        let tile = app.buttons["Essential Fixture 2"]
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        XCTAssertEqual(tile.frame.minY, dropFrame.minY, accuracy: 1)
        XCTAssertFalse(tile.isSelected)
        tile.tap()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 12))
        showSidebar(app)
        XCTAssertTrue(tile.isSelected)
    }

    @MainActor
    func testFullEssentialsGridExposesNamedButtonsAndSelection() throws {
        var seed = fixtureWorkspace(tabCount: 12)
        for index in seed.spaces[0].tabs.indices {
            seed.spaces[0].tabs[index].pinned = true
            seed.spaces[0].tabs[index].essential = true
        }
        seed.spaces[0].tabs[0].icon = "🧩"
        seed.spaces[0].tabs[11].url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html"))
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[0].id
        let app = launch(seed)
        showSidebar(app)
        let tiles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Essential Fixture "))
        let labels = tiles.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels.sorted(), (1...12).map { "Essential Fixture \($0)" }.sorted())
        let first = tiles["Essential Fixture 1"]
        let last = tiles["Essential Fixture 12"]
        XCTAssertTrue(first.isHittable)
        XCTAssertTrue(last.isHittable)
        XCTAssertTrue(first.isSelected)
        for (tile, title) in [(first, "Fixture 1"), (last, "Fixture 12")] {
            let grip = app.images["Drag \(title)"]
            XCTAssertTrue(grip.isHittable)
            let buttonFrame = tile.frame
            let gripFrame = grip.frame
            XCTAssertGreaterThanOrEqual(buttonFrame.width, 44, "Selection: \(buttonFrame)")
            XCTAssertEqual(buttonFrame.height, 44, accuracy: 0.001, "Selection: \(buttonFrame)")
            XCTAssertEqual(gripFrame.width, 44, accuracy: 0.001, "Drag: \(gripFrame)")
            XCTAssertEqual(gripFrame.height, 44, accuracy: 0.001, "Drag: \(gripFrame)")
            XCTAssertGreaterThanOrEqual(gripFrame.minY, buttonFrame.maxY - 0.001)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Essentials with twelve selectable and draggable tabs"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        last.tap()
        XCTAssertTrue(app.webViews.staticTexts["First page"].waitForExistence(timeout: 12))
        showSidebar(app)
        XCTAssertTrue(last.isSelected)
        XCTAssertFalse(first.isSelected)
        last.press(forDuration: 0.9)
        tap("Move Up", in: app)
        let previous = tiles["Essential Fixture 11"]
        XCTAssertTrue(waitUntil { last.frame.midX < previous.frame.midX })
        XCTAssertTrue(last.isSelected)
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
        XCTAssertTrue(app.descendants(matching: .any)["Essentials is full (12 tabs)"].firstMatch.exists)
        let window = app.windows.firstMatch
        let viewport = window.frame
        window.coordinate(withNormalizedOffset: CGVector(dx: (viewport.width - 15) / viewport.width, dy: 0.18)).tap()
        let first = app.buttons["Essential Fixture 1"]
        let second = app.buttons["Essential Fixture 2"]
        XCTAssertTrue(waitUntil { first.isHittable })
        let grip = app.images["Drag Fixture 1"]
        let destination = app.buttons["Essential Fixture 10"]
        grip.press(forDuration: 0.8, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(waitUntil { first.frame.midY > second.frame.midY })
        let order = [2, 3, 4, 5, 6, 7, 8, 9, 10, 1, 11, 12]
        assertEssentialOrder(order, app: app)
        app.terminate()
        app.launch()
        showSidebar(app)
        assertEssentialOrder(order, app: app)
    }

    @MainActor
    func testFullEssentialsKeepsPinsAndTabsReachableInLandscape() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "This checks the short iPhone drawer.")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }

        var seed = fixtureWorkspace(tabCount: 15)
        for index in 0..<12 {
            seed.spaces[0].tabs[index].pinned = true
            seed.spaces[0].tabs[index].essential = true
        }
        let folder = AvenFolder(name: "Research")
        seed.spaces[0].folders = [folder]
        seed.spaces[0].tabs[12].pinned = true
        seed.spaces[0].tabs[13].pinned = true
        seed.spaces[0].tabs[13].folderID = folder.id
        let app = launch(seed)
        showSidebar(app)
        let list = app.scrollViews.containing(.button, identifier: "Essential Fixture 1").firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let window = app.windows.firstMatch.frame
        XCTAssertGreaterThan(window.width, window.height)
        XCTAssertLessThan(list.frame.height, 280)
        for name in ["Fixture 13", "Folder Research", "Fixture 14", "Fixture 15"] {
            let row = app.buttons[name]
            for _ in 0..<5 where !row.isHittable {
                list.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.85))
                    .press(
                        forDuration: 0.05,
                        thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)),
                        withVelocity: .slow, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(row.isHittable, "\(name) is reachable by scrolling the drawer")
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Full Essentials scrolled to pins, folder and regular tabs in the landscape drawer"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Fixture 15"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 8))
        showSidebar(app)
        let reveal = app.buttons["Scroll to Selected Tab"]
        let selected = app.buttons["Fixture 15"]
        if !selected.isHittable, reveal.waitForExistence(timeout: 3) { reveal.tap() }
        XCTAssertTrue(waitUntil { selected.isHittable })
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    private func assertEssentialOrder(_ expected: [Int], app: XCUIApplication) {
        let frames = expected.map { app.buttons["Essential Fixture \($0)"].frame }
        XCTAssertTrue(frames.allSatisfy { !$0.isEmpty })
        for (before, after) in zip(frames, frames.dropFirst()) {
            if abs(after.midY - before.midY) < 2 {
                XCTAssertLessThan(before.midX, after.midX)
            } else {
                XCTAssertLessThan(before.midY, after.midY)
            }
        }
    }

    @MainActor
    func testLargeTypeRegularTabTitlesRetainSelection() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Requires the iPad sidebar dock.")
        let (app, north, south) = try launchLongTitleWorkspace(nestedPins: false)
        try XCTSkipUnless(!app.buttons["Close Sidebar"].exists, "Use a regular-width iPad window.")
        revealLongTitleRows(in: app, first: north, second: south)
        XCTAssertLessThan(north.frame.minY, south.frame.minY)
        XCTAssertTrue(north.isSelected)
        captureLongTitleRows("long-regular-titles", app: app, north: north, south: south)

        north.press(forDuration: 0.9)
        tap("Move Down", in: app)
        XCTAssertTrue(waitUntil { south.frame.minY < north.frame.minY })
        XCTAssertTrue(north.isSelected)
        XCTAssertFalse(south.isSelected)
        captureLongTitleRows("long-regular-titles-reordered", app: app, north: north, south: south)
    }

    @MainActor
    func testLargeTypeNestedPinTitlesCanDrag() throws {
        let (app, north, south) = try launchLongTitleWorkspace(nestedPins: true)
        try XCTSkipIf(
            UIDevice.current.userInterfaceIdiom == .pad && app.buttons["Close Sidebar"].isHittable,
            "Use a regular-width iPad window for this drag.")
        XCTAssertTrue(app.buttons["Folder Reviews"].exists)
        revealLongTitleRows(in: app, first: north, second: south)
        captureLongTitleRows("long-nested-pin-titles", app: app, north: north, south: south)

        let grip = app.images["Drag \(north.label)"]
        grip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.8, thenDragTo: south.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.90)),
            withVelocity: .slow, thenHoldForDuration: 0.6
        )
        XCTAssertTrue(waitUntil { south.exists && north.exists && south.frame.minY < north.frame.minY })
        XCTAssertTrue(north.isSelected)
        captureLongTitleRows("long-nested-pin-titles-reordered", app: app, north: north, south: south)
    }

    @MainActor
    private func launchLongTitleWorkspace(nestedPins: Bool) throws -> (XCUIApplication, XCUIElement, XCUIElement) {
        try XCTSkipUnless(
            UIApplication.shared.preferredContentSizeCategory == .accessibilityExtraExtraExtraLarge,
            "Set the simulator system text size to Accessibility XXXL for this check.")
        let titles = ["Field review release — NORTH", "Field review release — SOUTH"]
        var seed = fixtureWorkspace(tabCount: titles.count)
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = false
        preferences.contentBlocking.blockTrackers = false
        seed.preferences = preferences
        let folder = AvenFolder(name: "Reviews")
        if nestedPins { seed.spaces[0].folders = [folder] }
        for (index, title) in titles.enumerated() {
            seed.spaces[0].tabs[index].customTitle = title
            seed.spaces[0].tabs[index].pinned = nestedPins
            if nestedPins { seed.spaces[0].tabs[index].folderID = folder.id }
        }
        seed.spaces[0].selectedTabID = seed.spaces[0].tabs[0].id
        let app = launch(seed)
        showSidebar(app)
        return (app, app.buttons[titles[0]], app.buttons[titles[1]])
    }

    @MainActor
    private func revealLongTitleRows(in app: XCUIApplication, first: XCUIElement, second: XCUIElement) {
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        let list = app.scrollViews.containing(.button, identifier: first.label).firstMatch
        let viewport = list.frame
        for _ in 0..<4 {
            if second.exists, first.frame.minY >= viewport.minY, second.frame.maxY <= viewport.maxY { return }
            let desired = first.frame.minY - viewport.minY - 4
            let fraction = min(max(desired / viewport.height, -0.65), 0.65)
            let start = fraction > 0 ? 0.8 : 0.2
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: start)).press(
                forDuration: 0.05,
                thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.28, dy: start - fraction)),
                withVelocity: .slow, thenHoldForDuration: 0.15
            )
        }
    }

    @MainActor
    private func captureLongTitleRows(
        _ label: String, app: XCUIApplication, north: XCUIElement, south: XCUIElement
    ) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = label
        screenshot.lifetime = .keepAlways
        add(screenshot)
        XCTAssertTrue(north.isHittable)
        XCTAssertTrue(south.isHittable)
        for row in [north, south] {
            let grip = app.images["Drag \(row.label)"]
            XCTAssertTrue(grip.isHittable)
            XCTAssertGreaterThanOrEqual(grip.frame.width, 44)
            XCTAssertGreaterThanOrEqual(grip.frame.height, 44)
            XCTAssertGreaterThan(row.frame.height, grip.frame.height * 2)
        }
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
    private func launch(
        _ seed: Workspace? = nil, failFirstSettingsSave: Bool = false, failBlockingUpdate: Bool = false
    ) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        if failFirstSettingsSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once" }
        if failBlockingUpdate { app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "update" }
        if let seed, let encoded = try? JSONEncoder().encode(seed) {
            app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = encoded.base64EncodedString()
        }
        app.launch()
        return app
    }

    @MainActor
    private func showSidebar(_ app: XCUIApplication) {
        let disclosure = app.buttons["space-pins-disclosure"]
        if !disclosure.waitForExistence(timeout: 2) { tap("Sidebar", in: app) }
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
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
        if #available(iOS 18, *) {
            field.tap()
        } else {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: 0.5)).tap()
        }
        if let old = field.value as? String, old != field.placeholderValue, !old.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count))
        }
        if !text.isEmpty { field.typeText(text) }
    }

    @MainActor
    private func tap(_ title: String, in app: XCUIApplication) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "Expected \(title)")
        button.tap()
    }
}
