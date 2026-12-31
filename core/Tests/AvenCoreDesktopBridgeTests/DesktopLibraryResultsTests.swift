import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopLibraryResultsTests: XCTestCase {
    private typealias Scope = DesktopLibraryArchive.Scope
    private let address = "https://archive.invalid/private-path?secret=1"

    private func id(_ index: Int) throws -> UUID {
        try XCTUnwrap(UUID(uuidString: String(format: "AAAAAAAA-BBBB-CCCC-DDDD-%012d", index)))
    }

    private func fixture() throws -> (DesktopWorkspace, Scope, URL) {
        var workspace = Workspace()
        let space = workspace.spaces[0]
        func item(_ index: Int, _ title: String, _ address: String) throws -> ArchivedTab {
            let tab = AvenTab(url: try XCTUnwrap(URL(string: address)), title: title)
            return ArchivedTab(
                id: try id(index), tab: tab, spaceID: space.id, profileID: space.profileID,
                closedAt: Date(timeIntervalSince1970: TimeInterval(1700000004 - index)))
        }
        workspace.archivedTabs = try [
            item(2, address, address), item(3, "Internal", "chrome://settings"), item(4, "東京", address),
        ]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        return (
            owner,
            Scope(
                window: owner.primaryWindowID, space: space.id, profile: space.profileID,
                isPrivate: false, presentation: UUID()), file
        )
    }

    private func intent(_ view: DesktopLibraryResults, _ record: Int = 4) throws -> Data {
        Data("1|\(view.session.uuidString)|\(view.revision)|\(try id(record).uuidString)".utf8)
    }

    func testSharedFrameAndRestoreIntentDoNotExposeAddressOrMutate() throws {
        let (owner, scope, file) = try fixture()
        let before = try Data(contentsOf: file)
        let revision = owner.revision
        let view = DesktopLibraryResults(owner: owner, scope: scope, query: "")
        let bytes = try XCTUnwrap(view.refresh(in: scope, query: "", restoring: false))
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("private-path"))
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent("platforms/desktop/library-view/tests/fixtures/archive-v1.json")
        let data = try String(contentsOf: path, encoding: .utf8)
            .replacingOccurrences(of: id(1).uuidString, with: view.session.uuidString)
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any])
        let frame = try XCTUnwrap(expected["frame"])
        let actual = try JSONSerialization.jsonObject(with: bytes)
        XCTAssertEqual(
            try JSONSerialization.data(withJSONObject: frame, options: [.sortedKeys]),
            try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]))
        let action = Data(try XCTUnwrap(expected["intent"] as? String).utf8)
        XCTAssertEqual(
            view.resolve(action, in: scope, query: "", restoring: false),
            .init(window: scope.window, profile: scope.profile, record: try id(4)))
        XCTAssertNil(view.resolve(action, in: scope, query: "", restoring: false))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(owner.revision, revision)
    }

    func testMissingDisabledRetiredAndMalformedSelections() throws {
        let (owner, scope, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let view = DesktopLibraryResults(owner: owner, scope: scope, query: "")
        func show(_ restoring: Bool = false) throws -> Data {
            XCTAssertNotNil(view.refresh(in: scope, query: "", restoring: restoring))
            return try intent(view)
        }
        func reject(_ input: Data, restoring: Bool = false) {
            XCTAssertNil(view.resolve(input, in: scope, query: "", restoring: restoring))
        }
        let other = DesktopLibraryResults(owner: owner, scope: scope, query: "")
        XCTAssertNotNil(other.refresh(in: scope, query: "", restoring: false))
        _ = try show()
        reject(try intent(other))
        let old = try show()
        _ = try show()
        reject(old)
        for record in [3, 9] {
            _ = try show()
            reject(try intent(view, record))
        }
        reject(try show() + Data([0]))
        reject(try show(true))
        reject(try show(), restoring: true)
        let current = try show()
        view.retire()
        reject(current)
        let empty = DesktopLibraryResults(owner: owner, scope: scope, query: "no match")
        let bytes = try XCTUnwrap(empty.refresh(in: scope, query: "no match", restoring: false))
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        XCTAssertEqual((frame["rows"] as? [Any])?.count, 0)
        XCTAssertNil(empty.resolve(try intent(empty), in: scope, query: "no match", restoring: false))
        XCTAssertNil(empty.refresh(in: scope, query: "", restoring: false))
    }

    func testOwnerWindowProfileAndQueryReplacementRetireRestore() throws {
        let (owner, scope, _) = try fixture()
        let view = DesktopLibraryResults(owner: owner, scope: scope, query: "")
        let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
        func show() throws -> Data {
            XCTAssertNotNil(view.refresh(in: scope, query: "", restoring: false))
            return try intent(view)
        }
        for current in [
            Scope(
                window: child.id, space: scope.space, profile: scope.profile, isPrivate: false,
                presentation: scope.presentation),
            Scope(
                window: scope.window, space: scope.space, profile: UUID(), isPrivate: false,
                presentation: scope.presentation),
            Scope(
                window: scope.window, space: scope.space, profile: scope.profile, isPrivate: false, presentation: UUID()
            ),
        ] {
            XCTAssertNil(view.resolve(try show(), in: current, query: "", restoring: false))
            XCTAssertNil(view.refresh(in: current, query: "", restoring: false))
        }
        XCTAssertNil(view.resolve(try show(), in: scope, query: "東京", restoring: false))
        let previous = try show()
        owner.protectedAccessChanged()
        XCTAssertNil(view.resolve(previous, in: scope, query: "", restoring: false))
        let before = try show()
        let other = AvenProfile(name: "Other")
        try owner.mutate { workspace in
            workspace.profiles.append(other)
            workspace.spaces[0].profileID = other.id
        }
        XCTAssertNil(view.resolve(before, in: scope, query: "", restoring: false))
        XCTAssertNil(view.refresh(in: scope, query: "", restoring: false))
        withExtendedLifetime(child) {}
    }
}
