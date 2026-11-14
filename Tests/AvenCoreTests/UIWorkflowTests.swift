import AvenCore
import Foundation
import XCTest

final class UIWorkflowTests: XCTestCase {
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
