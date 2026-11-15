import AvenCore
import XCTest

final class MobileNavigationTrailTests: XCTestCase {
    @MainActor
    func testBackAndForwardAfterRelaunchKeepLiveHistoryOnRefusalAndNewBranch() async throws {
        continueAfterFailure = false
        let run = try XCTUnwrap(URL(string: "http://127.0.0.1:8895/\(UUID().uuidString)/"))
        let app = try launch(run)
        let back = app.buttons["Back"]
        let forward = app.buttons["Forward"]
        waitForPage("Navigation A", in: app)
        tap(app.webViews.links["Visit B"])
        waitForPage("Navigation B", in: app)
        tap(app.webViews.links["Visit C"])
        waitForPage("Navigation C", in: app)
        tap(back)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        let original = try await requests(run)

        app.terminate()
        app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once"
        app.launch()
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        waitForEnabled(forward)
        let started = try await requests(run)
        XCTAssertEqual(started["GET a 0"], original["GET a 0"])
        XCTAssertEqual(started["GET b 0"], (original["GET b 0"] ?? 0) + 1)
        XCTAssertEqual(started["GET c 0"], original["GET c 0"])

        let note = app.webViews.textFields["Live note"]
        tap(note)
        note.typeText("Preserved after refusal")
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("block-a"))
        tap(back)
        let message = "Couldn’t open that saved history page. The current page was kept."
        XCTAssertTrue(app.alerts.staticTexts[message].waitForExistence(timeout: 15))
        tap(app.alerts.buttons["OK"])
        XCTAssertEqual(note.value as? String, "Preserved after refusal")
        waitForEnabled(back)
        waitForEnabled(forward)
        let refusals = try await requests(run)
        XCTAssertEqual(refusals["GET a 0"], (started["GET a 0"] ?? 0) + 1)
        XCTAssertNil(refusals["GET escape 0"])

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("unblock-a"))
        tap(back)
        XCTAssertTrue(app.alerts.staticTexts[message].waitForExistence(timeout: 15))
        tap(app.alerts.buttons["OK"])
        XCTAssertEqual(note.value as? String, "Preserved after refusal")
        waitForEnabled(back)
        waitForEnabled(forward)
        let denied = try await requests(run)
        XCTAssertEqual(denied["GET a 0"], (refusals["GET a 0"] ?? 0) + 1)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "AVEN_UI_TEST_FAIL_SETTINGS_SAVE")
        app.launch()
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        waitForEnabled(forward)
        let restarted = try await requests(run)
        XCTAssertEqual(restarted["GET a 0"], denied["GET a 0"])
        XCTAssertEqual(restarted["GET b 0"], (denied["GET b 0"] ?? 0) + 1)

        tap(back)
        waitForPage("Navigation A", in: app)
        waitForEnabled(forward)
        XCTAssertFalse(back.isEnabled)
        tap(forward)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        tap(forward)
        waitForPage("Navigation C", in: app)
        waitForEnabled(back)
        XCTAssertFalse(forward.isEnabled)

        tap(back)
        waitForPage("Navigation B", in: app)
        tap(app.webViews.buttons["Submit POST"])
        waitForPage("Post response", in: app)
        tap(back)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        XCTAssertFalse(back.isEnabled)
        let after = try await requests(run)
        XCTAssertEqual(after["POST post 14"], 1)
    }

    @MainActor
    func testFormsAndRedirectAreNeverReplayedAfterRelaunch() async throws {
        continueAfterFailure = false
        let run = try XCTUnwrap(URL(string: "http://127.0.0.1:8895/\(UUID().uuidString)/"))
        let app = try launch(run)
        waitForPage("Navigation A", in: app)
        tap(app.webViews.links["Visit B"])
        waitForPage("Navigation B", in: app)
        tap(app.webViews.buttons["Submit POST"])
        waitForPage("Post response", in: app)
        tap(app.webViews.links["Continue to GET form"])
        waitForPage("GET form source", in: app)
        tap(app.webViews.buttons["Submit GET form"])
        waitForPage("GET form result", in: app)
        tap(app.webViews.links["Visit redirect"])
        waitForPage("Redirected result", in: app)
        tap(app.webViews.links["Finish navigation"])
        waitForPage("Navigation finish", in: app)
        waitForEnabled(app.buttons["Back"])
        let original = try await requests(run)
        XCTAssertEqual(original["POST post 14"], 1)
        XCTAssertEqual(original["GET get-form 0"], 1)
        XCTAssertEqual(original["GET redirect 0"], 1)
        XCTAssertEqual(original["GET redirected 0"], 1)

        app.terminate()
        app.launch()
        waitForPage("Navigation finish", in: app)
        waitForEnabled(app.buttons["Reload"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
        var expected = original
        expected["GET finish 0"] = 2
        let restored = try await requests(run)
        XCTAssertEqual(restored, expected)
    }

    @MainActor
    func testNativeReloadRestartsLoadingAndStopLeavesItStopped() async throws {
        try requireNativeMenu()
        continueAfterFailure = false
        let run = try reloadFixture()
        let app = try launch(run)
        let reload = app.buttons["Reload"]
        waitForPage("Navigation A", in: app)

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("hold-a"))
        tap(reload)
        try await waitForRequests(2, address: "a", fixture: run)

        let explicitReload = browserCommand("Reload", in: app)
        XCTAssertTrue(explicitReload.isEnabled)
        tap(explicitReload)
        try await waitForRequests(3, address: "a", fixture: run)

        let explicitStop = browserCommand("Stop Loading", in: app)
        XCTAssertTrue(explicitStop.isEnabled)
        tap(explicitStop)
        waitForEnabled(reload)
        waitForPage("Navigation A", in: app)
        let stopped = try await requests(run)
        XCTAssertEqual(stopped["GET a 0"], 3)

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("release-a"))
        tap(reload)
        try await waitForRequests(4, address: "a", fixture: run)
        waitForEnabled(reload)
    }

    @MainActor
    func testNativeReloadDuringRestoredBackReloadsTheCurrentPage() async throws {
        try requireNativeMenu()
        continueAfterFailure = false
        let run = try reloadFixture()
        let app = try launch(run)
        waitForPage("Navigation A", in: app)
        tap(app.webViews.links["Visit B"])
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Reload"])
        app.terminate()
        app.launch()
        waitForPage("Navigation B", in: app)
        let back = app.buttons["Back"]
        waitForEnabled(back)
        try await waitForRequests(2, address: "b", fixture: run)

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("hold-a"))
        tap(back)
        try await waitForRequests(2, address: "a", fixture: run)

        let explicitReload = browserCommand("Reload", in: app)
        XCTAssertTrue(explicitReload.isEnabled)
        tap(explicitReload)
        try await waitForRequests(3, address: "b", fixture: run)
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("release-a"))
        let result = try await requests(run)
        XCTAssertEqual(result["GET a 0"], 2)
        XCTAssertEqual(result["GET b 0"], 3)
    }

    @MainActor
    func testClearRefusalKeepsSavedVisitsThenRetryRemovesOnlyDurableHistory() throws {
        continueAfterFailure = false
        let run = try reloadFixture()
        let app = try launch(run, refuseFirstSettingsSave: true)
        waitForPage("Navigation A", in: app)
        tap(app.webViews.links["Visit B"])
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Reload"])

        func showHistory() {
            tap(app.buttons["Page Actions"])
            tap(app.buttons["History"])
            XCTAssertTrue(app.navigationBars["History"].waitForExistence(timeout: 8))
        }
        func clearHistory() {
            tap(app.buttons["Clear Browsing History…"])
            tap(app.alerts["Clear Browsing History?"].buttons["Clear History"])
        }
        func visit(_ title: String) -> XCUIElement {
            app.buttons.matching(identifier: "history-visit")
                .matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        }

        showHistory()
        XCTAssertTrue(visit("Navigation B").waitForExistence(timeout: 8))
        clearHistory()
        XCTAssertTrue(app.staticTexts["Couldn’t clear browsing history."].waitForExistence(timeout: 8))
        tap(app.buttons["Done"])
        showHistory()
        XCTAssertTrue(visit("Navigation B").waitForExistence(timeout: 8))

        clearHistory()
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
        tap(app.buttons["Done"])
        XCTAssertTrue(app.buttons["Back"].isEnabled)
        app.terminate()
        app.launch()
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Reload"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        showHistory()
        XCTAssertTrue(app.staticTexts["No Browsing History"].waitForExistence(timeout: 8))
    }

    @MainActor
    private func requireNativeMenu() throws {
        guard #available(iOS 26, *), UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("Requires the native iPadOS 26 Browser menu.")
        }
    }

    private func reloadFixture() throws -> URL {
        let port = ProcessInfo.processInfo.environment["AVEN_RELOAD_FIXTURE_PORT"] ?? "8895"
        return try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/\(UUID().uuidString)/"))
    }

    @MainActor
    private func browserCommand(_ label: String, in app: XCUIApplication) -> XCUIElement {
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let browser = system.buttons["Browser"].firstMatch
        if !browser.isHittable {
            let window = app.windows.firstMatch
            let top = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: 1 - window.frame.minY))
            top.press(
                forDuration: 0.02, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 110)),
                withVelocity: .fast, thenHoldForDuration: 0.1)
        }
        tap(browser)
        return system.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
    }

    private func waitForRequests(_ count: Int, address: String, fixture: URL) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(8))
        var observed = 0
        repeat {
            observed = try await requests(fixture)["GET \(address) 0"] ?? 0
            if observed >= count { break }
            try await Task.sleep(for: .milliseconds(150))
        } while ContinuousClock.now < deadline
        XCTAssertEqual(observed, count, "GET /\(address)")
    }

    @MainActor
    private func launch(_ run: URL, refuseFirstSettingsSave: Bool = false) throws -> XCUIApplication {
        var workspace = Workspace()
        let redirected = AvenProfile(name: "Other destination")
        workspace.profiles.append(redirected)
        workspace.websiteProfiles = ["localhost": redirected.id]
        let tab = AvenTab(url: run.appendingPathComponent("a"), title: "Navigation A")
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        let app = XCUIApplication()
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE"] = UUID().uuidString
        if refuseFirstSettingsSave { app.launchEnvironment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] = "once" }
        app.launchEnvironment["AVEN_UI_TEST_WORKSPACE_SEED"] =
            try JSONEncoder().encode(workspace).base64EncodedString()
        app.launch()
        return app
    }

    private func requests(_ run: URL) async throws -> [String: Int] {
        let (data, _) = try await URLSession.shared.data(from: run.appendingPathComponent("counts"))
        return try JSONDecoder().decode([String: Int].self, from: data)
    }

    @MainActor
    private func tap(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        element.tap()
    }

    @MainActor
    private func waitForPage(_ title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.webViews.staticTexts[title].waitForExistence(timeout: 35))
    }

    @MainActor
    private func waitForEnabled(_ element: XCUIElement) {
        let enabled = NSPredicate(format: "exists == YES AND enabled == YES")
        let expectation = XCTNSPredicateExpectation(predicate: enabled, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 8), .completed, "\(element)")
    }
}
