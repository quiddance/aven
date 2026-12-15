import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWorkspaceExportTests: XCTestCase {
    func testUnavailableWorkspaceAndSink() {
        XCTAssertNil(desktopWorkspaceExportCapture(nil))
        XCTAssertEqual(desktopWorkspaceExportWrite(nil, nil, nil), 0)
        desktopWorkspaceExportClose(nil)
    }

    #if !os(Windows)
        func testSnapshotOutlivesOwnerAndOmitsProtectedData() throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let file = root.appendingPathComponent("Workspace.json")
            var state = Workspace()
            state.spaces[0].name = "Regular"
            let profile = AvenProfile(name: "omit-profile")
            let space = AvenSpace(name: "omit-space", profileID: profile.id)
            state.profiles.append(profile)
            state.spaces.append(space)
            XCTAssertTrue(state.setSpaceProtection(.password, space: space.id, profile: profile.id))
            state.selectedSpaceID = space.id
            let original = try JSONEncoder().encode(state)
            try original.write(to: file)
            let captured: UnsafeMutableRawPointer
            do {
                let owner = try DesktopWorkspace(path: file.path, supportsProtection: true)
                let workspace = Unmanaged.passUnretained(owner).toOpaque()
                owner.visiting = true
                XCTAssertNil(desktopWorkspaceExportCapture(workspace))
                owner.visiting = false
                captured = try XCTUnwrap(desktopWorkspaceExportCapture(workspace))
            }
            defer { desktopWorkspaceExportClose(captured) }
            XCTAssertEqual(desktopWorkspaceExportWrite(captured, nil, nil), 0)
            XCTAssertEqual(desktopWorkspaceExportWrite(captured, nil) { _, _, _ in 0 }, 0)
            let output = NSMutableData()
            let result = desktopWorkspaceExportWrite(captured, Unmanaged.passUnretained(output).toOpaque()) {
                context, bytes, count in
                Unmanaged<NSMutableData>.fromOpaque(context!).takeUnretainedValue().append(bytes, length: Int(count))
                return 1
            }
            XCTAssertEqual(result, 1)
            let data = output as Data
            XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("omit-"))
            let exported = try WorkspaceSnapshot.decode(data).workspace
            XCTAssertEqual(exported.spaces.map(\.name), ["Regular"])
            XCTAssertEqual(exported.profiles.map(\.id), [state.profiles[0].id])
            XCTAssertEqual(exported.selectedSpaceID, state.spaces[0].id)
            XCTAssertEqual(try Data(contentsOf: file), original)
        }
    #endif
}
