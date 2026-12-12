import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class ApplicationIconSettingsTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    private func choice(_ owner: DesktopWorkspace) -> String? {
        let pointer = getDesktopApplicationIcon(Unmanaged.passUnretained(owner).toOpaque())
        defer { pointer?.deallocate() }
        return pointer.map { String(cString: $0) }
    }

    private func set(_ owner: DesktopWorkspace, expected: String, choice: String) -> Int32 {
        expected.withCString { previous in
            choice.withCString { next in
                setDesktopApplicationIcon(Unmanaged.passUnretained(owner).toOpaque(), previous, next, nil)
            }
        }
    }

    func testFourBundledChoicesPersistAndReloadWithoutChangingTabsOrOtherPreferences() throws {
        try withWorkspace { owner, path in
            _ = try owner.mutate { $0.updateBrowserPreferences { $0.showFullURL = true } }
            let spaces = owner.rawSnapshot?.spaces
            var previous = "ivory"
            XCTAssertEqual(choice(owner), previous)
            for next in ["cobalt", "midnight", "ember", "ivory"] {
                XCTAssertEqual(set(owner, expected: previous, choice: next), WorkspaceStatus.ok.rawValue)
                XCTAssertEqual(choice(owner), next)
                let restartPath = path.deletingLastPathComponent().appendingPathComponent("restart-\(next).json")
                try FileManager.default.copyItem(at: path, to: restartPath)
                let restarted = try DesktopWorkspace(path: restartPath.path)
                XCTAssertEqual(choice(restarted), next)
                XCTAssertEqual(restarted.rawSnapshot?.spaces, spaces)
                XCTAssertEqual(restarted.rawSnapshot?.preferences?.showFullURL, true)
                previous = next
            }
        }
    }

    func testSameChoiceIsSuccessfulWithoutRewritingFile() throws {
        try withWorkspace { owner, path in
            let before = try Data(contentsOf: path)
            XCTAssertEqual(set(owner, expected: "ivory", choice: "ivory"), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(try Data(contentsOf: path), before)
        }
    }

    func testStaleAndMalformedChoicesRefuseWithoutChangingMemoryOrSavedData() throws {
        try withWorkspace { owner, path in
            XCTAssertEqual(set(owner, expected: "ivory", choice: "cobalt"), 0)
            let snapshot = owner.rawSnapshot
            let bytes = try Data(contentsOf: path)
            for (previous, next) in [("ivory", "ember"), ("cobalt", "unknown"), ("unknown", "ivory")] {
                XCTAssertEqual(set(owner, expected: previous, choice: next), WorkspaceStatus.invalid.rawValue)
                XCTAssertEqual(owner.rawSnapshot, snapshot)
                XCTAssertEqual(try Data(contentsOf: path), bytes)
            }
            XCTAssertNil(getDesktopApplicationIcon(nil))
            XCTAssertEqual(setDesktopApplicationIcon(nil, nil, nil, nil), WorkspaceStatus.invalid.rawValue)
        }
    }

    func testSaveFailurePreservesPreviousInMemoryChoiceAndAllOtherState() throws {
        try withWorkspace { owner, path in
            let original = owner.rawSnapshot
            try FileManager.default.removeItem(at: path)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
            XCTAssertNotEqual(set(owner, expected: "ivory", choice: "ember"), WorkspaceStatus.ok.rawValue)
            XCTAssertEqual(choice(owner), "ivory")
            XCTAssertEqual(owner.rawSnapshot, original)
            var directory: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: path.path, isDirectory: &directory))
            XCTAssertTrue(directory.boolValue)
        }
    }
}
