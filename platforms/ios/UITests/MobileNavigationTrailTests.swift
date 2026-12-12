import AvenCore
import XCTest

final class MobileNavigationTrailTests: XCTestCase {
    @MainActor
    func testBackAndForwardAfterRelaunchKeepLiveHistoryOnRefusalAndNewBranch() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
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
    func testPageEdgeSwipesCrossSavedHistoryAfterRelaunch() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let started = try await requests(run)
        XCTAssertEqual(started, ["GET a 0": 1, "GET b 0": 2, "GET c 0": 1])

        swipePage(forward: false, in: app, distance: 38)
        swipePage(forward: false, in: app, fromCenter: true)
        swipePage(forward: false, in: app, vertical: true)
        XCTAssertTrue(app.webViews.staticTexts["Navigation B"].exists)
        let ignored = try await requests(run)
        XCTAssertEqual(ignored, started)

        swipePage(forward: false, in: app)
        waitForPage("Navigation A", in: app)
        waitForEnabled(app.buttons["Forward"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        swipePage(forward: true, in: app)
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Forward"])
        swipePage(forward: true, in: app)
        waitForPage("Navigation C", in: app)
        waitForEnabled(app.buttons["Back"])
        XCTAssertFalse(app.buttons["Forward"].isEnabled)

        let final = try await requests(run)
        XCTAssertEqual(final, ["GET a 0": 2, "GET b 0": 3, "GET c 0": 2])
    }

    @MainActor
    func testHorizontallyScrollablePageKeepsItsEdgePan() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("widen-b"))
        let app = try startFromMiddleAfterRestart(run)
        let started = try await requests(run)
        XCTAssertTrue(app.webViews.staticTexts["Page has not panned"].exists)
        swipePage(forward: true, in: app)
        XCTAssertTrue(app.webViews.staticTexts["Page panned horizontally"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.webViews.staticTexts["Navigation B"].exists)
        waitForEnabled(app.buttons["Forward"])
        let panned = try await requests(run)
        XCTAssertEqual(panned, started)
    }

    @MainActor
    func testSavedHistorySwipeRefusalAndStopRetainTheLiveForm() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let note = app.webViews.textFields["Live note"]
        let marker = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Note document ")
        ).firstMatch
        XCTAssertTrue(marker.exists)
        let originalSource = marker.label
        tap(note)
        note.typeText("Keep saved swipe source")
        tap(app.webViews.buttons["Dismiss typing"])
        let geometry = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Viewport width ")
        ).firstMatch
        XCTAssertTrue(geometry.waitForExistence(timeout: 8))
        XCTAssertTrue(geometry.label.hasSuffix("scale 1.00"), geometry.label)
        print("SWIPE_SOURCE \(geometry.label)")
        let started = try await requests(run)

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("block-a"))
        swipePage(forward: false, in: app)
        XCTAssertTrue(
            app.alerts.staticTexts["Couldn’t open that saved history page. The current page was kept."]
                .waitForExistence(timeout: 15))
        tap(app.alerts.buttons["OK"])
        XCTAssertEqual(note.value as? String, "Keep saved swipe source")
        XCTAssertEqual(marker.label, originalSource)
        waitForEnabled(app.buttons["Back"])
        waitForEnabled(app.buttons["Forward"])
        var expected = started
        expected["GET a 0"] = (started["GET a 0"] ?? 0) + 1
        let blocked = try await requests(run)
        XCTAssertEqual(blocked, expected)

        _ = try await URLSession.shared.data(from: run.appendingPathComponent("unblock-a"))
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("hold-a"))
        swipePage(forward: false, in: app)
        try await waitForRequests((expected["GET a 0"] ?? 0) + 1, address: "a", fixture: run)
        let stopControls = app.buttons.matching(NSPredicate(format: "label == %@", "Stop Loading"))
        let stop = try XCTUnwrap(stopControls.allElementsBoundByIndex.first { $0.isHittable && $0.frame.width >= 40 })
        stop.tap()
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("release-a"))
        waitForPage("Navigation B", in: app)
        XCTAssertEqual(note.value as? String, "Keep saved swipe source")
        XCTAssertEqual(marker.label, originalSource)
        waitForEnabled(app.buttons["Back"])
        waitForEnabled(app.buttons["Forward"])
        expected["GET a 0", default: 0] += 1
        let stopped = try await requests(run)
        XCTAssertEqual(stopped, expected)
        tap(note)
        note.typeText("!")
        let edited = try XCTUnwrap(note.value as? String)
        XCTAssertEqual(edited.filter { $0 == "!" }.count, 1)
        XCTAssertEqual(edited.replacingOccurrences(of: "!", with: ""), "Keep saved swipe source")
        XCTAssertEqual(marker.label, originalSource)
    }

    @MainActor
    func testSavedEdgeSwipeDoesNotDisplaceNativeForward() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        tap(app.webViews.links["Open a new branch"])
        waitForPage("Navigation D", in: app)
        let note = app.webViews.textFields["Branch note"]
        let token = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Branch document ")
        ).firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 8))
        let document = token.label
        tap(note)
        note.typeText("Keep live swipe forward")
        tap(app.buttons["Back"])
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Forward"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        let original = try await requests(run)

        swipePage(forward: false, in: app)
        XCTAssertTrue(app.webViews.staticTexts["Navigation B"].exists)
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        if UIDevice.current.userInterfaceIdiom == .phone {
            swipePage(forward: true, in: app, distance: app.webViews.firstMatch.frame.width * 0.74, inset: 4)
        } else {
            tap(app.buttons["Forward"])
        }
        waitForPage("Navigation D", in: app)
        XCTAssertEqual(token.label, document)
        XCTAssertEqual(note.value as? String, "Keep live swipe forward")
        let final = try await requests(run)
        XCTAssertEqual(final, original)
    }

    @MainActor
    func testNativeFindKeepsSavedPageEdgeSwipeIdle() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let started = try await requests(run)
        openNativeFind(in: app)
        swipePage(forward: false, in: app)
        let find = app.searchFields["find.searchField"]
        XCTAssertTrue(find.exists)
        XCTAssertTrue(app.webViews.staticTexts["Navigation B"].exists)
        let after = try await requests(run)
        XCTAssertEqual(after, started)

        app.buttons["find.doneButton"].tap()
        XCTAssertTrue(find.waitForNonExistence(timeout: 5))
        swipePage(forward: false, in: app)
        XCTAssertTrue(app.webViews.staticTexts["Navigation A"].waitForExistence(timeout: 8))
        let resumed = try await requests(run)
        XCTAssertEqual(resumed, ["GET a 0": 2, "GET b 0": 2, "GET c 0": 1])
    }

    @MainActor
    func testOpeningNativeFindKeepsTheSourceOfAPendingSavedSwipe() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let source = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Note document ")
        ).firstMatch
        XCTAssertTrue(source.exists)
        let document = source.label
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("hold-a"))
        swipePage(forward: false, in: app)
        try await waitForRequests(2, address: "a", fixture: run)
        openNativeFind(in: app)
        _ = try await URLSession.shared.data(from: run.appendingPathComponent("release-a"))
        waitForEnabled(app.buttons["Forward"])
        XCTAssertTrue(app.searchFields["find.searchField"].exists)
        XCTAssertTrue(app.webViews.staticTexts["Navigation B"].exists)
        XCTAssertEqual(source.label, document)
        let after = try await requests(run)
        XCTAssertEqual(after, ["GET a 0": 2, "GET b 0": 2, "GET c 0": 1])
    }

    @MainActor
    private func openNativeFind(in app: XCUIApplication) {
        let actions = app.buttons["Page Actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 8))
        if actions.isHittable {
            actions.tap()
        } else {
            actions.coordinate(withNormalizedOffset: CGVector(dx: 0.86, dy: 0.5)).tap()
        }
        tap(app.buttons["Find in Page"].firstMatch)
        XCTAssertTrue(app.searchFields["find.searchField"].waitForExistence(timeout: 8))
    }

    @MainActor
    func testFormsAndRedirectAreNeverReplayedAfterRelaunch() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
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
    func testNewGETBranchRetainsOlderSavedPagesAndKeepsNativeForwardDocument() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let back = app.buttons["Back"]
        let forward = app.buttons["Forward"]
        tap(app.webViews.links["Open a new branch"])
        waitForPage("Navigation D", in: app)
        waitForEnabled(back)
        XCTAssertFalse(forward.isEnabled)

        let note = app.webViews.textFields["Branch note"]
        let token = app.webViews.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Branch document ")
        ).firstMatch
        XCTAssertTrue(token.waitForExistence(timeout: 8))
        let originalDocument = token.label
        tap(note)
        note.typeText("Keep native forward")
        XCTAssertEqual(note.value as? String, "Keep native forward")
        tap(back)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        XCTAssertFalse(back.isEnabled, "The saved older address must not displace a live Forward item.")
        tap(forward)
        waitForPage("Navigation D", in: app)
        XCTAssertEqual(token.label, originalDocument)
        XCTAssertEqual(note.value as? String, "Keep native forward")
        waitForEnabled(back)
        waitForEnabled(app.buttons["Reload"])
        let beforeRestart = try await requests(run)
        XCTAssertEqual(beforeRestart["GET branch 0"], 1)
        XCTAssertEqual(beforeRestart["GET c 0"], 1)

        app.terminate()
        app.launch()
        waitForPage("Navigation D", in: app)
        waitForEnabled(back)
        var expected = beforeRestart
        expected["GET branch 0"] = 2
        let started = try await requests(run)
        XCTAssertEqual(started, expected)

        tap(back)
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        waitForEnabled(forward)
        tap(back)
        waitForPage("Navigation A", in: app)
        waitForEnabled(forward)
        XCTAssertFalse(back.isEnabled)
        tap(forward)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        tap(forward)
        waitForPage("Navigation D", in: app)
        waitForEnabled(back)
        XCTAssertFalse(forward.isEnabled)
        expected["GET a 0", default: 0] += 1
        expected["GET b 0", default: 0] += 2
        expected["GET branch 0"] = 3
        let traversed = try await requests(run)
        XCTAssertEqual(traversed, expected)
    }

    @MainActor
    func testReturningToTheOriginalNativeItemSavesTheFirstCursorForRepeatedURLs() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        let back = app.buttons["Back"]
        let forward = app.buttons["Forward"]
        let note = app.webViews.textFields["Live note"]
        tap(note)
        note.typeText("First B item")
        tap(app.webViews.links["Open a new branch"])
        waitForPage("Navigation D", in: app)
        tap(app.webViews.links["Visit B again"])
        waitForPage("Navigation B", in: app)
        XCTAssertNotEqual(note.value as? String, "First B item")
        waitForEnabled(back)
        XCTAssertFalse(forward.isEnabled)

        tap(back)
        waitForPage("Navigation D", in: app)
        tap(back)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        XCTAssertFalse(back.isEnabled)
        XCTAssertEqual(note.value as? String, "First B item")
        let original = try await requests(run)

        app.terminate()
        app.launch()
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        waitForEnabled(forward)
        var expected = original
        expected["GET b 0", default: 0] += 1
        let restarted = try await requests(run)
        XCTAssertEqual(restarted, expected)

        tap(back)
        waitForPage("Navigation A", in: app)
        waitForEnabled(forward)
        tap(forward)
        waitForPage("Navigation B", in: app)
        waitForEnabled(forward)
        tap(forward)
        waitForPage("Navigation D", in: app)
        waitForEnabled(forward)
        tap(forward)
        waitForPage("Navigation B", in: app)
        waitForEnabled(back)
        XCTAssertFalse(forward.isEnabled)
        expected["GET a 0", default: 0] += 1
        expected["GET b 0", default: 0] += 2
        expected["GET branch 0", default: 0] += 1
        let completed = try await requests(run)
        XCTAssertEqual(completed, expected)
        XCTAssertEqual(completed["GET c 0"], 1)
    }

    @MainActor
    func testRedirectedNewBranchDoesNotRestoreEarlierAddresses() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        tap(app.webViews.links["Visit redirect"])
        waitForPage("Redirected result", in: app)
        tap(app.webViews.links["Finish navigation"])
        waitForPage("Navigation finish", in: app)
        waitForEnabled(app.buttons["Back"])
        let before = try await requests(run)
        XCTAssertEqual(before["GET redirect 0"], 1)
        XCTAssertEqual(before["GET redirected 0"], 1)

        app.terminate()
        app.launch()
        waitForPage("Navigation finish", in: app)
        waitForEnabled(app.buttons["Reload"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
        var expected = before
        expected["GET finish 0", default: 0] += 1
        let after = try await requests(run)
        XCTAssertEqual(after, expected)
    }

    @MainActor
    func testNewBranchAcrossProfilesKeepsOnlyTheSelectedDestinationOnRestart() async throws {
        continueAfterFailure = false
        let run = try navigationFixture()
        let app = try startFromMiddleAfterRestart(run)
        tap(app.webViews.links["Visit another profile"])
        waitForPage("Other profile page", in: app)
        waitForEnabled(app.buttons["Reload"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        let before = try await requests(run)
        XCTAssertEqual(before["GET other-profile 0"], 1)

        app.terminate()
        app.launch()
        waitForPage("Other profile page", in: app)
        waitForEnabled(app.buttons["Reload"])
        XCTAssertFalse(app.buttons["Back"].isEnabled)
        XCTAssertFalse(app.buttons["Forward"].isEnabled)
        var expected = before
        expected["GET other-profile 0", default: 0] += 1
        let after = try await requests(run)
        XCTAssertEqual(after, expected)
    }

    @MainActor
    private func startFromMiddleAfterRestart(_ run: URL) throws -> XCUIApplication {
        let app = try launch(run)
        waitForPage("Navigation A", in: app)
        tap(app.webViews.links["Visit B"])
        waitForPage("Navigation B", in: app)
        tap(app.webViews.links["Visit C"])
        waitForPage("Navigation C", in: app)
        tap(app.buttons["Back"])
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Forward"])
        app.terminate()
        app.launch()
        waitForPage("Navigation B", in: app)
        waitForEnabled(app.buttons["Back"])
        waitForEnabled(app.buttons["Forward"])
        return app
    }

    @MainActor
    func testNativeReloadRestartsLoadingAndStopLeavesItStopped() async throws {
        try requireNativeMenu()
        continueAfterFailure = false
        let run = try navigationFixture()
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
        let run = try navigationFixture()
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
        let run = try navigationFixture()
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

    private func navigationFixture() throws -> URL {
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
    private func swipePage(
        forward: Bool, in app: XCUIApplication, distance: CGFloat = 155, fromCenter: Bool = false,
        inset: CGFloat = 16, vertical: Bool = false
    ) {
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.exists)
        let origin = page.coordinate(withNormalizedOffset: CGVector(dx: fromCenter ? 0.5 : forward ? 1 : 0, dy: 0.5))
        let start = origin.withOffset(CGVector(dx: fromCenter ? 0 : forward ? -inset : inset, dy: 0))
        let end = start.withOffset(
            vertical ? CGVector(dx: 5, dy: distance) : CGVector(dx: forward ? -distance : distance, dy: 0))
        start.press(forDuration: 0.02, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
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
