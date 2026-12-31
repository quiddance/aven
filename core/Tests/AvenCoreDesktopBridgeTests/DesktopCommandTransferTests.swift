import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandTransferTests: XCTestCase {
    private func fixture() throws -> (DesktopWorkspace, DesktopCommandBar) {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: path) }
        var model = Workspace()
        let tab = AvenTab(url: try XCTUnwrap(URL(string: "https://current.test/")))
        model.spaces[0].tabs = [tab]
        model.spaces[0].selectedTabID = tab.id
        model.spaces.append(AvenSpace(name: "Other", profileID: model.profiles[0].id))
        try JSONEncoder().encode(model).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        XCTAssertTrue(bar.enableNewDocument())
        let request = try XCTUnwrap(bar.beginHistory())
        let match = try XCTUnwrap(
            HistoryMatch(snapshot: [
                "url": "https://example.test/news?secret=hidden#private", "title": "東京", "visited": 1.0,
            ]))
        XCTAssertTrue(
            bar.finishHistory(token: request.token, profile: request.profile, count: 1, counted: true) { _ in match })
        return (owner, bar)
    }

    func testSwiftMatchesSharedFixtureIncludingDenialAndHiddenAddress() throws {
        let (owner, bar) = try fixture()
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent("platforms/desktop/command-ui/tests/fixtures/command-v1.json")
        let expected = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [Any])
        XCTAssertEqual(expected.count, 3)
        for (index, frame) in expected.enumerated() {
            if index == 1 { bar.setQuery("unsupported:example") }
            if index == 2 { try owner.mutate { $0.selectedSpaceID = $0.spaces[1].id } }
            let data = transfer.refresh()
            XCTAssertEqual(transfer.revision, UInt64(index + 1))
            if frame is NSNull {
                XCTAssertNil(data)
                continue
            }
            var payload = try XCTUnwrap(frame as? [String: Any])
            payload["session"] = transfer.session.uuidString
            let bytes = try XCTUnwrap(data)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("hidden"))
            let actual = try JSONSerialization.jsonObject(with: bytes)
            XCTAssertEqual(
                try JSONSerialization.data(withJSONObject: actual, options: [.sortedKeys]),
                try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]))
        }
    }

    func testDuplicateAcrossGroupsClearsHandlesAndReorderingKeepsIdentity() throws {
        let (owner, bar) = try fixture()
        let rows = try XCTUnwrap(bar.projectedRows(includeFrequent: true))
        let first = try XCTUnwrap(rows.list.first)
        let second = try XCTUnwrap(rows.frequent.first)
        var handles = DesktopCommandHandles()
        XCTAssertEqual(handles.replace(rows), [1, 2])
        XCTAssertEqual(handles.replace(.init(list: [second, first], frequent: [])), [2, 1])
        XCTAssertNil(handles.replace(.init(list: [first], frequent: [first])))
        XCTAssertEqual(handles.replace(rows), [3, 4])
        XCTAssertNil(handles.replace(nil))
        XCTAssertEqual(handles.replace(rows), [5, 6])
        let other = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        XCTAssertTrue(other.enableNewDocument())
        let duplicate = try XCTUnwrap(other.projectedRows()?.list.first)
        XCTAssertNotEqual(first.id, duplicate.id)
        XCTAssertEqual(first.id.target, duplicate.id.target)
        XCTAssertNil(handles.replace(.init(list: [first, duplicate], frequent: [])))
    }
}
