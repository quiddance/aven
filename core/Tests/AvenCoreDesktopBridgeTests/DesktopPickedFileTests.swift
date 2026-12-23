import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopPickedFileTests: XCTestCase {
    private let control: UInt = 1 << 18

    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: path)
        try body(DesktopWorkspace(path: path.path), path)
    }

    func testOpenFileUsesOnlyThePickerAndTheExpectedSpace() throws {
        XCTAssertEqual(Action.openPickedFile.rawValue, 23)
        XCTAssertEqual(desktopWindowsShortcuts(nil, scope: .regular)[.openFile], [.init("o", modifiers: control)])
        for scope in DesktopShortcutScope.allCases where scope != .regular {
            XCTAssertFalse(scope.accepts(.openFile))
        }
        let file = "file:///C:/Documents/A%20note%20%231.txt"
        XCTAssertTrue(NavigationInput.isAllowed(try desktopPickedFile(file)))
        XCTAssertThrowsError(try browserURL(file))
        XCTAssertNil(desktopNavigation(file, searchEngine: .duckDuckGo))
        for bad in [
            "https://example.org", "file://server/share/x", "file:////server/x", "file:///tmp/x",
            "file:///C:/path/", "file:///C:/../x", "file:///C:/a%00b", "file:///C:/doc:stream",
            "file:///C:/a?x", "file:///C:/a#section",
        ] {
            XCTAssertThrowsError(try desktopPickedFile(bad), bad)
        }
        try withWorkspace { owner, path in
            let original = try XCTUnwrap(owner.snapshot)
            let space = original.spaces[0]
            let selected = space.selectedTabID?.uuidString ?? ""
            let plan = try XCTUnwrap(
                desktopShortcutIntent(
                    in: original, command: "openFile", selected: selected, flags: 0, library: -1, isPrivate: false))
            defer { plan.deallocate() }
            let json = try JSONSerialization.jsonObject(with: Data(String(cString: plan).utf8)) as? [String: Any]
            XCTAssertEqual(json?["kind"] as? String, "openFile")
            XCTAssertEqual(json?["id"] as? String, space.id.uuidString)
            XCTAssertEqual(json?["value"] as? String, space.profileID.uuidString)
            func open(_ id: UUID, _ profile: UUID) -> String? {
                var status: Int32 = -1
                let result = applyWorkspace(
                    Unmanaged.passUnretained(owner).toOpaque(), Action.openPickedFile.rawValue, id.uuidString, file,
                    profile.uuidString, &status, nil)
                defer { result?.deallocate() }
                return result.map { String(cString: $0) }
            }
            XCTAssertNil(open(UUID(), space.profileID))
            XCTAssertNil(open(space.id, UUID()))
            XCTAssertEqual(owner.snapshot?.spaces[0].tabs.count, space.tabs.count)
            let id = try XCTUnwrap(open(space.id, space.profileID))
            let saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: path))
            var tab = try XCTUnwrap(saved.spaces[0].tabs.first { $0.id.uuidString == id })
            XCTAssertEqual(saved.spaces[0].selectedTabID, tab.id)
            XCTAssertEqual(tab.url.absoluteString, file)
            XCTAssertEqual(tab.title, "A note #1.txt")
            XCTAssertTrue(tab.hasFileSelection(in: space.profileID))
            XCTAssertFalse(tab.hasFileSelection(in: UUID()))
            var duplicate = tab
            duplicate.id = UUID()
            XCTAssertFalse(duplicate.hasFileSelection(in: space.profileID))
            var migrated = saved
            let other = AvenProfile(name: "Other")
            migrated.profiles.append(other)
            _ = migrated.changeSpaceProfile(at: 0, to: other.id)
            let replacement = try XCTUnwrap(migrated.spaces[0].tabs.first { $0.url == tab.url })
            XCTAssertFalse(replacement.hasFileSelection(in: other.id))
            XCTAssertFalse(replacement.hasFileSelection(in: space.profileID))
            tab.url = try XCTUnwrap(URL(string: "https://example.org"))
            tab.url = try desktopPickedFile(file)
            XCTAssertFalse(tab.hasFileSelection(in: space.profileID))
        }
    }
}
