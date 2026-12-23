import Foundation
import XCTest
@testable import AvenCore

final class LiveFolderTests: XCTestCase {
    func testDismissalsNeverExpireWhenItemsLeaveTheResultsOrTheWorkspaceReloads() throws {
        var workspace = Workspace(), source = LiveFolderSource(service: .github)
        let space = workspace.selectedSpaceID
        source.dismissedItems = (0..<5000).map { "previously-hidden-" + String($0) }
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("returning")], openTabs: [])
        let tab = try XCTUnwrap(workspace.spaces[0].tabs.first)
        XCTAssertNotNil(workspace.finishClosing(tab.removedPin(), selectNext: false))
        XCTAssertEqual(workspace.spaces[0].folders[0].live?.dismissedItems.count, 5001)
        _ = workspace.refreshLiveFolder(folder, inSpace: space, revision: source.revision, items: [], openTabs: [])
        workspace = try WorkspaceSnapshot.decode(WorkspaceSnapshot.encode(workspace, includeSessionHistory: true))
            .workspace
        var saved = try XCTUnwrap(workspace.spaces[0].folders[0].live)
        saved.activityPeriod = .allTime; saved.revision = UUID()
        XCTAssertEqual(workspace.configureLiveFolder(saved, inSpace: space), folder)
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: saved.revision, items: [item("returning"), item("new")], openTabs: [])
        XCTAssertEqual(workspace.spaces[0].tabs.compactMap(\.liveItem).map(\.key), ["new"])
        XCTAssertTrue(workspace.spaces[0].folders[0].live?.dismissedItems.contains("returning") == true)
        try workspace.validate()
    }

    func testActivityPeriodsDefaultToOneMonthAndSurviveOlderSavedConnections() throws {
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-27T12:00:00Z"))
        XCTAssertEqual(LiveFolderActivityPeriod.week.cutoff(before: now), "2026-11-20")
        XCTAssertEqual(LiveFolderActivityPeriod.month.cutoff(before: now), "2026-10-27")
        XCTAssertEqual(LiveFolderActivityPeriod.threeMonths.cutoff(before: now), "2026-08-27")
        XCTAssertEqual(LiveFolderActivityPeriod.sixMonths.cutoff(before: now), "2026-05-27")
        XCTAssertEqual(LiveFolderActivityPeriod.year.cutoff(before: now), "2025-11-27")
        XCTAssertNil(LiveFolderActivityPeriod.allTime.cutoff(before: now))
        var source = LiveFolderSource(service: .github)
        let legacy = try JSONDecoder().decode(LiveFolderSource.self, from: JSONEncoder().encode(source))
        XCTAssertNil(legacy.activityPeriod)
        XCTAssertEqual(legacy.githubActivityQualifier(now: now), " updated:>=2026-10-27")
        source.activityPeriod = .allTime
        XCTAssertEqual(source.githubActivityQualifier(now: now), "")
        XCTAssertEqual(
            try JSONDecoder().decode(LiveFolderSource.self, from: JSONEncoder().encode(source)).activityPeriod, .allTime
        )
    }

    func testRefreshDeduplicatesAndPreservesIDsManualOrderAndCustomTitles() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        let first = item("1"), second = item("2")
        XCTAssertTrue(
            workspace.refreshLiveFolder(
                folder, inSpace: space, revision: source.revision, items: [first, second], openTabs: []))
        let ids = workspace.spaces[0].tabs.map(\.id)
        let move = TabTransfer(
            tabID: ids[1], destinationID: space, placement: .folder(folder), before: ids[0], activate: false)
        guard case .ready(let plan) = move.decide(in: workspace, isPrivate: false, hasLivePage: false),
            let reordered = plan.applying(to: workspace, replacementID: UUID(), hasLivePage: false)
        else { return XCTFail("Live items must reorder within their own folder") }
        workspace = reordered
        XCTAssertTrue(workspace.renameTab(ids[1], name: "My title"))
        var updated = second
        updated.reasons = ["Mentioned"]
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [first, second, updated], openTabs: [])
        XCTAssertEqual(workspace.spaces[0].tabs.map(\.id), ids.reversed())
        XCTAssertEqual(workspace.spaces[0].tabs[0].displayTitle, "My title")
        XCTAssertEqual(workspace.spaces[0].tabs[0].liveItem?.reasons, ["Assigned", "Mentioned"])
        try workspace.validate()
    }

    func testLiveFolderMembershipIsEnforcedAtTheSharedCommandBoundary() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID, source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("1")], openTabs: [])
        let managed = workspace.spaces[0].tabs[0].id
        let regular = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/ordinary")))
        workspace.spaces[0].tabs.append(regular)
        for (tab, placement) in [
            (regular.id, TabPlacement.folder(folder)), (managed, .tabs), (managed, .pins), (managed, .essentials),
        ] {
            let transfer = TabTransfer(
                tabID: tab, destinationID: space, placement: placement, before: nil, activate: false)
            XCTAssertEqual(
                transfer.decide(in: workspace, isPrivate: false, hasLivePage: false), .rejected(.unavailable))
        }
        XCTAssertFalse(workspace.renameFolder(folder, name: "Other", inSpace: space))
        XCTAssertFalse(workspace.setFolderIcon(folder, icon: "folder", inSpace: space))
        XCTAssertFalse(workspace.removeFolder(folder, inSpace: space))
        XCTAssertFalse(workspace.editPinnedURL(managed, address: regular.url.absoluteString))
        let kept = try XCTUnwrap(workspace.keepLiveItemAsPin(managed))
        let pin = try XCTUnwrap(workspace.spaces[0].tabs.first { $0.id == kept })
        XCTAssertTrue(pin.pinned)
        XCTAssertNil(pin.folderID)
        XCTAssertNil(pin.liveItem)
        try workspace.validate()
    }

    func testStaleEntriesKeepOpenPagesAndRemoveOnlyUnopenedPins() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID, source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("1"), item("2")], openTabs: [])
        let opened = workspace.spaces[0].tabs[0].id
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [], openTabs: [opened])
        XCTAssertEqual(workspace.spaces[0].tabs.map(\.id), [opened])
        XCTAssertFalse(workspace.spaces[0].tabs[0].pinned)
        XCTAssertNil(workspace.spaces[0].tabs[0].liveItem)
        XCTAssertEqual(workspace.spaces[0].folders.count, 1)
        XCTAssertNil(workspace.archivedTabs)
        try workspace.validate()
    }

    func testClosingUnloadedPinDoesNotRecreateItOnTheNextRefresh() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID, source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("1")], openTabs: [])
        let tab = workspace.spaces[0].tabs[0]
        XCTAssertNotNil(workspace.finishClosing(tab.removedPin(), selectNext: false))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("1")], openTabs: [])
        XCTAssertTrue(workspace.spaces[0].tabs.isEmpty)
        XCTAssertNil(workspace.archivedTabs?.first?.tab.liveItem)
        try workspace.validate()
    }

    func testConfigurationAndExportDoNotCarryActiveConnectionsIntoBackups() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        var source = LiveFolderSource(service: .feeds)
        source.feeds = [try XCTUnwrap(URL(string: "https://example.test/feed?private=secret"))]
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision, items: [item("1")], openTabs: [])
        let stale = source.revision
        source.revision = UUID()
        XCTAssertEqual(workspace.configureLiveFolder(source, inSpace: space), folder)
        XCTAssertFalse(workspace.refreshLiveFolder(folder, inSpace: space, revision: stale, items: [], openTabs: []))
        let encoded = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        XCTAssertEqual(try WorkspaceSnapshot.decode(encoded).workspace, workspace)
        let exported = try WorkspaceSnapshot.export(workspace)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("private=secret"))
        let decoded = try WorkspaceSnapshot.decode(exported).workspace
        XCTAssertNil(decoded.spaces[0].folders[0].live)
        XCTAssertNil(decoded.spaces[0].tabs[0].liveItem)
        XCTAssertTrue(decoded.spaces[0].tabs[0].pinned)
    }

    private func item(_ key: String) -> LiveFolderItem {
        LiveFolderItem(
            key: key, url: URL(string: "https://example.test/items/" + key)!, title: "Item " + key,
            reasons: ["Assigned"])
    }
}
