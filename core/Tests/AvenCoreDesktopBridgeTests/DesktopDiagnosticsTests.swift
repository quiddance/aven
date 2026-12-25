import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopDiagnosticsTests: XCTestCase {
    func testUnreadableHistoryDisablesTheWindowsSwitchEvenAfterRevocation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("reports.json"), withIntermediateDirectories: true)
        let controls = try XCTUnwrap(
            DesktopDiagnostics(
                directory: root, version: "1.2.3", osVersion: "10.0.0", marker: String(repeating: "a", count: 64)))
        for action in [DiagnosticsAction.read, .disable, .enable] {
            let state = try XCTUnwrap(controls.apply(action))
            let value = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(state.utf8)) as? [String: Any])
            XCTAssertEqual(value["paused"] as? Bool, true)
            XCTAssertEqual(value["enabled"] as? Bool, false)
        }
    }

    func testWindowsBridgeCanOnlyControlLocalConsentAndReadSanitizedLog() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("Workspace.json")
        let owner = try DesktopWorkspace(path: path.path)
        let original = try Data(contentsOf: path)
        let marker = String(repeating: "a", count: 64)
        func invoke(_ action: Int32, starting: Bool = false) throws -> [String: Any]? {
            let result = withExtendedLifetime(owner) {
                let pointer = Unmanaged.passUnretained(owner).toOpaque()
                if starting { return desktopWindowsDiagnostics(pointer, action, "1.2.3", marker) }
                return desktopWindowsDiagnostics(pointer, action, nil, nil)
            }
            guard let result else { return nil }
            defer { disposeString(result) }
            return try JSONSerialization.jsonObject(with: Data(String(cString: result).utf8)) as? [String: Any]
        }
        XCTAssertNil(try invoke(1))
        XCTAssertNotNil(try invoke(-1, starting: true))
        XCTAssertNil(try invoke(-1, starting: true))
        XCTAssertNil(try invoke(1, starting: true))
        XCTAssertNil(try invoke(88))
        XCTAssertEqual(try invoke(0)?["enabled"] as? Bool, false)
        XCTAssertEqual(try invoke(1)?["enabled"] as? Bool, true)
        XCTAssertEqual(try invoke(0)?["entries"] as? [[String: String]], [])
        let reporter = try XCTUnwrap(owner.file.diagnostics?.reporter)
        let backup = root.appendingPathComponent("original.json")
        try FileManager.default.moveItem(at: path, to: backup)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        XCTAssertThrowsError(try owner.file.save(XCTUnwrap(owner.snapshot)))
        try FileManager.default.removeItem(at: path)
        try FileManager.default.moveItem(at: backup, to: path)
        let entries = try XCTUnwrap(try invoke(0)?["entries"] as? [[String: String]])
        XCTAssertEqual(entries.first?["status"], "Saved locally")
        let json = try XCTUnwrap(entries.first?["json"])
        XCTAssertTrue(json.contains("workspace_save_invalid"))
        XCTAssertFalse(json.contains(marker))
        XCTAssertFalse(json.contains(root.path))
        XCTAssertEqual(try invoke(3)?["enabled"] as? Bool, true)
        XCTAssertTrue(reporter.entries.isEmpty)
        XCTAssertEqual(try invoke(2)?["enabled"] as? Bool, false)
        XCTAssertEqual(try Data(contentsOf: path), original)
    }
}
