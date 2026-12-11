import Foundation
import XCTest
@testable import AvenCore

final class SmartFeatureProfilesTests: XCTestCase {
    func testLiveViewIdentitiesCannotAliasAnotherProfilesFolder() throws {
        var workspace = Workspace()
        _ = workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: workspace.selectedSpaceID)
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        let second = try XCTUnwrap(workspace.addSpace(name: "Second", profileID: other.id, isPrivate: false))
        _ = workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: second)
        workspace.spaces[1].folders[0].id = workspace.spaces[0].folders[0].id
        XCTAssertThrowsError(try workspace.validate())
    }

    func testOneProfileConnectionFeedsViewsInSeveralSpacesAndRejectsOtherProfiles() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        let first = workspace.spaces[0].id
        let second = try XCTUnwrap(workspace.addSpace(name: "Second", profileID: profile, isPrivate: false))
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        let foreign = try XCTUnwrap(workspace.addSpace(name: "Foreign", profileID: other.id, isPrivate: false))
        let folder = try XCTUnwrap(workspace.configureLiveFolder(LiveFolderSource(service: .github), inSpace: first))
        let source = try XCTUnwrap(workspace.profiles[0].preferences?.liveFolderSources.first)
        XCTAssertEqual(source.profileID, profile)
        let secondFolder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: second))
        XCTAssertNil(workspace.configureLiveFolder(source, inSpace: foreign))
        let items = [
            LiveFolderItem(key: "1", url: URL(string: "https://github.com/example/project/pull/1")!, title: "Review")
        ]
        XCTAssertTrue(
            workspace.refreshProfileLiveFolders(
                profile: profile, connection: source.connectionID, revision: source.revision, items: items, openTabs: []
            ))
        XCTAssertEqual(workspace.spaces[0].tabs.first?.folderID, folder)
        XCTAssertEqual(workspace.spaces[1].tabs.first?.folderID, secondFolder)
        XCTAssertEqual(workspace.spaces[0].tabs.first?.url, workspace.spaces[1].tabs.first?.url)
        XCTAssertNotEqual(workspace.spaces[0].tabs.first?.id, workspace.spaces[1].tabs.first?.id)
        XCTAssertTrue(workspace.spaces[2].tabs.isEmpty)
        XCTAssertEqual(workspace.profiles[0].preferences?.liveFolderSources.count, 1)
        try workspace.validate()
    }

    func testChangingSpaceProfileDetachesItsViewsAndKeepsTheOriginalProfileConnection() throws {
        var workspace = Workspace()
        let space = workspace.spaces[0].id
        let source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: space))
        _ = workspace.refreshLiveFolder(
            folder, inSpace: space, revision: source.revision,
            items: [
                LiveFolderItem(
                    key: "1", url: URL(string: "https://github.com/example/project/pull/1")!, title: "Original account")
            ], openTabs: [])
        let original = workspace.spaces[0].profileID
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        _ = workspace.changeSpaceProfile(at: 0, to: other.id)
        XCTAssertTrue(workspace.spaces[0].folders.isEmpty)
        XCTAssertTrue(workspace.spaces[0].tabs.isEmpty)
        XCTAssertEqual(workspace.profiles.first { $0.id == original }?.preferences?.liveFolderSources.count, 1)
        XCTAssertTrue(workspace.profiles.first { $0.id == other.id }?.preferences?.liveFolderSources.isEmpty ?? true)
        XCTAssertFalse(
            workspace.refreshLiveFolder(folder, inSpace: space, revision: source.revision, items: [], openTabs: []))
        try workspace.validate()
    }

    func testLegacyConnectionsAcquireTheirOriginalProfileWithoutChangingCredentialIdentityAndExportStripsRegistry()
        throws
    {
        var workspace = Workspace()
        var source = LiveFolderSource(service: .feeds)
        source.feeds = [URL(string: "https://example.test/feed?private=fixture")!]
        var folder = AvenFolder(name: "Feeds")
        folder.live = source
        workspace.spaces[0].folders = [folder]
        let other = AvenProfile(name: "Other")
        workspace.profiles.append(other)
        var tab = AvenTab(url: URL(string: "https://example.test/item")!, title: "Feed item", pinned: true)
        tab.folderID = folder.id
        tab.liveItem = LiveFolderItem(key: "1", url: tab.url, title: "Feed item")
        tab.profileID = other.id
        workspace.spaces[0].tabs = [tab]
        let migrated = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
        let saved = try XCTUnwrap(migrated.profiles[0].preferences?.liveFolderSources.first)
        XCTAssertEqual(saved.connectionID, source.connectionID)
        XCTAssertEqual(saved.profileID, workspace.spaces[0].profileID)
        XCTAssertEqual(migrated.spaces[0].folders[0].live?.profileID, saved.profileID)
        XCTAssertNil(migrated.spaces[0].tabs[0].profileID)
        let exported = try WorkspaceSnapshot.export(migrated)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("private=fixture"))
        let restored = try WorkspaceSnapshot.decode(exported).workspace
        XCTAssertTrue(restored.profiles[0].preferences?.liveFolderSources.isEmpty == true)
    }

    func testWebsiteBindingsCannotSwitchTheProfileOfLiveFolderPages() throws {
        var workspace = Workspace()
        let source = LiveFolderSource(service: .github)
        let folder = try XCTUnwrap(workspace.configureLiveFolder(source, inSpace: workspace.selectedSpaceID))
        let url = URL(string: "https://github.com/example/project/pull/1")!
        _ = workspace.refreshLiveFolder(
            folder, inSpace: workspace.selectedSpaceID, revision: source.revision,
            items: [LiveFolderItem(key: "1", url: url, title: "Review")], openTabs: [])
        let tab = try XCTUnwrap(workspace.spaces[0].tabs.first)
        let other = try XCTUnwrap(workspace.addProfile(name: "Other", icon: nil, isPrivate: false))
        XCTAssertTrue(workspace.setWebsiteProfile(other.id, for: "github.com", isPrivate: false))
        XCTAssertEqual(workspace.createdPage(for: tab.id, isPrivate: false)?.profile, workspace.spaces[0].profileID)
        if case .load(let binding) = workspace.navigationAction(
            tab: tab.id, to: url, originatingProfile: workspace.spaces[0].profileID, isPrivate: false)
        {
            XCTAssertNil(binding)
        } else {
            XCTFail("Live folder navigation must retain its profile")
        }
        var opened = AvenTab(url: url)
        opened.keepsSourceProfile = true
        workspace.spaces[0].tabs.append(opened)
        XCTAssertEqual(workspace.createdPage(for: opened.id, isPrivate: false)?.profile, workspace.spaces[0].profileID)
        let ordinary = AvenTab(url: url)
        workspace.spaces[0].tabs.append(ordinary)
        XCTAssertEqual(
            workspace.createdPage(for: ordinary.id, isPrivate: false)?.profile, other.id,
            "Ordinary navigation still honors website rules")
    }
}
