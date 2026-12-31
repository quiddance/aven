import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopWindowToolbarTests: XCTestCase {
    private typealias Root = DesktopWindowTransfer

    private func state(_ fixture: ToolbarFixture) throws -> DesktopSidebarState {
        .init(windowID: fixture.window, spaceID: try XCTUnwrap(fixture.owner.snapshot?.selectedSpaceID))
    }

    private func event(_ frame: Data, _ action: String, revision: UInt64? = nil) throws -> Data {
        let outer = try XCTUnwrap(JSONSerialization.jsonObject(with: frame) as? [String: Any])
        let content = try XCTUnwrap(outer["content"] as? [String: Any])
        let toolbar = try XCTUnwrap(content["toolbar"] as? [String: Any])
        let window = try XCTUnwrap(outer["window"] as? String)
        let space = try XCTUnwrap(content["space"] as? String)
        let original = try XCTUnwrap(outer["revision"] as? UInt64)
        XCTAssertEqual(toolbar["window"] as? String, window)
        XCTAssertEqual(toolbar["version"] as? Int, 1)
        let key = action == "edit-current" ? "address" : "navigation"
        let control = try XCTUnwrap(toolbar[key] as? [String: Any])
        let token = try XCTUnwrap(control["token"] as? String)
        return try JSONSerialization.data(
            withJSONObject: [
                "version": 1, "window": window, "space": space, "revision": revision ?? original,
                "kind": "toolbar", "payload": "1|\(window)|\(token)|\(action)",
            ], options: .sortedKeys)
    }

    func testCurrentActionsAndRetiredTokens() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        var frame = Data()
        for (index, action) in ["edit-current", "back", "forward", "stop", "reload"].enumerated() {
            let target = fixture.prepare(index)
            let old = frame
            XCTAssertTrue(
                root.present(state, find: nil, bar: nil) {
                    frame = $0; return true
                })
            if index > 0 {
                XCTAssertNil(root.resolve(try event(old, "back"), state: state))
                XCTAssertNil(root.resolve(try event(old, "back", revision: root.revision), state: state))
            }
            let click = try event(frame, action)
            guard case .toolbar(let actual) = root.resolve(click, state: state) else { return XCTFail() }
            XCTAssertEqual(actual, target)
            XCTAssertNil(root.resolve(click, state: state))
            XCTAssertNil(root.resolve(try event(frame, index == 0 ? "back" : "edit-current"), state: state))
        }
    }

    func testRevocationFailedDeliveryAndIsolation() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        var admitted = true
        let root = Root(owner: fixture.owner, window: fixture.window) { admitted ? fixture.selection : nil }
        var frame = Data()
        func capture(_ data: Data) -> Bool { frame = data; return true }
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        let click = try event(frame, "back")
        let peer = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        XCTAssertTrue(peer.present(state, find: nil, bar: nil, send: capture))
        XCTAssertNil(peer.resolve(click, state: state))
        admitted = false
        XCTAssertNil(root.resolve(click, state: state))
        admitted = true
        XCTAssertNil(root.resolve(click, state: state))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) {
                frame = $0; return false
            })
        XCTAssertNil(root.resolve(try event(frame, "edit-current"), state: state))
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) {
                frame = $0; fixture.selection.generation = UUID(); return true
            })
        XCTAssertNil(root.resolve(try event(frame, "edit-current"), state: state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil, send: capture))
        XCTAssertTrue(root.clear { _ in true })
        XCTAssertNil(root.resolve(try event(frame, "back", revision: root.revision), state: state))
        admitted = false
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
    }

    func testSelectionReadCannotMixRootRevisions() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        var onRead: (() -> Void)?
        let root = Root(owner: fixture.owner, window: fixture.window) {
            onRead?()
            return fixture.selection
        }
        onRead = { fixture.owner.protectedAccessChanged() }
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
        onRead = nil
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil) {
                frame = $0; return true
            })
        let click = try event(frame, "edit-current")
        onRead = {
            XCTAssertFalse(
                root.clear { _ in
                    XCTFail(); return true
                })
            XCTAssertNil(root.resolve(click, state: state))
            fixture.owner.protectedAccessChanged()
        }
        XCTAssertNil(root.resolve(click, state: state))
        onRead = nil
        XCTAssertNil(root.resolve(click, state: state))
        fixture.selection.address.window = UUID()
        XCTAssertFalse(
            root.present(state, find: nil, bar: nil) { _ in
                XCTFail(); return true
            })
    }
}

extension DesktopWindowToolbarTests {
    private func find(_ generation: UInt64, seed: Bool = true) -> Root.Find {
        .init(
            document: generation, generation: generation, queryRevision: 1, count: "1 of 2",
            spokenCount: "Match 1 of 2", previous: true, next: true, close: true, replacement: seed ? "seed" : nil)
    }

    private func reload(_ fixture: ToolbarFixture) throws {
        let id = try XCTUnwrap(fixture.selection.navigation?.identity)
        let document = UUID()
        fixture.selection.generation = UUID()
        fixture.selection.address.page?.document = document
        fixture.selection.navigation?.identity = .init(
            window: id.window, tab: id.tab, profile: id.profile, page: id.page, document: document, epoch: id.epoch)
    }

    func testContinuingFindRejectsSameURLReplacementAndMissingPage() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        XCTAssertTrue(root.present(state, find: find(1), bar: nil) { _ in true })
        XCTAssertTrue(root.present(state, find: find(1, seed: false), bar: nil) { _ in true })
        try reload(fixture)
        XCTAssertFalse(
            root.present(state, find: find(1, seed: false), bar: nil) { _ in
                XCTFail(); return true
            })
        XCTAssertTrue(root.present(state, find: find(2), bar: nil) { _ in true })
        try fixture.owner.mutate {
            $0.spaces[0].tabs = []
            $0.spaces[0].selectedTabID = nil
        }
        fixture.selection.address.page = nil
        fixture.selection.navigation = nil
        fixture.selection.nativePage = nil
        XCTAssertFalse(
            root.present(state, find: find(3), bar: nil) { _ in
                XCTFail(); return true
            })
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
    }

    func testToolbarConsumptionKeepsFindUntilDocumentChanges() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let owner = Root.FindOwner(host: .windows)
        var frame = Data()
        XCTAssertTrue(
            root.present(state, find: find(1), bar: nil) {
                frame = $0; return true
            })
        XCTAssertNotNil(owner.bind(root.root, generation: 1, revision: 1, on: 1))
        XCTAssertNotNil(root.resolve(try event(frame, "back"), state: state))
        func deliver(_ revision: UInt64) throws -> Root.Result? {
            let payload = #"{"generation":1,"edit":"updated\#(revision)","query_revision":\#(revision)}"#
            let envelope: [String: Any] = [
                "kind": "find", "payload": payload, "window": state.windowID.uuidString,
                "space": state.spaceID.uuidString, "version": 1, "revision": root.revision,
            ]
            let bytes = try JSONSerialization.data(withJSONObject: envelope, options: .sortedKeys)
            return root.resolve(bytes, state: state, findOwner: owner, document: 1)
        }
        guard case .find(.apply) = try deliver(2) else { return XCTFail() }
        let original = fixture.selection
        try reload(fixture)
        XCTAssertNil(try deliver(3))
        fixture.selection = original
        XCTAssertNil(try deliver(3))
        XCTAssertEqual(owner.revision, 2)
    }

    func testPageFocusRequiresTheSameWindowAndRetainedDocumentOnce() throws {
        let fixture = try ToolbarFixture()
        let state = try state(fixture)
        let root = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        let other = Root(owner: fixture.owner, window: fixture.window) { fixture.selection }
        func reject(_ data: Data) -> Bool {
            XCTFail("Stale focus reached the host")
            return false
        }
        XCTAssertNil(root.pageFocusTarget(state))
        for candidate in [root, other] {
            XCTAssertTrue(candidate.present(state, find: find(1), bar: nil) { _ in true })
        }
        let target = try XCTUnwrap(root.pageFocusTarget(state))
        XCTAssertFalse(other.present(state, find: nil, bar: nil, focusPage: target, send: reject))
        var bytes = Data()
        XCTAssertTrue(
            root.present(state, find: nil, bar: nil, focusPage: target) {
                bytes = $0
                return true
            })
        let frame = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let content = try XCTUnwrap(frame["content"] as? [String: Any])
        XCTAssertEqual(content["focus_page"] as? UInt64, 1)
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: target, send: reject))
        XCTAssertNil(root.pageFocusTarget(state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
        let stale = try XCTUnwrap(root.pageFocusTarget(state))
        try reload(fixture)
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: stale, send: reject))
        XCTAssertNil(root.pageFocusTarget(state))
        XCTAssertTrue(root.present(state, find: nil, bar: nil) { _ in true })
        let retired = try XCTUnwrap(root.pageFocusTarget(state))
        XCTAssertTrue(root.clear { _ in true })
        XCTAssertFalse(root.present(state, find: nil, bar: nil, focusPage: retired, send: reject))
    }
}
