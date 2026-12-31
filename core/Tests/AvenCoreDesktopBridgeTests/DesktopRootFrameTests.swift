import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopRootFrameTests: XCTestCase {
    private func fixture() throws -> (DesktopWorkspace, DesktopSidebarState, DesktopCommandBar) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("workspace.json")
        var model = Workspace()
        let tab = AvenTab(
            id: try SidebarFixture.id(7), url: try XCTUnwrap(URL(string: "https://regular.test/")), title: "Regular")
        model.spaces[0].id = try SidebarFixture.id(1)
        model.spaces[0].tabs = [tab]
        model.spaces[0].selectedTabID = tab.id
        model.selectedSpaceID = model.spaces[0].id
        try JSONEncoder().encode(model).write(to: path)
        let owner = try DesktopWorkspace(path: path.path)
        let bar = try XCTUnwrap(DesktopCommandBar(workspace: owner, editCurrent: false))
        XCTAssertTrue(bar.enableNewDocument())
        let history = try XCTUnwrap(bar.beginHistory())
        let match = try XCTUnwrap(
            HistoryMatch(snapshot: [
                "url": "https://example.test/news?secret=hidden#private", "title": "東京", "visited": 1.0,
            ]))
        XCTAssertTrue(
            bar.finishHistory(token: history.token, profile: history.profile, count: 1, counted: true) { _ in match })
        return (owner, DesktopSidebarState(windowID: owner.primaryWindowID, spaceID: model.selectedSpaceID), bar)
    }

    private func lines(_ name: String) throws -> [String] {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let url = repo.appendingPathComponent("platforms/desktop/desktop-view/tests/fixtures/\(name)-v1.jsonl")
        return try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
    }

    private func find(_ n: Int, previous: Bool = true, next: Bool = true, close: Bool = true)
        -> DesktopWindowTransfer.Find
    {
        .init(
            document: 1, generation: 1, queryRevision: 1, count: "\(n) of 2", spokenCount: "Match \(n) of 2",
            previous: previous, next: next, close: close, replacement: n == 1 ? "seed" : nil)
    }

    func testActualWindowFramesAndReturnedEvents() throws {
        let (owner, state, bar) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let transfer = DesktopWindowTransfer(owner: owner, window: state.windowID)
        let adapter = DesktopWindowTransfer.FindOwner(host: .windows)
        let frames = try lines("window")
        let events = try lines("window-events")
        enum FixtureError: Error { case unexpectedLineCount }
        guard frames.count == 3, events.count == 6 else { throw FixtureError.unexpectedLineCount }
        var session: String?
        var previous: Data?
        var bytes = Data()
        func capture(_ data: Data) -> Bool { bytes = data; return true }
        func canonical(_ bytes: Data) throws -> Data {
            try JSONSerialization.data(
                withJSONObject: JSONSerialization.jsonObject(with: bytes), options: [.sortedKeys])
        }
        for n in 1...3 {
            if n == 3 {
                XCTAssertTrue(transfer.clear(send: capture))
            } else {
                XCTAssertTrue(transfer.present(state, find: find(n), bar: bar, send: capture))
            }
            XCTAssertEqual(transfer.revision, UInt64(n))
            if let previous { XCTAssertNil(transfer.resolve(previous, state: state)) }
            var substitutions = [0: state.windowID.uuidString]
            if n != 3 {
                let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
                let body = try XCTUnwrap(outer["content"] as? [String: Any])
                substitutions[41 + n] = try XCTUnwrap(body["sidebar_token"] as? String)
                let commands = try XCTUnwrap(body["commands"] as? [String: Any])
                let id = try XCTUnwrap(commands["session"] as? String)
                if let session { XCTAssertEqual(session, id) }
                session = id
                substitutions[81] = id
            }
            func runtime(_ text: String) throws -> Data {
                var line = text
                for (key, value) in substitutions {
                    line = try line.replacingOccurrences(of: SidebarFixture.id(key).uuidString, with: value)
                }
                return Data(line.utf8)
            }
            XCTAssertEqual(try canonical(bytes), try canonical(runtime(frames[n - 1])))
            if n == 3 { continue }
            if n == 1 { XCTAssertNotNil(adapter.bind(transfer.root, generation: 1, revision: 1, on: 1)) }
            let index = (n - 1) * 3
            let tab = try runtime(events[index])
            previous = tab
            guard case .sidebar(.workspace(.selectTab, let id)) = transfer.resolve(tab, state: state) else {
                return XCTFail()
            }
            XCTAssertEqual(id, try SidebarFixture.id(7))
            guard case .command(.newDocument) = transfer.resolve(try runtime(events[index + 1]), state: state) else {
                return XCTFail()
            }
            let next = try runtime(events[index + 2])
            XCTAssertNil(transfer.resolve(next, state: state, findOwner: adapter, document: 2))
            guard
                case .find(.deferred(let pending)) = transfer.resolve(
                    next, state: state, findOwner: adapter, document: 1)
            else { return XCTFail() }
            XCTAssertEqual(pending.navigation, .next)
            XCTAssertNil(transfer.resolve(tab + Data([32]), state: state))
        }
    }

    func testFindRequiresAcceptedEditRevisionAndRetiresOnClose() throws {
        let (owner, state, _) = try fixture()
        defer { withExtendedLifetime(owner) {} }
        let transfer = DesktopWindowTransfer(owner: owner, window: state.windowID)
        let adapter = DesktopWindowTransfer.FindOwner(host: .windows)
        func deliver(_ payload: String) throws -> DesktopWindowTransfer.Result? {
            let event: [String: Any] = [
                "kind": "find", "payload": payload, "window": state.windowID.uuidString,
                "space": state.spaceID.uuidString, "version": 1, "revision": transfer.revision,
            ]
            let bytes = try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys])
            return transfer.resolve(bytes, state: state, findOwner: adapter, document: 1)
        }
        let initial = find(1, previous: false, next: false, close: false)
        XCTAssertTrue(transfer.present(state, find: initial, bar: nil) { _ in true })
        XCTAssertNotNil(adapter.bind(transfer.root, generation: 1, revision: 1, on: 1))
        let edit = #"{"generation":1,"edit":"updated","query_revision":2}"#
        guard case .find(.apply) = try deliver(edit) else { return XCTFail() }
        XCTAssertNil(try deliver(edit))
        let field = try XCTUnwrap(adapter.session.presentation)
        let close = #"{"generation":1,"action":"find.close"}"#
        XCTAssertNil(try deliver(close))
        XCTAssertNil(try deliver(#"{"generation":1,"action":"find.previous","query_revision":2}"#))
        XCTAssertNil(try deliver(#"{"generation":1,"action":"find.next","query_revision":3}"#))
        XCTAssertTrue(adapter.session.presentation === field)
        XCTAssertTrue(adapter.owns(transfer.root, generation: 1, on: 1))
        XCTAssertTrue(adapter.canNavigate)
        XCTAssertEqual(adapter.revision, 2)
        XCTAssertTrue(adapter.session.query == "updated")
        var echo = find(2, previous: false)
        echo.queryRevision = 2
        XCTAssertTrue(transfer.present(state, find: echo, bar: nil) { _ in true })
        XCTAssertNil(try deliver(#"{"generation":1,"action":"find.previous","query_revision":2}"#))
        let next = #"{"generation":1,"action":"find.next","query_revision":2}"#
        guard case .find(.deferred(let pending)) = try deliver(next) else { return XCTFail() }
        XCTAssertTrue(adapter.dispatch(pending, on: 1, eligible: false).isEmpty)
        guard case .find(.apply) = try deliver(close) else { return XCTFail() }
        XCTAssertNil(try deliver(close))
        XCTAssertFalse(
            transfer.present(state, find: echo, bar: nil) { _ in
                XCTFail(); return true
            })
    }

    func testRejectedDeliveryAndForeignBarFailClosed() throws {
        let (owner, state, bar) = try fixture()
        let transfer = DesktopWindowTransfer(owner: owner, window: state.windowID)
        let (other, _, foreign) = try fixture()
        defer { withExtendedLifetime(other) {} }
        XCTAssertFalse(
            transfer.present(state, find: nil, bar: foreign) { _ in
                XCTFail(); return true
            })
        XCTAssertFalse(transfer.present(state, find: find(1), bar: bar) { _ in false })
        XCTAssertFalse(
            transfer.present(state, find: find(2), bar: bar) { _ in
                XCTFail(); return true
            })
        XCTAssertTrue(transfer.clear { _ in true })
        XCTAssertFalse(
            transfer.present(state, find: nil, bar: bar) { _ in
                owner.protectedAccessChanged()
                return true
            })
    }
}
