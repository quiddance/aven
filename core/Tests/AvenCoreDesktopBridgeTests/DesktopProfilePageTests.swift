import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopProfilePageTests: XCTestCase {
    private func selectedSpace(_ snapshot: Workspace?) throws -> AvenSpace {
        let workspace = try XCTUnwrap(snapshot)
        return try XCTUnwrap(workspace.spaces.first { $0.id == workspace.selectedSpaceID })
    }

    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var seed = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://source.test/")))
        seed.spaces[0].tabs = [tab]
        seed.spaces[0].selectedTabID = tab.id
        seed.profiles.append(AvenProfile(name: "Managers"))
        seed.archivedTabs = [ArchivedTab(tab: tab, spaceID: seed.spaces[0].id, profileID: seed.profiles[0].id)]
        let path = directory.appendingPathComponent("Workspace.json")
        try JSONEncoder().encode(seed).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    func testSettingsAndBrowsingDataUseSelectedProfileAndPreserveArchive() throws {
        try withWorkspace { owner, path in
            let original = try XCTUnwrap(owner.snapshot)
            let target = original.profiles[1].id
            let destinations: [(DesktopProfileSettingsPage, String)] = [
                (.settings, "chrome://settings/"),
                (.privacy, "chrome://settings/privacy"),
                (.cookies, "chrome://settings/cookies"),
                (.passwords, "chrome://password-manager/passwords"),
                (.payments, "chrome://settings/payments"),
                (.notifications, "chrome://settings/content/notifications"),
                (.clearData, "chrome://settings/clearBrowserData"),
            ]
            for (page, address) in destinations {
                let source = try selectedSpace(owner.snapshot)
                let tab = try owner.openProfileSettingsPage(
                    from: nil, expectedSpace: source.id, expectedTab: source.selectedTabID,
                    profile: target, page: page)
                let result = try XCTUnwrap(owner.snapshot)
                let space = try selectedSpace(result)
                XCTAssertEqual(space.profileID, target)
                XCTAssertEqual(space.selectedTabID, tab)
                XCTAssertEqual(space.tabs.last?.url.absoluteString, address)
                XCTAssertEqual(result.archivedTabs, original.archivedTabs)
                XCTAssertEqual(result.spaces[0].tabs, original.spaces[0].tabs)
                XCTAssertEqual(
                    try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path)), owner.rawSnapshot)
            }
        }
    }

    func testChildManagerChangesOnlyItsWindowSelectionAndReusesTargetSpace() throws {
        try withWorkspace { owner, _ in
            let original = try XCTUnwrap(owner.snapshot)
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let source = try selectedSpace(owner.regularWindowSnapshot(child.id))
            let profile = original.profiles[1].id
            let first = try owner.openProfileSettingsPage(
                from: child, expectedSpace: source.id, expectedTab: source.selectedTabID,
                profile: profile, page: .privacy)
            let destination = try selectedSpace(owner.regularWindowSnapshot(child.id))
            XCTAssertEqual(destination.profileID, profile)
            XCTAssertEqual(destination.selectedTabID, first)
            let second = try owner.openProfileSettingsPage(
                from: child, expectedSpace: destination.id, expectedTab: first,
                profile: profile, page: .notifications)
            XCTAssertEqual(try selectedSpace(owner.regularWindowSnapshot(child.id)).selectedTabID, second)
            XCTAssertEqual(owner.snapshot?.selectedSpaceID, original.selectedSpaceID)
            XCTAssertEqual(try selectedSpace(owner.snapshot).selectedTabID, try selectedSpace(original).selectedTabID)
            XCTAssertEqual(owner.rawSnapshot?.spaces.filter { $0.profileID == profile }.count, 1)
        }
    }

    func testStaleMissingAndFailedSaveCannotCreateManagerOrDiscardData() throws {
        try withWorkspace { owner, path in
            let original = try XCTUnwrap(owner.snapshot)
            let source = try selectedSpace(original)
            let target = original.profiles[1].id
            let bytes = try Data(contentsOf: path)
            for (space, tab, profile) in [
                (UUID(), source.selectedTabID, target),
                (source.id, UUID(), target),
                (source.id, source.selectedTabID, UUID()),
            ] {
                XCTAssertThrowsError(
                    try owner.openProfileSettingsPage(
                        from: nil, expectedSpace: space, expectedTab: tab,
                        profile: profile, page: .clearData))
                XCTAssertEqual(try Data(contentsOf: path), bytes)
                XCTAssertEqual(owner.snapshot, original)
            }
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertThrowsError(
                try owner.openProfileSettingsPage(
                    from: nil, expectedSpace: source.id, expectedTab: source.selectedTabID,
                    profile: target, page: .clearData))
            XCTAssertEqual(owner.snapshot, original)
        }
    }
}
