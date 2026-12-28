import AvenCore
import Foundation
import XCTest

final class WorkspaceFileMigrationTests: XCTestCase {
    func testRestoreSavesRecoveryBeforeReplacingAndDoesNotImportConsent() throws {
        let file = try workspaceFile()
        var current = Workspace()
        current.spaces[0].name = "Existing Space"
        current.preferences = BrowserPreferences()
        try current.saveMobile(to: file)
        var candidate = Workspace()
        candidate.preferences = BrowserPreferences()
        candidate.preferences?.automaticSiteStyleUpdates = true
        candidate.spaces[0].name = "Imported Space"
        candidate.primaryWindowHidden = true
        candidate.onboardingPending = true
        candidate.onboardingIntroSeen = true
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://name:secret@example.test/")))
        candidate.spaces[0].tabs = [tab]
        candidate.spaces[0].selectedTabID = tab.id

        let result = try WorkspaceFileMigration.apply(.restore(candidate), current: current, file: file, canSave: true)
        guard case .restored(let recovery) = result.outcome else { return XCTFail("Expected a recovery backup") }
        XCTAssertEqual(try Workspace.loadMobile(from: recovery).spaces[0].name, "Existing Space")
        XCTAssertEqual(
            WorkspaceFileMigration.recoveryFiles(for: file).map(\.lastPathComponent), [recovery.lastPathComponent])
        let restored = try Workspace.loadMobile(from: file)
        XCTAssertEqual(restored, result.workspace)
        XCTAssertNil(restored.primaryWindowHidden)
        XCTAssertNil(restored.onboardingPending)
        XCTAssertNil(restored.onboardingIntroSeen)
        XCTAssertEqual(restored.spaces[0].name, "Imported Space")
        XCTAssertEqual(restored.spaces[0].tabs[0].url.absoluteString, "https://example.test/")
        XCTAssertNil(restored.spaces[0].selectedTabID)
        XCTAssertEqual(restored.preferences?.automaticSiteStyleUpdates, false)
    }

    func testRestoreDuringPendingSetupKeepsLocalIntroProgress() throws {
        let file = try workspaceFile()
        var current = Workspace()
        current.onboardingPending = true
        current.onboardingIntroSeen = true
        try current.saveMobile(to: file)
        var backup = Workspace()
        backup.spaces[0].name = "Imported Space"

        _ = try WorkspaceFileMigration.apply(.restore(backup), current: current, file: file, canSave: true)
        let restored = try Workspace.loadMobile(from: file)
        XCTAssertEqual(restored.spaces[0].name, "Imported Space")
        XCTAssertEqual(restored.onboardingPending, true)
        XCTAssertEqual(restored.onboardingIntroSeen, true)
    }

    func testInvalidRestoreAndRecoveryWriteFailureLeaveExistingWorkspaceIntact() throws {
        let file = try workspaceFile()
        let current = Workspace()
        try current.saveMobile(to: file)
        let raw = try Data(contentsOf: file)
        var invalid = Workspace()
        invalid.spaces = []
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(invalid), current: current, file: file, canSave: true))
        XCTAssertEqual(try Data(contentsOf: file), raw)

        let directory = file.deletingLastPathComponent().appendingPathComponent("Workspace Backups")
        try Data().write(to: directory)
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(Workspace()), current: current, file: file, canSave: true))
        XCTAssertEqual(try Data(contentsOf: file), raw)
    }

    func testRestorePreservesRawUnreadableWorkspaceBeforeRecovery() throws {
        let file = try workspaceFile()
        let raw = Data("Unrecognized workspace format".utf8)
        try raw.write(to: file)
        let result = try WorkspaceFileMigration.apply(
            .restore(Workspace()), current: Workspace(), file: file, canSave: false)
        guard case .restored(let recovery) = result.outcome else { return XCTFail("Expected a recovery backup") }
        XCTAssertEqual(try Data(contentsOf: recovery), raw)
        XCTAssertNoThrow(try Workspace.loadMobile(from: file))
    }

    func testRestoreRejectsOnlyTheReservedCookieProfileBeforeWriting() throws {
        let file = try workspaceFile()
        let current = Workspace()
        try current.saveMobile(to: file)
        let original = try Data(contentsOf: file)
        let candidate = Workspace()
        let reserved = try XCTUnwrap(candidate.profiles.first?.id)
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(candidate), current: current, file: file, canSave: true, reservedProfiles: [reserved]))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertTrue(WorkspaceFileMigration.recoveryFiles(for: file).isEmpty)
        let allowed = try WorkspaceFileMigration.apply(
            .restore(candidate), current: current, file: file, canSave: true, reservedProfiles: [UUID()])
        XCTAssertEqual(allowed.workspace.profiles.map(\.id), [reserved])
    }

    func testRestoreProtectsQueuedUnpublishedAndUnresolvedPublishedCookieProfiles() throws {
        let file = try workspaceFile()
        let current = Workspace()
        let published = try XCTUnwrap(current.profiles.first)
        try current.saveMobile(to: file)
        let original = try Data(contentsOf: file)
        let first = AvenProfile(name: "First staged profile")
        let second = AvenProfile(name: "Queued staged profile")
        var candidate = Workspace()
        candidate.profiles.append(second)
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(candidate), current: current, file: file, canSave: true,
                reservedProfiles: [first.id], pendingCookieProfiles: [first.id, second.id]))
        let unrelated = Workspace()
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(unrelated), current: current, file: file, canSave: true,
                pendingCookieProfiles: [published.id, first.id, second.id]))
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertTrue(WorkspaceFileMigration.recoveryFiles(for: file).isEmpty)
        let keepsPublished = try WorkspaceFileMigration.apply(
            .restore(current), current: current, file: file, canSave: true,
            pendingCookieProfiles: [published.id, first.id, second.id])
        XCTAssertEqual(keepsPublished.workspace.profiles.map(\.id), [published.id])
        let allowsUnrelated = try WorkspaceFileMigration.apply(
            .restore(unrelated), current: current, file: file, canSave: true,
            pendingCookieProfiles: [first.id, second.id])
        XCTAssertEqual(allowsUnrelated.workspace.profiles.map(\.id), unrelated.profiles.map(\.id))
    }

    func testAmbiguousPublishingMarkerCannotDiscardAfterAnUnrelatedRestore() throws {
        let file = try workspaceFile()
        let orphan = UUID()
        let marker = WorkspaceFileMigration.CookieProfileMarker.publishing
        XCTAssertFalse(marker.permitsDiscard(orphan, in: nil))
        try Data("Unreadable workspace".utf8).write(to: file)
        let unrelated = Workspace()
        _ = try WorkspaceFileMigration.apply(
            .restore(unrelated), current: Workspace(), file: file, canSave: false, pendingCookieProfiles: [orphan])
        let reopened = try Workspace.loadMobile(from: file)
        XCTAssertFalse(marker.permitsDiscard(orphan, in: reopened))
        XCTAssertTrue(WorkspaceFileMigration.CookieProfileMarker.staged.permitsDiscard(orphan, in: reopened))
    }

    func testBookmarksAreScopedToDestinationAndDeduplicated() throws {
        let file = try workspaceFile()
        var current = Workspace()
        let profile = current.profiles[0].id
        let selected = current.selectedSpaceID
        let target = try XCTUnwrap(current.addSpace(name: "Imported", profileID: profile, isPrivate: false))
        try current.saveMobile(to: file)
        let bookmarks = try BookmarkImport { collect in
            try collect("https://example.test", "Example", ["Work", "Links"])
            try collect("https://example.test/", "Duplicate", ["Work", "Links"])
            try collect("https://example.test/", "Loose", [])
            try collect("javascript:alert(1)", "Unsupported", [])
        }

        let change = WorkspaceFileMigration.Change.bookmarks(bookmarks, space: target)
        let result = try WorkspaceFileMigration.apply(change, current: current, file: file, canSave: true)
        guard case .bookmarks(let summary) = result.outcome else { return XCTFail("Expected an import summary") }
        XCTAssertEqual(summary.pins, 2)
        XCTAssertEqual(summary.duplicates, 1)
        XCTAssertEqual(summary.skipped, 1)
        XCTAssertTrue(summary.hasNestedFolders)
        XCTAssertEqual(result.workspace.selectedSpaceID, selected)
        let updated = try Workspace.loadMobile(from: file)
        XCTAssertTrue(updated.spaces[0].tabs.isEmpty)
        XCTAssertEqual(updated.spaces[1].tabs.map(\.displayTitle), ["Example", "Loose"])
        XCTAssertEqual(updated.spaces[1].folders.map(\.name), ["Work", "Links"])
        let noChange = try WorkspaceFileMigration.apply(change, current: updated, file: file, canSave: true)
        guard case .bookmarks(let repeatSummary) = noChange.outcome else {
            return XCTFail("Expected an import summary")
        }
        XCTAssertEqual(repeatSummary.pins, 0)
        XCTAssertEqual(repeatSummary.duplicates, 3)
        XCTAssertEqual(noChange.workspace, updated)
    }

    private func workspaceFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("workspace.json")
    }
}
