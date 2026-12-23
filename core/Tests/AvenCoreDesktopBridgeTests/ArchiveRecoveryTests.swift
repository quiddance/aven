import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class ArchiveRecoveryTests: XCTestCase {
    private func fixture(
        locked: Bool = false, _ body: (DesktopWorkspace, URL, ArchivedTab, ArchivedTab) throws -> Void
    ) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("Workspace.json")
        var workspace = Workspace()
        let other = AvenProfile(name: "Work")
        let otherSpace = AvenSpace(name: "Work", profileID: other.id)
        workspace.profiles.append(other)
        workspace.spaces.append(otherSpace)
        if locked {
            workspace.spaces[1].protection = .init(method: .password)
            workspace.version = 2
        }
        let address = try XCTUnwrap(URL(string: "https://test.invalid/original"))
        var tab = AvenTab(url: address, title: "Blue sky")
        tab.faviconData = Data([1, 2, 3])
        let first = ArchivedTab(tab: tab, spaceID: workspace.selectedSpaceID, profileID: workspace.profiles[0].id)
        var secondTab = AvenTab(url: address, title: "Green hill")
        secondTab.icon = "🏔️"
        secondTab.faviconData = Data([4, 5])
        let second = ArchivedTab(tab: secondTab, spaceID: otherSpace.id, profileID: other.id)
        workspace.archivedTabs = [first, second]
        let navigation = try XCTUnwrap(
            TabNavigation(snapshot: [
                "urls": ["https://test.invalid/before", address.absoluteString], "selectedIndex": 1,
            ]))
        workspace.tabNavigation = [tab.id: navigation, secondTab.id: navigation]
        try JSONEncoder().encode(workspace).write(to: path)
        let owner = try DesktopWorkspace(path: path.path, supportsProtection: locked)
        if locked { try owner.enableProtection() }
        try body(owner, path, first, second)
    }

    private func favicon(_ owner: DesktopWorkspace, _ key: String) -> Data? {
        final class Bytes { var value: Data? }
        let bytes = Bytes()
        let status = key.withCString {
            visitDesktopTabFavicon(
                Unmanaged.passUnretained(owner).toOpaque(), nil, $0, Unmanaged.passUnretained(bytes).toOpaque(),
                { context, _, data, size in
                    let result = Unmanaged<Bytes>.fromOpaque(context!).takeUnretainedValue()
                    result.value = data.map { Data(bytes: $0, count: Int(size)) } ?? Data()
                })
        }
        XCTAssertEqual(status == WorkspaceStatus.ok.rawValue, bytes.value != nil)
        return bytes.value
    }

    private func clear(_ owner: DesktopWorkspace, space: UUID, window: UUID? = nil) throws {
        let rows = try XCTUnwrap(owner.commandRevisions(in: window)).rows
        _ = try owner.applySpacesManager(
            in: window, revision: owner.revision, rows: rows, operation: .clearArchive, space: space, row: nil,
            target: nil, text: "")
    }

    func testSearchAndChildRestoreRetainTheOriginalProfileAndNavigation() throws {
        try fixture { owner, path, first, second in
            let initial = try XCTUnwrap(owner.snapshot)
            XCTAssertEqual(initial.archiveMatches("test.invalid"), [second, first])
            XCTAssertEqual(initial.archiveMatches("green"), [second])
            XCTAssertEqual(initial.archiveMatches("not-found"), [])
            XCTAssertNil(favicon(owner, first.id.uuidString))
            XCTAssertNil(favicon(owner, "archive:" + first.tab.id.uuidString))
            XCTAssertEqual(favicon(owner, "archive:" + first.id.uuidString), Data([1, 2, 3]))
            XCTAssertEqual(favicon(owner, "archive:" + second.id.uuidString), Data([4, 5]))
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            XCTAssertThrowsError(try owner.restoreArchive(second.id, profile: first.profileID, from: child))
            let tab = try owner.restoreArchive(second.id, profile: second.profileID, from: child)
            let childState = try XCTUnwrap(owner.regularWindowSnapshot(child.id))
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, first.spaceID)
            XCTAssertEqual(childState.selectedSpaceID, second.spaceID)
            XCTAssertEqual(childState.spaces[1].selectedTabID, tab)
            XCTAssertEqual(childState.profile(forTab: tab), second.profileID)
            XCTAssertEqual(childState.tabNavigation?[tab], initial.tabNavigation?[second.tab.id])
            XCTAssertNil(favicon(owner, "archive:" + second.id.uuidString))
            XCTAssertThrowsError(try clear(owner, space: first.spaceID, window: child.id))
            try clear(owner, space: second.spaceID, window: child.id)
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            XCTAssertTrue((saved.archivedTabs ?? []).isEmpty)
            XCTAssertEqual(saved.tabNavigation?[tab], initial.tabNavigation?[second.tab.id])
            XCTAssertNil(saved.tabNavigation?[first.tab.id])
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, first.spaceID)
        }
    }

    #if !os(Windows)
        func testLockedRecordAndItsSavedNavigationRemainPrivateAndIntact() throws {
            try fixture(locked: true) { owner, path, first, second in
                let primary = try XCTUnwrap(owner.rawSnapshot)
                XCTAssertNil(favicon(owner, "archive:" + second.id.uuidString))
                XCTAssertEqual(owner.snapshot?.archiveMatches(""), [first])
                XCTAssertThrowsError(try owner.restoreArchive(second.id, profile: second.profileID, from: nil))
                try clear(owner, space: first.spaceID)
                XCTAssertThrowsError(try clear(owner, space: first.spaceID))
                let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
                XCTAssertEqual(saved.archivedTabs, [second])
                XCTAssertEqual(saved.tabNavigation?[second.tab.id], primary.tabNavigation?[second.tab.id])
                XCTAssertNil(saved.tabNavigation?[first.tab.id])
                XCTAssertEqual(owner.snapshot?.archiveMatches(""), [])
                XCTAssertNil(favicon(owner, "archive:" + first.id.uuidString))
            }
        }
    #endif

    func testArchiveIconIndexFollowsCurrentIdentityAcrossReorderingAndRetirement() throws {
        try fixture { owner, _, first, second in
            let key = "archive:" + first.id.uuidString
            XCTAssertEqual(favicon(owner, key), Data([1, 2, 3]))
            try owner.mutate {
                $0.archivedTabs = [second, first]
                $0.archivedTabs?[1].tab.faviconData = Data([9, 7])
            }
            XCTAssertEqual(favicon(owner, key), Data([9, 7]))
            try owner.mutate { $0.archivedTabs = [second] }
            XCTAssertNil(favicon(owner, key))
            XCTAssertEqual(favicon(owner, "archive:" + second.id.uuidString), Data([4, 5]))
        }
    }

    func testRefusedSaveKeepsBothProfilesAndCanRetry() throws {
        try fixture { owner, path, first, _ in
            let before = try Data(contentsOf: path)
            let original = owner.rawSnapshot
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertThrowsError(try clear(owner, space: first.spaceID))
            XCTAssertEqual(owner.rawSnapshot, original)
            try FileManager.default.removeItem(at: path)
            try before.write(to: path)
            try clear(owner, space: first.spaceID)
            XCTAssertTrue((owner.rawSnapshot?.archivedTabs ?? []).isEmpty)
        }
    }

    func testClearLeavesMediaAndPinsAndCommitsOnlyApprovedUnloads() throws {
        try fixture { owner, _, first, second in
            let eligible = AvenTab(url: first.tab.url)
            let veto = AvenTab(url: first.tab.url)
            var pin = AvenTab(url: first.tab.url)
            pin.pinned = true
            pin.pinnedURL = pin.url
            try owner.mutate {
                $0.spaces[0].tabs = [pin, eligible, veto]
                $0.spaces[0].selectedTabID = veto.id
            }
            func canClear(_ tab: AvenTab, media: UInt32 = 0) throws -> Bool {
                try owner.canClearTab(
                    in: nil, expectedSpace: first.spaceID, tab: tab.id, sourceProfile: first.profileID,
                    mediaFlags: media)
            }
            XCTAssertFalse(try canClear(pin))
            for flags: UInt32 in [1, 2, 4, 7] { XCTAssertFalse(try canClear(eligible, media: flags)) }
            XCTAssertTrue(try canClear(eligible))
            let page = UUID()
            for tab in [eligible, veto] {
                let token = try owner.beginTabClose(in: nil, tab: tab.id, page: page)
                XCTAssertThrowsError(try canClear(tab))
                try owner.finishTabClose(in: nil, tab: tab.id, page: page, token: token, allowed: tab.id == eligible.id)
            }
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs, [pin, veto])
            XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, veto.id)
            XCTAssertEqual(
                owner.snapshot?.archiveMatches("").map(\.tab.id), [eligible.id, second.tab.id, first.tab.id])
        }
    }
}
