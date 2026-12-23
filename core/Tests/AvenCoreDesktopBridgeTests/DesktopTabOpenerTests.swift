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
                page: UUID(), address: "https://source.test/link", title: "Link", foreground: true)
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
