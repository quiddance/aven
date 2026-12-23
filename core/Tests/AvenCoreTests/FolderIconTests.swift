import Foundation
import XCTest

@testable import AvenCore

final class FolderIconTests: XCTestCase {
    func testRejectsBlankIconEditsWithoutInvalidatingLegacySnapshots() throws {
        var workspace = Workspace()
        let folder = AvenFolder(name: "Reference")
        let space = workspace.spaces[0].id
        workspace.spaces[0].folders = [folder]
        for blank in ["\u{00A0}", "\u{2003}", " "] {
            XCTAssertFalse(workspace.setFolderIcon(folder.id, icon: blank, inSpace: space))
            XCTAssertEqual(workspace.spaces[0].folders[0], folder)
            var legacy = workspace
            legacy.spaces[0].folders[0].icon = blank
            try legacy.validate()
        }
        XCTAssertTrue(workspace.setFolderIcon(folder.id, icon: "\u{2003}folder\u{00A0}", inSpace: space))
        XCTAssertEqual(workspace.spaces[0].folders[0].icon, "folder")
    }

    func testSpacePresetsAndLegacyEmojiPersistAsFolderIcons() throws {
        var workspace = Workspace()
        workspace.spaces[0].folders = [AvenFolder(name: "Reference"), AvenFolder(name: "Other")]
        let folder = try XCTUnwrap(workspace.spaces[0].folders.first?.id)
        let other = workspace.spaces[0].folders[1]
        for icon in SpaceSymbols.presets.map(\.symbol) + ["📁", "🛠️", "👨‍👩‍👧", "🇬🇪", "x"] {
            XCTAssertTrue(workspace.setFolderIcon(folder, icon: icon, inSpace: workspace.spaces[0].id), icon)
            try workspace.validate()
            let restored = try WorkspaceSnapshot.decode(
                WorkspaceSnapshot.encode(workspace, includeSessionHistory: true)
            ).workspace
            XCTAssertEqual(restored.spaces[0].folders[0].icon, icon)
            XCTAssertEqual(restored.spaces[0].folders[1], other)
        }
        for invalid in ["", "not-an-icon", "folder.fill", "two emojis 🐈🐕"] {
            let original = workspace
            XCTAssertFalse(workspace.setFolderIcon(folder, icon: invalid, inSpace: workspace.spaces[0].id))
            XCTAssertEqual(workspace, original)
            workspace.spaces[0].folders[0].icon = invalid
            XCTAssertThrowsError(try workspace.validate())
            workspace = original
        }
    }
}
