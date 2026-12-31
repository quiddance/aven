import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopLibraryArchiveTests: XCTestCase {
    private typealias Archive = DesktopLibraryArchive
    private let window = UUID()
    private let presentation = UUID()
    private var state = Workspace()

    private var profile: UUID { state.spaces[0].profileID }
    private var space: UUID { state.spaces[0].id }

    private func record(_ title: String, _ address: String = "https://archive.invalid/path") throws -> ArchivedTab {
        let tab = AvenTab(url: try XCTUnwrap(URL(string: address)), title: title)
        return ArchivedTab(tab: tab, spaceID: space, profileID: profile)
    }

    private func project(
        _ query: String = "", owner: UUID? = nil, selected: UUID? = nil, isPrivate: Bool = false,
        revision: UInt64 = 1, access: UInt64 = 0, lifetime: UUID? = nil
    ) -> Archive? {
        Archive(
            workspace: state,
            scope: .init(
                window: owner ?? window, space: space, profile: selected ?? profile, isPrivate: isPrivate,
                presentation: lifetime ?? presentation),
            query: query, revision: revision, accessRevision: access)
    }

    func testFilteredArchiveProjectionSample() throws {
        let sample = ProcessInfo.processInfo.environment["AVEN_ARCHIVE_SAMPLE"] == "1"
        let size = sample ? 2000 : 20
        let url = try XCTUnwrap(URL(string: "https://archive.invalid/path"))
        let live = (0..<size).map { AvenTab(url: url, title: "Live \($0)") }
        state.spaces[0].tabs = live
        state.spaces[0].selectedTabID = live[0].id
        state.archivedTabs = try (0..<size).map { try record($0.isMultiple(of: 100) ? "Needle" : "Other") }
        for mode in [Archive.Profiles.selected, .allEligible] {
            let scope = Archive.Scope(
                window: window, space: space, profile: profile, isPrivate: false,
                presentation: presentation, profiles: mode)
            func count() -> Int? {
                Archive(workspace: state, scope: scope, query: "needle", revision: 1, accessRevision: 0)?.rows.count
            }
            XCTAssertEqual(count(), sample ? 20 : 1)
            guard sample else { continue }
            for _ in 0..<5 {
                let start = DispatchTime.now().uptimeNanoseconds
                let matches = count()
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(matches, 20)
                print("Archive projection \(mode) 2000 live 2000 archived 20 matches \(elapsed) ns")
            }
        }
    }

    func testIndexedStatusMatchesSingleRecordChecksAcrossSnapshots() throws {
        let available = try record("Available")
        let live = try record("Live")
        let hidden = try record("Hidden collision")
        let unsupported = try record("Internal", "chrome://settings")
        var mismatch = try record("Wrong profile")
        mismatch.tab.profileID = UUID()
        let records = [available, live, hidden, unsupported, mismatch]
        func statuses(_ snapshot: Workspace) -> [WorkspaceStatus] {
            let indexed = snapshot.withArchiveRestoreStatus { lookup in records.map(lookup) }
            XCTAssertEqual(indexed, records.map { snapshot.archiveRestoreStatus($0) })
            return indexed
        }
        XCTAssertEqual(statuses(state), [.ok, .ok, .ok, .unsupported, .invalid])
        let secret = AvenProfile(name: "Hidden")
        state.profiles.append(secret)
        var locked = AvenSpace(name: "Locked", profileID: secret.id)
        locked.protection = .init(method: .password)
        locked.tabs = [hidden.tab]
        var other = AvenSpace(name: "Other", profileID: profile)
        other.tabs = [available.tab, live.tab, live.tab]
        state.spaces += [other, locked]
        let privateRecord = ArchivedTab(tab: try record("Private").tab, spaceID: locked.id, profileID: secret.id)
        state.archivedTabs = records + [privateRecord]
        XCTAssertEqual(statuses(state), [.invalid, .invalid, .invalid, .unsupported, .invalid])
        XCTAssertEqual(
            statuses(state.hidingLockedSpaces([locked.id])), [.invalid, .invalid, .ok, .unsupported, .invalid])
        XCTAssertEqual(project()?.rows.map(\.id), [unsupported.id])
        let scope = Archive.Scope(
            window: window, space: space, profile: profile, isPrivate: false,
            presentation: presentation, profiles: .allEligible)
        let shown = try XCTUnwrap(Archive(workspace: state, scope: scope, query: "", revision: 1, accessRevision: 0))
        XCTAssertEqual(shown.rows.map(\.id), [unsupported.id, hidden.id])
        XCTAssertNil(shown.validate(hidden.id, against: shown, rawWorkspace: state))
        XCTAssertThrowsError(try state.restoreDesktopArchive(hidden.id, in: hidden.profileID)) {
            XCTAssertEqual($0 as? WorkspaceStatus, .invalid)
        }
        state.spaces.removeLast(2)
        XCTAssertEqual(statuses(state), [.ok, .ok, .ok, .unsupported, .invalid])
        XCTAssertEqual(project()?.rows.map(\.id), [unsupported.id, hidden.id, live.id, available.id])
    }

    func testLiveChildRejectsInvisibleEditsAndRetirement() throws {
        let item = try record("Example")
        state.archivedTabs = [item]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(state).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let scope = Archive.Scope(
            window: child.id, space: space, profile: profile, isPrivate: false, presentation: presentation)
        func read() -> Archive? { owner.libraryArchive(in: scope, query: "") }
        func resolve(_ shown: Archive) -> Archive.Restore? {
            owner.libraryArchiveRestore(item.id, from: shown, in: scope, query: "")
        }
        let shown = try XCTUnwrap(read())
        XCTAssertEqual(resolve(shown)?.window, child.id)
        let replacement = try XCTUnwrap(URL(string: "https://archive.invalid/other"))
        try owner.mutate { workspace in
            var changed = item
            changed.tab.url = replacement
            workspace.archivedTabs = [changed]
        }
        let current = try XCTUnwrap(read())
        XCTAssertEqual(shown.rows, current.rows)
        XCTAssertNil(resolve(shown))
        XCTAssertEqual(resolve(current)?.record, item.id)
        let before = try Data(contentsOf: file)
        owner.protectedAccessChanged()
        XCTAssertNil(resolve(current))
        let refreshed = try XCTUnwrap(read())
        XCTAssertEqual(resolve(refreshed)?.profile, profile)
        owner.closeRegularWindow(child.id)
        XCTAssertNil(read())
        XCTAssertNil(resolve(refreshed))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testReverseInsertionSearchAndDuplicateAddresses() throws {
        var a = try record("First")
        let b = try record("Second")
        a.closedAt = b.closedAt.addingTimeInterval(60)
        state.archivedTabs = [a, b]
        XCTAssertEqual(project()?.rows.map(\.id), [b.id, a.id])
        XCTAssertEqual(project("PaTh")?.rows.map(\.id), [b.id, a.id])
        XCTAssertEqual(project("fiRSt")?.rows.map(\.id), [a.id])
        XCTAssertEqual(project("missing")?.rows, [])
        let displayed = try XCTUnwrap(project())
        let first = try XCTUnwrap(displayed.rows.first)
        XCTAssertEqual(first.host, "archive.invalid")
        XCTAssertEqual(first.closedAt, b.closedAt)
        XCTAssertEqual(
            displayed.validate(b.id, against: try XCTUnwrap(project())),
            .init(window: window, profile: profile, record: b.id))
        XCTAssertEqual(state.archivedTabs?.count, 2)
    }

    func testActiveTabProfileAndMissingOrChangedOwners() throws {
        let other = AvenProfile(name: "Other")
        state.profiles.append(other)
        let regular = try record("Standard")
        var second = try record("Another")
        second.profileID = other.id
        second.tab.profileID = other.id
        state.archivedTabs = [regular, second]
        let original = try XCTUnwrap(project())
        XCTAssertEqual(original.rows.map(\.id), [regular.id])
        XCTAssertEqual(project("Another")?.rows, [])
        XCTAssertNil(project(selected: other.id))
        var tab = try record("Active").tab
        tab.profileID = other.id
        state.spaces[0].tabs = [tab]
        state.spaces[0].selectedTabID = tab.id
        XCTAssertNil(project())
        let switched = try XCTUnwrap(project(selected: other.id))
        XCTAssertEqual(switched.rows.map(\.id), [second.id])
        XCTAssertNil(original.validate(regular.id, against: switched))
        XCTAssertNil(switched.validate(regular.id, against: switched))
        state.profiles.removeLast()
        XCTAssertNil(project(selected: other.id))
        state.spaces[0].selectedTabID = UUID()
        XCTAssertNil(project())
    }

    func testRejectPrivateProtectedAndUnavailableScopes() throws {
        XCTAssertNil(project(isPrivate: true))
        var hidden = AvenSpace(name: "Hidden", profileID: AvenProfile(name: "Protected").id)
        hidden.protection = .init(method: .password)
        state.spaces.append(hidden)
        var item = try record("Hidden")
        item.spaceID = hidden.id
        state.archivedTabs = [item]
        XCTAssertEqual(project("Hidden")?.rows, [])
        state.spaces[0].protection = .init(method: .password)
        XCTAssertNil(project())
        state.selectedSpaceID = UUID()
        XCTAssertNil(project())
    }

    func testRejectStaleRestoreEvenWhenRowLooksUnchanged() throws {
        let item = try record("Original")
        state.archivedTabs = [item]
        let shown = try XCTUnwrap(project())
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project(owner: UUID()))))
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project(lifetime: UUID()))))
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project(access: 1))))
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project("missing"))))
        state.archivedTabs?[0].tab.url = try XCTUnwrap(URL(string: "https://archive.invalid/replaced"))
        let changed = try XCTUnwrap(project(revision: 2))
        XCTAssertEqual(changed.rows, shown.rows)
        XCTAssertNil(shown.validate(item.id, against: changed))
        state.archivedTabs?[0].tab.title = "Renamed"
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project())))
        state.archivedTabs = []
        XCTAssertNil(shown.validate(item.id, against: try XCTUnwrap(project())))
    }

    func testChangedWebsiteProfileCannotRedirectRestore() throws {
        let item = try record("Original")
        let other = AvenProfile(name: "Other")
        state.profiles.append(other)
        state.archivedTabs = [item]
        let before = try XCTUnwrap(project())
        XCTAssertTrue(state.setWebsiteProfile(other.id, for: "archive.invalid", isPrivate: false))
        let after = try XCTUnwrap(project())
        XCTAssertEqual(after.rows.map(\.enabled), [false])
        XCTAssertNil(before.validate(item.id, against: after))
        XCTAssertNil(after.validate(item.id, against: after))
    }

    func testExcludeLocalAndNativeDestinationsBeforeMatching() throws {
        let local = try record("Restricted", "file:///C:/synthetic.txt")
        let source = try record("Restricted", "view-source:https://archive.invalid/")
        var folio = try record("Restricted")
        folio.tab.folioID = UUID()
        state.archivedTabs = [local, source, folio]
        XCTAssertEqual(project()?.rows, [])
        XCTAssertEqual(project("Restricted")?.rows, [])
    }

    func testUnsupportedAndAmbiguousRecords() throws {
        let unsupported = try record("Internal", "chrome://settings")
        let valid = try record("Allowed")
        var mismatch = try record("Mismatch")
        mismatch.tab.profileID = UUID()
        let live = try record("Open")
        state.spaces[0].tabs = [live.tab]
        state.archivedTabs = [unsupported, valid, mismatch, live]
        let shown = try XCTUnwrap(project())
        XCTAssertEqual(shown.rows.map(\.id), [valid.id, unsupported.id])
        XCTAssertEqual(shown.rows.map(\.enabled), [true, false])
        XCTAssertNil(shown.validate(unsupported.id, against: try XCTUnwrap(project())))
        var duplicate = try record("Other")
        duplicate.id = valid.id
        duplicate.profileID = UUID()
        state.archivedTabs?.append(duplicate)
        XCTAssertNil(project("Allowed"))
    }
}
