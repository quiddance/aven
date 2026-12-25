import AvenCore
import Foundation
import XCTest

final class QuickViewSplitTests: XCTestCase {
    private let url = URL(string: "https://example.test/preview")!

    func testSplitAppendsToSourceGroupAndRejectsFifthPaneAtomically() throws {
        var workspace = Workspace()
        let source = workspace.appendNavigationTab(url, profileID: nil, inSpace: 0)
        workspace.spaces[0].selectedTabID = source
        workspace.spaces[0].tabs[0].pinned = true
        workspace.spaces[0].pinnedOrder = [.tab(source)]
        try workspace.validate()
        let profile = workspace.spaces[0].profileID
        var ids = [source]
        var group: UUID?
        for layout in [SplitLayout.sideBySide, .columns, .grid] {
            let tab = UUID()
            let focus = try XCTUnwrap(ids.last)
            workspace.spaces[0].selectedTabID = focus
            XCTAssertTrue(
                workspace.adoptAuxiliaryTab(
                    tab, url: url, title: "Live", profile: profile, inSpace: workspace.selectedSpaceID,
                    isPrivate: false, visitedAt: Date(), splitSource: focus))
            ids.append(tab)
            let split = try XCTUnwrap(workspace.spaces[0].activeSplit)
            XCTAssertEqual(split.tabIDs, ids)
            XCTAssertEqual(split.layout, layout)
            XCTAssertEqual(split.anchor, source)
            if let group { XCTAssertEqual(split.id, group) }
            group = split.id
            try workspace.validate()
        }

        let full = workspace
        let focus = try XCTUnwrap(workspace.spaces[0].selectedTabID)
        XCTAssertFalse(workspace.canSplitQuickView(from: focus, url: url, profile: profile, isPrivate: false))
        XCTAssertFalse(
            workspace.adoptAuxiliaryTab(
                UUID(), url: url, title: "Overflow", profile: profile, inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date(), splitSource: focus))
        XCTAssertEqual(workspace, full)
    }

    func testSplitRejectsChangedSourceOrProfileWithoutAdoptingThePage() throws {
        var workspace = Workspace()
        let source = workspace.appendNavigationTab(url, profileID: nil, inSpace: 0)
        let other = workspace.appendNavigationTab(url, profileID: nil, inSpace: 0)
        workspace.spaces[0].selectedTabID = source
        let profile = workspace.spaces[0].profileID
        let mapped = AvenProfile(name: "Work")
        workspace.profiles.append(mapped)
        workspace.websiteProfiles = ["example.test": mapped.id]
        let original = workspace
        for (owner, destination) in [(other, mapped.id), (source, profile)] {
            XCTAssertFalse(
                workspace.adoptAuxiliaryTab(
                    UUID(), url: url, title: "Preview", profile: destination, inSpace: workspace.selectedSpaceID,
                    isPrivate: false, visitedAt: Date(), splitSource: owner))
            XCTAssertEqual(workspace, original)
        }

        let tab = UUID()
        XCTAssertTrue(
            workspace.adoptAuxiliaryTab(
                tab, url: url, title: "Preview", profile: mapped.id, inSpace: workspace.selectedSpaceID,
                isPrivate: false, visitedAt: Date(), splitSource: source))
        XCTAssertEqual(workspace.profile(forTab: tab), mapped.id)
        try workspace.validate()
    }
}
