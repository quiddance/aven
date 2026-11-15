import AvenCore
import XCTest

final class MobileExtensionUITests: XCTestCase {
    @MainActor
    func testOlderSystemKeepsBrowserSettingsAvailable() throws {
        if #available(iOS 18.4, *) { throw XCTSkip("This check needs iOS or iPadOS below 18.4.") }
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(Workspace())
            .base64EncodedString()
        app.launch()
        tap(app.buttons["Page Actions"], in: app)
        tap(app.buttons["browser-settings"], in: app)
        XCTAssertTrue(app.buttons["settings-general"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["settings-extensions"].exists)
        tap(app.buttons["Done"], in: app)
        XCTAssertTrue(app.buttons["browser-address"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testLocalStylesheetInstallAccessAndRemoval() throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("WKWebExtension requires iOS or iPadOS 18.4.") }
        continueAfterFailure = false
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:8791/extension-site.html"))
        var seed = Workspace()
        let index = try XCTUnwrap(seed.spaces.firstIndex { $0.id == seed.selectedSpaceID })
        let tab = AvenTab(url: url, title: "Extension Fixture Page")
        seed.spaces[index].tabs = [tab]
        seed.spaces[index].selectedTabID = tab.id
        let otherProfile = AvenProfile(name: "Extension Studio")
        seed.profiles.append(otherProfile)
        var otherSpace = AvenSpace(name: "Extension Studio", profileID: otherProfile.id)
        let otherTab = AvenTab(url: url, title: "Extension Fixture Page")
        otherSpace.tabs = [otherTab]
        otherSpace.selectedTabID = otherTab.id
        seed.spaces.append(otherSpace)

        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(seed).base64EncodedString()
        app.launch()
        checkAppearance(false, in: app)

        openExtensions(in: app)
        chooseFolder("Unsupported Script Styles", in: app)
        XCTAssertTrue(app.alerts["Couldn’t Change Website Styles"].waitForExistence(timeout: 8))
        tap(app.alerts.buttons["OK"], in: app)
        chooseFolder("Aven Fixture Styles", in: app)
        tap(app.alerts["Install Styles?"].buttons["Cancel"], in: app)
        XCTAssertFalse(app.buttons["Aven Fixture Styles"].exists)
        chooseFolder("Aven Fixture Styles", in: app)
        tap(app.alerts["Install Styles?"].buttons["Install"], in: app)
        openDetails(in: app)
        XCTAssertEqual(app.switches["Enable Styles"].value as? String, "0")
        switchValue("Enable Styles", in: app)
        closeSettings(in: app)
        checkAppearance(false, in: app)

        let note = app.webViews.textFields["Live extension note"].firstMatch
        tap(note, in: app)
        note.typeText("Kept form")
        if app.buttons["Hide keyboard"].isHittable { app.buttons["Hide keyboard"].tap() }
        openExtensions(in: app)
        openDetails(in: app)
        switchValue("http://127.0.0.1", in: app)
        tap(app.alerts["Allow Website Access?"].buttons["Cancel"], in: app)
        XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "0")
        switchValue("http://127.0.0.1", in: app)
        tap(app.alerts["Allow Website Access?"].buttons["Allow Access"], in: app)
        XCTAssertEqual(app.switches["http://localhost"].value as? String, "0")
        closeSettings(in: app)
        checkAppearance(true, in: app)
        XCTAssertEqual(note.value as? String, "Kept form")

        openExtensions(in: app)
        openDetails(in: app)
        switchValue("http://127.0.0.1", in: app)
        closeSettings(in: app)
        checkAppearance(false, in: app)
        XCTAssertEqual(note.value as? String, "Kept form")
        openExtensions(in: app)
        openDetails(in: app)
        switchValue("http://127.0.0.1", in: app)
        tap(app.alerts["Allow Website Access?"].buttons["Allow Access"], in: app)
        closeSettings(in: app)
        checkAppearance(true, in: app)

        selectSpace("Extension Studio", in: app)
        checkAppearance(false, in: app)
        selectSpace("Personal", in: app)
        checkAppearance(true, in: app)

        tap(app.buttons["Page Actions"], in: app)
        tap(app.buttons["Private Browsing"], in: app)
        tap(app.buttons["browser-address"], in: app)
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        address.typeText(url.absoluteString)
        tap(app.buttons["Submit Address"], in: app)
        checkAppearance(false, in: app)
        tap(app.buttons["Page Actions"], in: app)
        XCTAssertFalse(app.buttons["browser-settings"].exists)
        tap(app.buttons["Exit Private Browsing"], in: app)
        checkAppearance(true, in: app)

        tap(app.webViews.links["Fresh document fixture"].firstMatch, in: app)
        XCTAssertTrue(app.webViews.staticTexts["Distinct same-site document"].waitForExistence(timeout: 8))
        checkAppearance(true, in: app)

        let other = app.webViews.links["Other site fixture"].firstMatch
        tap(other, in: app)
        checkAppearance(false, in: app)
        openExtensions(in: app)
        openDetails(in: app)
        switchValue("http://127.0.0.1", in: app)
        closeSettings(in: app)
        tap(app.buttons["Back"], in: app)
        XCTAssertTrue(app.webViews.staticTexts["Distinct same-site document"].waitForExistence(timeout: 8))
        checkAppearance(false, in: app)
        openExtensions(in: app)
        openDetails(in: app)
        switchValue("http://127.0.0.1", in: app)
        tap(app.alerts["Allow Website Access?"].buttons["Allow Access"], in: app)
        closeSettings(in: app)
        checkAppearance(true, in: app)

        app.terminate()
        app.launch()
        checkAppearance(true, in: app)
        openExtensions(in: app)
        openDetails(in: app)
        XCTAssertEqual(app.switches["Enable Styles"].value as? String, "1")
        XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "1")
        switchValue("Enable Styles", in: app)
        closeSettings(in: app)
        checkAppearance(false, in: app)
        openExtensions(in: app)
        openDetails(in: app)
        switchValue("Enable Styles", in: app)
        closeSettings(in: app)
        checkAppearance(true, in: app)

        openExtensions(in: app)
        openDetails(in: app)
        tap(app.buttons["Remove Styles"].firstMatch, in: app)
        tap(app.alerts["Remove Styles?"].buttons["Remove Styles"], in: app)
        XCTAssertTrue(app.buttons["Aven Fixture Styles"].waitForNonExistence(timeout: 8))
        closeSettings(in: app)
        checkAppearance(false, in: app)
        app.terminate()
        app.launch()
        checkAppearance(false, in: app)
        openExtensions(in: app)
        XCTAssertFalse(app.buttons["Aven Fixture Styles"].exists)
        chooseFolder("Aven Fixture Styles", in: app)
        tap(app.alerts["Install Styles?"].buttons["Install"], in: app)
        openDetails(in: app)
        XCTAssertEqual(app.switches["Enable Styles"].value as? String, "0")
        XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "0")
        closeSettings(in: app)
        checkAppearance(false, in: app)
    }

    @MainActor
    func testDeletingAnUnusedProfileAlsoRemovesItsInstalledExtension() throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("WKWebExtension requires iOS or iPadOS 18.4.") }
        continueAfterFailure = false
        var seed = Workspace()
        let name = "Disposable Styles Profile"
        seed.profiles.append(AvenProfile(name: name))
        let app = XCUIApplication()
        let testID = UUID().uuidString
        print("Extension profile removal workspace: \(testID)")
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = testID
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(seed).base64EncodedString()
        app.launch()
        openExtensions(in: app)
        tap(app.buttons["extension-profile"], in: app)
        tap(app.collectionViews.cells.buttons[name].firstMatch, in: app)
        chooseFolder("Aven Fixture Styles", in: app)
        tap(app.alerts["Install Styles?"].buttons["Install"], in: app)
        openDetails(in: app)
        switchValue("Enable Styles", in: app)
        switchValue("http://127.0.0.1", in: app)
        tap(app.alerts["Allow Website Access?"].buttons["Allow Access"], in: app)
        XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "1")
        closeSettings(in: app)

        tap(app.buttons["Page Actions"], in: app)
        tap(app.buttons["browser-settings"], in: app)
        tap(app.buttons["settings-profiles"], in: app)
        tap(app.buttons["settings-browsing-profile"], in: app)
        tap(app.collectionViews.cells.buttons[name].firstMatch, in: app)
        tap(app.buttons["settings-manage-profiles"], in: app)
        tap(app.buttons["Remove Profile…"], in: app)
        tap(app.alerts.buttons["Remove Profile"].firstMatch, in: app)
        tap(app.buttons["settings-browsing-profile"], in: app)
        XCTAssertFalse(app.collectionViews.cells.buttons[name].exists)
    }

    @MainActor
    func testRejectsMalformedAndExpandedStylesBeforeConsent() throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("Website Styles requires iOS or iPadOS 18.4.") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        openExtensions(in: app)
        for name in [
            "Overlapping Host Marker", "Multiline Style Name", "Directional Style Name",
            "Duplicate Host Marker", "Duplicate Sheet Marker",
            "Expanded Sheet Count", "Expanded Folder Count", "Expanded Byte Count",
        ] {
            chooseFolder(name, in: app)
            XCTAssertTrue(app.alerts["Couldn’t Change Website Styles"].waitForExistence(timeout: 8), name)
            XCTAssertFalse(app.alerts["Install Styles?"].exists, name)
            tap(app.alerts.buttons["OK"], in: app)
        }
    }

    @MainActor
    func testRejectsGrantThatExceedsOneSitesCombinedStyles() throws {
        guard #available(iOS 18.4, *) else { throw XCTSkip("Website Styles requires iOS or iPadOS 18.4.") }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launch()
        for name in ["Large Style One", "Large Style Two"] {
            openExtensions(in: app)
            chooseFolder(name, in: app)
            tap(app.alerts["Install Styles?"].buttons["Install"], in: app)
            openDetails(in: app, named: name)
            switchValue("Enable Styles", in: app)
            switchValue("http://127.0.0.1", in: app)
            tap(app.alerts["Allow Website Access?"].buttons["Allow Access"], in: app)
            if name == "Large Style Two" {
                tap(app.alerts["Couldn’t Change Website Styles"].buttons["OK"], in: app)
                XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "0")
            } else {
                XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "1")
            }
            closeSettings(in: app)
        }
        openExtensions(in: app)
        openDetails(in: app, named: "Large Style One")
        XCTAssertEqual(app.switches["http://127.0.0.1"].value as? String, "1")
    }

    @MainActor
    private func selectSpace(_ name: String, in app: XCUIApplication) {
        let space = app.buttons["Space \(name)"]
        if !space.isHittable { tap(app.buttons["Sidebar"], in: app) }
        tap(space, in: app)
        if app.buttons["Close Sidebar"].isHittable { tap(app.buttons["Close Sidebar"], in: app) }
    }

    @MainActor
    private func openExtensions(in app: XCUIApplication) {
        tap(app.buttons["Page Actions"], in: app)
        tap(app.buttons["browser-settings"], in: app)
        let item = app.buttons["settings-extensions"]
        if !item.isHittable { app.swipeUp() }
        tap(item, in: app)
    }

    @MainActor
    private func openDetails(in app: XCUIApplication, named name: String = "Aven Fixture Styles") {
        let entry = app.buttons.containing(.staticText, identifier: name).firstMatch
        tap(entry, in: app)
    }

    @MainActor
    private func closeSettings(in app: XCUIApplication) {
        tap(app.buttons["Done"].firstMatch, in: app)
    }

    @MainActor
    private func chooseFolder(_ name: String, in app: XCUIApplication) {
        tap(app.buttons["Import Styles Folder…"], in: app)
        let item = document(name, in: app)
        if !item.waitForExistence(timeout: 2) {
            let location = app.staticTexts[UIDevice.current.userInterfaceIdiom == .pad ? "On My iPad" : "On My iPhone"]
            if !location.isHittable {
                let browse = app.buttons["Browse"].firstMatch
                if browse.waitForExistence(timeout: 3) { browse.tap() }
            }
            if location.isHittable { location.tap() }
            if !item.exists {
                let isolated = document("Aven Styles Test", in: app)
                tap(isolated.exists ? isolated : document("Aven", in: app), in: app)
            }
        }
        tap(item, in: app)
        tap(app.buttons["Open"].firstMatch, in: app)
    }

    @MainActor
    private func document(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
    }

    @MainActor
    private func checkAppearance(_ enabled: Bool, in app: XCUIApplication) {
        let title = app.webViews.staticTexts[enabled ? "Extension applied" : "Original page appearance"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(
            app.webViews.staticTexts[enabled ? "Original page appearance" : "Extension applied"].firstMatch.exists)
    }

    @MainActor
    private func switchValue(_ name: String, in app: XCUIApplication) {
        let item = app.switches[name]
        XCTAssertTrue(item.waitForExistence(timeout: 8), app.debugDescription)
        item.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    @MainActor
    private func tap(
        _ element: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), app.debugDescription, file: file, line: line)
        element.tap()
    }
}
