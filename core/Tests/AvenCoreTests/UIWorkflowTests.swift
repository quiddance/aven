import AvenCore
import Foundation
import XCTest

final class UIWorkflowTests: XCTestCase {
    func testReplacingPinnedAddressSavesTheCurrentPageTitle() throws {
        var workspace = Workspace()
        let home = try XCTUnwrap(URL(string: "https://example.test/original"))
        let current = try XCTUnwrap(URL(string: "https://example.test/next?q=1#part"))
        var pin = AvenTab(url: home, title: "Original page", pinned: true)
        pin.url = current
        pin.title = "Current page"
        workspace.spaces[0].tabs = [pin]
        XCTAssertEqual(pin.displayTitle, "Current page")
        XCTAssertTrue(workspace.editPinnedURL(pin.id, address: current.absoluteString))
        let restored = try WorkspaceSnapshot.decode(
            WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        ).workspace
        var expected = pin
        expected.pinnedURL = current
        expected.pinnedTitle = "Current page"
        XCTAssertEqual(restored.spaces[0].tabs, [expected])
        XCTAssertEqual(restored.spaces[0].tabs.first?.displayTitle, "Current page")
    }

    func testReplacingEssentialKeepsCustomNameSeparateFromPageTitle() throws {
        var workspace = Workspace()
        let home = try XCTUnwrap(URL(string: "https://example.test/first"))
        var pin = AvenTab(url: home, title: "Original page", pinned: true)
        pin.essential = true
        pin.customTitle = "My shortcut"
        pin.url = try XCTUnwrap(URL(string: "https://example.test/second"))
        pin.title = "New page"
        workspace.spaces[0].tabs = [pin]
        XCTAssertTrue(workspace.editPinnedURL(pin.id, address: pin.url.absoluteString))
        let result = try XCTUnwrap(workspace.spaces[0].tabs.first)
        XCTAssertEqual(result.pinnedTitle, "New page")
        XCTAssertEqual(result.displayTitle, "My shortcut")
        XCTAssertEqual(result.customTitle, pin.customTitle)
    }

    func testEssentialRenamePreservesPlacementProfileNavigationAndSelection() throws {
        var workspace = Workspace()
        let profile = try XCTUnwrap(workspace.profiles.first?.id)
        var essential = AvenTab(url: URL(string: "https://essential.test/current")!, title: "Current", pinned: true)
        essential.pinnedURL = URL(string: "https://essential.test/saved")
        essential.pinnedTitle = "Saved"
        essential.essential = true
        essential.profileID = profile
        essential.faviconData = Data([73, 73, 42, 0])
        let other = AvenTab(url: URL(string: "https://other.test/")!, title: "Other")
        workspace.spaces[0].tabs = [essential, other]
        workspace.spaces[0].selectedTabID = essential.id
        let before = workspace
        XCTAssertFalse(workspace.renameTab(essential.id, name: " \n "))
        XCTAssertEqual(workspace, before)
        XCTAssertTrue(workspace.renameTab(essential.id, name: "  My Essential  "))
        var expected = before
        expected.spaces[0].tabs[0].customTitle = "My Essential"
        expected.spaces[0].tabs[0].customTitleURL = nil
        XCTAssertEqual(workspace, expected)
        let restored = try WorkspaceSnapshot.decode(
            WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
        ).workspace
        XCTAssertEqual(restored.spaces[0].tabs[0], expected.spaces[0].tabs[0])
        XCTAssertEqual(restored.spaces[0].selectedTabID, essential.id)
        XCTAssertEqual(restored.spaces[0].profileID, profile)
        XCTAssertEqual(restored.spaces[0].tabs[1], other)
    }

    func testNavigationFaviconUsesExistingStorageWithoutChangingCustomIconOrPrivateCanonicalState() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://favicon.test/document"))
        var tab = AvenTab(url: url, title: "Document")
        tab.icon = "🌿"
        tab.faviconData = Data([0, 1, 2])
        workspace.spaces[0].tabs = [tab]
        let original = workspace
        let bytes = Data([73, 73, 42, 0, 7, 0])
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: url, title: "Document", favicon: bytes, muted: false,
            loading: false, failed: false, history: nil)
        XCTAssertTrue(workspace.updateNavigation(tab: tab.id, from: snapshot, isPrivate: false, restoreSession: false))
        XCTAssertEqual(workspace.spaces[0].tabs[0].faviconData, bytes)
        XCTAssertEqual(workspace.spaces[0].tabs[0].icon, "🌿")
        XCTAssertFalse(workspace.updateNavigation(tab: tab.id, from: snapshot, isPrivate: false, restoreSession: false))
        var privateWorkspace = original
        XCTAssertTrue(
            privateWorkspace.updateNavigation(tab: tab.id, from: snapshot, isPrivate: true, restoreSession: false))
        XCTAssertEqual(original.spaces[0].tabs[0].faviconData, Data([0, 1, 2]))
        XCTAssertEqual(privateWorkspace.spaces[0].tabs[0].faviconData, bytes)
    }

    func testDuplicatePreservesSavedURLSpelling() throws {
        for address in ["https://EXAMPLE.invalid:443", "https://example.invalid", "https://example.invalid:443/"] {
            var workspace = Workspace()
            let original = AvenTab(url: try XCTUnwrap(URL(string: address)))
            workspace.spaces[0].tabs = [original]
            XCTAssertNotNil(workspace.duplicateTab(original.id, websiteProfile: nil))
            XCTAssertEqual(workspace.spaces[0].tabs.last?.url.absoluteString, address)
            var expected = original
            expected.connectionID = try XCTUnwrap(workspace.spaces[0].tabs.last?.connectionID)
            XCTAssertEqual(workspace.spaces[0].tabs.first, expected)
        }
    }

    func testDuplicateTabUsesCurrentAddressAndActiveNameWithoutCopyingPlacementOrPageState() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let url = try XCTUnwrap(URL(string: "https://example.test/current"))
        var original = AvenTab(url: url, title: "Current title", pinned: true)
        original.pinnedURL = URL(string: "https://example.test/saved")
        original.customTitle = "My page"
        original.icon = "🍎"
        original.faviconData = Data([1, 2])
        original.folderID = UUID()
        original.essential = true
        original.muted = true
        original.profileID = profile
        workspace.spaces[0].tabs = [original]
        let copy = try XCTUnwrap(workspace.duplicateTab(original.id, websiteProfile: nil))
        let duplicated = try XCTUnwrap(workspace.spaces[0].tabs.last)
        XCTAssertNotEqual(copy, original.id)
        XCTAssertEqual(workspace.spaces[0].tabs.first, original)
        XCTAssertEqual(duplicated.id, copy)
        XCTAssertEqual(duplicated.url, url)
        XCTAssertEqual(duplicated.title, original.title)
        XCTAssertEqual(duplicated.customTitle, "My page")
        XCTAssertEqual(duplicated.profileID, profile)
        XCTAssertFalse(duplicated.pinned)
        XCTAssertNil(duplicated.pinnedURL)
        XCTAssertNil(duplicated.pinnedTitle)
        XCTAssertNil(duplicated.folderID)
        XCTAssertNil(duplicated.essential)
        XCTAssertNil(duplicated.icon)
        XCTAssertNil(duplicated.faviconData)
        XCTAssertNil(duplicated.muted)
        XCTAssertNil(duplicated.pendingWebNavigation)
    }

    func testDuplicateTabKeepsOriginalSplitAndUsesWebsiteProfileWithoutRevivingStaleName() throws {
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://example.test/current"))
        var original = AvenTab(url: url, title: "Current title")
        original.customTitle = "Old page name"
        original.customTitleURL = URL(string: "https://example.test/old")
        let neighbor = AvenTab(url: url, title: "Neighbor")
        workspace.spaces[0].tabs = [original, neighbor]
        workspace.spaces[0].setSplit([original.id, neighbor.id], layout: .sideBySide)
        let split = workspace.spaces[0].splits
        let websiteProfile = UUID()
        let copy = try XCTUnwrap(workspace.duplicateTab(original.id, websiteProfile: websiteProfile))
        XCTAssertEqual(workspace.spaces[0].splits, split)
        XCTAssertNil(workspace.spaces[0].split(containing: copy))
        XCTAssertEqual(workspace.spaces[0].tabs.last?.profileID, websiteProfile)
        XCTAssertNil(workspace.spaces[0].tabs.last?.customTitle)
        XCTAssertNil(workspace.duplicateTab(UUID(), websiteProfile: nil))
    }

    func testImportActivityRejectsDuplicateJobsAndLateCompletionAfterDismissal() throws {
        var activity = ImportActivity()
        let destination = ImportDestination(space: UUID(), profile: UUID())
        let first = try XCTUnwrap(activity.begin(.applying(destination)))
        XCTAssertEqual(first.kind, .applying(destination))
        XCTAssertNil(activity.begin(.applying(destination)))
        activity.dismiss()
        let next = try XCTUnwrap(activity.begin(.reading))
        XCTAssertFalse(activity.finish(first))
        XCTAssertEqual(activity.current, next)
        XCTAssertTrue(activity.finish(next))
        XCTAssertFalse(ImportPreview.restore.canApply(restoreScheduled: true))
    }

    func testUpdateRestartCommitsOnlyAfterRecordingAndOnlyOnce() {
        var update = UpdateInteraction<Int, String>()
        update.ready = .staged(1)
        _ = update.beginRestart(checkingQuit: false, onboarding: true, available: { _ in true })
        XCTAssertFalse(update.restarting)
        _ = update.beginRestart(checkingQuit: false, onboarding: false, available: { _ in true })
        XCTAssertTrue(update.restarting)
        XCTAssertFalse(update.consumeShutdownCommit())
        update.endRestart()
        XCTAssertFalse(update.hasUncommittedRelease)
        _ = update.beginRestart(checkingQuit: false, onboarding: false, available: { _ in true })
        update.releaseRecorded()
        XCTAssertTrue(update.hasUncommittedRelease)
        XCTAssertTrue(update.consumeShutdownCommit())
        XCTAssertFalse(update.consumeShutdownCommit())
    }

    func testCommandHistoryIgnoresOldSuccessAndFailureAfterProfileOrQueryChange() throws {
        var session = CommandBarSession()
        session.query = "first"
        let first = try XCTUnwrap(session.beginHistory(for: session.lookup(profileID: UUID(), addingSplit: false)))
        session.query = "second"
        session.queryChanged()
        let lookup = session.lookup(profileID: UUID(), addingSplit: true)
        let second = try XCTUnwrap(session.beginHistory(for: lookup))
        let old = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://old.test", "visited": 1.0]))
        session.finishHistory([old], request: first, current: lookup)
        session.finishHistory(nil, request: first, current: lookup)
        XCTAssertFalse(session.historyUnavailable)
        XCTAssertEqual(
            session.results(tabs: [], providers: [], closed: [], excluding: [], suggestions: nil), [.navigation])

        session.finishHistory([], request: second, current: lookup)
        XCTAssertFalse(session.historyUnavailable)
        let retry = try XCTUnwrap(session.beginHistory(for: lookup))
        session.finishHistory(nil, request: retry, current: lookup)
        XCTAssertTrue(session.historyUnavailable)
    }

    func testCommandHistoryResultsNeverCrossLookupProfiles() throws {
        var session = CommandBarSession()
        session.query = "fixture"
        let lookup = session.lookup(profileID: UUID(), addingSplit: false)
        let request = try XCTUnwrap(session.beginHistory(for: lookup))
        let match = try XCTUnwrap(HistoryMatch(snapshot: ["url": "https://example.test/fixture", "visited": 1.0]))
        session.finishHistory([match], request: request, current: lookup)

        let results = session.results(
            tabs: [], providers: [], closed: [], excluding: [], suggestions: nil, history: lookup)
        XCTAssertEqual(results, [.navigation, .history(match)])
        let otherLookup = session.lookup(profileID: UUID(), addingSplit: false)
        let other = session.results(
            tabs: [], providers: [], closed: [], excluding: [], suggestions: nil, history: otherLookup)
        XCTAssertEqual(other, [.navigation])
        let privateResults = session.results(tabs: [], providers: [], closed: [], excluding: [], suggestions: nil)
        XCTAssertEqual(privateResults, [.navigation])
    }

    func testPermissionResponseIsScopedToTheCurrentRequestAndAllowedChoices() {
        var prompt = PermissionPromptState<Int>()
        prompt.observe(1)
        XCTAssertFalse(prompt.presented(1, quiet: true, keyWindow: true))
        prompt.open(1)
        XCTAssertTrue(prompt.presented(1, quiet: true, keyWindow: true))
        XCTAssertFalse(prompt.answer(1, once: true, allowsOnce: false))
        prompt.observe(2)
        XCTAssertFalse(prompt.answer(1, once: false, allowsOnce: true))
        XCTAssertTrue(prompt.answer(2, once: true, allowsOnce: true))
        XCTAssertFalse(prompt.answer(2, once: false, allowsOnce: true))
    }

    func testObsoleteExtensionCallbackCannotDismissTheCurrentPopup() {
        var lifetime = ExtensionActionLifetime<Int>()
        let profile = UUID()
        let old = lifetime.begin(page: 1, profile: profile)
        let current = lifetime.begin(page: 2, profile: profile)
        guard case .accept = lifetime.finish(current, page: 2, profile: profile, popup: 20) else {
            return XCTFail("The current popup should be shown")
        }
        guard case .ignore = lifetime.finish(old, page: 2, profile: profile, popup: 20) else {
            return XCTFail("An obsolete reply must leave the current popup open")
        }
        guard case .discard = lifetime.finish(old, page: 2, profile: profile, popup: 10) else {
            return XCTFail("An obsolete popup should be released")
        }
    }
}
