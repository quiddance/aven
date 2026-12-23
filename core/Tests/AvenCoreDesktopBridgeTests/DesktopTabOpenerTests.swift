import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopTabOpenerTests: XCTestCase {
    private func withSource(_ test: (DesktopWorkspace, UUID, UUID, UUID) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let source = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test")))
        workspace.spaces[0].tabs = [source]
        workspace.spaces[0].selectedTabID = source.id
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        try test(owner, source.id, workspace.spaces[0].id, workspace.spaces[0].profileID)
    }

    func testMeetingLinksPromoteBothDispositionsOnlyForTabs() {
        for foreground in [false, true] {
            let handoff = RendererTabPresentation(
                foreground: foreground, fromPictureInPicture: true, hasTabOpener: true)
            XCTAssertEqual(handoff, .pictureInPicture)
            XCTAssertTrue(handoff.selectsTab)
            for (picture, tab) in [(false, true), (true, false)] {
                let regular = RendererTabPresentation(
                    foreground: foreground, fromPictureInPicture: picture, hasTabOpener: tab)
                XCTAssertEqual(regular, foreground ? .foreground : .background)
            }
        }
    }

    func testMeetingRetainsOnlyAStablePreviewAndNeverIgnoresItsCloseRequest() throws {
        try withSource { owner, source, space, profile in
            let preview = UUID()
            let id = try XCTUnwrap(owner.beginQuickView(source: source, page: preview, profile: profile, in: nil))
            func adopt(_ presentation: RendererTabPresentation) throws -> UUID {
                try owner.adoptRendererTab(
                    in: nil, expectedSpace: space, opener: source, sourceProfile: profile, page: UUID(),
                    address: "https://source.test/link", title: "Link", presentation: presentation)
            }
            XCTAssertThrowsError(try adopt(.foreground))
            let request = try XCTUnwrap(owner.requestQuickViewClose(id: id, page: preview, in: nil))
            XCTAssertThrowsError(try adopt(.pictureInPicture))
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs.map(\.id), [source])
            XCTAssertTrue(owner.finishQuickViewClose(id: id, page: preview, request: request, closed: false, in: nil))
            let child = try adopt(.pictureInPicture)
            XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, child)
            XCTAssertTrue(owner.retainsQuickView(source: source, profile: profile, in: nil))
            XCTAssertFalse(owner.hasPresentedQuickView(in: nil))
        }
    }

    func testHiddenEssentialMeetingSelectsOnlyDestinationAndKeepsBack() throws {
        try withSource { owner, source, space, profile in
            let other = AvenProfile(name: "Other")
            let second = AvenSpace(name: "Other", profileID: other.id)
            let visible = AvenTab(url: try XCTUnwrap(URL(string: "https://other.test/")))
            try owner.mutate {
                $0.profiles.append(other)
                $0.spaces.append(second)
                $0.spaces[0].tabs[0].pinned = true
                $0.spaces[0].tabs[0].essential = true
                $0.spaces[0].tabs.append(visible)
                $0.spaces[0].selectedTabID = visible.id
                $0.selectedSpaceID = second.id
            }
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let page = UUID()
            let original = owner.snapshot
            func adopt(_ disposition: Int32, _ opener: UUID, _ context: UUID) -> String? {
                var status: Int32 = -1
                let result = desktopAdoptRendererTabInWindow(
                    handle, nil, space.uuidString, opener.uuidString, context.uuidString, page.uuidString,
                    "https://source.test/link", "Link", disposition, &status, nil)
                defer { disposeString(result) }
                return result.map { String(cString: $0) }
            }
            for mode: Int32 in [0, 1, 3] { XCTAssertNil(adopt(mode, source, profile)) }
            XCTAssertNil(adopt(2, UUID(), profile))
            XCTAssertNil(adopt(2, source, other.id))
            XCTAssertEqual(owner.snapshot, original)
            XCTAssertEqual(adopt(2, source, profile), page.uuidString)
            XCTAssertNil(adopt(2, source, profile))
            let selected = try XCTUnwrap(owner.snapshot)
            XCTAssertEqual(selected.selectedSpaceID, space)
            XCTAssertEqual(selected.spaces[0].tabs.map(\.id), [source, visible.id, page])
            XCTAssertEqual(selected.spaces[0].tabs.first, original?.spaces[0].tabs.first)
            XCTAssertEqual(selected.spaces[0].selectedTabID, page)
            XCTAssertEqual(selected.profile(forTab: page), profile)
            XCTAssertEqual(selected.spaces[1], second)
            XCTAssertEqual(selected.spaces[0].tabs.last?.pinned, false)
            XCTAssertEqual(desktopMatchesOpener(handle, nil, page.uuidString, source.uuidString), 1)
        }
    }

    #if !os(Windows)
        // Windows requires an encrypted fixture for a protected workspace.
        func testLockedMeetingCannotPublishAChild() throws {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            var workspace = Workspace()
            workspace.version = 2
            workspace.spaces[0].protection = .init(method: .password)
            let source = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test")))
            workspace.spaces[0].tabs = [source]
            workspace.spaces[0].selectedTabID = source.id
            try JSONEncoder().encode(workspace).write(to: file)
            let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
            let original = owner.rawSnapshot
            XCTAssertThrowsError(
                try owner.adoptRendererTab(
                    in: nil, expectedSpace: workspace.spaces[0].id, opener: source.id,
                    sourceProfile: workspace.spaces[0].profileID, page: UUID(),
                    address: "https://source.test/link", title: "Link", presentation: .pictureInPicture))
            XCTAssertEqual(owner.rawSnapshot, original)
        }
    #endif

    func testExplicitContextMenuChoicesSkipAutomaticPreviews() throws {
        let url = try XCTUnwrap(URL(string: "https://source.test/link"))
        let preferences = BrowserPreferences()
        for (glance, shift) in [(true, false), (false, true), (false, false)] {
            XCTAssertNil(
                preferences.linkPresentation(
                    url, openerPinned: true, openerEssential: true, glanceChord: glance, shiftOnly: shift,
                    noModifiers: !glance && !shift, fromContextMenu: true, opensNewPage: true))
        }
    }

    func testBackgroundLinkKeepsSelectionAndCannotReturnAcrossProfiles() throws {
        try withSource { owner, source, space, profile in
            let other = AvenProfile(name: "Other")
            try owner.mutate {
                $0.profiles.append(other)
                $0.websiteProfiles = ["other.test": other.id]
            }
            for mapped in [false, true] {
                let child = try owner.openBackgroundLink(
                    in: nil, expectedSpace: space, opener: source, sourceProfile: profile,
                    address: mapped ? "https://other.test/page" : "https://source.test/page")
                XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, source)
                let handle = Unmanaged.passUnretained(owner).toOpaque()
                XCTAssertEqual(
                    desktopMatchesOpener(handle, nil, child.uuidString, source.uuidString), mapped ? 0 : 1)
                XCTAssertEqual(desktopMatchesOpener(handle, nil, child.uuidString, "invalid"), 0)
                XCTAssertEqual(desktopMatchesOpener(handle, nil, source.uuidString, child.uuidString), 0)
            }
        }
    }

    func testAdoptedLinkBelongsToItsWindowAndPinningRetiresReturn() throws {
        try withSource { owner, source, space, profile in
            let window = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.transferWindowTab(from: nil, to: window, tab: source, before: nil, commit: true)
            let child = try owner.adoptRendererTab(
                in: window.id, expectedSpace: space, opener: source, sourceProfile: profile,
                page: UUID(), address: "https://source.test/link", title: "Link", presentation: .foreground)
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            let secondary = OpaquePointer(Unmanaged.passUnretained(window).toOpaque())
            XCTAssertEqual(owner.regularWindowSnapshot(window.id)?.spaces[0].selectedTabID, child)
            XCTAssertEqual(desktopMatchesOpener(handle, secondary, child.uuidString, source.uuidString), 1)
            XCTAssertEqual(desktopMatchesOpener(handle, nil, child.uuidString, source.uuidString), 0)
            for pinned in [true, false] {
                try owner.mutate(in: window.id) { workspace in
                    let row = try XCTUnwrap(workspace.spaces[0].tabs.firstIndex { $0.id == child })
                    workspace.spaces[0].tabs[row].pinned = pinned
                }
                XCTAssertFalse(owner.matchesOpener(for: child, opener: source, in: window.id))
            }
        }
    }
}
