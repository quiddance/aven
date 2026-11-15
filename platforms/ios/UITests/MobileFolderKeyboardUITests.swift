import AvenCore
import XCTest

final class MobileFolderKeyboardUITests: XCTestCase {
    @MainActor
    func testNewFolderCancelReturnsToOriginalEditor() throws {
        try verifyEditorReturn(create: false)
    }

    @MainActor
    func testNewFolderCreateReturnsToOriginalEditor() throws {
        try verifyEditorReturn(create: true)
    }

    @MainActor
    func testNewFolderDoesNotRestoreAnEditorThePageReplaced() throws {
        try verifyEditorReturn(create: false, movesFocus: true)
    }

    @MainActor
    private func verifyEditorReturn(create: Bool, movesFocus: Bool = false) throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the iPadOS Browser menu.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        let path = movesFocus ? "keyboard-focus.html?during-find=move" : "keyboard-focus.html"
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/\(path)"))
        let tab = AvenTab(url: url, title: "Keyboard fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()

        let window = app.windows.firstMatch
        if ProcessInfo.processInfo.environment["AVEN_UI_TEST_COMPACT_WINDOW"] == "1" {
            let address = app.buttons["browser-address"]
            let before = window.frame
            if address.frame.midY < before.midY {
                window.coordinate(
                    withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height)
                )
                .press(
                    forDuration: 0.3,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.70)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
            }
            XCTAssertLessThan(window.frame.width, 500)
            XCTAssertGreaterThan(address.frame.midY, window.frame.midY)
        }
        let page = app.webViews.firstMatch
        let note = page.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 15))
        note.tap()
        note.typeText("before")
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "before7")
        app.typeKey(.leftArrow, modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let browser = system.buttons["Browser"].firstMatch
        print("Return to Folder editor window: \(window.frame)")
        if !browser.isHittable {
            let menuAnchor = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            let globalTop = menuAnchor.withOffset(CGVector(dx: 0, dy: 1 - window.frame.minY))
            globalTop.press(
                forDuration: 0.02, thenDragTo: globalTop.withOffset(CGVector(dx: 0, dy: 110)),
                withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(browser.waitForExistence(timeout: 5))
        browser.tap()
        let folder = system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "New Folder")).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        folder.tap()

        let name = app.textFields["workspace-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        app.typeKey("9", modifierFlags: [])
        XCTAssertEqual(name.value as? String, "9")
        app.buttons[create ? "Create" : "Cancel"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        if movesFocus {
            XCTAssertTrue(page.staticTexts["Site focused second field"].waitForExistence(timeout: 6))
            XCTAssertTrue(page.staticTexts["Second input focused"].exists)
            app.typeKey("8", modifierFlags: [])
            XCTAssertEqual(note.value as? String, "before7")
            return
        }
        app.typeKey("8", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "before87")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        XCTAssertEqual(page.textFields.element(boundBy: 1).value as? String, "")
    }

    @MainActor
    func testNativeNewFolderMenuSupportsSaveRetryWithDisabledBinding() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the iPadOS Browser menu.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html"))
        let tab = AvenTab(url: url, title: "Keyboard fixture")
        var space = AvenSpace(name: "Research", profileID: workspace.spaces[0].profileID)
        space.tabs = [tab]
        space.selectedTabID = tab.id
        workspace.spaces.append(space)
        workspace.selectedSpaceID = space.id
        workspace.mobileShortcutOverrides = ["newFolder": ShortcutOverride(binding: nil)]

        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once"
        app.launch()

        let note = app.webViews.firstMatch.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 12))
        note.tap()
        note.typeText("Keep this live page")
        print("Native New Folder window: \(app.windows.firstMatch.frame)")

        app.buttons["Page Actions"].tap()
        app.buttons["Keyboard Shortcuts"].tap()
        let shortcuts = app.navigationBars["Keyboard Shortcuts"]
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["shortcut-newFolder"].label.contains("Disabled"))
        shortcuts.buttons["Done"].tap()

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let browser = system.buttons["Browser"].firstMatch
        let window = app.windows.firstMatch
        let menuAnchor = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
        let folder = system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "New Folder")).firstMatch
        func openBrowserMenu() {
            if !browser.isHittable {
                let globalTop = menuAnchor.withOffset(CGVector(dx: 0, dy: 1 - window.frame.minY))
                globalTop.press(
                    forDuration: 0.02, thenDragTo: globalTop.withOffset(CGVector(dx: 0, dy: 110)),
                    withVelocity: .fast, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(browser.waitForExistence(timeout: 5))
            browser.tap()
            XCTAssertTrue(folder.waitForExistence(timeout: 5))
        }

        let name = app.textFields["workspace-name"]
        openBrowserMenu()
        XCTAssertTrue(folder.isEnabled)
        folder.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        name.typeText("Discarded")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Keep this live page")

        openBrowserMenu()
        folder.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        let create = app.buttons["Create"]
        XCTAssertFalse(create.isEnabled)
        name.typeKey("7", modifierFlags: [])
        XCTAssertEqual(name.value as? String, "7")
        name.typeText(" Native Folder")
        let returnKey = app.keyboards.buttons.matching(
            NSPredicate(format: "label IN %@", ["return", "Return", "Done"])
        )
        .firstMatch
        if returnKey.exists { returnKey.tap() } else { name.typeText("\n") }

        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 6))
        failure.buttons["OK"].tap()
        XCTAssertEqual(name.value as? String, "7 Native Folder")
        create.tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 6))
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Keep this live page")

        let created = app.buttons["Folder 7 Native Folder"]
        func showSidebar() {
            if !created.waitForExistence(timeout: 2) { app.buttons["Sidebar"].tap() }
            XCTAssertTrue(created.waitForExistence(timeout: 6))
        }
        showSidebar()
        XCTAssertEqual(app.buttons.matching(identifier: "Folder 7 Native Folder").count, 1)
        XCTAssertFalse(app.buttons["Folder Discarded"].exists)
        XCTAssertTrue(app.buttons["Keyboard fixture"].isSelected)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launch()
        XCTAssertTrue(note.waitForExistence(timeout: 12))
        showSidebar()
        XCTAssertTrue(app.buttons["Keyboard fixture"].isSelected)
        let closeSidebar = app.buttons["Close Sidebar"]
        if closeSidebar.exists { closeSidebar.tap() }

        app.buttons["Page Actions"].tap()
        app.buttons["Private Browsing"].tap()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 6))
        openBrowserMenu()
        XCTAssertFalse(folder.isEnabled)
    }
}
