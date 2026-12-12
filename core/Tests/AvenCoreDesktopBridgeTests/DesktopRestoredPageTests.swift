import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopRestoredPageTests: XCTestCase {
    private func fixture(_ body: (DesktopWorkspace, URL, Workspace) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var seed = Workspace()
        let target = AvenProfile(name: "Assigned")
        seed.profiles.append(target)
        var tab = AvenTab(url: URL(string: "https://restore.test/saved")!, title: "Saved title", pinned: true)
        tab.faviconData = Data([1, 2, 3])
        seed.tabNavigation = [
            tab.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://restore.test/previous", tab.url.absoluteString], "selectedIndex": 1,
                ]))
        ]
        seed.spaces[0].tabs = [tab]
        seed.spaces[0].selectedTabID = tab.id
        seed.websiteProfiles = ["restore.test": target.id]
        let path = directory.appendingPathComponent("Workspace.json")
        try JSONEncoder().encode(seed).write(to: path)
        try body(DesktopWorkspace(path: path.path), path, seed)
    }

    private func resolve(_ owner: DesktopWorkspace, _ seed: Workspace, ready: UUID? = nil, child: UUID? = nil) throws
        -> UUID
    {
        let space = seed.spaces[0]
        return try owner.restoredPageProfile(
            in: child, tab: space.tabs[0].id, space: space.id,
            expectedProfile: space.profileID, expectedURL: space.tabs[0].url.absoluteString, readyProfile: ready)
    }

    func testReadOnlyResolveThenCommitPreservesTabAndUsesAssignedProfile() throws {
        try fixture { owner, path, seed in
            let before = try Data(contentsOf: path)
            let target = seed.profiles[1].id
            XCTAssertEqual(try resolve(owner, seed), target)
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(try resolve(owner, seed, ready: target), target)
            let changed = try XCTUnwrap(owner.snapshot)
            let old = seed.spaces[0].tabs[0]
            let tab = changed.spaces[0].tabs[0]
            XCTAssertEqual(tab.id, old.id)
            XCTAssertEqual(tab.url, old.url)
            XCTAssertEqual(tab.pinned, old.pinned)
            XCTAssertEqual(changed.spaces[0].selectedTabID, old.id)
            XCTAssertEqual(changed.spaces[0].profileID, seed.spaces[0].profileID)
            XCTAssertEqual(tab.profileID, target)
            XCTAssertNil(tab.faviconData)
            XCTAssertNil(changed.tabNavigation?[tab.id])
            XCTAssertEqual(tab.title, "restore.test")
            XCTAssertEqual(
                owner.checkNavigationProfile(url: old.url.absoluteString, contextProfile: target, tab: old.id), .allowed
            )
            XCTAssertEqual(
                owner.checkNavigationProfile(
                    url: old.url.absoluteString, contextProfile: seed.profiles[0].id, tab: old.id), .profileMismatch)
            XCTAssertEqual(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path)), owner.rawSnapshot)
        }
    }

    func testStaleURLProfileTargetAndOwnerRefuseWithoutMutation() throws {
        try fixture { owner, path, seed in
            let before = try Data(contentsOf: path)
            let space = seed.spaces[0], tab = space.tabs[0]
            for (id, spaceID, profile, url, target) in [
                (UUID(), space.id, space.profileID, tab.url.absoluteString, seed.profiles[1].id),
                (tab.id, UUID(), space.profileID, tab.url.absoluteString, seed.profiles[1].id),
                (tab.id, space.id, UUID(), tab.url.absoluteString, seed.profiles[1].id),
                (tab.id, space.id, space.profileID, "https://restore.test/changed", seed.profiles[1].id),
                (tab.id, space.id, space.profileID, tab.url.absoluteString, space.profileID),
            ] {
                XCTAssertThrowsError(
                    try owner.restoredPageProfile(
                        in: nil, tab: id, space: spaceID, expectedProfile: profile, expectedURL: url,
                        readyProfile: target))
            }
            XCTAssertThrowsError(try resolve(owner, seed, ready: seed.profiles[1].id, child: UUID()))
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testAssignmentChangeWhileProfileLoadsRejectsStaleCommit() throws {
        try fixture { owner, path, seed in
            let target = try resolve(owner, seed)
            try owner.mutate { workspace in workspace.websiteProfiles = nil }
            let before = try Data(contentsOf: path)
            XCTAssertThrowsError(try resolve(owner, seed, ready: target))
            XCTAssertEqual(try Data(contentsOf: path), before)
            XCTAssertEqual(try resolve(owner, seed), seed.profiles[0].id)
        }
    }

    func testFailedPersistenceLeavesSavedBindingAndURLIntact() throws {
        try fixture { owner, path, seed in
            let target = try resolve(owner, seed)
            let before = owner.snapshot
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertThrowsError(try resolve(owner, seed, ready: target))
            XCTAssertEqual(owner.snapshot, before)
        }
    }

    func testKeepSourceProfileAndNoRuleRemainUnchanged() throws {
        try fixture { owner, path, seed in
            try owner.mutate { workspace in workspace.spaces[0].tabs[0].keepsSourceProfile = true }
            let before = try Data(contentsOf: path)
            XCTAssertEqual(try resolve(owner, seed, ready: seed.profiles[0].id), seed.profiles[0].id)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testChildRestorePreservesWindowSelections() throws {
        try fixture { owner, _, seed in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let beforePrimary = owner.snapshot?.spaces[0].selectedTabID
            let beforeChild = owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID
            XCTAssertEqual(try resolve(owner, seed, ready: seed.profiles[1].id, child: child.id), seed.profiles[1].id)
            XCTAssertEqual(owner.snapshot?.spaces[0].selectedTabID, beforePrimary)
            XCTAssertEqual(owner.regularWindowSnapshot(child.id)?.spaces[0].selectedTabID, beforeChild)
        }
    }
}
