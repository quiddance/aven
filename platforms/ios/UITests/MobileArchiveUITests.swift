import AvenCore
import XCTest

final class MobileArchiveUITests: XCTestCase {
    private let fixture = "http://127.0.0.1:8769"

    @MainActor
    func testSearchRestorePlacementAndProfileAfterRelaunch() throws {
        var workspace = Workspace()
        let studio = AvenProfile(name: "Studio")
        let research = AvenProfile(name: "Research")
        workspace.profiles += [studio, research]
        var studioSpace = AvenSpace(name: "Studio", profileID: studio.id)
        let seed = AvenTab(url: try address("/first.html?write"))
        studioSpace.tabs = [seed]
        studioSpace.selectedTabID = seed.id
        workspace.spaces.append(studioSpace)
        workspace.selectedSpaceID = studioSpace.id
        let original = try archived("Draft in Studio", path: "/first.html?read", space: studioSpace.id, profile: studio)
        let compatible = try archived("Other Studio report", path: "/second.html", space: UUID(), profile: studio)
        let missing = try archived(
            "Research notes", path: "/first.html?archive-search-key", space: UUID(), profile: research)
        workspace.archivedTabs = [original, compatible, missing]
        let app = try launch(workspace)

        let readCookies = app.webViews.links["Read fixture cookies"]
        XCTAssertTrue(readCookies.waitForExistence(timeout: 40))
        readCookies.tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 8))

        openArchive(app)
        let first = row(original, in: app)
        let second = row(compatible, in: app)
        let third = row(missing, in: app)
        XCTAssertTrue(third.waitForExistence(timeout: 8))
        XCTAssertLessThan(third.frame.midY, second.frame.midY)
        XCTAssertLessThan(second.frame.midY, first.frame.midY)
        XCTAssertTrue((first.value as? String)?.contains("127.0.0.1") == true)
        let search = app.searchFields.firstMatch
        search.tap()
        let noMatch = "no-archive-match"
        search.typeText(noMatch)
        XCTAssertTrue(app.staticTexts["No Results for “\(noMatch)”"].waitForExistence(timeout: 5))
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: noMatch.count))
        search.typeText("draft in studio")
        XCTAssertFalse(second.exists)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(app.webViews.staticTexts["Regular cookie"].waitForExistence(timeout: 8))
        assertSpace("Studio", in: app)

        openArchive(app)
        let addressSearch = app.searchFields.firstMatch
        addressSearch.tap()
        addressSearch.typeText("archive-search-key")
        XCTAssertTrue(third.exists)
        XCTAssertFalse(first.exists)
        XCTAssertFalse(second.exists)
        third.tap()
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 8))
        assertSpace("Restored Tabs", in: app)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.webViews.staticTexts["Fresh storage"].waitForExistence(timeout: 40))
        assertSpace("Restored Tabs", in: app)
        openArchive(app)
        XCTAssertFalse(third.exists)
        XCTAssertFalse(first.exists)
        second.tap()
        XCTAssertTrue(app.webViews.textFields["Second pane note"].waitForExistence(timeout: 8))
        assertSpace("Studio", in: app)
    }

    @MainActor
    func testCancelAndClearArchiveKeepOpenPageAndPinAcrossRelaunch() throws {
        var workspace = Workspace()
        let profile = try XCTUnwrap(workspace.profiles.first)
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        let tab = AvenTab(url: try address("/second.html"), title: "Live note")
        let pin = AvenTab(url: try address("/first.html"), title: "Keep this pin", pinned: true)
        workspace.spaces[0].tabs = [pin, tab]
        workspace.spaces[0].selectedTabID = tab.id
        let first = try archived(
            "Remove archived one", path: "/first.html", space: workspace.selectedSpaceID, profile: profile)
        let second = try archived("Remove archived two", path: "/first.html", space: UUID(), profile: other)
        workspace.archivedTabs = [first, second]
        let app = try launch(workspace)
        let note = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(note.waitForExistence(timeout: 40))
        note.tap()
        note.typeText("Keep this unsaved note")
        openArchive(app)
        let clear = app.buttons["Clear Archive…"]
        clear.tap()
        let confirm = app.alerts["Clear Archived Tabs?"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.buttons["Cancel"].tap()
        XCTAssertTrue(row(first, in: app).isHittable)
        XCTAssertTrue(row(second, in: app).isHittable)
        clear.tap()
        confirm.buttons["Clear Archive"].tap()
        XCTAssertTrue(app.staticTexts["No Archived Tabs"].waitForExistence(timeout: 5))
        XCTAssertFalse(clear.isEnabled)
        app.buttons["Done"].tap()
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        XCTAssertEqual(note.value as? String, "Keep this unsaved note")
        showSidebar(app)
        XCTAssertTrue(app.buttons["Keep this pin"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(note.waitForExistence(timeout: 40))
        openArchive(app)
        XCTAssertTrue(app.staticTexts["No Archived Tabs"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testFailedRestoreAndClearKeepArchiveAndOtherTabs() throws {
        var workspace = Workspace()
        let personal = try XCTUnwrap(workspace.profiles.first)
        let orphan = AvenProfile(name: "Orphan")
        workspace.profiles.append(orphan)
        let first = try archived("Keep archive", path: "/first.html", space: UUID(), profile: orphan)
        let second = try archived(
            "Keep other archive", path: "/second.html", space: workspace.selectedSpaceID, profile: personal)
        workspace.archivedTabs = [first, second]
        let app = try launch(workspace, failSave: true)
        openArchive(app)
        let row = row(first, in: app)
        row.tap()
        let error = app.alerts["Archived Tabs"]
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.staticTexts["Aven couldn’t save the restored tab. The archive was kept."].exists)
        error.buttons["OK"].tap()
        XCTAssertTrue(row.isHittable)
        app.buttons["Clear Archive…"].tap()
        app.alerts["Clear Archived Tabs?"].buttons["Clear Archive"].tap()
        XCTAssertTrue(error.waitForExistence(timeout: 5))
        XCTAssertTrue(error.staticTexts["Aven couldn’t clear the archive. The archived tabs were kept."].exists)
        error.buttons["OK"].tap()
        XCTAssertTrue(row.isHittable)
        app.buttons["Done"].tap()
        showSidebar(app)
        XCTAssertFalse(app.buttons["Space Restored Tabs"].exists)
        app.terminate()
        app.launch()
        openArchive(app)
        XCTAssertTrue(row.isHittable)
    }

    @MainActor
    func testRestoringATabDoesNotReplayAnEarlierFormSubmission() async throws {
        try await assertFormSubmissionIsNotRestored(.post)
    }

    @MainActor
    func testRestoringATabOpensTheDestinationOfARedirectedFormWithoutReplayingIt() async throws {
        try await assertFormSubmissionIsNotRestored(.redirectedPost)
    }

    @MainActor
    func testRestoringATabDoesNotReplayAnEarlierGETFormSubmission() async throws {
        try await assertFormSubmissionIsNotRestored(.get)
    }

    @MainActor
    func testRoutedGETFormDoesNotReplayAfterRestoringATab() async throws {
        try await assertRoutedNavigationArchive(form: true)
    }

    @MainActor
    func testRoutedGETLinkKeepsBackAndForwardAfterRestoringATab() async throws {
        try await assertRoutedNavigationArchive(form: false)
    }

    @MainActor private func assertRoutedNavigationArchive(form: Bool) async throws {
        continueAfterFailure = false
        let query = "run=\(UUID().uuidString)&entry=\(form ? "form" : "link")"
        let start = try XCTUnwrap(URL(string: "http://127.0.0.1:8894/profile-source?\(query)"))
        let counts = try XCTUnwrap(URL(string: "http://localhost:8894/submissions?\(query)"))
        var workspace = Workspace()
        let destinationProfile = AvenProfile(name: "Fixture Destination")
        workspace.profiles.append(destinationProfile)
        workspace.websiteProfiles = ["localhost": destinationProfile.id]
        let tab = AvenTab(url: start, title: "Profile routing source")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = try launch(workspace)
        let entry = form ? app.webViews.buttons["Submit to another profile"] : app.webViews.links["Follow routed link"]
        XCTAssertTrue(entry.waitForExistence(timeout: 40))
        entry.tap()
        let routeEntry = app.webViews.staticTexts["Routed profile entry"]
        XCTAssertTrue(routeEntry.waitForExistence(timeout: 8))
        let back = app.buttons["Back"]
        XCTAssertFalse(back.isEnabled)
        app.webViews.links["Continue in destination profile"].tap()
        let destination = app.webViews.staticTexts["Routed saved destination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        XCTAssertTrue(back.isEnabled)
        let (before, _) = try await URLSession.shared.data(from: counts)
        XCTAssertEqual(String(decoding: before, as: UTF8.self), "1")

        choose("Close Tab", in: app)
        openArchive(app)
        app.buttons["Routed saved destination"].tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        let exposesHistory = back.isEnabled
        if exposesHistory {
            back.tap()
            XCTAssertTrue(routeEntry.waitForExistence(timeout: 8))
        }
        let (after, _) = try await URLSession.shared.data(from: counts)
        if form {
            XCTAssertEqual(String(decoding: after, as: UTF8.self), "1")
            XCTAssertFalse(exposesHistory)
            XCTAssertFalse(app.buttons["Forward"].isEnabled)
        } else {
            XCTAssertTrue(exposesHistory)
            let forward = app.buttons["Forward"]
            XCTAssertTrue(forward.isEnabled)
            forward.tap()
            XCTAssertTrue(destination.waitForExistence(timeout: 8))
        }
    }

    private enum FormSubmission { case get, post, redirectedPost }

    @MainActor private func assertFormSubmissionIsNotRestored(_ submission: FormSubmission) async throws {
        continueAfterFailure = false
        let redirects = submission == .redirectedPost
        let path = submission == .get ? "/get-start" : "/start"
        let query = "run=\(UUID().uuidString)" + (redirects ? "&redirect=1" : "")
        let server = "http://127.0.0.1:8894"
        let start = try XCTUnwrap(URL(string: "\(server)\(path)?\(query)"))
        let countURL = try XCTUnwrap(URL(string: "\(server)/submissions?\(query)"))
        var workspace = Workspace()
        let tab = AvenTab(url: start, title: "Form archive start")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = try launch(workspace)
        let submit = app.webViews.buttons["Submit fixture form"]
        XCTAssertTrue(submit.waitForExistence(timeout: 40))
        submit.tap()
        if !redirects {
            let next = app.webViews.links["Continue to saved destination"]
            XCTAssertTrue(next.waitForExistence(timeout: 8))
            next.tap()
        }
        let destination = app.webViews.staticTexts["Saved destination"]
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        let back = app.buttons["Back"]
        XCTAssertTrue(back.isEnabled)
        let (before, _) = try await URLSession.shared.data(from: countURL)
        XCTAssertEqual(String(decoding: before, as: UTF8.self), "1")

        choose("Close Tab", in: app)
        openArchive(app)
        let archived = app.buttons["Saved destination"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        archived.tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 8))
        let exposesHistory = back.isEnabled
        if exposesHistory {
            back.tap()
            XCTAssertTrue(
                app.webViews.staticTexts[redirects ? "Form archive start" : "Form submitted"].waitForExistence(
                    timeout: 8)
            )
        }
        let (after, _) = try await URLSession.shared.data(from: countURL)
        XCTAssertEqual(String(decoding: after, as: UTF8.self), "1")
        XCTAssertFalse(exposesHistory)
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
    }

    @MainActor
    func testRestoringATabKeepsBackAndForwardOnlyDuringTheSameSession() throws {
        var workspace = Workspace()
        let tab = AvenTab(url: try address("/first.html"), title: "First page")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = try launch(workspace)
        let secondLink = app.webViews.links["Second fixture page"]
        let secondPage = app.webViews.textFields["Second pane note"]
        let back = app.buttons["Back"]
        let forward = app.buttons["Forward"]

        XCTAssertTrue(secondLink.waitForExistence(timeout: 40))
        secondLink.tap()
        XCTAssertTrue(secondPage.waitForExistence(timeout: 8))
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 8))
        XCTAssertTrue(forward.isEnabled)

        choose("Close Tab", in: app)
        openArchive(app)
        let archived = app.buttons["First page"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        archived.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 8))
        XCTAssertTrue(forward.isEnabled)
        forward.tap()
        XCTAssertTrue(secondPage.waitForExistence(timeout: 8))
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 8))

        choose("Close Tab", in: app)
        app.terminate()
        app.launch()
        openArchive(app)
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        archived.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 40))
        XCTAssertFalse(forward.isEnabled)
        XCTAssertFalse(back.isEnabled)
    }

    @MainActor
    func testExplicitSameAddressDiscardsRestoreQueuedWhilePrivacyPausesPageCreation() throws {
        var workspace = Workspace()
        let tab = AvenTab(url: try address("/first.html"), title: "First page")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = try launch(workspace, failBlockingUpdate: true)
        let secondLink = app.webViews.links["Second fixture page"]
        XCTAssertTrue(secondLink.waitForExistence(timeout: 40))
        secondLink.tap()
        XCTAssertTrue(app.webViews.textFields["Second pane note"].waitForExistence(timeout: 8))
        app.buttons["Back"].tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Forward"].isEnabled)
        choose("Close Tab", in: app)

        choose("Settings", in: app)
        let privacy = app.buttons["settings-privacy"]
        XCTAssertTrue(privacy.waitForExistence(timeout: 8))
        privacy.tap()
        let ads = app.switches["settings-block-ads"]
        XCTAssertTrue(ads.waitForExistence(timeout: 8))
        ads.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let retry = app.buttons["Retry Content Blocking"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        app.buttons["Done"].tap()

        openArchive(app)
        let archived = app.buttons["First page"]
        XCTAssertTrue(archived.waitForExistence(timeout: 8))
        archived.tap()
        XCTAssertFalse(secondLink.exists)
        app.buttons["browser-address"].tap()
        let address = app.textFields["address-input"]
        XCTAssertTrue(address.waitForExistence(timeout: 8))
        XCTAssertEqual(address.value as? String, tab.url.absoluteString)
        app.buttons["Submit Address"].tap()
        XCTAssertFalse(address.exists)
        XCTAssertFalse(secondLink.exists)
        retry.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 35))
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
        XCTAssertFalse(app.buttons["Back"].isEnabled)
    }

    @MainActor
    func testPrivateArchiveIsSessionLocal() throws {
        var workspace = Workspace()
        let profile = try XCTUnwrap(workspace.profiles.first)
        let regular = try archived(
            "Regular archive marker", path: "/first.html", space: workspace.selectedSpaceID, profile: profile)
        workspace.archivedTabs = [regular]
        let app = try launch(workspace)
        choose("Private Browsing", in: app)
        openArchive(app)
        XCTAssertFalse(row(regular, in: app).exists)
        XCTAssertTrue(app.staticTexts["No Archived Tabs"].exists)
        app.buttons["Done"].tap()
        app.buttons["browser-address"].tap()
        let input = app.textFields["address-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 8))
        input.tap()
        input.typeText(fixture + "/first.html")
        app.buttons["Submit Address"].tap()
        let secondLink = app.webViews.links["Second fixture page"]
        XCTAssertTrue(secondLink.waitForExistence(timeout: 40))
        secondLink.tap()
        let note = app.webViews.textFields["Second pane note"]
        XCTAssertTrue(note.waitForExistence(timeout: 40))
        choose("Close Tab", in: app)
        openArchive(app)
        XCTAssertFalse(row(regular, in: app).exists)
        let privateRow = app.buttons["Second page"]
        XCTAssertTrue(privateRow.waitForExistence(timeout: 8))
        privateRow.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        let back = app.buttons["Back"]
        XCTAssertTrue(back.isEnabled)
        back.tap()
        XCTAssertTrue(secondLink.waitForExistence(timeout: 8))
        let forward = app.buttons["Forward"]
        XCTAssertTrue(forward.isEnabled)
        forward.tap()
        XCTAssertTrue(note.waitForExistence(timeout: 8))

        choose("Close Tab", in: app)
        choose("Exit Private Browsing", in: app)
        openArchive(app)
        XCTAssertFalse(privateRow.exists)
        XCTAssertTrue(row(regular, in: app).exists)
        app.buttons["Done"].tap()
        choose("Private Browsing", in: app)
        openArchive(app)
        XCTAssertTrue(app.staticTexts["No Archived Tabs"].exists)
        XCTAssertFalse(row(regular, in: app).exists)
    }

    private func address(_ path: String) throws -> URL { try XCTUnwrap(URL(string: fixture + path)) }

    private func archived(_ title: String, path: String, space: UUID, profile: AvenProfile) throws -> ArchivedTab {
        struct Record: Encodable {
            let id = UUID()
            let tab: AvenTab
            let spaceID: UUID
            let profileID: UUID
            let closedAt = Date()
        }
        let record = Record(tab: AvenTab(url: try address(path), title: title), spaceID: space, profileID: profile.id)
        return try JSONDecoder().decode(ArchivedTab.self, from: JSONEncoder().encode(record))
    }

    @MainActor private func launch(
        _ workspace: Workspace, failSave: Bool = false, failBlockingUpdate: Bool = false
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] = try JSONEncoder().encode(workspace).base64EncodedString()
        if failSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "1" }
        if failBlockingUpdate { app.launchEnvironment["AVEN_UI_TEST_FAIL_BLOCKING"] = "update" }
        app.launch()
        return app
    }

    @MainActor private func openArchive(_ app: XCUIApplication) {
        showSidebar(app)
        let archive = app.buttons["Archived Tabs"]
        XCTAssertTrue(archive.waitForExistence(timeout: 8))
        archive.tap()
        XCTAssertTrue(app.navigationBars["Archived Tabs"].waitForExistence(timeout: 8))
    }

    @MainActor private func row(_ record: ArchivedTab, in app: XCUIApplication) -> XCUIElement {
        app.buttons["archived-tab-\(record.id.uuidString)"]
    }

    @MainActor private func showSidebar(_ app: XCUIApplication) {
        if !app.buttons["Archived Tabs"].isHittable {
            let sidebar = app.buttons["Sidebar"]
            XCTAssertTrue(sidebar.waitForExistence(timeout: 8))
            sidebar.tap()
        }
    }

    @MainActor private func closeSidebar(_ app: XCUIApplication) {
        if app.buttons["Close Sidebar"].isHittable { app.buttons["Close Sidebar"].tap() }
    }

    @MainActor private func assertSpace(_ title: String, in app: XCUIApplication) {
        showSidebar(app)
        let space = app.buttons["Space \(title)"]
        XCTAssertTrue(space.waitForExistence(timeout: 8))
        XCTAssertTrue(space.isSelected)
        closeSidebar(app)
    }

    @MainActor private func choose(_ command: String, in app: XCUIApplication) {
        let actions = app.buttons["Page Actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        if actions.isHittable {
            actions.tap()
        } else {
            actions.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        }
        let menuItem = app.collectionViews.cells.buttons[command]
        let item =
            menuItem.exists
            ? menuItem
            : app.buttons.matching(identifier: command).allElementsBoundByIndex.first(where: { !$0.frame.isEmpty })
                ?? app.buttons[command]
        XCTAssertTrue(item.waitForExistence(timeout: 8))
        item.tap()
    }
}
