import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopLibraryScopeTests: XCTestCase {
    private typealias Archive = DesktopLibraryArchive
    private let peer = AvenProfile(name: "Other profile")
    private var state = Workspace()

    private func scope(_ window: UUID = UUID(), isPrivate: Bool = false) -> Archive.Scope {
        .init(
            window: window, space: state.spaces[0].id, profile: state.spaces[0].profileID,
            isPrivate: isPrivate, presentation: UUID(), profiles: .allEligible)
    }

    private func record(_ profile: UUID, _ title: String = "Shared") throws -> ArchivedTab {
        let url = try XCTUnwrap(URL(string: "https://archive.invalid/path"))
        return ArchivedTab(tab: AvenTab(url: url, title: title), spaceID: state.spaces[0].id, profileID: profile)
    }

    private func project(_ query: String = "", isPrivate: Bool = false) -> Archive? {
        Archive(workspace: state, scope: scope(isPrivate: isPrivate), query: query, revision: 1, accessRevision: 0)
    }

    private func owner() throws -> DesktopWorkspace {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(state).write(to: file)
        return try DesktopWorkspace(path: file.path)
    }

    func testRecordedProfileAndOrderStayOwnerSide() throws {
        state.profiles.append(peer)
        let local = try record(scope().profile)
        var other = try record(peer.id)
        other.tab.profileID = peer.id
        state.archivedTabs = [local, other]
        let owner = try owner()
        let all = scope(owner.primaryWindowID)
        let selected = Archive.Scope(
            window: all.window, space: all.space, profile: all.profile,
            isPrivate: false, presentation: all.presentation)
        XCTAssertEqual(owner.libraryArchive(in: selected, query: "")?.rows.map(\.id), [local.id])
        XCTAssertEqual(owner.libraryArchive(in: all, query: "PaTh")?.rows.map(\.id), [other.id, local.id])
        let view = DesktopLibraryResults(owner: owner, scope: all, query: "shaRED")
        func show() throws -> Data {
            let bytes = try XCTUnwrap(view.refresh(in: all, query: "shaRED", restoring: false))
            let text = String(decoding: bytes, as: UTF8.self)
            for secret in [peer.name, peer.id.uuidString, other.tab.id.uuidString, "/path"] {
                XCTAssertFalse(text.contains(secret))
            }
            return Data("1|\(view.session)|\(view.revision)|\(other.id)".utf8)
        }
        XCTAssertNil(view.resolve(try show(), in: selected, query: "shaRED", restoring: false))
        let event = try show()
        XCTAssertEqual(
            view.resolve(event, in: all, query: "shaRED", restoring: false),
            .init(window: all.window, profile: peer.id, record: other.id))
        XCTAssertNil(view.resolve(event, in: all, query: "shaRED", restoring: false))
        withExtendedLifetime(owner) {}
    }

    func testDenyProtectedSourcesAndAmbiguousVisibleIdentitiesBeforeMatching() throws {
        let hidden = AvenProfile(name: "Hidden")
        var space = AvenSpace(name: "Private", profileID: hidden.id)
        space.protection = .init(method: .password)
        state.spaces.append(space)
        state.profiles += [peer, hidden]
        let visible = try record(peer.id)
        var wrongSpace = try record(peer.id, "Secret")
        wrongSpace.spaceID = space.id
        var mismatch = try record(peer.id, "Secret")
        mismatch.tab.profileID = hidden.id
        space.tabs = [visible.tab]
        state.spaces[1] = space
        state.archivedTabs = [
            visible, wrongSpace, mismatch, try record(hidden.id, "Secret"), try record(UUID(), "Secret"),
        ]
        XCTAssertNil(project(isPrivate: true))
        let shown = try XCTUnwrap(project())
        XCTAssertEqual(shown.rows.map(\.id), [visible.id])
        XCTAssertNil(shown.validate(visible.id, against: shown))
        XCTAssertNil(shown.validate(visible.id, against: shown, rawWorkspace: state))
        state.spaces[1].tabs = []
        XCTAssertEqual(shown.validate(visible.id, against: shown, rawWorkspace: state)?.profile, peer.id)
        XCTAssertEqual(project("Secret")?.rows, [])
        var duplicate = try record(scope().profile, "Different")
        duplicate.id = visible.id
        state.archivedTabs = [visible, duplicate]
        XCTAssertNil(project("Shared"))
        duplicate.id = UUID()
        duplicate.tab = visible.tab
        state.archivedTabs = [visible, duplicate]
        XCTAssertNil(project())
    }

    func testSelectedProfileOwnerRejectsTabIdentitySharedWithAnotherProfile() throws {
        state.profiles.append(peer)
        let visible = try record(scope().profile)
        var other = try record(peer.id)
        other.tab.id = visible.tab.id
        other.tab.profileID = peer.id
        state.archivedTabs = [visible, other]
        let owner = try owner()
        var selected = scope(owner.primaryWindowID)
        selected.profiles = .selected
        let shown = try XCTUnwrap(owner.libraryArchive(in: selected, query: ""))
        XCTAssertEqual(shown.rows.map(\.id), [visible.id])
        XCTAssertNil(owner.libraryArchiveRestore(visible.id, from: shown, in: selected, query: ""))
    }

    func testHiddenCollisionsCannotInfluenceListOrResolve() throws {
        let visible = try record(scope().profile)
        for sameID in [true, false] {
            var missing = try record(UUID(), "Unavailable")
            if sameID { missing.id = visible.id } else { missing.tab = visible.tab }
            state.archivedTabs = [visible, missing]
            let shown = try XCTUnwrap(project())
            XCTAssertEqual(shown.rows.map(\.id), [visible.id])
            XCTAssertEqual(shown.rows.map(\.enabled), [true])
            XCTAssertNil(shown.validate(visible.id, against: shown, rawWorkspace: state))
        }
    }

    func testExcludedFileCannotHideOrdinaryRowOrAuthorizeAmbiguousRestore() throws {
        state.profiles.append(peer)
        let visible = try record(peer.id)
        var excluded = try record(scope().profile, "File")
        excluded.tab.id = visible.tab.id
        excluded.tab.url = URL(fileURLWithPath: "/synthetic/private.txt")
        XCTAssertNotEqual(visible.id, excluded.id)
        state.archivedTabs = [visible]
        let baseline = try XCTUnwrap(project())
        state.archivedTabs = [visible, excluded]
        let shown = try XCTUnwrap(project())
        XCTAssertEqual(shown.rows.map(\.id), [visible.id])
        XCTAssertEqual(shown.rows, baseline.rows)
        XCTAssertEqual(project("File")?.rows, [])
        XCTAssertNil(shown.validate(visible.id, against: shown, rawWorkspace: state))
    }

    func testPeerPathEditAndAccessChangeInvalidateChildEvenWithIdenticalRows() throws {
        state.profiles.append(peer)
        var other = try record(peer.id)
        other.spaceID = UUID()
        state.archivedTabs = [other]
        let owner = try owner()
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        let all = scope(child.id)
        func read() throws -> Archive { try XCTUnwrap(owner.libraryArchive(in: all, query: "")) }
        func resolve(_ shown: Archive) -> Archive.Restore? {
            owner.libraryArchiveRestore(other.id, from: shown, in: all, query: "")
        }
        let before = try read()
        XCTAssertEqual(resolve(before)?.profile, peer.id)
        other.tab.url = try XCTUnwrap(URL(string: "https://archive.invalid/replacement"))
        try owner.mutate { $0.archivedTabs = [other] }
        let changed = try read()
        XCTAssertEqual(before.rows, changed.rows)
        XCTAssertNil(resolve(before))
        owner.protectedAccessChanged()
        XCTAssertNil(resolve(changed))
        let current = try read()
        XCTAssertEqual(resolve(current)?.window, child.id)
        owner.closeRegularWindow(child.id)
        XCTAssertNil(resolve(current))
    }
}
