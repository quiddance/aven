import AvenCore
import Foundation
import XCTest

final class BrowserSessionTests: XCTestCase {
    func testRecentTabsKeepsSnapshotAndRejectsDisappearedOrUnlistedChoices() {
        var workspace = Workspace()
        let url = URL(string: "https://example.test")!
        let first = AvenTab(url: url)
        var second = AvenTab(url: url)
        let third = AvenTab(url: url)
        let fourth = AvenTab(url: url)
        second.lastVisitedAt = Date()
        workspace.spaces[0].tabs = [first, second, third]
        var another = AvenSpace(name: "Another", profileID: workspace.profiles[0].id)
        another.tabs = [fourth]
        workspace.spaces.append(another)

        var snapshot = RecentTabs()
        snapshot.advance(in: workspace, selected: first.id, backward: false)
        XCTAssertEqual(snapshot.ids, [first.id, second.id, third.id, fourth.id])
        XCTAssertEqual(snapshot.choice(nil, in: workspace), second.id)
        let newlyOpened = AvenTab(url: url)
        workspace.spaces[0].tabs.append(newlyOpened)
        workspace.spaces[0].tabs.removeFirst()
        snapshot.discardMissing(in: workspace)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), second.id)
        XCTAssertNil(snapshot.choice(first.id, in: workspace))
        XCTAssertNil(snapshot.choice(newlyOpened.id, in: workspace))
        snapshot.advance(in: workspace, selected: second.id, backward: true)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), fourth.id)
        workspace.spaces.removeLast()
        XCTAssertNil(snapshot.choice(fourth.id, in: workspace))
        snapshot.discardMissing(in: workspace)
        XCTAssertEqual(snapshot.choice(nil, in: workspace), third.id)
    }

    func testWindowSelectionSurvivesSharedWorkspaceEditsAndDropsRemovedTabs() {
        var workspace = Workspace()
        let first = AvenTab(url: URL(string: "https://example.test/first")!)
        let second = AvenTab(url: URL(string: "https://example.test/second")!)
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = second.id
        let mirror = RegularWindowSelection(workspace: workspace)
        workspace.spaces[0].selectedTabID = first.id
        workspace.spaces[0].tabs[1].title = "Shared edit"
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].selectedTabID, second.id)
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].tabs[1].title, "Shared edit")
        workspace.spaces[0].tabs.removeLast()
        XCTAssertNil(mirror.applying(to: workspace).spaces[0].selectedTabID)
        XCTAssertEqual(workspace.spaces[0].selectedTabID, first.id)
    }

    func testRegularWindowSelectionsShareRecencyAndKeepThePersistedPrimary() throws {
        var workspace = Workspace()
        let firstURL = try XCTUnwrap(URL(string: "https://example.test/first"))
        let secondURL = try XCTUnwrap(URL(string: "https://example.test/second"))
        let splitURL = try XCTUnwrap(URL(string: "https://example.test/split"))
        let first = workspace.appendNavigationTab(firstURL, profileID: nil, inSpace: 0)
        let second = workspace.appendNavigationTab(secondURL, profileID: nil, inSpace: 0)
        let companion = workspace.appendNavigationTab(splitURL, profileID: nil, inSpace: 0)
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [first, companion], layout: .sideBySide, anchor: first)
        ]
        let other = AvenSpace(name: "Studio", profileID: workspace.profiles[0].id)
        workspace.spaces.append(other)

        var primary = RegularWindowSelection(workspace: workspace)
        var secondary = RegularWindowSelection(workspace: workspace, keepSelection: false)
        let primaryVisit = Date(timeIntervalSince1970: 100)
        let secondaryVisit = Date(timeIntervalSince1970: 200)
        XCTAssertTrue(primary.selectTab(first, in: &workspace, visitedAt: primaryVisit))
        workspace = primary.applying(to: workspace)
        XCTAssertTrue(secondary.selectTab(second, in: &workspace, visitedAt: secondaryVisit))
        XCTAssertTrue(secondary.selectSpace(other.id, in: workspace))
        XCTAssertEqual(secondary.applying(to: workspace).selectedSpaceID, other.id)
        XCTAssertEqual(workspace.selectedSpaceID, primary.spaceID)
        XCTAssertTrue(secondary.selectSpace(workspace.spaces[0].id, in: workspace))
        XCTAssertFalse(secondary.selectSpace(UUID(), in: workspace))
        XCTAssertFalse(secondary.selectTab(UUID(), in: &workspace, visitedAt: secondaryVisit))

        XCTAssertEqual(primary.selectedTab(in: workspace.spaces[0]), first)
        XCTAssertEqual(secondary.selectedTab(in: workspace.spaces[0]), second)
        XCTAssertEqual(primary.applying(to: workspace).spaces[0].visibleTabIDs, [first, companion])
        XCTAssertEqual(secondary.applying(to: workspace).spaces[0].visibleTabIDs, [second])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, first)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try workspace.save(to: file, includeSessionHistory: false)
        let restored = try Workspace.load(from: file)
        XCTAssertEqual(restored.selectedSpaceID, primary.spaceID)
        XCTAssertEqual(restored.spaces[0].selectedTabID, first)
        XCTAssertEqual(restored.spaces[0].visibleTabIDs, [first, companion])
        XCTAssertEqual(restored.spaces[0].tabs.first { $0.id == first }?.lastVisitedAt, primaryVisit)
        XCTAssertEqual(restored.spaces[0].tabs.first { $0.id == second }?.lastVisitedAt, secondaryVisit)
    }

    func testExternalWindowDestinationFollowsRulesBeforeItsCurrentSpace() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let primary = workspace.selectedSpaceID
        let receiver = AvenSpace(name: "Receiver", profileID: profile)
        let destination = AvenSpace(name: "Destination", profileID: profile)
        workspace.spaces += [receiver, destination]
        let url = try XCTUnwrap(URL(string: "https://example.test/destination"))
        var preferences = BrowserPreferences()
        preferences.externalLinksInGlance = false
        workspace.preferences = preferences

        guard
            case .space(let scoped) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the receiver Space") }
        XCTAssertEqual(scoped, receiver.id)
        guard case .space(let unscoped) = workspace.externalDestination(for: url, glanceChord: false)
        else { return XCTFail("Expected the original default Space") }
        XCTAssertEqual(unscoped, primary)

        preferences.defaultLinkSpaceID = destination.id
        workspace.preferences = preferences
        guard
            case .space(let configured) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the configured default Space") }
        XCTAssertEqual(configured, destination.id)

        preferences.externalLinksInGlance = true
        workspace.preferences = preferences
        guard case .glance = workspace.externalDestination(for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected the user’s external Glance preference") }

        preferences.trafficRules = [TrafficRule(pattern: "/destination", spaceID: destination.id)]
        workspace.preferences = preferences
        guard
            case .space(let routed) = workspace.externalDestination(
                for: url, glanceChord: false, currentSpace: receiver.id)
        else { return XCTFail("Expected a matching Traffic Control rule to take precedence") }
        XCTAssertEqual(routed, destination.id)
        XCTAssertEqual(workspace.selectedSpaceID, primary)
    }

    func testIndependentWindowReconcilesLiveSplitReplacementCloseAndMove() throws {
        var workspace = Workspace()
        let originalURL = try XCTUnwrap(URL(string: "https://example.test/original"))
        let replacementURL = try XCTUnwrap(URL(string: "https://example.test/replacement"))
        let profile = workspace.profiles[0].id
        let primary = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        let selected = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        let companion = workspace.appendNavigationTab(originalURL, profileID: nil, inSpace: 0)
        workspace.spaces[0].selectedTabID = primary
        workspace.spaces[0].splits = [
            AvenSplit(tabIDs: [selected, companion], layout: .sideBySide, anchor: selected)
        ]
        let other = AvenSpace(name: "Studio", profileID: profile)
        workspace.spaces.append(other)
        var secondary = RegularWindowSelection(workspace: workspace, keepSelection: false)
        let now = Date()
        XCTAssertTrue(secondary.selectTab(selected, in: &workspace, visitedAt: now))
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [selected, companion])

        var previous = workspace
        let replacement = try XCTUnwrap(
            workspace.replaceNavigationTab(
                selected, url: replacementURL, profile: profile, webLink: false, visitedAt: now))
        secondary.reconcile(from: previous, in: workspace, replacing: [selected: replacement.id])
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.selectedTabID, replacement.id)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [replacement.id, companion])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)

        previous = workspace
        XCTAssertNotNil(workspace.finishClosing(replacement, selectNext: true))
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [companion])

        let request = TabTransfer(
            tabID: companion, destinationID: other.id, placement: .tabs, before: nil, activate: false)
        guard case .ready(let move) = request.decide(in: workspace, isPrivate: false, hasLivePage: true)
        else { return XCTFail("Expected the same-profile tab to move live") }
        previous = workspace
        workspace = try XCTUnwrap(move.applying(to: workspace, replacementID: companion, hasLivePage: true))
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.spaceID, other.id)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.selectedTabID, companion)
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)

        previous = workspace
        workspace.deleteSpace(at: 1)
        secondary.reconcile(from: previous, in: workspace)
        XCTAssertEqual(secondary.spaceID, workspace.selectedSpaceID)
        XCTAssertEqual(secondary.activeSpace(in: workspace)?.visibleTabIDs, [])
        XCTAssertEqual(workspace.spaces[0].selectedTabID, primary)
    }

    func testWindowHostPrefersFocusedEligibleWindowAndFallsBackToVisibleOwner() {
        let tab = UUID()
        let browsing = WindowPageVisibility(tabs: [tab], preview: nil, reader: nil, browsing: true)
        let reading = WindowPageVisibility(tabs: [tab], preview: nil, reader: tab, browsing: true)
        XCTAssertTrue(browsing.displays(tab))
        XCTAssertFalse(reading.displays(tab))
        XCTAssertEqual(
            WindowPageRouting.displayHost(
                focused: 2, focusedDisplaysPage: browsing.displays(tab), visibleHosts: [1, 2]),
            2)
        XCTAssertEqual(
            WindowPageRouting.displayHost(focused: 2, focusedDisplaysPage: reading.displays(tab), visibleHosts: [1]),
            1)
        XCTAssertEqual(WindowPageRouting.eventHost(display: nil, focused: 2, primary: 1), 2)
    }

    func testLateCreationCannotConsumeAReplacementRequest() throws {
        var workspace = Workspace()
        var requests = PageCreationRequests()
        let profile = workspace.profiles[0].id
        let original = URL(string: "https://example.test/original")!
        let replacement = URL(string: "https://example.test/replacement")!
        let tab = workspace.appendNavigationTab(original, profileID: nil, inSpace: 0)
        let first = try XCTUnwrap(requests.begin(tab: tab, profile: profile))
        let newTab = try XCTUnwrap(
            workspace.replaceNavigationTab(tab, url: replacement, profile: profile, webLink: true, visitedAt: Date()))
        let second = try XCTUnwrap(requests.begin(tab: newTab.id, profile: profile))
        XCTAssertEqual(requests.finish(first, visible: false), .install)
        XCTAssertNil(workspace.createdPage(for: first.tab, isPrivate: false))
        XCTAssertEqual(requests.finish(first, visible: true), .obsolete)
        XCTAssertTrue(requests.contains(second.tab))
        XCTAssertEqual(requests.finish(second, visible: true), .install)
        XCTAssertEqual(workspace.createdPage(for: second.tab, isPrivate: false)?.tab.url, replacement)
    }

    func testBatchUnloadVetoLeavesSharedAndMirroredSelectionsIntact() {
        var workspace = Workspace()
        let source = URL(string: "https://example.test")!
        let first = workspace.appendNavigationTab(source, profileID: nil, inSpace: 0)
        let second = workspace.appendNavigationTab(source, profileID: nil, inSpace: 0)
        _ = workspace.selectTab(second, visitedAt: Date())
        let mirror = RegularWindowSelection(workspace: workspace)
        _ = workspace.selectTab(first, visitedAt: Date())
        let original = workspace
        var preflight = ClosePreflight(pageCount: 2)
        XCTAssertEqual(preflight.next, .confirm(0))
        XCTAssertTrue(preflight.receive(true, at: 0))
        XCTAssertFalse(preflight.receive(true, at: 0))
        XCTAssertTrue(preflight.receive(false, at: 1))
        if preflight.next == .finished(true) {
            for tab in workspace.spaces[0].tabs { _ = workspace.finishClosing(tab, selectNext: true) }
        }
        XCTAssertEqual(preflight.next, .finished(false))
        XCTAssertEqual(workspace, original)
        XCTAssertEqual(mirror.applying(to: workspace).spaces[0].selectedTabID, second)
    }

    func testAuxiliaryAdoptionPreservesIdentityAndRejectsAnObsoleteProfile() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let address = URL(string: "https://example.test/preview")!
        let record = GlanceRecord(url: address, title: "Preview", profileID: profile)
        XCTAssertTrue(workspace.saveGlance(record))
        let previous = workspace
        XCTAssertFalse(
            workspace.adoptAuxiliaryTab(
                record.id, url: address, title: record.title, profile: UUID(), inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date()))
        XCTAssertEqual(workspace, previous)
        XCTAssertTrue(
            workspace.adoptAuxiliaryTab(
                record.id, url: address, title: record.title, profile: profile, inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date()))
        XCTAssertEqual(workspace.spaces[0].tabs.first?.id, record.id)
        XCTAssertEqual(workspace.glances, [])
        XCTAssertFalse(
            HoverPreviewTarget.canFollowRedirect(
                assignedProfile: UUID(), requestedProfile: profile, canReopen: true))
        try workspace.validate()
    }

    func testReaderResultsRequireTheOriginalRequestPageAndURL() throws {
        let first = URL(string: "https://example.test/first")!
        let second = URL(string: "https://example.test/second")!
        let source = try XCTUnwrap(ReaderSource(page: 1, url: first, loading: false, browsing: true))
        let request = ReaderRequest(source: source)
        XCTAssertTrue(request.matches(request, source: source))
        XCTAssertFalse(request.matches(ReaderRequest(source: source), source: source))
        XCTAssertFalse(
            request.matches(request, source: ReaderSource(page: 2, url: first, loading: false, browsing: true)))
        XCTAssertFalse(
            request.matches(request, source: ReaderSource(page: 1, url: second, loading: false, browsing: true)))
        XCTAssertNil(ReaderSource(page: 1, url: first, loading: true, browsing: true))
    }
}
