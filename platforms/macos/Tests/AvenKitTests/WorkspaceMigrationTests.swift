import XCTest

@testable import AvenKit

final class WorkspaceMigrationTests: XCTestCase {
    func testSafariArchiveReadsOnlyBookmarkHTML() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <DL><DT><H3>Reading List</H3><DL>
        <DT><A HREF="https://reading.example/">A saved article</A>
        </DL></DL>
        """.write(to: directory.appendingPathComponent("Lesezeichen.html"), atomically: true, encoding: .utf8)
        try """
        <DL><DT><A HREF="https://ignored.example/">A non-bookmark archive member</A></DL>
        """.write(to: directory.appendingPathComponent("Passwords.csv"), atomically: true, encoding: .utf8)

        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = directory
        zip.arguments = ["-q", "Safari.zip", "Lesezeichen.html", "Passwords.csv"]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)

        let bookmarks = try BookmarkImport(file: directory.appendingPathComponent("Safari.zip"))
        var space = Workspace().spaces[0]
        XCTAssertEqual(bookmarks.addPins(to: &space).pins, 1)
        XCTAssertEqual(space.folders.first?.name, "Reading List")
        XCTAssertEqual(space.folders.first?.collapsed, true)
        XCTAssertEqual(space.tabs.first?.url.host, "reading.example")
    }

    @MainActor
    func testOnboardingResumesUntilCompletedAndSkipsExistingWorkspaces() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let fresh = AvenStore(engine: nil, stateURL: state)
        XCTAssertEqual(fresh.workspace.onboardingPending, true)
        fresh.prepareOnboardingIntro()
        XCTAssertTrue(fresh.onboardingIntroPresented)
        fresh.shutdown()

        let resumed = AvenStore(engine: nil, stateURL: state)
        XCTAssertEqual(resumed.workspace.onboardingPending, true)
        resumed.prepareOnboardingIntro()
        XCTAssertFalse(resumed.onboardingIntroPresented)
        try resumed.completeOnboarding()
        resumed.shutdown()

        let completed = AvenStore(engine: nil, stateURL: state)
        XCTAssertNil(completed.workspace.onboardingPending)
        completed.shutdown()

        try Workspace().save(to: state)
        let legacy = AvenStore(engine: nil, stateURL: state)
        XCTAssertNil(legacy.workspace.onboardingPending)
        legacy.shutdown()

        try Data("invalid".utf8).write(to: state)
        let invalid = AvenStore(engine: nil, stateURL: state)
        XCTAssertNil(invalid.workspace.onboardingPending)
        XCTAssertNotNil(invalid.error)
        invalid.shutdown()
    }

    @MainActor
    func testBookmarkHTMLAddsPinsToChosenSpaceAndIsSafeToRetry() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("bookmarks.html")
        try """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
        <DL><p>
          <DT><H3>Work &amp; Study</H3>
          <DL><p>
            <DT><A HREF="https://example.com/page?one=1&amp;two=2">Caf&eacute;</A>
            <DT><H3>Reading</H3>
            <DL><p><DT><A HREF="https://example.com/read">Read</A></DL><p>
          </DL><p>
          <DT><A HREF="https://EXAMPLE.com:443">Duplicate</A>
          <DT><A HREF="javascript:alert(1)">Bookmarklet</A>
          <DT><A HREF="file:///local">Local file</A>
          <DT><A HREF="https://user:pass@example.com/">Credential-bearing URL</A>
          <SCRIPT><A HREF="https://example.com/ignored">Ignored</A></SCRIPT>
        </DL><p>
        """.write(to: file, atomically: true, encoding: .utf8)
        let state = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let original = workspace.selectedSpaceID
        var destination = AvenSpace(name: "Work", profileID: workspace.profiles[0].id)
        let existingFolder = AvenFolder(name: "Work & Study")
        destination.folders.append(existingFolder)
        destination.tabs.append(AvenTab(url: try XCTUnwrap(URL(string: "https://example.com/")), pinned: true))
        workspace.spaces.append(destination)
        try workspace.save(to: state)

        let store = AvenStore(engine: nil, stateURL: state)
        defer { store.shutdown() }
        let bookmarks = try BookmarkImport(file: file)
        let preview = bookmarks.preview(in: destination)
        XCTAssertEqual(preview.pins, 2)
        XCTAssertEqual(preview.folders, 1)
        XCTAssertEqual(preview.reusedFolders, 1)
        XCTAssertEqual(preview.duplicates, 1)
        XCTAssertEqual(preview.skipped, 3)
        XCTAssertTrue(preview.flattened)
        XCTAssertEqual(try store.importBookmarks(bookmarks, into: destination.id), preview)

        let imported = try XCTUnwrap(Workspace.load(from: state).spaces.last)
        XCTAssertEqual(imported.tabs[1].title, "Café")
        XCTAssertEqual(imported.tabs[1].url.query, "one=1&two=2")
        XCTAssertEqual(imported.tabs[1].folderID, existingFolder.id)
        XCTAssertEqual(imported.folders.last?.name, "Work & Study › Reading")
        XCTAssertEqual(imported.folders.map(\.collapsed), [false, true])
        XCTAssertEqual(store.workspace.selectedSpaceID, original)
        XCTAssertTrue(store.pages.isEmpty)
        XCTAssertEqual(try store.importBookmarks(bookmarks, into: destination.id).pins, 0)
        XCTAssertEqual(store.workspace.spaces.last?.tabs.count, 3)
    }

    func testMarkdownKeepsHeadingsAndSkipsFencedExamples() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Arc Data Export.md")
        try """
        # Arc Data Export
        ## Personal
        - [A **named** link](https://example.com/one)
        ### Reading
        - https://example.com/two
        - [Mail](mailto:example@example.com)
        ```md
        [Example](https://example.com/ignored)
        ```
        """.write(to: file, atomically: true, encoding: .utf8)
        let bookmarks = try BookmarkImport(file: file)
        var space = Workspace().spaces[0]
        let summary = bookmarks.addPins(to: &space)
        XCTAssertEqual(summary.pins, 2)
        XCTAssertEqual(summary.skipped, 1)
        XCTAssertEqual(space.tabs.first?.title, "A named link")
        XCTAssertEqual(space.folders.map(\.name), ["Personal", "Personal › Reading"])
        XCTAssertTrue(space.folders.allSatisfy(\.collapsed))
    }

    func testBookmarkImportRejectsExternalEntityDeclarations() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("bookmarks.html")
        try """
        <!DOCTYPE NETSCAPE-Bookmark-file-1>
        <!DOCTYPE html [<!ENTITY external SYSTEM "file:///private/var/example">]>
        <DL><DT><A HREF="https://example.test/">&external;</A></DL>
        """.write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try BookmarkImport(file: file))
    }

    @MainActor
    func testRestoreCanBeCancelledAndPreservesLatestWorkspaceBeforeApplying() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let source = directory.appendingPathComponent("Backup.json")
        var backup = Workspace()
        let address = try XCTUnwrap(URL(string: "https://example.com/"))
        let tab = AvenTab(url: address)
        backup.spaces[0].name = "Recovered"
        backup.spaces[0].tabs = [tab]
        backup.spaces[0].selectedTabID = tab.id
        var backupPreferences = BrowserPreferences()
        backupPreferences.automaticSiteStyleUpdates = true
        backup.preferences = backupPreferences
        backup.glances = [GlanceRecord(url: address, title: "Glance link", profileID: backup.profiles[0].id)]
        try backup.save(to: source)
        var current = Workspace()
        current.preferences = backupPreferences
        try current.save(to: state)
        let store = AvenStore(engine: nil, stateURL: state)
        try store.scheduleWorkspaceRestore(WorkspaceRestore.readBackup(source))
        XCTAssertTrue(store.workspaceRestoreScheduled)
        XCTAssertEqual(try Workspace.load(from: state), current)
        try store.cancelWorkspaceRestore()
        XCTAssertFalse(store.workspaceRestoreScheduled)
        XCTAssertFalse(FileManager.default.fileExists(atPath: WorkspaceRestore.pendingURL(for: state).path))
        try store.scheduleWorkspaceRestore(backup)
        XCTAssertThrowsError(try store.scheduleWorkspaceRestore(backup))
        var latest = current
        latest.spaces[0].name = "Changed after scheduling"
        latest.preferences?.automaticSiteStyleUpdates = false
        try latest.save(to: state)
        store.shutdown()

        let reopened = AvenStore(engine: nil, stateURL: state)
        defer { reopened.shutdown() }
        XCTAssertFalse(reopened.workspaceRestoreScheduled)
        XCTAssertEqual(reopened.space.name, "Recovered")
        XCTAssertEqual(reopened.space.tabs.map(\.id), [tab.id])
        XCTAssertNil(reopened.selectedTab)
        XCTAssertNil(reopened.workspace.glances)
        XCTAssertFalse(reopened.preferences.automaticSiteStyleUpdates)
        XCTAssertEqual(reopened.workspace.archivedTabs?.first?.tab.title, "Glance link")
        XCTAssertEqual(try WorkspaceRestore.readBackup(source), backup)
        let recovery = try FileManager.default.contentsOfDirectory(
            at: WorkspaceRestore.recoveryDirectory(for: state), includingPropertiesForKeys: nil)
        XCTAssertEqual(recovery.count, 1)
        XCTAssertEqual(try WorkspaceRestore.readBackup(XCTUnwrap(recovery.first)), latest)
    }

    func testInvalidPendingBackupCannotReplaceCurrentWorkspace() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let state = directory.appendingPathComponent("workspace.json")
        let current = Workspace()
        try current.save(to: state)
        let pending = WorkspaceRestore.pendingURL(for: state)
        try "{}".write(to: pending, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try WorkspaceRestore.apply(to: state))
        XCTAssertEqual(try Workspace.load(from: state), current)
        XCTAssertTrue(FileManager.default.fileExists(atPath: pending.path))
    }

    private func makeDirectory() throws -> URL {
        let root =
            ProcessInfo.processInfo.environment["AVEN_TEST_SCRATCH"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let url = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
