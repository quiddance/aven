import AvenCore
import Foundation
import XCTest

final class SessionOwnershipTests: XCTestCase {
    func testChildWorkspaceSaveUsesPrimarySelectionAndPublishesOnlyAfterSuccess() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        let directoryInsteadOfFile = directory.appendingPathComponent("blocked")
        try files.createDirectory(at: directoryInsteadOfFile, withIntermediateDirectories: false)

        var workspace = Workspace()
        let personal = workspace.selectedSpaceID
        let profile = try XCTUnwrap(workspace.profiles.first?.id)
        let work = try XCTUnwrap(workspace.addSpace(name: "Work", profileID: profile, isPrivate: false))
        let address = try XCTUnwrap(URL(string: "https://example.test/"))
        let primaryTab = workspace.appendNavigationTab(address, profileID: nil, inSpace: 0)
        let childTab = workspace.appendNavigationTab(address, profileID: nil, inSpace: 1)
        XCTAssertTrue(workspace.selectTab(primaryTab, visitedAt: Date()))
        let session = BrowserSession<UUID>(workspace: workspace)
        let primary = session.primaryWindowID
        let child = session.openWindow()
        XCTAssertNil(session.snapshot(in: child)?.spaces[0].selectedTabID)
        XCTAssertTrue(session.selectTab(childTab, in: child, visitedAt: Date()))

        func save(_ snapshot: Workspace) throws {
            try WorkspaceSnapshot.encode(snapshot, includeSessionHistory: true).write(to: file, options: .atomic)
        }
        func read() throws -> Workspace {
            try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace
        }
        let oldPrimary = try XCTUnwrap(session.snapshot(in: primary))
        let oldChild = try XCTUnwrap(session.snapshot(in: child))
        try save(oldPrimary)
        var candidate = oldChild
        XCTAssertTrue(candidate.renameTab(childTab, name: "New title"))
        var published = 0
        session.observeWorkspace(in: primary) { _ in published += 1 }
        session.observeWorkspace(in: child) { _ in published += 1 }
        XCTAssertThrowsError(
            try session.updateWorkspace(candidate, in: child) { snapshot in
                try WorkspaceSnapshot.encode(snapshot, includeSessionHistory: true)
                    .write(to: directoryInsteadOfFile, options: .atomic)
            })
        XCTAssertEqual(published, 0)
        XCTAssertEqual(session.snapshot(in: primary), oldPrimary)
        XCTAssertEqual(session.snapshot(in: child), oldChild)
        XCTAssertEqual(try read(), oldPrimary)

        XCTAssertTrue(
            try session.updateWorkspace(candidate, in: child) { snapshot in
                XCTAssertEqual(published, 0)
                XCTAssertEqual(session.snapshot(in: child), oldChild)
                try save(snapshot)
            })
        XCTAssertEqual(published, 2)
        let saved = try read()
        XCTAssertEqual(saved.selectedSpaceID, personal)
        XCTAssertEqual(saved.spaces[0].selectedTabID, primaryTab)
        XCTAssertNil(saved.spaces[1].selectedTabID)
        XCTAssertEqual(saved.spaces[1].tabs.first?.displayTitle, "New title")
        XCTAssertEqual(session.snapshot(in: child)?.selectedSpaceID, work)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, childTab)
        let later = session.openWindow()
        XCTAssertEqual(session.snapshot(in: later)?.selectedSpaceID, personal)
        session.closeWindow(later)

        let closing = try XCTUnwrap(candidate.spaces[0].tabs.first)
        XCTAssertNotNil(candidate.finishClosing(closing, selectNext: true))
        XCTAssertTrue(try session.updateWorkspace(candidate, in: child, persist: save))
        let afterClose = try read()
        XCTAssertEqual(afterClose.selectedSpaceID, personal)
        XCTAssertNil(afterClose.spaces[0].selectedTabID)
        XCTAssertEqual(afterClose.archivedTabs?.last?.tab.id, primaryTab)
        XCTAssertEqual(session.snapshot(in: primary), afterClose)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, childTab)

        session.closeWindow(child)
        XCTAssertFalse(try session.updateWorkspace(candidate, in: child) { _ in XCTFail("Stale child attempted save") })
        XCTAssertEqual(try read(), afterClose)
    }

    func testSavedWindowMetadataUsesFutureSelectionBeforeOneAtomicPublication() throws {
        var workspace = Workspace()
        let home = workspace.selectedSpaceID
        let profile = try XCTUnwrap(workspace.profiles.first?.id)
        let work = try XCTUnwrap(workspace.addSpace(name: "Work", profileID: profile, isPrivate: false))
        let homeTab = workspace.appendNavigationTab(URL(string: "https://home.test/")!, profileID: nil, inSpace: 0)
        let workTab = workspace.appendNavigationTab(URL(string: "https://work.test/")!, profileID: nil, inSpace: 1)
        XCTAssertTrue(workspace.selectTab(homeTab, visitedAt: Date()))
        let placement = WindowPlacement(x: 30, y: 40, width: 900, height: 700)
        let blank = RegularWindowState(id: UUID(), placement: nil, workspace: workspace, keepSelection: false)
        let sibling = RegularWindowState(id: UUID(), placement: placement, workspace: workspace)
        let unopened = RegularWindowState(id: UUID(), placement: nil, workspace: workspace)
        workspace.regularWindowStates = [sibling, blank, unopened]
        let session = BrowserSession<UUID>(workspace: workspace)
        let primary = session.primaryWindowID
        let child = session.openWindow(restoring: blank)
        let other = session.openWindow(restoring: sibling)
        let beforePrimary = try XCTUnwrap(session.snapshot(in: primary))
        let beforeChild = try XCTUnwrap(session.snapshot(in: child))
        let beforeOther = try XCTUnwrap(session.snapshot(in: other))
        var candidate = beforeChild
        XCTAssertTrue(candidate.selectTab(workTab, visitedAt: Date()))
        let live = [blank.id: child, sibling.id: other]
        var publications = 0
        for id in [primary, child, other] { session.observeWorkspace(in: id) { _ in publications += 1 } }
        var attempts = 0
        let persist: (Workspace) throws -> Void = { saved in
            attempts += 1
            XCTAssertEqual(publications, 0)
            XCTAssertEqual(session.snapshot(in: primary), beforePrimary)
            XCTAssertEqual(session.snapshot(in: child), beforeChild)
            XCTAssertEqual(session.snapshot(in: other), beforeOther)
            XCTAssertEqual(saved.selectedSpaceID, home)
            XCTAssertEqual(saved.spaces[0].selectedTabID, homeTab)
            XCTAssertEqual(saved.regularWindowStates?.map(\.id), [sibling.id, blank.id, unopened.id])
            XCTAssertEqual(saved.regularWindowStates?[0], sibling)
            XCTAssertEqual(saved.regularWindowStates?[2], unopened)
            let future = try XCTUnwrap(saved.regularWindowStates?[1]).applying(to: saved)
            XCTAssertEqual(future.selectedSpaceID, work)
            XCTAssertEqual(future.spaces[1].selectedTabID, workTab)
            if attempts == 1 { throw CocoaError(.fileWriteNoPermission) }
        }
        XCTAssertThrowsError(
            try session.updateWorkspace(candidate, in: child, refreshingSavedWindows: live, persist: persist))
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(publications, 0)
        XCTAssertEqual(session.snapshot(in: child), beforeChild)
        XCTAssertTrue(
            try session.updateWorkspace(candidate, in: child, refreshingSavedWindows: live, persist: persist))
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(publications, 3)
        XCTAssertEqual(session.snapshot(in: child)?.selectedSpaceID, work)
        XCTAssertEqual(session.snapshot(in: child)?.spaces[1].selectedTabID, workTab)
    }

    func testWindowSelectionUsesTheSharedCommandPathAndKeepsIndependentFocus() throws {
        var workspace = Workspace()
        let first = AvenTab(url: URL(string: "https://example.test/first")!)
        let second = AvenTab(url: URL(string: "https://example.test/second")!)
        workspace.spaces[0].tabs = [first, second]
        workspace.spaces[0].selectedTabID = first.id
        let session = BrowserSession<UUID>(workspace: workspace)
        let primary = session.primaryWindowID
        let secondary = session.openWindow()
        let context = BrowserCommandContext(selectedTab: nil)
        guard case .selectTab(let target) = session.command(.lastTab, in: secondary, context: context)
        else { return XCTFail("Expected the last tab shortcut to select a tab") }
        XCTAssertEqual(target, second.id)
        XCTAssertTrue(session.selectTab(target, in: secondary, visitedAt: Date()))
        XCTAssertEqual(session.snapshot(in: primary)?.spaces.first?.selectedTabID, first.id)
        XCTAssertEqual(session.snapshot(in: secondary)?.spaces.first?.selectedTabID, second.id)
        XCTAssertEqual(
            session.snapshot(in: primary)?.spaces.first?.tabs, session.snapshot(in: secondary)?.spaces.first?.tabs)
        session.closeWindow(secondary)
        XCTAssertNil(session.snapshot(in: secondary))
    }

    func testCrossProfileTransferDropsHistoryForTheRetiredID() throws {
        var workspace = Workspace()
        let source = AvenTab(url: URL(string: "https://example.test/")!)
        let otherProfile = AvenProfile(name: "Work")
        let target = AvenSpace(name: "Work", profileID: otherProfile.id)
        workspace.spaces[0].tabs = [source]
        workspace.profiles.append(otherProfile)
        workspace.spaces.append(target)
        workspace.tabNavigation = [
            source.id: try XCTUnwrap(
                TabNavigation(
                    snapshot: [
                        "urls": ["https://example.test/previous", source.url.absoluteString], "selectedIndex": 1,
                    ])
            )
        ]
        let session = BrowserSession<UUID>(workspace: workspace)
        let command = TabTransfer(
            tabID: source.id, destinationID: target.id, placement: nil, before: nil, activate: true)
        guard case .committed(retirePage: true) = session.transfer(command, in: session.primaryWindowID, page: nil)
        else { return XCTFail("Expected an inherited profile move to replace the tab ID") }
        let snapshot = try XCTUnwrap(session.snapshot(in: session.primaryWindowID))
        XCTAssertNil(snapshot.tabNavigation)
        XCTAssertNotEqual(snapshot.spaces[1].tabs.first?.id, source.id)
        try snapshot.validate()
    }

    func testAuxiliaryCloseOrdersChildFirstAndRejectsAReplacedPage() throws {
        let sessions = AuxiliarySessions<UUID>()
        let parent = UUID()
        let child = UUID()
        let page = UUID()
        XCTAssertTrue(sessions.register(parent, kind: .glance(source: nil)))
        XCTAssertTrue(sessions.register(child, kind: .quickView(source: parent)))
        guard case .closeChild(let first) = sessions.requestClose(parent, page: nil)
        else { return XCTFail("Expected Quick View to close first") }
        XCTAssertEqual(first, child)
        guard case .approve(let request) = sessions.requestClose(child, page: page)
        else { return XCTFail("Expected the live page to require approval") }
        XCTAssertFalse(sessions.approveClose(request, session: child, allowed: true, page: UUID()))
        XCTAssertFalse(sessions.isClosing(child))
        XCTAssertEqual(sessions.quickViewID, child)
        guard case .approve(let current) = sessions.requestClose(child, page: page)
        else { return XCTFail("Expected a fresh close request") }
        XCTAssertTrue(sessions.approveClose(current, session: child, allowed: true, page: page))
        XCTAssertTrue(sessions.commitClose(current, session: child, page: page))
        XCTAssertNil(sessions.quickViewID)
    }
}
