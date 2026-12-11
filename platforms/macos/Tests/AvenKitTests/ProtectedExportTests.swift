import AvenCore
import XCTest

@testable import AvenKit

final class ProtectedExportTests: XCTestCase {
    func testFileExportExcludesPrivateDataWithoutChangingTheLocalWorkspace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var workspace = Workspace()
        let profile = AvenProfile(name: "private-export-fixture")
        var space = AvenSpace(name: "private-export-fixture", profileID: profile.id)
        space.tabs = [AvenTab(url: try XCTUnwrap(URL(string: "https://private-export-fixture.test/")))]
        workspace.profiles.append(profile)
        workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id))
        let original = workspace
        let destination = folder.appendingPathComponent("Export.json")
        try workspace.export(to: destination)
        let data = try Data(contentsOf: destination)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("private-export-fixture"))
        XCTAssertEqual(try Workspace.load(from: destination).spaces.count, 1)
        XCTAssertEqual(workspace, original)
    }
}
