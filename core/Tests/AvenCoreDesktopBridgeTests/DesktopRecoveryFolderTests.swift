import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopRecoveryFolderTests: XCTestCase {
    func testNoOwnerOrReceiver() {
        XCTAssertEqual(desktopWorkspaceRecoveryDirectory(nil, nil, nil), 0)
        XCTAssertEqual(desktopWorkspaceRecoveryDirectory(nil, nil) { _, _ in XCTFail() }, 0)
    }

    func testUsesWorkspaceParentWithoutCreatingBackups() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Aven #é \(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("Workspace.json")
        let expected = root.appendingPathComponent("Workspace Backups", isDirectory: true)
        let owner = try DesktopWorkspace(path: file.path)
        let handle = Unmanaged.passUnretained(owner).toOpaque()
        defer { withExtendedLifetime(owner) {} }
        owner.visiting = true
        XCTAssertEqual(desktopWorkspaceRecoveryDirectory(handle, nil) { _, _ in XCTFail() }, 0)
        owner.visiting = false
        let bytes = NSMutableData()
        let result = desktopWorkspaceRecoveryDirectory(handle, Unmanaged.passUnretained(bytes).toOpaque()) {
            context, path in
            Unmanaged<NSMutableData>.fromOpaque(context!).takeUnretainedValue().append(Data(String(cString: path).utf8))
        }
        XCTAssertEqual(result, 1)
        let directory = URL(fileURLWithPath: String(decoding: bytes as Data, as: UTF8.self), isDirectory: true)
        // Windows can return an 8.3 alias for the temporary directory. Resolve the existing
        // parent before comparing the name of the intentionally absent child.
        XCTAssertEqual(directory.lastPathComponent, expected.lastPathComponent)
        let marker = UUID().uuidString
        let token = Data(UUID().uuidString.utf8)
        try token.write(to: root.appendingPathComponent(marker))
        let sibling = directory.deletingLastPathComponent().appendingPathComponent(marker)
        XCTAssertEqual(try Data(contentsOf: sibling), token)
        XCTAssertFalse(FileManager.default.fileExists(atPath: expected.path))
    }
}
