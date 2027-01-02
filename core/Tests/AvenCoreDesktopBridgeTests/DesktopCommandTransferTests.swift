import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopCommandTransferTests: XCTestCase {
    private func fixture() throws -> (DesktopWorkspace, DesktopCommandBar) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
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

    private func selection(_ transfer: DesktopCommandTransfer, handle: UInt64 = 1, kind: String = "result") -> Data {
        Data(
            """
            {"handle":\(handle),"kind":"\(kind)","revision":\(transfer.revision),"session":"\(transfer.session.uuidString)","version":1}
            """.utf8)
    }

    func testSharedSelectionFixtureResolvesOriginalTargetsAndRetires() throws {
        let (owner, bar) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true)
        XCTAssertNotNil(transfer.refresh())
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent(
            "platforms/desktop/desktop-view/tests/fixtures/command-selection-v1.jsonl")
        let events = try String(contentsOf: path, encoding: .utf8)
            .replacingOccurrences(of: "AAAAAAAA-BBBB-CCCC-DDDD-000000000081", with: transfer.session.uuidString)
            .split(whereSeparator: \.isNewline).map { Data($0.utf8) }
        guard events.count == 2 else { return XCTFail("Expected result and frequent selection fixtures") }
        XCTAssertEqual(transfer.resolve(events[0]), .newDocument)
        let original = try XCTUnwrap(URL(string: "https://example.test/news?secret=hidden#private"))
        XCTAssertEqual(transfer.resolve(events[1]), .frequent(original))
        XCTAssertNil(transfer.resolve(selection(transfer, handle: 2)))
        XCTAssertNil(transfer.resolve(selection(transfer, kind: "frequent")))
        XCTAssertNotNil(transfer.refresh())
        XCTAssertNil(transfer.resolve(events[0]))
        XCTAssertNil(transfer.resolve(events[1]))
        let latest = selection(transfer)
        XCTAssertEqual(transfer.resolve(latest), .newDocument)
        transfer.retire()
        XCTAssertNil(transfer.resolve(latest))
        XCTAssertNil(transfer.refresh())
    }

    func testMalformedDisabledAndForeignSelectionsFailClosed() throws {
        let (owner, bar) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: true)
        XCTAssertNotNil(transfer.refresh())
        let valid = String(decoding: selection(transfer), as: UTF8.self)
        for (key, invalid) in [
            ("1}", "2}"), ("1}", "1,}"), ("1}", "1,\"url\":1}"), ("1}", "1,\"version\":1}"),
            ("1}", "1.0}"), ("1}", "1e0}"), ("1}", "true}"), ("result", "site"),
            (transfer.session.uuidString, UUID().uuidString), ("\"handle\":1", "\"handle\":-1"),
            ("\"handle\":1", "\"handle\":18446744073709551616"), ("{", "{ "),
        ] {
            XCTAssertNil(transfer.resolve(Data(valid.replacingOccurrences(of: key, with: invalid).utf8)))
        }
        XCTAssertNil(transfer.resolve(Data([0xff])))
        XCTAssertNil(transfer.resolve(Data(repeating: 0, count: 161)))
        XCTAssertNil(transfer.resolve(selection(transfer, handle: 0)))
        XCTAssertNil(transfer.resolve(selection(transfer, handle: 99)))
        XCTAssertEqual(transfer.resolve(selection(transfer)), .newDocument)
        bar.setQuery("unsupported:example")
        XCTAssertNil(transfer.resolve(selection(transfer)))
        XCTAssertNotNil(transfer.refresh())
        XCTAssertNil(transfer.resolve(selection(transfer, handle: 3)))
    }

    func testNewSelectionAndSpaceRetirementRejectDisplayedHandles() throws {
        let (owner, bar) = try fixture()
        XCTAssertTrue(bar.configureCatalog(.all))
        bar.setQuery(">library")
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: false)
        XCTAssertNotNil(transfer.refresh())
        XCTAssertEqual(transfer.resolve(selection(transfer)), .action(.command(.downloads)))
        bar.moveSelection(1)
        XCTAssertNil(transfer.resolve(selection(transfer)))
        bar.moveSelection(-1)
        XCTAssertNil(transfer.resolve(selection(transfer)))
        XCTAssertNotNil(transfer.refresh())
        XCTAssertEqual(transfer.resolve(selection(transfer)), .action(.command(.downloads)))
        try owner.mutate { $0.selectedSpaceID = $0.spaces[1].id }
        XCTAssertNil(transfer.resolve(selection(transfer)))
        XCTAssertNil(transfer.refresh())
    }

    func testUnchangedVisibleSearchWithNewNativeDestinationIsStale() throws {
        let (owner, bar) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        bar.setQuery("coffee")
        let request = try XCTUnwrap(bar.beginHistory())
        let transfer = DesktopCommandTransfer(bar: bar, includeFrequent: false)
        func search(_ path: String) throws {
            let url = try XCTUnwrap(URL(string: "https://search.test/\(path)"))
            XCTAssertTrue(
                bar.setNativeSearch(
                    profile: request.profile, query: "coffee", state: 1,
                    suggestions: false, epoch: 1, urls: ["coffee": url]))
        }
        try search("first")
        XCTAssertNotNil(transfer.refresh())
        let before = try XCTUnwrap(bar.projectedRows())
        XCTAssertEqual(transfer.resolve(selection(transfer)), .navigation)
        try search("second")
        XCTAssertEqual(before, bar.projectedRows())
        XCTAssertNil(transfer.resolve(selection(transfer)))
    }
}
