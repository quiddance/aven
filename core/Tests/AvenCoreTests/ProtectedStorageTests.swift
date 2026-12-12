import Foundation
import XCTest

@testable import AvenCore

final class ProtectedStorageTests: XCTestCase {
    func testPopulatedPayloadJSONAndSealedWorkspaceDiskRoundTripPreservesOrganization() throws {
        var workspace = Workspace()
        let ordinary = workspace.spaces[0]
        var profile = AvenProfile(name: "private-roundtrip-profile", icon: "🔒")
        var profilePreferences = ProfilePreferences()
        profilePreferences.suggestions = false
        profilePreferences.archiveHours = 168
        profile.preferences = profilePreferences
        var space = AvenSpace(name: "private-roundtrip-space", symbol: "leaf", profileID: profile.id)
        space.themeColor = "#123456"
        space.theme = SpaceTheme()
        var firstFolder = AvenFolder(name: "private-roundtrip-first-folder")
        firstFolder.icon = "📚"
        var secondFolder = AvenFolder(name: "private-roundtrip-second-folder")
        secondFolder.collapsed = true
        let url = try XCTUnwrap(URL(string: "https://private-roundtrip.example.test/"))
        let tabs = (0..<4).map { AvenTab(url: url.appendingPathComponent("tab-\($0)"), title: "Tab \($0)") }
        var pins = (0..<2).map {
            AvenTab(url: url.appendingPathComponent("pin-\($0)"), title: "Pin \($0)", pinned: true)
        }
        pins[0].url = url.appendingPathComponent("pin-away")
        pins[0].muted = true
        var essentials = (0..<2).map {
            AvenTab(url: url.appendingPathComponent("essential-\($0)"), title: "Essential \($0)", pinned: true)
        }
        for index in essentials.indices { essentials[index].essential = true }
        var folderPins = (0..<3).map {
            AvenTab(url: url.appendingPathComponent("folder-pin-\($0)"), title: "Folder pin \($0)", pinned: true)
        }
        folderPins[0].folderID = firstFolder.id
        folderPins[1].folderID = secondFolder.id
        folderPins[2].folderID = firstFolder.id
        space.tabs = [
            tabs[0], pins[0], essentials[1], folderPins[0], tabs[1], folderPins[2],
            essentials[0], pins[1], tabs[2], folderPins[1], tabs[3],
        ]
        space.selectedTabID = tabs[2].id
        space.folders = [secondFolder, firstFolder]
        space.pinnedOrder = [.folder(secondFolder.id), .tab(pins[0].id), .folder(firstFolder.id), .tab(pins[1].id)]
        space.pinsCollapsed = true
        space.splits = [
            AvenSplit(tabIDs: [tabs[2].id, tabs[0].id], layout: .stacked, anchor: tabs[0].id),
            AvenSplit(tabIDs: [tabs[3].id, tabs[1].id], layout: .sideBySide, anchor: tabs[3].id),
        ]
        workspace.profiles.append(profile)
        workspace.spaces.append(space)
        workspace.selectedSpaceID = space.id
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id, storageVersion: 2))
        workspace.unsealedSpaces.insert(space.id)
        let ordinaryURL = try XCTUnwrap(URL(string: "https://ordinary.example.test/"))
        let archived = [
            ArchivedTab(tab: AvenTab(url: ordinaryURL), spaceID: ordinary.id, profileID: ordinary.profileID),
            ArchivedTab(
                tab: AvenTab(url: url.appendingPathComponent("archive-1")), spaceID: space.id, profileID: profile.id),
            ArchivedTab(
                tab: AvenTab(url: url.appendingPathComponent("archive-2")), spaceID: space.id, profileID: profile.id),
        ]
        workspace.archivedTabs = archived
        workspace.glances = [
            GlanceRecord(url: ordinaryURL, title: "Ordinary Glance", profileID: ordinary.profileID),
            GlanceRecord(url: url.appendingPathComponent("glance-1"), title: "Private Glance 1", profileID: profile.id),
            GlanceRecord(url: url.appendingPathComponent("glance-2"), title: "Private Glance 2", profileID: profile.id),
        ]
        workspace.tabNavigation = [
            tabs[2].id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": [url.absoluteString, tabs[2].url.absoluteString], "selectedIndex": 1,
                ])),
            archived[1].tab.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": [url.absoluteString, archived[1].tab.url.absoluteString], "selectedIndex": 1,
                ])),
        ]
        var preferences = BrowserPreferences()
        preferences.trafficRules = [
            TrafficRule(pattern: "ordinary", spaceID: ordinary.id),
            TrafficRule(pattern: "private-roundtrip-rule", spaceID: space.id),
        ]
        workspace.preferences = preferences
        workspace.regularWindowStates = [RegularWindowState(id: UUID(), placement: nil, workspace: workspace)]
        let expected = try XCTUnwrap(workspace.spaces.last)
        let payloadBytes = try JSONEncoder().encode(ProtectedSpacePayload(workspace: workspace, space: space.id))
        let payload = try JSONDecoder().decode(ProtectedSpacePayload.self, from: payloadBytes)
        let sealed = try workspace.sealingSpaces([space.id])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("Workspace.json")
        let sealedBytes = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
        XCTAssertFalse(String(decoding: sealedBytes, as: UTF8.self).contains("private-roundtrip"))
        try sealedBytes.write(to: file, options: .atomic)
        let loaded = try WorkspaceSnapshot.decode(Data(contentsOf: file)).workspace
        XCTAssertEqual(loaded.regularWindowStates, workspace.regularWindowStates)
        let restored = try payload.restoring(in: loaded)
        let actual = try XCTUnwrap(restored.spaces.last)
        XCTAssertEqual(actual, expected)
        XCTAssertEqual(actual.tabs.map(\.id), expected.tabs.map(\.id))
        XCTAssertEqual(actual.folders.map(\.id), [secondFolder.id, firstFolder.id])
        XCTAssertEqual(actual.tabs.filter(\.isEssential).map(\.id), [essentials[1].id, essentials[0].id])
        XCTAssertEqual(
            actual.tabs.filter { $0.folderID == firstFolder.id }.map(\.id), [folderPins[0].id, folderPins[2].id])
        XCTAssertEqual(
            SidebarRows(space: actual, manager: true).items, SidebarRows(space: expected, manager: true).items)
        XCTAssertEqual(restored.profiles.last, profile)
        XCTAssertEqual(restored.archivedTabs, workspace.archivedTabs)
        XCTAssertEqual(restored.glances, workspace.glances)
        XCTAssertEqual(restored.tabNavigation, workspace.tabNavigation)
        XCTAssertEqual(restored.preferences, workspace.preferences)
        XCTAssertEqual(restored.spaces.first, ordinary)
        XCTAssertEqual(restored, workspace)
    }

    func testEncryptedPayloadCannotBeSerializedThroughOrdinaryWorkspaceStorage() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "encrypted-fixture-profile")
        var space = AvenSpace(name: "encrypted-fixture-space", profileID: profile.id)
        let url = try XCTUnwrap(URL(string: "https://encrypted-fixture.example.test/"))
        let tab = AvenTab(url: url, title: "encrypted-fixture-tab")
        var folder = AvenFolder(name: "encrypted-fixture-folder")
        folder.collapsed = true
        var pin = AvenTab(url: url, title: "encrypted-fixture-pin", pinned: true)
        pin.folderID = folder.id
        var essential = AvenTab(url: url, title: "encrypted-fixture-essential", pinned: true)
        essential.essential = true
        space.tabs = [tab, pin, essential]; space.selectedTabID = tab.id
        space.folders = [folder]
        space.pinsCollapsed = true
        space.splits = [AvenSplit(tabIDs: [tab.id, pin.id], layout: .sideBySide, anchor: tab.id)]
        workspace.profiles.append(profile); workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id, storageVersion: 1))
        workspace.unsealedSpaces.insert(space.id)
        var preferences = BrowserPreferences()
        preferences.trafficRules = [TrafficRule(pattern: "encrypted-fixture-rule", spaceID: space.id)]
        workspace.preferences = preferences
        let payload = try ProtectedSpacePayload(workspace: workspace, space: space.id)
        XCTAssertThrowsError(try JSONEncoder().encode(workspace))
        XCTAssertThrowsError(try WorkspaceSnapshot.encode(workspace, includeSessionHistory: true))
        let sealed = try workspace.sealingSpaces([space.id])
        let data = try WorkspaceSnapshot.encode(sealed, includeSessionHistory: true)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("encrypted-fixture"))
        let loaded = try WorkspaceSnapshot.decode(data).workspace
        XCTAssertEqual(loaded.version, 3)
        XCTAssertTrue(loaded.unsealedSpaces.isEmpty)
        XCTAssertEqual(loaded.spaces.last?.name, "Private Space")
        let restored = try payload.restoring(in: loaded)
        XCTAssertEqual(restored.spaces.last, workspace.spaces.last)
        XCTAssertEqual(restored.profiles.last, profile)
        XCTAssertTrue(restored.unsealedSpaces.contains(space.id))
        XCTAssertEqual(restored.preferences?.trafficRules, preferences.trafficRules)
        XCTAssertFalse(
            String(decoding: try WorkspaceSnapshot.export(restored), as: UTF8.self).contains("encrypted-fixture"))
        var invalid = loaded
        invalid.spaces[1].name = "plaintext-private-name"
        XCTAssertThrowsError(try invalid.validate())
        XCTAssertThrowsError(try WorkspaceSnapshot.decode(JSONEncoder().encode(invalid)))
    }
}
