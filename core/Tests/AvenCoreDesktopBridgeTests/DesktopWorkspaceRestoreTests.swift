import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWorkspaceRestoreTests: XCTestCase {
    private func file() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(Foundation.UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("Workspace.json")
    }

    func testDesktopReviewCancellationAndColdLaunch() throws {
        var generation: UInt64 = 0
        let destination = try file()
        var current = Workspace()
        current.spaces[0].name = "Original"
        try current.saveMobile(to: destination)
        let initial = try Data(contentsOf: destination)
        var backup = current
        backup.spaces[0].name = "Incoming"
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let tab = AvenTab(url: url)
        backup.spaces[0].tabs = [tab]
        backup.spaces[0].selectedTabID = tab.id
        backup.glances = [GlanceRecord(url: url, title: "Saved", profileID: current.profiles[0].id)]
        backup.preferences = BrowserPreferences()
        backup.preferences?.automaticSiteStyleUpdates = true
        backup.primaryWindowHidden = true
        var source = try WorkspaceSnapshot.export(backup)
        do {
            let owner = try DesktopWorkspace(path: destination.path)
            let capture = try XCTUnwrap(desktopWorkspaceExportCapture(Unmanaged.passUnretained(owner).toOpaque()))
            defer { desktopWorkspaceExportClose(capture) }
            let plan = try XCTUnwrap(
                source.withUnsafeBytes { bytes in
                    desktopRestorePreview(
                        capture, bytes.bindMemory(to: UInt8.self).baseAddress, Int32(bytes.count), nil
                    ) {
                        _, spaces, profiles, tabs, archives, matching, names in
                        XCTAssertEqual([spaces, profiles, tabs, archives, matching], [1, 1, 1, 1, 1])
                        XCTAssertEqual(String(cString: names), "Incoming")
                    }
                })
            defer { desktopRestoreClose(plan) }
            source.removeAll()
            XCTAssertEqual(desktopRestore(capture, 0, nil, &generation), 1)
            XCTAssertEqual(desktopRestore(capture, 1, plan, &generation), 2)
            XCTAssertEqual(desktopRestore(capture, 1, plan, &generation), 5)
            XCTAssertEqual(desktopRestore(capture, 2, nil, &generation), 1)
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: destination.appendingPathExtension("pending-restore").path))
            XCTAssertEqual(desktopRestore(capture, 1, plan, &generation), 2)
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].name, "Original")
            XCTAssertEqual(try Data(contentsOf: destination), initial)
            // A refused quit must leave this workspace usable until a real restart.
            current.spaces[0].name = "Latest before exit"
            try owner.file.save(current)
            XCTAssertTrue(WorkspaceFileMigration.recoveryFiles(for: destination).isEmpty)
        }
        do {
            let owner = try WorkspaceFile(path: destination.path)
            let restored = try owner.load(applyPendingRestore: true)
            XCTAssertEqual(restored.spaces[0].name, "Incoming")
            XCTAssertNil(restored.spaces[0].selectedTabID)
            XCTAssertNil(restored.primaryWindowHidden)
            XCTAssertEqual(restored.archivedTabs?.first?.tab.title, "Saved")
            XCTAssertNil(restored.glances)
            XCTAssertEqual(restored.preferences?.automaticSiteStyleUpdates, false)
            XCTAssertEqual(
                try owner.restore.perform(0, file: destination, current: restored, plan: nil, observed: &generation),
                .idle)
        }
        let reloaded = try WorkspaceFile(path: destination.path).load(applyPendingRestore: true)
        XCTAssertEqual(reloaded.spaces[0].name, "Incoming")
        let recovery = WorkspaceFileMigration.recoveryFiles(for: destination)
        XCTAssertEqual(recovery.count, 1)
        XCTAssertEqual(try Workspace.loadMobile(from: XCTUnwrap(recovery.first)).spaces[0].name, "Latest before exit")
    }

    func testInvalidOrBlockedRestoreCanBeCancelledWithoutWritingCurrentFile() throws {
        var generation: UInt64 = 0
        let destination = try file()
        let current = Workspace()
        try current.saveMobile(to: destination)
        let original = try Data(contentsOf: destination)
        let bad = Data("invalid".utf8)
        XCTAssertThrowsError(try DesktopRestorePlan(bytes: bad, current: current, file: destination))
        let staged = destination.appendingPathExtension("pending-restore")
        let owner = try WorkspaceFile(path: destination.path)
        for bytes in [bad, try WorkspaceSnapshot.export(Workspace())] {
            try bytes.write(to: staged)
            let directory = WorkspaceRestorePolicy.recoveryDirectory(for: destination)
            if bytes != bad { try Data().write(to: directory) }
            _ = try owner.load(applyPendingRestore: true)
            XCTAssertEqual(try Data(contentsOf: destination), original)
            XCTAssertEqual(try Data(contentsOf: staged), bytes)
            XCTAssertEqual(
                try owner.restore.perform(0, file: destination, current: current, plan: nil, observed: &generation),
                .failed)
            XCTAssertEqual(
                try owner.restore.perform(2, file: destination, current: current, plan: nil, observed: &generation),
                .idle)
        }
    }

    func testTwoSettingsSnapshotsCannotCancelAReplacementOrScheduleAStaleReview() throws {
        let destination = try file()
        // Windows runners may already use short names in their temporary
        // path. Exercise an alias explicitly on hosts without that convention.
        #if os(Windows)
            let opened = destination
        #else
            let folder = destination.deletingLastPathComponent()
            let alias = try file().deletingLastPathComponent().appendingPathComponent("alias")
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: folder)
            let opened = alias.appendingPathComponent(destination.lastPathComponent)
        #endif
        let owner = try DesktopWorkspace(path: opened.path)
        defer { withExtendedLifetime(owner) {} }
        let workspace = try XCTUnwrap(owner.rawSnapshot)
        let handle = Unmanaged.passUnretained(owner).toOpaque()
        let first = try XCTUnwrap(desktopWorkspaceExportCapture(handle))
        defer { desktopWorkspaceExportClose(first) }
        let second = try XCTUnwrap(desktopWorkspaceExportCapture(handle))
        defer { desktopWorkspaceExportClose(second) }
        var a: UInt64 = 0
        var b: UInt64 = 0
        XCTAssertEqual(desktopRestore(first, 0, nil, &a), 1)
        XCTAssertEqual(desktopRestore(second, 0, nil, &b), 1)
        // Review through the Settings bridge so that staging uses the
        // same workspace identity even when the caller used an alias.
        let source = try WorkspaceSnapshot.export(workspace)
        let raw = try XCTUnwrap(
            source.withUnsafeBytes { bytes in
                desktopRestorePreview(
                    first, bytes.bindMemory(to: UInt8.self).baseAddress, Int32(bytes.count), nil
                ) { _, _, _, _, _, _, _ in }
            })
        defer { desktopRestoreClose(raw) }
        let plan = Unmanaged<DesktopRestorePlan>.fromOpaque(raw).takeUnretainedValue()
        XCTAssertEqual(plan.destination, owner.file.url)
        XCTAssertEqual(desktopRestore(first, 1, raw, &a), 2)
        XCTAssertEqual(desktopRestore(second, 1, raw, &b), 5)
        XCTAssertEqual(desktopRestore(second, 0, nil, &b), 2)
        XCTAssertEqual(desktopRestore(second, 2, nil, &b), 1)
        // Even scheduling the same bytes creates a new plan.
        XCTAssertEqual(desktopRestore(second, 1, raw, &b), 2)
        XCTAssertEqual(desktopRestore(first, 2, nil, &a), 5)
        let staged = destination.appendingPathExtension("pending-restore")
        XCTAssertEqual(try Data(contentsOf: staged), plan.data)
        XCTAssertEqual(desktopRestore(first, 0, nil, &a), 2)
        XCTAssertEqual(desktopRestore(first, 2, nil, &a), 1)
        XCTAssertEqual(desktopRestore(second, 1, raw, &b), 5)
        XCTAssertEqual(desktopRestore(second, 0, nil, &b), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    func testOversizedEncodedRecoveryPreservesOriginalAndPendingRestore() throws {
        let destination = try file()
        var current = Workspace()
        try current.saveMobile(to: destination)
        let original = try Data(contentsOf: destination)
        let staged = destination.appendingPathExtension("pending-restore")
        let backup = try WorkspaceSnapshot.export(Workspace())
        try backup.write(to: staged)
        // Simulate an expanded in-memory workspace. Each control character
        // becomes six bytes in JSON, above the limit only after encoding.
        current.spaces[0].name = String(repeating: "\u{1}", count: WorkspaceRestorePolicy.maximumBackupSize / 6 + 1)
        let queue = DesktopRestoreQueue()
        XCTAssertNil(queue.consume(file: destination, current: current))
        XCTAssertEqual(try Data(contentsOf: destination), original)
        XCTAssertEqual(try Data(contentsOf: staged), backup)
        XCTAssertTrue(WorkspaceFileMigration.recoveryFiles(for: destination).isEmpty)
    }

    func testFailedPublicationKeepsOriginalAndCompletedRecovery() throws {
        let destination = try file()
        let current = Workspace()
        try current.saveMobile(to: destination)
        let original = try Data(contentsOf: destination)
        XCTAssertThrowsError(
            try WorkspaceFileMigration.apply(
                .restore(Workspace()), current: current, file: destination, canSave: true,
                publishRestore: { _ in
                    XCTAssertEqual(WorkspaceFileMigration.recoveryFiles(for: destination).count, 1)
                    throw WorkspaceStatus.ioError
                }))
        XCTAssertEqual(try Data(contentsOf: destination), original)
        let recovery = try XCTUnwrap(WorkspaceFileMigration.recoveryFiles(for: destination).first)
        XCTAssertEqual(try Workspace.loadMobile(from: recovery), current)
    }

    func testLinkedRecoveryDirectoryDoesNotReceiveWorkspaceData() throws {
        var generation: UInt64 = 0
        let destination = try file()
        let original = Workspace()
        try original.saveMobile(to: destination)
        let data = try Data(contentsOf: destination)
        let unrelated = try file().deletingLastPathComponent()
        let backup = WorkspaceRestorePolicy.recoveryDirectory(for: destination)
        #if os(Windows)
            do {
                try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: unrelated)
            } catch { throw XCTSkip("Windows requires permission for fixture symlinks") }
        #else
            try FileManager.default.createSymbolicLink(at: backup, withDestinationURL: unrelated)
        #endif
        try WorkspaceSnapshot.export(Workspace()).write(to: destination.appendingPathExtension("pending-restore"))
        let owner = try WorkspaceFile(path: destination.path)
        _ = try owner.load(applyPendingRestore: true)
        XCTAssertEqual(try Data(contentsOf: destination), data)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: unrelated.path).isEmpty)
        XCTAssertEqual(
            try owner.restore.perform(0, file: destination, current: original, plan: nil, observed: &generation),
            .failed)
    }

    func testStaleDestinationAndProtectedWorkspacesCannotBeReplaced() throws {
        var generation: UInt64 = 0
        let destination = try file()
        var current = Workspace()
        let plan = try DesktopRestorePlan(bytes: WorkspaceSnapshot.export(current), current: current, file: destination)
        let queue = DesktopRestoreQueue()
        XCTAssertEqual(
            try queue.perform(0, file: destination, current: current, plan: nil, observed: &generation), .idle)
        XCTAssertEqual(
            try queue.perform(1, file: destination, current: Workspace(), plan: plan, observed: &generation), .stale)
        XCTAssertTrue(
            current.setSpaceProtection(.password, space: current.spaces[0].id, profile: current.profiles[0].id))
        XCTAssertEqual(
            try queue.perform(1, file: destination, current: current, plan: plan, observed: &generation), .protected)
        XCTAssertThrowsError(
            try DesktopRestorePlan(bytes: JSONEncoder().encode(current), current: current, file: destination))
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destination.appendingPathExtension("pending-restore").path))
    }
}
