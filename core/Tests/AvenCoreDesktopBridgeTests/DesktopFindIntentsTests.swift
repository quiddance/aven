import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopFindIntentsTests: XCTestCase {
    private typealias Adapter = DesktopFindIntents<Int>
    private let root = Adapter.Root()
    private let buttons = Adapter.Buttons(previous: true, next: true, close: true)
    private var adapter = Adapter(host: .windows)

    private func ingest(_ json: String, page: Int = 1) -> Adapter.Delivery {
        adapter.ingest(Data(json.utf8), from: root, on: page, buttons: buttons)
    }

    private func search(_ delivery: Adapter.Delivery, forward: Bool = true, next: Bool = false) throws
        -> Adapter.Session.Request
    {
        guard case .apply(let effects) = delivery, effects.count == 1,
            case .search(1, let token, _, forward, next) = effects.first
        else {
            throw Failure.unexpectedEffect
        }
        return token
    }

    private enum Failure: Error {
        case unexpectedEffect
    }

    private let edit = #"{"generation":2,"query_revision":2,"edit":"changed"}"#
    private let next = #"{"generation":2,"query_revision":2,"action":"find.next"}"#
    private let close = #"{"generation":2,"action":"find.close"}"#

    func testRustExamplesAndModifiers() throws {
        for host in [Adapter.Session.Host.macOS, .windows] {
            adapter = Adapter(host: host)
            XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
            XCTAssertNotNil(adapter.replace("seed", revision: 3, from: root, generation: 2, on: 1))
            let edit = #"{"generation":2,"query_revision":4,"edit":"changed"}"#
            _ = try search(ingest(edit))
            XCTAssertTrue(adapter.session.query == "changed")
            let plain =
                #"{"generation":2,"query_revision":4,"submit":{"shift":false,"command":false,"alt":false,"control":false}}"#
            let modified =
                #"{"generation":2,"query_revision":4,"submit":{"shift":true,"command":true,"alt":true,"control":true}}"#
            for (json, backward) in [(plain, false), (modified, true)] {
                guard case .deferred(let pending) = ingest(json) else { return XCTFail() }
                XCTAssertEqual(
                    pending.navigation,
                    .submit(.init(shift: backward, control: backward, alt: backward, command: backward)))
                _ = try search(.apply(adapter.dispatch(pending, on: 1, eligible: true)), forward: !backward, next: true)
            }
        }
    }

    func testConsumeOnceEvenWhenIneligibleAndPreserveIndependentKeystrokes() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        _ = try search(ingest(edit))
        guard case .deferred(let blocked) = ingest(next), case .deferred(let first) = ingest(next),
            case .deferred(let second) = ingest(next)
        else { return XCTFail() }
        XCTAssertTrue(adapter.dispatch(blocked, on: 1, eligible: false).isEmpty)
        XCTAssertTrue(adapter.dispatch(blocked, on: 1, eligible: true).isEmpty)
        let a = try search(.apply(adapter.dispatch(first, on: 1, eligible: true)), next: true)
        XCTAssertTrue(adapter.dispatch(first, on: 1, eligible: true).isEmpty)
        let b = try search(.apply(adapter.dispatch(second, on: 1, eligible: true)), next: true)
        XCTAssertFalse(a === b)
    }

    func testUnknownEditFollowedByNavigationCannotReuseOldQuery() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        _ = try search(ingest(edit))
        let bad = #"{"generation":2,"query_revision":3,"edit":7}"#
        let arrow = #"{"generation":2,"query_revision":3,"action":"find.next"}"#
        guard case .ignored = ingest(bad), case .apply(let effects) = ingest(arrow), case .stop(1) = effects.first,
            case .ignored = ingest(arrow), case .ignored = ingest(#"{"generation":2,"query_revision":3,"edit":"late"}"#)
        else { return XCTFail() }
        XCTAssertFalse(adapter.canNavigate)
        XCTAssertTrue(adapter.session.query.isEmpty)
    }

    func testDrainBeforeNavigationAndRetire() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        let token = try search(ingest(edit))
        guard case .deferred(let old) = ingest(next) else { return XCTFail() }
        _ = try search(ingest(#"{"generation":2,"query_revision":5,"edit":"new"}"#))
        XCTAssertFalse(adapter.receive(token, on: 1, total: 4, ordinal: 2, final: true))
        XCTAssertTrue(adapter.dispatch(old, on: 1, eligible: true).isEmpty)
        guard case .ignored = ingest(edit), case .ignored = ingest(close, page: 2),
            case .ignored = adapter.ingest(Data(close.utf8), from: Adapter.Root(), on: 1, buttons: buttons),
            case .deferred(let back) = ingest(#"{"generation":2,"query_revision":5,"action":"find.previous"}"#)
        else { return XCTFail() }
        let request = try search(.apply(adapter.dispatch(back, on: 1, eligible: true)), forward: false, next: true)
        XCTAssertTrue(adapter.receive(request, on: 1, total: 4, ordinal: 2, final: true))
        XCTAssertEqual(adapter.retire().count, 1)
        XCTAssertNil(adapter.bind(root, generation: 2, revision: 1, on: 2))
        XCTAssertNotNil(adapter.bind(root, generation: 3, revision: 1, on: 2))
        XCTAssertTrue(adapter.dispatch(back, on: 2, eligible: true).isEmpty)
        XCTAssertFalse(adapter.receive(request, on: 1, total: 4, ordinal: 3, final: true))
        guard case .ignored = ingest(close, page: 2), case .ignored = ingest(edit, page: 2) else { return XCTFail() }
        XCTAssertTrue(adapter.session.query == "new")
    }

    func testUndeliveredEditAndRendererRejection() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        let first = try search(ingest(edit))
        guard case .deferred(let stale) = ingest(next),
            case .apply(let effects) = ingest(#"{"generation":2,"query_revision":3,"error":"edit-undelivered"}"#),
            case .stop(1) = effects.first
        else { return XCTFail() }
        XCTAssertFalse(adapter.canNavigate)
        XCTAssertFalse(adapter.receive(first, on: 1, total: 4, ordinal: 3, final: true))
        XCTAssertTrue(adapter.dispatch(stale, on: 1, eligible: true).isEmpty)
        XCTAssertNil(adapter.replace("seed", revision: 3, from: root, generation: 2, on: 1))
        let token = try search(ingest(#"{"generation":2,"query_revision":4,"edit":"new"}"#))
        adapter.rejected(token)
        guard case .deferred(let retry) = ingest(#"{"generation":2,"query_revision":4,"action":"find.next"}"#) else {
            return XCTFail()
        }
        _ = try search(.apply(adapter.dispatch(retry, on: 1, eligible: true)))
        guard case .apply = ingest(#"{"generation":2,"query_revision":6,"action":"find.next"}"#) else {
            return XCTFail()
        }
        XCTAssertFalse(adapter.canNavigate)
        XCTAssertNotNil(adapter.replace("seed", revision: 7, from: root, generation: 2, on: 1))
        XCTAssertTrue(adapter.canNavigate)
    }

    func testEscapedQueryAndClearKeepEditorMounted() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        let original = try XCTUnwrap(adapter.session.presentation)
        let payload = #"{"generation":2,"query_revision":2,"edit":"中文:\"[2e5],}:\\."}"#
        let token = try search(ingest(payload))
        XCTAssertTrue(adapter.session.query == #"中文:"[2e5],}:\."#)
        guard case .apply(let effects) = ingest(#"{"generation":2,"query_revision":3,"edit":""}"#),
            case .stop(1) = effects.first
        else { return XCTFail() }
        XCTAssertTrue(adapter.session.presentation === original)
        XCTAssertFalse(adapter.receive(token, on: 1, total: 1, ordinal: 1, final: true))
    }

    func testRevisionLimitAndClose() throws {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: .max - 1, on: 1))
        _ = try search(ingest(#"{"generation":2,"query_revision":18446744073709551615,"edit":"new"}"#))
        for _ in 0..<2 {
            _ = ingest(#"{"generation":2,"query_revision":18446744073709551615,"error":"edit-undelivered"}"#)
            XCTAssertFalse(adapter.canNavigate)
        }
        guard case .apply(let effects) = ingest(close), effects.count == 2, case .focusPage(1) = effects.last else {
            return XCTFail()
        }
        XCTAssertNil(adapter.session.presentation)
        XCTAssertNotNil(adapter.bind(root, generation: .max, revision: 1, on: 1))
        guard case .ignored = ingest(close),
            case .apply = ingest(#"{"generation":18446744073709551615,"action":"find.close"}"#)
        else { return XCTFail() }
        XCTAssertNil(adapter.bind(root, generation: 1, revision: 1, on: 1))
    }

    func testRejectMalformedWithoutEchoingPayload() {
        XCTAssertNotNil(adapter.bind(root, generation: 2, revision: 1, on: 1))
        let invalid =
            [
                #"{"action":"find.close"}"#,
                #"{"generation":2,"query_revision":2,"action":"find.close"}"#,
                #"{"generation":2,"query_revision":2,"action":"find.other"}"#,
                #"{"generation":2,"query_revision":2,"edit":"x","action":"find.next"}"#,
                #"{"generation":2,"query_revision":2,"edit":"","edit":"x"}"#,
                #"{"generation":2,"query_revision":2,"submit":{"shift":false}}"#,
                #"{"generation":2,"query_revision":2,"submit":{"shift":0,"control":false,"alt":false,"command":false}}"#,
                #"{"generation":2,"query_revision":2,"error":"unknown"}"#,
                #"{"generation":2,"query_revision":2,"edit":"x",}"#,
            ]
            + ["0", "2.0", "2e0", "2E0", "true", "null", "18446744073709551616"].map {
                #"{"generation":2,"query_revision":\#($0),"edit":"x"}"#
            }
        for data in invalid.map({ Data($0.utf8) }) + [Data([255]), Data(repeating: 32, count: 1048577)] {
            guard case .ignored = adapter.ingest(data, from: root, on: 1, buttons: buttons) else { return XCTFail() }
        }
        XCTAssertEqual(adapter.revision, 1)
        XCTAssertTrue(adapter.session.query.isEmpty)
    }
}
