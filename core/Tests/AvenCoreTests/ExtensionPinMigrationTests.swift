import XCTest
@testable import AvenCore

final class ExtensionPinMigrationTests: XCTestCase {
    func testProtectedSpaceSeedsLegacyPinsOnlyOnFirstUnlock() throws {
        var workspace = Workspace()
        let space = workspace.selectedSpaceID
        let profile = AvenProfile(name: "Protected")
        workspace.profiles.append(profile)
        let protection = SpaceProtectionSettings(method: .password, storageVersion: 2)
        _ = try XCTUnwrap(workspace.prepareProtectedSpace(space, profile: profile.id, protection: protection))
        workspace.unsealedSpaces.insert(space)
        let index = try XCTUnwrap(workspace.profiles.firstIndex { $0.id == profile.id })
        let id = String(repeating: "a", count: 32)
        let legacy = try JSONSerialization.data(withJSONObject: ["pinnedExtensionIDs": [id]])
        workspace.profiles[index].preferences = try JSONDecoder().decode(ProfilePreferences.self, from: legacy)

        func roundTrip(_ source: Workspace) throws -> Workspace {
            let payload = try ProtectedSpacePayload(workspace: source, space: space)
            let sealed = try source.sealingSpaces([space])
            XCTAssertFalse(try JSONEncoder().encode(sealed).contains(Data(id.utf8)))
            let saved = try JSONEncoder().encode(payload)
            return try JSONDecoder().decode(ProtectedSpacePayload.self, from: saved).restoring(in: sealed)
        }
        var restored = try roundTrip(workspace)
        XCTAssertEqual(restored.profiles[index].preferences?.extensionPins(in: space), [id])
        restored.profiles[index].preferences?.toggleExtensionPin(id, in: space, availableIDs: [id])
        XCTAssertEqual(try roundTrip(restored).profiles[index].preferences?.extensionPins(in: space), [])
    }
}
