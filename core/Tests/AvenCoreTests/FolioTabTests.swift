import Foundation
import XCTest

@testable import AvenCore

final class FolioTabTests: XCTestCase {
    private let drawing = Data(#"{"version":1}"#.utf8)

    private func browser() throws -> (Workspace, UUID) {
        var workspace = Workspace()
        let page = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        workspace.spaces[0].tabs = [page]
        workspace.spaces[0].selectedTabID = page.id
        return (workspace, page.id)
    }

    func testBackgroundFolioIsNeverArchivedForInactivity() throws {
        var workspace = try browser().0
        let file = FolioFile(drawing: drawing, title: "Draft")
        let tab = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: false))
        workspace.spaces[0].tabs[1].lastVisitedAt = .distantPast
        let candidates = workspace.archivableTabs(
            now: Date(), isSelected: { _ in false }, hasProtectedMedia: { _ in false })
        XCTAssertFalse(candidates.contains { $0.id == tab })
    }

    func testPromotionReusesInScopeTabAndKeepsOneTitleAcrossWindows() throws {
        var (workspace, page) = try browser()
        let file = FolioFile(drawing: drawing, title: " Draft ")
        let tab = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: false))
        XCTAssertEqual(workspace.tabsForFolio(file.id).map(\.title), ["Draft"])
        XCTAssertEqual(workspace.spaces[0].prepareFolioTab(file, split: true), tab)
        XCTAssertEqual(workspace.spaces[0].visibleTabIDs, [page, tab])
        XCTAssertEqual(workspace.spaces[0].prepareFolioTab(file, split: true), tab)
        XCTAssertEqual(workspace.spaces[0].splits.count, 1)
        let detached = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: false, windowTabIDs: []))
        XCTAssertNotEqual(tab, detached)
        XCTAssertEqual(workspace.spaces[0].prepareFolioTab(file, split: false, windowTabIDs: [detached]), detached)
        workspace.renameFolioTabs(file.id, title: "Revised")
        XCTAssertEqual(workspace.tabsForFolio(file.id).map(\.title), ["Revised", "Revised"])
        XCTAssertEqual(workspace.spaces[0].tabs.first?.id, page)
    }

    func testBrowserCommandsCannotTurnALocalEditorIntoAPage() throws {
        let file = FolioFile(drawing: drawing, title: "Private sketch")
        var workspace = Workspace()
        let tab = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: false))
        let original = workspace
        XCTAssertNil(workspace.createdPage(for: tab, isPrivate: false))
        XCTAssertNil(workspace.duplicateTab(tab, websiteProfile: nil))
        XCTAssertFalse(workspace.renameTab(tab, name: "Override"))
        let url = try XCTUnwrap(URL(string: "https://example.test"))
        XCTAssertNil(workspace.navigationAction(tab: tab, to: url, originatingProfile: nil, isPrivate: false))
        workspace.prepareNavigation(tab: tab, url: url, binding: nil, updatesURL: true, visitedAt: Date())
        XCTAssertNil(workspace.replaceNavigationTab(tab, url: url, profile: nil, webLink: true, visitedAt: Date()))
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: url, title: "Web title", favicon: nil, muted: false,
            loading: false, failed: false, history: nil)
        XCTAssertFalse(workspace.updateNavigation(tab: tab, from: snapshot, isPrivate: false, restoreSession: true))
        XCTAssertEqual(workspace, original)
    }

    func testSplitRejectionCannotLeaveOrphanTab() throws {
        var space = Workspace().spaces[0]
        let file = FolioFile(drawing: drawing)
        XCTAssertNil(space.prepareFolioTab(file, split: true))
        XCTAssertTrue(space.tabs.isEmpty)
        space = try browser().0.spaces[0]
        XCTAssertNil(space.prepareFolioTab(file, split: true, windowTabIDs: []))
        XCTAssertNil(space.prepareFolioTab(file, split: true, visible: [UUID()]))
        for _ in 1..<SplitLayout.limit {
            XCTAssertNotNil(space.prepareFolioTab(FolioFile(drawing: drawing), split: true))
        }
        XCTAssertEqual(space.visibleTabIDs.count, SplitLayout.limit)
        XCTAssertEqual(space.activeSplit?.layout, .grid)
        let original = space
        XCTAssertNil(space.prepareFolioTab(file, split: true))
        XCTAssertEqual(space, original)
    }

    func testSavingRemovesLocalMembershipAndRestoresSurvivingPaneInBothWindows() throws {
        var (workspace, page) = try browser()
        let file = FolioFile(drawing: drawing, title: "Private sketch")
        let tab = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: true))
        XCTAssertTrue(workspace.selectTab(tab, visitedAt: Date()))
        var shared = RegularWindowState(id: UUID(), placement: nil, workspace: workspace)
        shared.tabIDs = [page, tab]
        var local = RegularWindowState(id: UUID(), placement: nil, workspace: workspace)
        local.tabIDs = [tab]
        workspace.regularWindowStates = [shared, local]
        let data = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        for bytes in [data, try WorkspaceSnapshot.export(workspace)] {
            let json = String(decoding: bytes, as: UTF8.self)
            for privateValue in [tab.uuidString, file.id.uuidString, file.title] {
                XCTAssertFalse(json.contains(privateValue))
            }
            let restored = try WorkspaceSnapshot.decode(bytes).workspace
            XCTAssertEqual(restored.spaces[0].tabs.map(\.id), [page])
            XCTAssertEqual(restored.spaces[0].selectedTabID, page)
            XCTAssertTrue(restored.spaces[0].splits.isEmpty)
        }
        let saved = try WorkspaceSnapshot.decode(data).workspace
        XCTAssertEqual(saved.regularWindowStates?.map(\.id), [shared.id])
        XCTAssertEqual(saved.regularWindowStates?.first?.tabIDs, [page])
        XCTAssertEqual(saved.regularWindowStates?.first?.selections[saved.selectedSpaceID], page)
        XCTAssertEqual(workspace.spaces[0].selectedTabID, tab)

        let editor = try XCTUnwrap(workspace.tabsForFolio(file.id).first)
        XCTAssertNotNil(workspace.finishClosing(editor, selectNext: true))
        let closed = try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        XCTAssertFalse(String(decoding: closed, as: UTF8.self).contains(tab.uuidString))
        XCTAssertEqual(workspace.regularWindowStates, saved.regularWindowStates)
    }

    func testTrashFromAnotherWindowOnlyClosesTheTargetAfterPersistenceSucceeds() throws {
        var (workspace, page) = try browser()
        let file = FolioFile(drawing: drawing)
        let tab = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(file, split: true))
        let other = FolioFile(drawing: drawing)
        let sibling = try XCTUnwrap(workspace.spaces[0].prepareFolioTab(other, split: true))
        var record = RegularWindowState(id: UUID(), placement: nil, workspace: workspace)
        record.tabIDs = [page, tab, sibling]
        workspace.regularWindowStates = [record]
        let session = BrowserSession<UUID>(workspace: workspace)
        let primary = session.primaryWindowID
        XCTAssertTrue(session.selectTab(tab, in: primary, visitedAt: Date()))
        let child = session.openWindow()
        XCTAssertTrue(session.selectTab(sibling, in: child, visitedAt: Date()))
        var updated = try XCTUnwrap(session.snapshot(in: child))
        for target in updated.tabsForFolio(file.id) {
            XCTAssertNotNil(updated.finishClosing(target, selectNext: true))
        }
        XCTAssertThrowsError(
            try session.updateWorkspace(updated, in: child) { _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertEqual(session.snapshot(in: primary)?.spaces[0].selectedTabID, tab)
        XCTAssertTrue(
            try session.updateWorkspace(updated, in: child) { saved in
                XCTAssertEqual(saved.spaces[0].selectedTabID, page)
                XCTAssertEqual(saved.regularWindowStates?.first?.tabIDs, [page, sibling])
                XCTAssertFalse(saved.archivedTabs?.contains { $0.tab.id == tab } ?? false)
                try saved.validate()
            })
        XCTAssertEqual(session.snapshot(in: primary)?.spaces[0].visibleTabIDs, [page, sibling])
        XCTAssertEqual(session.snapshot(in: child)?.spaces[0].selectedTabID, sibling)
    }

    @MainActor
    func testPrefixSearchOmitsVisibleSplitPanesAndTrash() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LocalFolioLibrary(workspace: root.appendingPathComponent("workspace")) { _ in true }
        let sketch = try library.create(drawing: drawing)
        library.update(sketch, title: "Field notes")
        let other = try library.create(drawing: drawing)
        XCTAssertEqual(FolioSearch.prefix(" \t FOLIOS \t Field notes "), "Field notes")
        XCTAssertEqual(FolioSearch.prefix("folio"), "")
        XCTAssertNil(FolioSearch.prefix("foliography"))
        XCTAssertTrue(library.matchingFolios(" ", split: false, visible: []).isEmpty)
        XCTAssertEqual(library.matchingFolios("Folios FIELD", split: false, visible: [sketch]).map(\.id), [sketch])
        XCTAssertEqual(library.matchingFolios("", split: true, visible: [sketch]).map(\.id), [other])
        try library.moveToTrash(sketch)
        XCTAssertEqual(library.matchingFolios("folio", split: false, visible: []).map(\.id), [other])
    }
}
