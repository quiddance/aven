import XCTest
@testable import AvenCore

final class CreationIconTests: XCTestCase {
    func testEveryPickerIconPersistsForProfilesAndSpaces() throws {
        for icon in SpaceSymbols.presets.map(\.symbol) + ["🧑🏽‍💻", "🏡"] {
            var workspace = Workspace()
            let profile = try XCTUnwrap(workspace.addProfile(name: " Work ", icon: icon, isPrivate: false))
            let space = try XCTUnwrap(
                workspace.addSpace(name: " Work ", profileID: profile.id, isPrivate: false, symbol: icon))
            let restored = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
            XCTAssertEqual(restored.profiles.first { $0.id == profile.id }?.icon, icon)
            XCTAssertEqual(restored.spaces.first { $0.id == space }?.symbol, icon)
            XCTAssertTrue(workspace.editProfile(profile.id, name: "Updated", icon: icon))
        }
    }

    func testUnknownIconsAreRefusedWithoutChangingWorkspace() throws {
        var workspace = Workspace()
        let before = workspace
        for icon in ["", "made.up.symbol", "https://example.com/icon.svg"] {
            XCTAssertNil(workspace.addProfile(name: "Work", icon: icon, isPrivate: false))
            XCTAssertFalse(workspace.editProfile(workspace.profiles[0].id, name: "Work", icon: icon))
            XCTAssertNil(
                workspace.addSpace(name: "Work", profileID: workspace.profiles[0].id, isPrivate: false, symbol: icon))
            XCTAssertEqual(workspace, before)
        }
        XCTAssertNotNil(workspace.addProfile(name: "No icon", icon: nil, isPrivate: false))
    }
}
