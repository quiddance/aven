import Foundation
import XCTest

@testable import AvenCore

final class BrowserImportStateTests: XCTestCase {
    func testSelectionKeepsSourceOrderAndRequiresExplicitCredentialAndExtensionChoices() {
        XCTAssertEqual(BrowserImportCategory.allCases.filter(\.selectedByDefault), [.spaces, .bookmarks, .history])
        XCTAssertEqual(
            BrowserImportCategory.allCases.filter(\.requiresCredentialAuthorization), [.passwords, .cookies])
        XCTAssertEqual(
            BrowserImportCategory.selected(
                [.cookies, .spaces, .spaces, .passwords], available: [.spaces, .history, .cookies]),
            [.spaces, .cookies])
    }

    func testProgressIgnoresDuplicateCompletionsAndLateAuthorization() {
        var progress = BrowserImportProgress(work: [(.history, 2), (.cookies, 1), (.extensions, 0)])
        progress.receive(.finished(.category(.history), failed: true))
        XCTAssertEqual(progress.rows[0].finished, 0)
        progress.receive(.started(.category(.history)))
        progress.receive(.finished(.category(.history), failed: false))
        progress.receive(.finished(.category(.history), failed: true))
        XCTAssertEqual(progress.rows[0].finished, 1)
        progress.receive(.started(.category(.history)))
        progress.receive(.finished(.category(.history), failed: true))
        XCTAssertTrue(progress.rows[0].complete)
        XCTAssertEqual(progress.rows[0].failures, 1)
        progress.receive(.authorizing([.cookies]))
        XCTAssertTrue(progress.rows[1].authorizing)
        progress.receive(.authorized([.cookies], granted: false))
        progress.receive(.authorizing([.cookies, .history]))
        progress.receive(.authorized([.history], granted: false))
        XCTAssertFalse(progress.rows[1].active)
        XCTAssertFalse(progress.rows[1].authorizing)
        XCTAssertEqual(progress.rows[1].failures, 1)
        XCTAssertEqual(progress.rows[0].failures, 1)
        XCTAssertEqual(progress.rows.count, 2)
    }

    func testGrantedAuthorizationLeavesWorkPendingAndSetupWorksWithoutImport() {
        var progress = BrowserImportProgress(work: [(.passwords, 1)])
        progress.receive(.authorizing([.passwords]))
        progress.receive(.authorized([.passwords], granted: true))
        XCTAssertEqual(progress.rows[0].finished, 0)
        XCTAssertFalse(progress.rows[0].active)
        progress.receive(.started(.category(.passwords)))
        progress.receive(.finished(.category(.passwords), failed: false))
        XCTAssertTrue(progress.rows[0].complete)
        var setup = BrowserImportProgress(work: [], setup: true)
        setup.receive(.started(.setup))
        setup.receive(.finished(.setup, failed: false))
        XCTAssertTrue(setup.rows[0].complete)
    }

    func testPartialResultsRetainSuccessAlongsideProfileAndTopLevelFailures() {
        var report = BrowserImportReport(source: "Fixture")
        report.rows = [.init(.bookmarks, .imported(0, skipped: 2))]
        XCTAssertFalse(report.hasImportedData)
        report.profiles = [
            .init(
                id: "a", name: "A",
                rows: [.init(.history, .imported(4, skipped: 1)), .init(.cookies, .failed("Denied"))])
        ]
        XCTAssertTrue(report.hasImportedData)
        XCTAssertTrue(report.hasFailures)
        report.profiles = []
        report.rows = [.init(.spaces, .organization(spaces: 1, tabs: 0, skipped: 0))]
        report.failure = "Another profile failed"
        XCTAssertTrue(report.hasImportedData)
        XCTAssertTrue(report.hasFailures)
    }
}

final class ClipboardHistoryStateTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)

    func testDuplicatesArePerProfileAndNewestCopyGetsNewExpiry() {
        var state = ClipboardHistoryState()
        let a = UUID(), b = UUID()
        let old = state.insert(.text("same"), profile: a, temporary: true, now: now)
        state.insert(.text("same"), profile: b, temporary: false, now: now)
        let renewed = state.insert(.text("same"), profile: a, temporary: true, now: now.addingTimeInterval(10))
        XCTAssertEqual(state.entries.map(\.profileID), [a, b])
        XCTAssertNotEqual(old.id, renewed.id)
        XCTAssertEqual(renewed.expiresAt, now.addingTimeInterval(130))
        XCTAssertEqual(
            state.visible(now: now, isPrivate: false, isProfileAccessible: { $0 == b }).map(\.profileID), [b])
        XCTAssertTrue(state.visible(now: now, isPrivate: true, isProfileAccessible: { _ in true }).isEmpty)
        state.removeProfiles([a])
        XCTAssertEqual(state.entries.map(\.profileID), [b])
    }

    func testExactExpiryAndLateImageClassificationCannotReviveRemovedData() {
        var state = ClipboardHistoryState()
        let image = state.insert(.image(Data([1])), profile: UUID(), temporary: true, now: now)
        let expired = now.addingTimeInterval(120)
        XCTAssertTrue(state.visible(now: expired, isPrivate: false, isProfileAccessible: { _ in true }).isEmpty)
        state.imageClassified(image.id, personal: false, now: expired)
        XCTAssertTrue(state.entries.isEmpty)
        let fresh = state.insert(.image(Data([2])), profile: nil, temporary: true, now: now)
        state.imageClassified(fresh.id, personal: nil, now: now)
        XCTAssertTrue(state.entries[0].isTemporary)
        state.imageClassified(fresh.id, personal: false, now: now)
        XCTAssertFalse(state.entries[0].isTemporary)
        state.remove(fresh.id)
        state.imageClassified(fresh.id, personal: false, now: now)
        XCTAssertTrue(state.entries.isEmpty)
    }

    func testEntryAndByteBudgetsEvictOldestAndClearRemovesEverything() {
        var state = ClipboardHistoryState()
        for index in 0..<51 { state.insert(.text(String(index)), profile: nil, temporary: false, now: now) }
        XCTAssertEqual(state.entries.count, 50)
        XCTAssertEqual(state.entries.last?.text, "1")
        state.clear()
        for index in 0..<4 {
            state.insert(
                .image(Data(repeating: UInt8(index), count: 16 * 1024 * 1024)), profile: nil, temporary: true, now: now)
        }
        XCTAssertEqual(state.entries.count, 3)
        XCTAssertEqual(state.entries.last?.content, .image(Data(repeating: 1, count: 16 * 1024 * 1024)))
        state.expire(now: now.addingTimeInterval(120))
        XCTAssertTrue(state.entries.isEmpty)
    }
}

final class LiveFolderRefreshPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1000)
    private func source(_ profile: UUID) -> LiveFolderSource {
        var source = LiveFolderSource(service: .github)
        source.profileID = profile
        return source
    }

    func testDueTimeForceAndPausedPreferences() throws {
        var policy = LiveFolderRefreshPolicy()
        let profile = UUID(), folder = UUID()
        var source = source(profile)
        var preferences = LiveFolderPreferences()
        XCTAssertNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: preferences, checked: now, force: false,
                now: now.addingTimeInterval(299)))
        let due = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: preferences, checked: now, force: false,
                now: now.addingTimeInterval(300)))
        XCTAssertTrue(policy.finish(due))
        source.paused = true
        preferences.automaticRefresh = false
        XCTAssertNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: preferences, checked: nil, force: false,
                now: now))
        XCTAssertNotNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: preferences, checked: now, force: true,
                now: now))
    }

    func testConnectionConcurrencyBackoffAndProfileIsolation() throws {
        var policy = LiveFolderRefreshPolicy()
        let profile = UUID(), other = UUID(), folder = UUID()
        let source = source(profile)
        let request = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: false,
                now: now))
        XCTAssertNil(
            policy.begin(
                folder: UUID(), profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        policy.rateLimited(request, now: now)
        XCTAssertTrue(policy.finish(request))
        XCTAssertNil(
            policy.begin(
                folder: UUID(), profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now.addingTimeInterval(899)))
        var otherSource = source
        otherSource.profileID = other
        XCTAssertNotNil(
            policy.begin(
                folder: UUID(), profile: other, source: otherSource, preferences: .init(), checked: nil, force: true,
                now: now))
        XCTAssertNotNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: false,
                now: now.addingTimeInterval(900)))
    }

    func testRemovingOrResettingAConnectionClearsOnlyItsOwnBackoff() throws {
        var policy = LiveFolderRefreshPolicy()
        let profile = UUID(), folder = UUID()
        let source = source(profile)
        let request = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        policy.rateLimited(request, now: now)
        policy.finish(request)
        policy.cancelConnection(profile: UUID(), connection: source.connectionID)
        XCTAssertNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        policy.cancelConnection(profile: profile, connection: source.connectionID)
        let reset = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        policy.rateLimited(reset, now: now)
        policy.cancel(folder)
        policy.retainConnections([])
        XCTAssertNotNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
    }

    func testOldRepliesAndConfigurationChangesCannotFinishOrPublishNewRequest() throws {
        var policy = LiveFolderRefreshPolicy()
        let profile = UUID(), folder = UUID()
        var source = source(profile)
        let old = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        source.revision = UUID()
        XCTAssertFalse(policy.accepts(old, profile: profile, source: source))
        policy.cancelConnection(profile: profile, connection: source.connectionID)
        let new = try XCTUnwrap(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
        policy.rateLimited(old, now: now)
        XCTAssertFalse(policy.finish(old))
        XCTAssertTrue(policy.accepts(new, profile: profile, source: source))
        XCTAssertFalse(policy.accepts(new, profile: UUID(), source: source))
        policy.cancelAll()
        XCTAssertFalse(policy.accepts(new, profile: profile, source: source))
        XCTAssertNotNil(
            policy.begin(
                folder: folder, profile: profile, source: source, preferences: .init(), checked: nil, force: true,
                now: now))
    }
}

final class LiveFolderIconPolicyTests: XCTestCase {
    func testEveryServiceHasAnOfflineIconAndOnlyItsOwnSiteSuppliesCachedArtwork() {
        XCTAssertEqual(LiveFolderService.github.iconSymbol, "github")
        XCTAssertEqual(LiveFolderService.feeds.iconSymbol, "rss")
        XCTAssertEqual(Set(LiveFolderService.allCases.map(\.iconSymbol)).count, LiveFolderService.allCases.count)
        let selfHosted = URL(string: "https://git.example.test/")!
        XCTAssertEqual(LiveFolderSource(service: .gitlab, site: selfHosted).iconURL, selfHosted)
        XCTAssertNil(LiveFolderSource(service: .feeds).iconURL)
        XCTAssertNil(LiveFolderSource(service: .jira).iconURL)
        XCTAssertEqual(LiveFolderSource(service: .linear).iconURL?.host, "linear.app")
    }
}
