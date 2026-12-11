import Foundation
import XCTest
@testable import AvenCore

final class DynamicEssentialSpaceTests: XCTestCase {
    func testLegacyProfileSettingsAreCopiedOnceToEachSpaceAndEssential() throws {
        var workspace = Workspace()
        let profile = workspace.profiles[0].id
        var first = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        first.essential = true
        var second = first; second.id = UUID()
        workspace.spaces[0].tabs = [first]
        var shared = AvenSpace(name: "Shared", profileID: profile); shared.tabs = [second]
        workspace.spaces.append(shared)
        var legacy = ProfilePreferences()
        legacy.dynamicEssentials.enabled = false
        legacy.dynamicEssentials.refreshMinutes = 15
        var preview = EssentialPreviewSettings(); preview.limit = 8
        preview.source = URL(string: "https://github.com/?private=fixture")
        legacy.essentialPreviews[EssentialSource.preferenceKey(for: first)] = preview
        workspace.profiles[0].preferences = legacy
        var encoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(workspace)) as? [String: Any])
        var spaces = try XCTUnwrap(encoded["spaces"] as? [[String: Any]])
        for i in spaces.indices { spaces[i].removeValue(forKey: "dynamicEssentials") }
        encoded["spaces"] = spaces
        var migrated = try JSONDecoder().decode(Workspace.self, from: JSONSerialization.data(withJSONObject: encoded))
        for space in migrated.spaces {
            XCTAssertEqual(space.dynamicEssentials, legacy.dynamicEssentials)
            XCTAssertEqual(space.tabs[0].essentialPreview, preview)
        }
        XCTAssertTrue(migrated.updateDynamicEssentialPreferences(inSpace: migrated.spaces[0].id) { $0.enabled = true })
        XCTAssertEqual(migrated.spaces[1].dynamicEssentials?.enabled, false)
        migrated.spaces[0].tabs[0].essentialPreview?.limit = 3
        let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(migrated))
        XCTAssertEqual(restored, migrated)
        let other = try XCTUnwrap(migrated.addProfile(name: "Other", icon: nil, isPrivate: false))
        _ = migrated.changeSpaceProfile(at: 0, to: other.id)
        XCTAssertEqual(migrated.spaces[0].dynamicEssentials?.enabled, true)
        XCTAssertEqual(migrated.spaces[0].tabs[0].essentialPreview?.limit, 3)
        XCTAssertEqual(migrated.spaces[0].profileID, other.id)
        let exported = try WorkspaceSnapshot.export(migrated)
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("private=fixture"))
        XCTAssertNil(try WorkspaceSnapshot.decode(exported).workspace.spaces[0].tabs[0].essentialPreview)
    }

    func testProtectedSpaceKeepsItsPreferencesInsideThePayload() throws {
        var workspace = Workspace()
        let profile = AvenProfile(name: "Private")
        var space = AvenSpace(name: "Private", profileID: profile.id)
        space.dynamicEssentials?.enabled = false
        space.dynamicEssentials?.disabledServices = [.gmail]
        workspace.profiles.append(profile)
        workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id, storageVersion: 1))
        workspace.unsealedSpaces.insert(space.id)
        let payload = try ProtectedSpacePayload(workspace: workspace, space: space.id)
        let sealed = try workspace.sealingSpaces([space.id])
        let loaded = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(sealed))
        XCTAssertNil(loaded.spaces.last?.dynamicEssentials)
        var refused = loaded
        XCTAssertFalse(refused.updateDynamicEssentialPreferences(inSpace: space.id) { $0.enabled = true })
        let restored = try payload.restoring(in: loaded)
        XCTAssertEqual(restored.spaces.last?.dynamicEssentials, space.dynamicEssentials)
    }

    func testNewSpacesUseIndependentDefaultsAndInvalidUpdatesDoNotPersist() throws {
        var workspace = Workspace()
        let first = workspace.spaces[0].id
        XCTAssertTrue(workspace.updateDynamicEssentialPreferences(inSpace: first) { $0.enabled = false })
        let second = try XCTUnwrap(
            workspace.addSpace(name: "Second", profileID: workspace.profiles[0].id, isPrivate: false))
        XCTAssertEqual(workspace.spaces.first { $0.id == second }?.dynamicEssentials?.enabled, true)
        XCTAssertFalse(workspace.updateDynamicEssentialPreferences(inSpace: first) { $0.refreshMinutes = 0 })
        XCTAssertEqual(workspace.spaces[0].dynamicEssentials?.refreshMinutes, 5)
        XCTAssertFalse(workspace.updateDynamicEssentialPreferences(inSpace: UUID()) { $0.enabled = false })
    }
}
