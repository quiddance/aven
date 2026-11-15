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
