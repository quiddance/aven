import AvenCore
import XCTest

final class MobileToolbarKeyboardUITests: XCTestCase {
    @MainActor
    func testUntouchedPageCanUseToolbar() throws {
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let idle = page.staticTexts["Page input idle"]
        guard idle.waitForExistence(timeout: 40) else { return XCTFail("The untouched page did not load.") }
        let address = app.buttons["browser-address"]
        let docked = address.frame.midY < app.windows.firstMatch.frame.midY
        let sidebarMatchesLayout = {
            docked ? app.buttons["Space Personal"].isHittable : !app.buttons["Close Sidebar"].isHittable
        }
        XCTAssertTrue(sidebarMatchesLayout())
        app.buttons["Page Actions"].tap()
        let start = app.buttons["page-actions-toolbar-focus"]
        XCTAssertTrue(start.isEnabled)
        start.tap()
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        XCTAssertTrue(
            instruction.waitForExistence(timeout: 5), "An untouched page must be eligible to enter keyboard mode.")
        XCTAssertTrue(idle.exists)
        app.typeKey(.leftArrow, modifierFlags: [])
        let choice = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        choice.name = "Untouched page after Left Arrow"
        choice.lifetime = .keepAlways
        add(choice)
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5), "Left then Space should activate Return to Page.")
        XCTAssertTrue(sidebarMatchesLayout(), "The Sidebar control must not have activated instead.")
        XCTAssertTrue(idle.exists, "No HTML field was touched at any point.")
    }

    @MainActor
    func testToolbarActivationAndReturn() throws {
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        try XCTSkipUnless(address.frame.midY < app.windows.firstMatch.frame.midY, "Requires a docked iPad.")
        verifyToolbar(in: app, page: page)
    }

    @MainActor
    func testCompactToolbarActivationAndReturn() throws {
        continueAfterFailure = false
        let app = try launch()
        try requireCompactWindow(in: app)
        verifyToolbar(in: app, page: app.webViews.firstMatch)
    }

    @MainActor
    func testShortcutFromActivePage() throws {
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        for _ in 0..<3 where note.value as? String != "7" {
            note.typeKey("a", modifierFlags: .command)
            note.typeKey("7", modifierFlags: [])
        }
        try XCTSkipUnless(note.value as? String == "7", "Keyboard Command modifier did not reach the web editor.")
        note.typeKey("e", modifierFlags: [.option, .command])
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        XCTAssertTrue(instruction.waitForExistence(timeout: 6))
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        app.typeKey("8", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "78")
    }

    @MainActor
    func testDeliveredReturnRestoresTheLiveCaret() throws {
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        app.typeKey(.leftArrow, modifierFlags: [])
        openToolbar(in: app, page: page)
        app.typeKey(.leftArrow, modifierFlags: [])
        // XCTest sends physical HID Return when given a line-feed scalar on iPad Simulator.
        note.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["browser-toolbar-keyboard-focus"].waitForNonExistence(timeout: 5))
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "befor7e")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    func testNativeBrowserMenuEntersToolbarOnFocusedPage() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("Requires the native iPadOS 26 Browser menu.") }
        continueAfterFailure = false
        let app = try launch()
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        app.typeKey(.leftArrow, modifierFlags: [])

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let browser = system.buttons["Browser"].firstMatch
        let window = app.windows.firstMatch
        if !browser.isHittable {
            let globalTop = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: 1 - window.frame.minY))
            globalTop.press(
                forDuration: 0.02, thenDragTo: globalTop.withOffset(CGVector(dx: 0, dy: 110)),
                withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(browser.waitForExistence(timeout: 5))
        browser.tap()
        let focusToolbar = system.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Focus Browser Toolbar")
        ).firstMatch
        XCTAssertTrue(focusToolbar.waitForExistence(timeout: 5))
        XCTAssertTrue(focusToolbar.isEnabled)
        focusToolbar.tap()

        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        XCTAssertTrue(instruction.waitForExistence(timeout: 5))
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "befor7e")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    func testDockedToolbarSidebarActionResumesWebKeyboard() throws {
        continueAfterFailure = false
        let app = try launch()
        let space = app.buttons["Space Personal"]
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        try XCTSkipUnless(space.isHittable, "Requires a docked iPad.")
        app.typeKey(.leftArrow, modifierFlags: [])
        openToolbar(in: app, page: page)
        // The toolbar starts on Sidebar. Activate it without touching the screen.
        app.typeKey(.space, modifierFlags: [])
        XCTAssertTrue(space.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["browser-toolbar-keyboard-focus"].exists)
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "befor7e")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    func testCompactSidebarRowsAndCaretReturn() throws {
        continueAfterFailure = false
        let app = try launch(withFolder: true)
        try requireCompactWindow(in: app)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        let expected = try expectedAfterTypingAtInteriorCaret(in: note, app: app)
        let close = openCompactKeyboardSidebar(in: app, page: page, note: note)
        closeDrawerWithKey(close, in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, expected)
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)

        _ = openCompactKeyboardSidebar(in: app, page: page, note: note)
        app.typeKey(.upArrow, modifierFlags: [])
        let choice = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        choice.name = "Compact keyboard sidebar and isolated page"
        choice.lifetime = .keepAlways
        add(choice)
        // Literal LF gives XCTest's hardware Return event on iPad Simulator.
        close.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Second page"].waitForExistence(timeout: 7))
        XCTAssertFalse(close.exists)
    }

    @MainActor
    func testKeyboardDisclosesFolderContainingSelectedTab() throws {
        continueAfterFailure = false
        let app = try launch(withFolder: true, selectedTabInCollapsedFolder: true)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        let expected = try expectedAfterTypingAtInteriorCaret(in: note, app: app)
        let compact = !app.buttons["Space Personal"].isHittable
        let window = app.windows.firstMatch.frame
        if compact {
            XCTAssertLessThanOrEqual(window.width, 460)
            XCTAssertGreaterThan(app.buttons["browser-address"].frame.midY, window.midY)
        }
        print("AVEN_KEYBOARD_FOLDERS window=\(window) compact=\(compact)")

        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        let folder = app.buttons["Folder Workshop"]
        let empty = app.buttons["Folder Empty"]
        let child = app.buttons["Workshop Pin"]
        let original = app.buttons["Keyboard fixture"]
        XCTAssertTrue(folder.waitForExistence(timeout: 6))
        XCTAssertEqual(folder.value as? String, "Collapsed")
        XCTAssertFalse(child.exists)

        app.typeKey(" ", modifierFlags: [])
        assertFolder(folder, state: "Expanded")
        XCTAssertTrue(child.waitForExistence(timeout: 5))
        XCTAssertTrue(original.isSelected)
        XCTAssertTrue(app.staticTexts["browser-toolbar-keyboard-focus"].exists)
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Keyboard focus remains on expanded folder"
        expanded.lifetime = .keepAlways
        add(expanded)

        app.typeKey(" ", modifierFlags: [])
        assertFolder(folder, state: "Collapsed")
        XCTAssertTrue(child.waitForNonExistence(timeout: 5))
        app.typeKey(.upArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        assertFolder(empty, state: "Expanded")
        XCTAssertEqual(folder.value as? String, "Collapsed")

        app.typeKey(.leftArrow, modifierFlags: [])
        if !compact {
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeKey(" ", modifierFlags: [])
        }
        XCTAssertTrue(app.staticTexts["browser-toolbar-keyboard-focus"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(note.waitForExistence(timeout: 7))
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(
            note.value as? String, expected, "Closing the folder keyboard session returns to the same caret.")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        XCTAssertTrue(page.staticTexts["Next position"].exists)

        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        assertFolder(folder, state: "Expanded")
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.downArrow, modifierFlags: [])
        let receiver = compact ? app.buttons["Close Sidebar"] : note
        receiver.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Second page"].waitForExistence(timeout: 7))
        XCTAssertFalse(app.staticTexts["browser-toolbar-keyboard-focus"].exists)
        if compact { app.buttons["Sidebar"].tap() }
        XCTAssertTrue(original.isHittable)
        original.tap()
        XCTAssertTrue(page.staticTexts["Next position"].waitForExistence(timeout: 7))
        XCTAssertEqual(note.value as? String, expected)
        print("AVEN_KEYBOARD_FOLDERS expanded, collapsed, opened child, and returned live form and Back")

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_WORKSPACE_SEED")
        app.launch()
        XCTAssertTrue(page.staticTexts["Keyboard focus fixture"].waitForExistence(timeout: 8))
        if compact { app.buttons["Sidebar"].tap() }
        assertFolder(folder, state: "Expanded")
        assertFolder(empty, state: "Expanded")
        XCTAssertTrue(original.isSelected)
        print("AVEN_KEYBOARD_FOLDERS both disclosures and selected pin restored from disk")
    }

    @MainActor
    private func assertFolder(_ element: XCUIElement, state: String) {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", state), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "Folder should be \(state).")
    }

    @MainActor
    func testCompactSidebarKeyboardReleasesOnBackground() throws {
        continueAfterFailure = false
        let app = try launch(withFolder: true)
        try requireCompactWindow(in: app)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        let close = openCompactKeyboardSidebar(in: app, page: page, note: note)
        app.typeKey(.upArrow, modifierFlags: [])

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 8))
        let leftBrowser = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                app.state == .runningBackground || app.state == .runningBackgroundSuspended
            }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [leftBrowser], timeout: 8), .completed)
        app.activate()
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["browser-toolbar-keyboard-focus"].exists)
        close.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(close.isHittable, "Return cannot activate the stale keyboard row after backgrounding.")
        close.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["Keyboard focus fixture"].exists)
        XCTAssertEqual(note.value as? String, "before")

        note.tap()
        _ = openCompactKeyboardSidebar(in: app, page: page, note: note)
        closeDrawerWithKey(close, in: app)
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        app.typeKey("8", modifierFlags: [])
        let value = try XCTUnwrap(note.value as? String)
        XCTAssertTrue(value.contains("8"))
        XCTAssertEqual(value.replacingOccurrences(of: "8", with: ""), "before")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    private func closeDrawerWithKey(_ close: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<2 where close.exists {
            app.typeKey(.leftArrow, modifierFlags: [])
            if close.waitForNonExistence(timeout: 2) { return }
        }
        XCTFail("The drawer did not close after native Left.")
    }

    @MainActor
    private func expectedAfterTypingAtInteriorCaret(in note: XCUIElement, app: XCUIApplication) throws -> String {
        // Observe an interior edit first because Simulator can miss an arrow event.
        for marker: Character in ["6", "5", "4"] {
            app.typeKey(.leftArrow, modifierFlags: [])
            app.typeKey(String(marker), modifierFlags: [])
            guard var value = note.value as? String, let marked = value.firstIndex(of: marker) else { continue }
            let after = value.index(after: marked)
            if after < value.endIndex {
                value.insert("7", at: after)
                return value
            }
        }
        throw XCTSkip("Simulator did not deliver an arrow to put the web caret inside its text.")
    }

    @MainActor
    private func openCompactKeyboardSidebar(
        in app: XCUIApplication, page: XCUIElement, note: XCUIElement
    ) -> XCUIElement {
        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        let close = app.buttons["Close Sidebar"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Workshop Pin"].isHittable)
        XCTAssertTrue(note.waitForNonExistence(timeout: 6), "The covered page must leave accessibility.")
        return close
    }

    @MainActor
    private func requireCompactWindow(in app: XCUIApplication) throws {
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        let window = app.windows.firstMatch
        let before = window.frame
        if address.frame.midY < before.midY {
            window.coordinate(withNormalizedOffset: CGVector(dx: 1 - 12 / before.width, dy: 1 - 12 / before.height))
                .press(
                    forDuration: 0.3,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.44, dy: 0.70)),
                    withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        try XCTSkipUnless(
            window.frame.width < 500 && address.frame.midY > window.frame.midY, "Requires a compact iPad window.")
    }

    @MainActor
    func testDockedSidebarRowsAndCaretReturn() throws {
        continueAfterFailure = false
        let app = try launch(withFolder: true)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        XCTAssertTrue(app.buttons["Space Personal"].isHittable, "Requires the docked iPad layout.")
        XCTAssertTrue(app.buttons["Workshop Pin"].isHittable)
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        app.typeKey(.leftArrow, modifierFlags: [])
        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        XCTAssertEqual(instruction.label, "Up and Down move. Space or Return opens.")
        app.typeKey(.upArrow, modifierFlags: [])
        let choice = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        choice.name = "Keyboard focus on the live sidebar folder child"
        choice.lifetime = .keepAlways
        add(choice)
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        app.typeKey("7", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "befor7e")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)

        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey(.upArrow, modifierFlags: [])
        // Literal LF gives XCTest's hardware Return event on iPad Simulator.
        note.typeKey("\n", modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Second page"].waitForExistence(timeout: 7))
        XCTAssertFalse(instruction.exists)
    }

    @MainActor
    func testDockedSidebarTouchCloseDisarmsHighlightedRow() throws {
        continueAfterFailure = false
        let app = try launch(withFolder: true)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        XCTAssertTrue(app.buttons["Space Personal"].isHittable, "Requires the docked iPad layout.")
        XCTAssertTrue(app.buttons["Workshop Pin"].isHittable)
        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        XCTAssertEqual(instruction.label, "Up and Down move. Space or Return opens.")
        app.typeKey(.upArrow, modifierFlags: [])

        app.buttons["Sidebar"].tap()
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Workshop Pin"].waitForNonExistence(timeout: 5))
        app.typeKey(" ", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "before ")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
    }

    @MainActor
    func testDockedSidebarKeyboardRevealsOffscreenTab() throws {
        continueAfterFailure = false
        let app = try launch(withOffscreenTab: true)
        let page = app.webViews.firstMatch
        let note = focusNote(in: app, page: page)
        XCTAssertTrue(app.buttons["Space Personal"].isHittable, "Requires the docked iPad layout.")
        let selected = app.buttons["Keyboard fixture"]
        let far = app.buttons["Last Sidebar Tab"]
        XCTAssertTrue(selected.isHittable)
        XCTAssertFalse(far.isHittable)

        openToolbar(in: app, page: page)
        app.typeKey(.downArrow, modifierFlags: [])
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        XCTAssertEqual(instruction.label, "Up and Down move. Space or Return opens.")
        app.typeKey(.upArrow, modifierFlags: [])
        XCTAssertTrue(far.waitForExistence(timeout: 5))
        XCTAssertTrue(far.isHittable, "Keyboard movement must scroll to the off-screen row.")
        let choice = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        choice.name = "Keyboard focus on the formerly off-screen tab"
        choice.lifetime = .keepAlways
        add(choice)

        let reveal = app.buttons["Scroll to Selected Tab"]
        XCTAssertTrue(reveal.waitForExistence(timeout: 5))
        reveal.tap()
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: selected)
        XCTAssertEqual(
            XCTWaiter.wait(for: [visible], timeout: 5), .completed, "Touch reveal must return to the same tab.")
        XCTAssertTrue(selected.isSelected)
        app.typeKey(" ", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "before ")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        XCTAssertTrue(selected.isSelected)
    }

    @MainActor
    private func verifyToolbar(in app: XCUIApplication, page: XCUIElement) {
        let note = focusNote(in: app, page: page)
        let instruction = app.staticTexts["browser-toolbar-keyboard-focus"]
        app.typeKey(.leftArrow, modifierFlags: [])
        openToolbar(in: app, page: page)
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        app.typeKey(" ", modifierFlags: [])
        XCTAssertEqual(note.value as? String, "befor e")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(page.staticTexts["Second input focused"].exists)

        note.tap()
        openToolbar(in: app, page: page)
        app.typeKey(.rightArrow, modifierFlags: [])
        let focused = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        focused.name = "Toolbar keyboard focus"
        focused.lifetime = .keepAlways
        add(focused)
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        XCTAssertTrue(page.staticTexts["Original position"].waitForExistence(timeout: 7))
        XCTAssertEqual(note.value as? String, "befor e")

        note.tap()
        openToolbar(in: app, page: page)
        let second = page.textFields.element(boundBy: 1)
        second.tap()
        XCTAssertTrue(page.staticTexts["Second input focused"].exists)
        XCTAssertTrue(instruction.waitForNonExistence(timeout: 5))
        app.typeKey("4", modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertEqual(second.value as? String, "4 ")

        note.tap()
        openToolbar(in: app, page: page)
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(.leftArrow, modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 6))
        app.typeKey("z", modifierFlags: [])
        XCTAssertTrue((address.value as? String)?.contains("z") == true)
        XCTAssertFalse(instruction.exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(address.waitForNonExistence(timeout: 6))
        XCTAssertEqual(note.value as? String, "befor e")
    }

    @MainActor
    private func openToolbar(in app: XCUIApplication, page: XCUIElement) {
        app.buttons["Page Actions"].tap()
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        app.buttons["page-actions-toolbar-focus"].tap()
        XCTAssertTrue(app.staticTexts["browser-toolbar-keyboard-focus"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func focusNote(in app: XCUIApplication, page: XCUIElement) -> XCUIElement {
        let addHistory = page.buttons["Add history position"]
        XCTAssertTrue(addHistory.waitForExistence(timeout: 45))
        addHistory.tap()
        XCTAssertTrue(page.staticTexts["Next position"].waitForExistence(timeout: 7))
        let back = app.buttons["Back"]
        XCTAssertTrue(back.isEnabled)
        let note = page.textFields.firstMatch
        note.tap()
        note.typeText("before")
        XCTAssertEqual(note.value as? String, "before")
        return note
    }

    @MainActor
    private func launch(
        withFolder: Bool = false, withOffscreenTab: Bool = false, selectedTabInCollapsedFolder: Bool = false
    ) throws -> XCUIApplication {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad)
        var workspace = Workspace()
        let port = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WEBSITE_FIXTURE_PORT"] ?? "8769"
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/keyboard-focus.html?toolbar-focus=1"))
        let tab = AvenTab(url: url, title: "Keyboard fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        if withFolder {
            var folder = AvenFolder(name: "Workshop")
            let destination = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/second.html"))
            var pin = AvenTab(url: destination, title: "Workshop Pin", pinned: true)
            pin.folderID = folder.id
            workspace.spaces[0].folders = [folder]
            workspace.spaces[0].tabs.append(pin)
            if selectedTabInCollapsedFolder {
                folder.collapsed = true
                var empty = AvenFolder(name: "Empty")
                empty.collapsed = true
                workspace.spaces[0].folders = [empty, folder]
                workspace.spaces[0].tabs[0].pinned = true
                workspace.spaces[0].tabs[0].folderID = folder.id
                workspace.spaces[0].tabs.append(AvenTab(url: url, title: "Outside Folder"))
            }
        }
        if withOffscreenTab {
            workspace.spaces[0].tabs += (1...35).map { AvenTab(url: url, title: "Filler \($0)") }
            workspace.spaces[0].tabs.append(AvenTab(url: url, title: "Last Sidebar Tab"))
        }
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }
}
