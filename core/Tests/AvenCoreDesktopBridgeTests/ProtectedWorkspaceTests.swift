import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class ProtectedWorkspaceTests: XCTestCase {
    func testAuthenticationSupportDoesNotAuthorizeRewritingAnEncryptedMacWorkspace() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let space = workspace.spaces[0]
        XCTAssertTrue(
            workspace.setSpaceProtection(.password, space: space.id, profile: space.profileID, storageVersion: 1))
        workspace.unsealedSpaces.insert(space.id)
        let sealed = try workspace.sealingSpaces([space.id])
        let bytes = try JSONEncoder().encode(sealed)
        try bytes.write(to: url)
        let file = try WorkspaceFile(path: url.path, supportsProtection: true)
        XCTAssertThrowsError(try file.load()) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }
        try file.enableProtectionPersistence()
        XCTAssertThrowsError(try file.save(sealed)) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testUnsupportedClientPreservesProtectedWorkspaceBytes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        workspace.spaces[0].protection = .init(method: .password)
        workspace.version = 2
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/private")))
        workspace.spaces[0].tabs = [tab]
        workspace.spaces[0].selectedTabID = tab.id
        var bytes = try JSONEncoder().encode(workspace)
        // Credential migration must not rewrite a file this client cannot protect.
        bytes = Data(
            String(decoding: bytes, as: UTF8.self).replacingOccurrences(
                of: "example.test", with: "user:secret@example.test"
            ).utf8)
        try bytes.write(to: url)
        let file = try WorkspaceFile(path: url.path)
        XCTAssertThrowsError(try file.load()) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
        XCTAssertThrowsError(try file.save(workspace)) { XCTAssertEqual($0 as? WorkspaceStatus, .unsupported) }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
