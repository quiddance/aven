import AvenCore
import XCTest

final class MobileBrowserMenuUITests: XCTestCase {
    @MainActor
    func testNativeBrowserMoveReordersTheSelectedSplitAndPrivateRows() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 Browser menu.")
        }
        continueAfterFailure = false
        var seed = Workspace()
        let firstURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/first.html"))
        let focusURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html"))
        let otherURL = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html"))
        let first = AvenTab(url: firstURL, title: "First page")
        let focused = AvenTab(url: focusURL, title: "Keyboard fixture")
        let other = AvenTab(url: otherURL, title: "Second page")
        seed.spaces[0].tabs = [first, focused, other]
        seed.spaces[0].selectedTabID = focused.id
        seed.spaces[0].splits = [AvenSplit(tabIDs: [first.id, focused.id], layout: .sideBySide, anchor: first.id)]
        seed.mobileShortcutOverrides = ["moveTabDown": ShortcutOverride(binding: nil)]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(seed).base64EncodedString()
        app.launch()

        let note = app.webViews.containing(.staticText, identifier: "Keyboard focus fixture").firstMatch.textFields
            .firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 12))
        app.buttons["Page Actions"].tap()
        app.buttons["Keyboard Shortcuts"].tap()
        let shortcuts = app.navigationBars["Keyboard Shortcuts"]
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["shortcut-moveTabUp"].label.contains("Option + Shift + Command + K"))
        XCTAssertTrue(app.buttons["shortcut-moveTabDown"].label.contains("Disabled"))
        shortcuts.buttons["Done"].tap()
        note.tap()
        note.typeText("Retain the selected pane")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let browser = system.buttons["Browser"].firstMatch
        let window = app.windows.firstMatch
        print("NATIVE MOVE WINDOW \(window.frame)")
        func item(_ label: String) -> XCUIElement {
            system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
        }
        func openBrowserMenu() {
            let menuAnchor = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            if !browser.isHittable {
                let globalTop = menuAnchor.withOffset(CGVector(dx: 0, dy: 1 - window.frame.minY))
                globalTop.press(
                    forDuration: 0.02, thenDragTo: globalTop.withOffset(CGVector(dx: 0, dy: 110)),
                    withVelocity: .fast, thenHoldForDuration: 0.1)
            }
            XCTAssertTrue(browser.waitForExistence(timeout: 5))
            browser.tap()
            XCTAssertTrue(item("Move Tab Up").waitForExistence(timeout: 5))
        }
        func showSidebar(_ row: XCUIElement) {
            if !row.waitForExistence(timeout: 2) { app.buttons["Sidebar"].tap() }
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
        func closeDrawer() {
            if app.buttons["Close Sidebar"].isHittable { app.buttons["Close Sidebar"].tap() }
        }

        openBrowserMenu()
        XCTAssertFalse(item("Move Tab Up").isEnabled)
        XCTAssertTrue(item("Move Tab Down").isEnabled)
        item("Move Tab Down").tap()
        XCTAssertEqual(note.value as? String, "Retain the selected pane")
        app.typeKey("z", modifierFlags: [])
        let liveText = "Retain the selected panez"
        XCTAssertEqual(note.value as? String, liveText)
        let chosen = app.buttons["sidebar-split-pane-\(focused.id.uuidString)"]
        showSidebar(chosen)
        let sibling = app.buttons["sidebar-split-pane-\(first.id.uuidString)"]
        let adjacent = app.buttons["Second page"]
        XCTAssertTrue(chosen.isSelected)
        XCTAssertTrue(sibling.exists)
        XCTAssertLessThan(adjacent.frame.midY, chosen.frame.midY)
        closeDrawer()
        openBrowserMenu()
        XCTAssertTrue(item("Move Tab Up").isEnabled)
        XCTAssertFalse(item("Move Tab Down").isEnabled)
        item("Move Tab Up").tap()
        XCTAssertEqual(note.value as? String, liveText)

        app.buttons["Page Actions"].tap()
        app.buttons["Private Browsing"].tap()
        let editor = app.textFields["address-input"]
        func openPrivatePage(_ url: URL, from action: XCUIElement, title: String) {
            action.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 5))
            editor.typeText(url.absoluteString)
            app.buttons["Submit Address"].tap()
            XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 8))
        }
        openPrivatePage(firstURL, from: app.buttons["browser-address"], title: "First page")
        app.buttons["Page Actions"].tap()
        openPrivatePage(otherURL, from: app.buttons["page-actions-new-tab"], title: "Second page")
        openBrowserMenu()
        XCTAssertTrue(item("Move Tab Up").isEnabled)
        XCTAssertFalse(item("Move Tab Down").isEnabled)
        item("Move Tab Up").tap()
        let privateRow = app.buttons["Second page"]
        showSidebar(privateRow)
        XCTAssertTrue(privateRow.isSelected)
        XCTAssertLessThan(privateRow.frame.midY, app.buttons["First page"].frame.midY)
        closeDrawer()
        app.buttons["Page Actions"].tap()
        app.buttons["Exit Private Browsing"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, liveText)
    }

    @MainActor
    func testNativeHelpOpensEffectiveKeyboardShortcuts() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html"))
        let tab = AvenTab(url: url, title: "Keyboard fixture")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        workspace.mobileShortcutOverrides = ["newTab": ShortcutOverride(binding: nil)]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        let page = app.webViews.firstMatch
        let note = page.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 40))
        note.tap()
        note.typeText("keep me")

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let help = system.buttons["Help"].firstMatch
        XCTAssertTrue(help.waitForExistence(timeout: 4))
        help.tap()
        let entry = system.buttons["Keyboard Shortcuts…"]
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        XCTAssertTrue(entry.isEnabled)
        entry.tap()

        let shortcuts = app.navigationBars["Keyboard Shortcuts"]
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 6))
        let newTab = app.buttons["shortcut-newTab"]
        XCTAssertTrue(newTab.label.contains("Disabled"), newTab.debugDescription)
        newTab.tap()
        let restore = app.buttons["Restore Default"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newTab.label.contains("Command + T"), newTab.debugDescription)
        shortcuts.buttons["Done"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "keep me")

        app.buttons["Page Actions"].tap()
        let privateBrowsing = app.buttons["Private Browsing"]
        XCTAssertTrue(privateBrowsing.waitForExistence(timeout: 6))
        privateBrowsing.tap()
        let privateAddress = app.buttons["browser-address"]
        XCTAssertTrue(privateAddress.waitForExistence(timeout: 6))
        revealMenu(in: app)
        XCTAssertTrue(help.waitForExistence(timeout: 4))
        help.tap()
        XCTAssertTrue(entry.waitForExistence(timeout: 4))
        XCTAssertFalse(entry.isEnabled)
    }

    @MainActor
    func testNativePerformCloseTargetsOnlyFocusedTab() throws {
        let (app, firstNote, _) = try launchCloseFixture()
        try fileCommand("Close Tab", in: app).tap()
        XCTAssertTrue(firstNote.waitForExistence(timeout: 5))
        XCTAssertEqual(firstNote.value as? String, "keep me")
        XCTAssertFalse(app.buttons["Second page"].exists)
        XCTAssertTrue(app.buttons["browser-address"].exists)
    }

    @MainActor
    func testNativePerformCloseUsesPinResetConfirmation() throws {
        let (app, firstNote, secondNote) = try launchCloseFixture(pin: true)
        try fileCommand("Close Tab", in: app).tap()
        let reset = app.alerts["Reset Pin?"]
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.buttons["Cancel"].tap()
        XCTAssertTrue(secondNote.waitForExistence(timeout: 5))
        XCTAssertEqual(secondNote.value as? String, "close this tab")
        secondNote.tap()
        try fileCommand("Close Tab", in: app).tap()
        XCTAssertTrue(reset.waitForExistence(timeout: 5))
        reset.buttons["Reset Pin"].tap()
        XCTAssertTrue(secondNote.waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["Second page"].exists, "Reset retains the unloaded pin.")
        app.buttons["Keyboard fixture"].tap()
        XCTAssertTrue(firstNote.waitForExistence(timeout: 6))
        XCTAssertEqual(firstNote.value as? String, "keep me")
    }

    @MainActor
    func testNativeWindowControlsRemainAvailableWithoutSelectedPage() throws {
        try requireNativeIPadMenu()
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
        let system = try openFileMenu(in: app)
        let closeTab = system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Close Tab"))
        XCTAssertFalse(closeTab.firstMatch.exists)
        XCTAssertTrue(system.buttons["Window Controls"].firstMatch.isEnabled)
    }

    @MainActor
    func testNativeAddressSheetKeepsFocusedTabFromClosing() throws {
        let (app, _, secondNote) = try launchCloseFixture()
        app.buttons["browser-address"].tap()
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        let original = try XCTUnwrap(address.value as? String)
        address.typeKey("x", modifierFlags: [])
        XCTAssertEqual(address.value as? String, original + "x")

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        let file = system.buttons["File"].firstMatch
        if file.waitForExistence(timeout: 3), file.isHittable {
            file.tap()
            XCTAssertFalse(
                system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Close Tab")).firstMatch.exists)
            file.tap()
        }
        XCTAssertTrue(address.exists)
        XCTAssertEqual(address.value as? String, original + "x")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(secondNote.waitForExistence(timeout: 5))
        XCTAssertEqual(secondNote.value as? String, "close this tab")
    }

    @MainActor
    private func requireNativeIPadMenu() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 File menu.")
        }
    }

    @MainActor
    private func launchCloseFixture(pin: Bool = false) throws -> (XCUIApplication, XCUIElement, XCUIElement) {
        try requireNativeIPadMenu()
        continueAfterFailure = false
        var workspace = Workspace()
        let first = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/keyboard-focus.html")),
            title: "Keyboard fixture")
        let second = AvenTab(
            url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/second.html")),
            title: "Second page", pinned: pin)
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = first.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        let firstNote = app.webViews.textFields["Page Note"].firstMatch
        XCTAssertTrue(firstNote.waitForExistence(timeout: 40))
        firstNote.tap()
        firstNote.typeText("keep me")
        app.buttons["Second page"].tap()
        let secondNote = app.webViews.textFields["Second pane note"].firstMatch
        XCTAssertTrue(secondNote.waitForExistence(timeout: 8))
        secondNote.tap()
        secondNote.typeText("close this tab")
        return (app, firstNote, secondNote)
    }

    @MainActor
    private func openFileMenu(in app: XCUIApplication) throws -> XCUIApplication {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        let file = system.buttons["File"].firstMatch
        try XCTSkipUnless(
            file.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        file.tap()
        let hierarchy = XCTAttachment(string: system.debugDescription)
        hierarchy.name = "Native File menu"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        return system
    }

    @MainActor
    private func fileCommand(_ name: String, in app: XCUIApplication) throws -> XCUIElement {
        let system = try openFileMenu(in: app)
        let command = system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        XCTAssertTrue(command.waitForExistence(timeout: 4))
        XCTAssertTrue(command.isEnabled)
        return command
    }

    @MainActor
    func testNativeBrowserMenuRespectsPageAndAddressEditor() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        let address = app.buttons["browser-address"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        func item(_ title: String) -> XCUIElement {
            system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        item("New Tab…").tap()
        let field = app.textFields["address-input"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("http://127.0.0.1:8769/keyboard-focus.html")
        app.buttons["Submit Address"].tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.staticTexts["Keyboard focus fixture"].waitForExistence(timeout: 10))

        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        attachScreenshot("Browser menu on a live page")

        let back = item("Go Back")
        let find = item("Find…")
        XCTAssertTrue(back.exists, "Show unavailable commands alongside available commands.")
        XCTAssertFalse(back.isEnabled)
        XCTAssertTrue(find.isEnabled)
        find.tap()
        let nativeFind = app.searchFields["find.searchField"]
        XCTAssertTrue(nativeFind.waitForExistence(timeout: 5))
        app.buttons["find.doneButton"].tap()

        let note = page.textFields.firstMatch
        XCTAssertTrue(note.exists)
        note.tap()
        note.typeText("intact")
        XCTAssertTrue(page.staticTexts["Page input focused"].exists)
        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        find.tap()
        XCTAssertTrue(nativeFind.waitForExistence(timeout: 3))
        app.buttons["find.doneButton"].tap()
        XCTAssertEqual(note.value as? String, "intact")

        revealMenu(in: app)
        browser.tap()
        item("New Tab…").tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("draft")
        XCTAssertEqual(field.value as? String, "draft")
        XCTAssertFalse(nativeFind.exists)
        app.buttons["Cancel"].tap()

        revealMenu(in: app)
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        XCTAssertTrue(find.isEnabled)
        XCTAssertEqual(note.value as? String, "intact")
    }

    @MainActor
    func testDisablingNewTabShortcutKeepsTheMenuAction() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        workspace.mobileShortcutOverrides = ["newTab": ShortcutOverride(binding: nil)]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        browser.tap()
        let newTab = system.buttons["New Tab…"]
        XCTAssertTrue(newTab.isEnabled)
        newTab.tap()
        XCTAssertTrue(app.textFields["address-input"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testBrowserMenuPinsTheLiveTabAndOpensAddSplit() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = false
        preferences.contentBlocking.blockTrackers = false
        workspace.preferences = preferences
        workspace.mobileShortcutOverrides = ["pinTab": ShortcutOverride(binding: nil)]
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        XCTAssertTrue(browser.waitForExistence(timeout: 3))
        func item(_ title: String) -> XCUIElement {
            system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        let newTab = item("New Tab…")
        func openBrowserMenu() {
            for _ in 0..<2 where !newTab.exists {
                if !browser.exists { revealMenu(in: app) }
                if newTab.exists { break }
                browser.tap()
                if newTab.waitForExistence(timeout: 2) { break }
            }
            XCTAssertTrue(newTab.exists)
        }
        openBrowserMenu()
        let pin = item("Pin Tab")
        let unpin = item("Unpin Tab")
        let split = item("Add Split View")
        let unsplit = item("Unsplit Pane")
        XCTAssertTrue(pin.exists)
        XCTAssertTrue(split.exists)
        XCTAssertFalse(pin.isEnabled)
        XCTAssertFalse(split.isEnabled)
        XCTAssertTrue(unsplit.exists)
        XCTAssertFalse(unsplit.isEnabled)
        newTab.tap()
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.typeText("http://127.0.0.1:8769/keyboard-focus.html")
        app.buttons["Submit Address"].tap()
        let page = app.webViews.firstMatch
        let heading = page.staticTexts["Keyboard focus fixture"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10))
        let note = page.textFields.firstMatch
        note.tap()
        note.typeText("intact")
        openBrowserMenu()
        XCTAssertTrue(pin.waitForExistence(timeout: 3))
        XCTAssertTrue(pin.isEnabled, "Disabling its key keeps the action available.")
        pin.tap()
        openBrowserMenu()
        XCTAssertTrue(unpin.waitForExistence(timeout: 3))
        XCTAssertTrue(unpin.isEnabled)
        unpin.tap()
        XCTAssertEqual(note.value as? String, "intact")

        openBrowserMenu()
        XCTAssertTrue(pin.waitForExistence(timeout: 3))
        pin.tap()
        openBrowserMenu()
        XCTAssertTrue(split.waitForExistence(timeout: 3))
        XCTAssertTrue(split.isEnabled)
        split.tap()
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.typeText("http://127.0.0.1:8769/second.html")
        app.buttons["Submit Address"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Second page"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.webViews.staticTexts["Keyboard focus fixture"].exists)
        XCTAssertEqual(note.value as? String, "intact")
        openBrowserMenu()
        XCTAssertTrue(pin.isEnabled)
        revealMenu(in: app)
        note.tap()
        openBrowserMenu()
        XCTAssertTrue(unpin.waitForExistence(timeout: 3))
        XCTAssertTrue(unpin.isEnabled)
        unpin.tap()
        XCTAssertTrue(heading.exists)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].exists)
        XCTAssertEqual(note.value as? String, "intact")
        openBrowserMenu()
        XCTAssertTrue(pin.isEnabled)
        pin.tap()
        XCTAssertTrue(heading.exists)
        XCTAssertTrue(app.webViews.staticTexts["Second page"].exists)
        openBrowserMenu()
        XCTAssertTrue(unpin.isEnabled)
        XCTAssertTrue(unsplit.isEnabled)
        XCTAssertFalse(item("Close Split View").exists)
        unsplit.tap()
        XCTAssertTrue(heading.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.webViews.staticTexts["Second page"].exists)
        let detached = app.buttons["Keyboard fixture"].firstMatch
        XCTAssertTrue(detached.waitForExistence(timeout: 5))
        detached.tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(note.value as? String, "intact")
        XCTAssertFalse(app.webViews.staticTexts["Second page"].exists)
        openBrowserMenu()
        XCTAssertFalse(unsplit.isEnabled)
    }

    @MainActor
    func testBrowserMenuPinsASelectedPaneAfterSaveRefusalWithoutMovingItsSplit() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 menu bar.")
        }
        continueAfterFailure = false
        var workspace = Workspace()
        var preferences = BrowserPreferences()
        preferences.contentBlocking.blockAds = false
        preferences.contentBlocking.blockTrackers = false
        preferences.showFullURL = true
        workspace.preferences = preferences
        func tab(_ path: String, _ title: String) throws -> AvenTab {
            AvenTab(url: try XCTUnwrap(URL(string: "http://127.0.0.1:8769/" + path)), title: title)
        }
        let anchor = try tab("keyboard-focus.html", "Keyboard fixture")
        let middle = try tab("second.html", "Second page")
        let third = try tab("scroll-chrome.html", "Scroll fixture")
        var sentinel = try tab("first.html", "Later sidebar tab")
        sentinel.customTitle = sentinel.title
        let members = [anchor.id, middle.id, third.id]
        workspace.spaces[0].tabs = [anchor, middle, third, sentinel]
        workspace.spaces[0].selectedTabID = anchor.id
        workspace.spaces[0].splits = [AvenSplit(tabIDs: members, layout: .columns, anchor: anchor.id)]
        let app = XCUIApplication()
        let testID = UUID().uuidString
        print("AVEN_SPLIT_PIN_WORKSPACE \(testID)")
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = testID
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once"
        app.launch()
        let firstHeading = app.webViews.staticTexts["Keyboard focus fixture"]
        let secondHeading = app.webViews.staticTexts["Second page"]
        let thirdHeading = app.webViews.staticTexts["Scroll fixture"]
        XCTAssertTrue(firstHeading.waitForExistence(timeout: 12))
        XCTAssertTrue(secondHeading.waitForExistence(timeout: 8))
        XCTAssertTrue(thirdHeading.waitForExistence(timeout: 8))

        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        revealMenu(in: app)
        try XCTSkipUnless(
            system.buttons["File"].firstMatch.waitForExistence(timeout: 3),
            "Run on an iPad with Windowed Apps or Stage Manager and the browser filling the display."
        )
        let browser = system.buttons["Browser"]
        func item(_ title: String) -> XCUIElement {
            system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        }
        let newTab = item("New Tab…")
        func openBrowserMenu() {
            for _ in 0..<2 where !newTab.exists {
                if !browser.exists { revealMenu(in: app) }
                if newTab.exists { break }
                browser.tap()
                if newTab.waitForExistence(timeout: 2) { break }
            }
            XCTAssertTrue(newTab.exists)
        }

        let note = app.webViews.textFields["Second pane note"].firstMatch
        note.tap()
        if !app.buttons["sidebar-split-pane-\(middle.id.uuidString)"].isSelected { note.tap() }
        note.typeText("middle live")
        let row = app.images["Drag Split View"]
        let later = app.buttons["Later sidebar tab"]
        let selected = app.buttons["sidebar-split-pane-\(middle.id.uuidString)"]
        let frames = [firstHeading.frame, secondHeading.frame, thirdHeading.frame]
        func assertLiveSplit() {
            XCTAssertTrue(selected.isSelected)
            XCTAssertEqual(app.buttons["browser-address"].value as? String, middle.url.absoluteString)
            XCTAssertEqual([firstHeading.frame, secondHeading.frame, thirdHeading.frame], frames)
            XCTAssertEqual(note.value as? String, "middle live")
            XCTAssertLessThan(row.frame.midY, later.frame.midY)
        }
        assertLiveSplit()
        let pin = item("Pin Tab")
        openBrowserMenu()
        XCTAssertTrue(pin.isEnabled)
        pin.tap()
        let failure = app.alerts["Couldn’t Save Workspace Changes"]
        XCTAssertTrue(failure.waitForExistence(timeout: 5))
        failure.buttons["OK"].tap()
        assertLiveSplit()

        openBrowserMenu()
        XCTAssertTrue(pin.isEnabled, "The declined write leaves the original unpinned state.")
        pin.tap()
        assertLiveSplit()
        openBrowserMenu()
        XCTAssertTrue(item("Unpin Tab").isEnabled)
        XCTAssertTrue(item("Unsplit Pane").isEnabled)
    }

    @MainActor
    private func revealMenu(in app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.001))
        let bottom = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        start.press(forDuration: 0.02, thenDragTo: bottom, withVelocity: .fast, thenHoldForDuration: 0.1)
    }

    @MainActor
    private func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
