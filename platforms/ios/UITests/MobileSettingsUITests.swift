import AvenCore
import UIKit
import XCTest

final class MobileSettingsUITests: XCTestCase {
    @MainActor
    func testPageActionsOpensKeyboardShortcutsDirectly() throws {
        var workspace = Workspace()
        workspace.mobileShortcutOverrides = ["newTab": ShortcutOverride(binding: nil)]
        let app = try launch(workspace)
        let actions = app.buttons["Page Actions"]
        let keyboardShortcuts = app.buttons["page-actions-keyboard-shortcuts"]
        tap(actions)
        tap(keyboardShortcuts)
        let shortcuts = app.navigationBars["Keyboard Shortcuts"]
        XCTAssertTrue(shortcuts.waitForExistence(timeout: 6))
        let newTab = app.buttons["shortcut-newTab"]
        XCTAssertTrue(newTab.waitForExistence(timeout: 6))
        XCTAssertTrue(newTab.label.contains("Disabled"), newTab.debugDescription)
        tap(shortcuts.buttons["Done"])
        XCTAssertTrue(shortcuts.waitForNonExistence(timeout: 6))
        tap(actions)
        tap(app.buttons["Private Browsing"])
        tap(actions)
        XCTAssertFalse(keyboardShortcuts.exists)
    }

    @MainActor
    func testGeneralPreferencesPersistAndKeepTabsWhileDisablingStartupSelection() throws {
        let app = try launch()
        openAddress("http://127.0.0.1:8769/first.html?aven=settings", in: app)
        let page = app.webViews.staticTexts["First page"]
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        let address = app.buttons["browser-address"]
        XCTAssertEqual(address.value as? String, "127.0.0.1")

        openSettings(app, section: "settings-general")
        let fullURL = app.switches["settings-full-url"]
        XCTAssertEqual(fullURL.value as? String, "0")
        toggle(fullURL)
        XCTAssertEqual(fullURL.value as? String, "1")
        let restore = app.switches["settings-restore-session"]
        XCTAssertEqual(restore.value as? String, "1")
        toggle(restore)
        XCTAssertEqual(restore.value as? String, "0")

        let position = app.buttons["settings-sidebar-position"]
        let sidebarInitiallyDocked = position.exists
        if sidebarInitiallyDocked {
            tap(position)
            tap(app.collectionViews.cells.buttons["Right"])
        }
        tap(app.buttons["Done"])
        XCTAssertTrue(page.waitForExistence(timeout: 8))
        XCTAssertEqual(address.value as? String, "http://127.0.0.1:8769/first.html?aven=settings")
        let sidebar = app.buttons["Sidebar"]
        if sidebarInitiallyDocked {
            XCTAssertGreaterThan(sidebar.frame.minX, app.frame.midX)
        } else {
            tap(sidebar)
            let contents = app.buttons["space-pins-disclosure"]
            XCTAssertTrue(contents.waitForExistence(timeout: 8))
            XCTAssertLessThan(contents.frame.minX, 50)
            XCTAssertLessThan(contents.frame.maxX, app.frame.maxX - 35)
            tap(app.buttons["Close Sidebar"])
        }

        app.terminate()
        app.launch()
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertFalse(page.exists, "Restore is disabled, so the app stays on the empty page at startup.")
        if app.buttons["Close Sidebar"].exists == false && app.buttons["First page"].exists == false {
            tap(sidebar)
        }
        tap(app.buttons["First page"])
        XCTAssertTrue(page.waitForExistence(timeout: 8), "The saved tab remains in its Space.")
        XCTAssertEqual(address.value as? String, "http://127.0.0.1:8769/first.html?aven=settings")
        openSettings(app, section: "settings-general")
        XCTAssertEqual(fullURL.value as? String, "1")
        XCTAssertEqual(restore.value as? String, "0")
    }

    @MainActor
    func testProfilePreferencesAndProviderStayScopedAndProfileRemovalIsGuarded() throws {
        var workspace = Workspace()
        workspace.profiles.append(AvenProfile(name: "Extra"))
        let app = try launch(workspace)
        openSettings(app, section: "settings-profiles")
        let manage = app.buttons["settings-manage-profiles"]
        tap(manage)
        tap(app.buttons["Remove Profile…"])
        tap(destructive("Remove Profile", in: app))
        XCTAssertTrue(app.alerts["Aven Settings"].waitForExistence(timeout: 8))
        tap(app.alerts["Aven Settings"].buttons["OK"])

        tap(manage)
        tap(app.buttons["New Profile"])
        let name = app.textFields["settings-profile-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Save"].isEnabled)
        name.typeText("Research")
        tap(app.buttons["Save"])
        let profile = app.buttons["settings-browsing-profile"]
        XCTAssertTrue(profile.waitForExistence(timeout: 8))
        XCTAssertTrue(profile.label.contains("Research"), profile.label)
        tap(manage)
        tap(app.buttons["Edit Profile"])
        replace(name, with: "Studio")
        tap(app.buttons["Save"])
        XCTAssertTrue(app.navigationBars["Edit Profile"].waitForNonExistence(timeout: 8))
        XCTAssertTrue(profile.label.contains("Studio"), profile.label)

        let suggestions = app.switches["settings-search-suggestions"]
        XCTAssertTrue(suggestions.waitForExistence(timeout: 8))
        XCTAssertTrue(suggestions.isHittable)
        XCTAssertEqual(suggestions.value as? String, "1")
        if #available(iOS 18.0, *) {
            toggle(suggestions)
        } else {
            // iOS 17 exposes the entire labeled row as the switch element.
            suggestions.coordinate(withNormalizedOffset: CGVector(dx: 0.875, dy: 0.5)).tap()
        }
        XCTAssertEqual(suggestions.value as? String, "0")
        tap(app.buttons["Add Provider"])
        let providerName = app.textFields["settings-provider-name"]
        XCTAssertTrue(providerName.waitForExistence(timeout: 8))
        providerName.typeText("Citrine")
        let providerAddress = app.textFields["settings-provider-address"]
        tap(providerAddress)
        providerAddress.typeText("http://127.0.0.1:8769/first.html?search={query}")
        tap(app.buttons["Save"])
        let provider = app.buttons["settings-search-provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 8))

        tap(profile)
        tap(app.collectionViews.cells.buttons["Personal"])
        XCTAssertEqual(suggestions.value as? String, "1")
        XCTAssertFalse(provider.exists)
        tap(profile)
        tap(app.collectionViews.cells.buttons["Studio"])
        XCTAssertEqual(suggestions.value as? String, "0")
        XCTAssertTrue(provider.exists)
        tap(app.buttons["Done"])

        app.terminate()
        app.launch()
        openSettings(app, section: "settings-profiles")
        tap(profile)
        tap(app.collectionViews.cells.buttons["Studio"])
        XCTAssertTrue(provider.waitForExistence(timeout: 8))
        XCTAssertEqual(suggestions.value as? String, "0")
        tap(manage)
        tap(app.buttons["Remove Profile…"])
        tap(destructive("Remove Profile", in: app))
        tap(profile)
        XCTAssertFalse(app.collectionViews.cells.buttons["Studio"].exists)
    }

    @MainActor
    func testKeyboardShortcutEditingConflictsDisableRestoreAndRelaunch() throws {
        var workspace = Workspace()
        let modifiers = UIKeyModifierFlags([.shift, .command])
        workspace.shortcutOverrides = [
            "newTab": ShortcutOverride(binding: ShortcutBinding("g", modifiers: UInt(modifiers.rawValue))),
            "findPrevious": ShortcutOverride(binding: nil),
        ]
        workspace.mobileShortcutOverrides = [
            "reopenTab": ShortcutOverride(binding: ShortcutBinding("e", modifiers: UInt(modifiers.rawValue)))
        ]
        let app = try launch(workspace)
        let newTab = app.buttons["shortcut-newTab"]
        let save = app.buttons["Save"]
        let error = app.staticTexts["shortcut-error"]
        openSettings(app, section: "settings-shortcuts")
        XCTAssertTrue(newTab.waitForExistence(timeout: 8))
        XCTAssertTrue(newTab.label.contains("Command + T"), newTab.debugDescription)
        tap(newTab)
        XCTAssertFalse(save.isEnabled)
        tap(app.buttons["shortcut-key"])
        XCTAssertFalse(app.buttons["G"].exists)
        tap(app.buttons["E"])
        tap(save)
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("Reopen Last Closed Tab"))

        tap(app.buttons["shortcut-modifiers"])
        tap(app.buttons["Option + Shift + Command"])
        tap(app.buttons["shortcut-key"])
        tap(app.buttons["F"])
        tap(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newTab.label.contains("Option + Shift + Command + F"), newTab.debugDescription)

        app.terminate()
        app.launch()
        openSettings(app, section: "settings-shortcuts")
        XCTAssertTrue(newTab.label.contains("Option + Shift + Command + F"), newTab.debugDescription)
        tap(newTab)
        tap(app.buttons["Disable Shortcut"])
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newTab.label.contains("Disabled"), newTab.debugDescription)

        app.terminate()
        app.launch()
        openSettings(app, section: "settings-shortcuts")
        XCTAssertTrue(newTab.label.contains("Disabled"), newTab.debugDescription)
        tap(newTab)
        tap(app.buttons["Restore Default"])
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))
        XCTAssertTrue(newTab.label.contains("Command + T"), newTab.debugDescription)
    }

    @MainActor
    func testShortcutSaveFailureKeepsActiveAndStoredValues() throws {
        let app = try launch(failSettingsSave: true)
        let newTab = app.buttons["shortcut-newTab"]
        openSettings(app, section: "settings-shortcuts")
        tap(newTab)
        tap(app.buttons["Disable Shortcut"])
        let error = app.staticTexts["shortcut-error"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.label.contains("previous settings"))
        tap(app.buttons["Cancel"])
        XCTAssertTrue(newTab.label.contains("Command + T"), newTab.debugDescription)
        app.terminate()
        app.launch()
        openSettings(app, section: "settings-shortcuts")
        XCTAssertTrue(newTab.label.contains("Command + T"), newTab.debugDescription)
    }

    @MainActor
    private func launch(_ seed: Workspace = Workspace(), failSettingsSave: Bool = false) throws -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(seed).base64EncodedString()
        if failSettingsSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "1" }
        app.launch()
        return app
    }

    @MainActor
    private func openAddress(_ value: String, in app: XCUIApplication) {
        tap(app.buttons["browser-address"])
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.typeText(value)
        tap(app.buttons["Submit Address"])
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication, section: String) {
        tap(app.buttons["Page Actions"])
        tap(app.buttons["browser-settings"])
        tap(app.buttons[section])
    }

    @MainActor
    private func destructive(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
    }

    @MainActor
    private func toggle(_ item: XCUIElement) {
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    @MainActor
    private func replace(_ field: XCUIElement, with value: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        guard let text = field.value as? String else { XCTFail("Missing name"); return }
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: text.count))
        field.typeText(value)
        XCTAssertEqual(field.value as? String, value)
    }

    @MainActor
    private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), element.debugDescription, file: file, line: line)
        element.tap()
    }
}
