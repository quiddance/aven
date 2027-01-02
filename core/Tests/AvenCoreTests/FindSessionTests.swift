import AvenCore
import XCTest

final class FindSessionTests: XCTestCase {
    private typealias Session = FindSession<Int>
    private let hosts: [Session.Host] = [.macOS, .windows]

    private func open(_ session: inout Session) throws -> Session.Presentation {
        let effects = session.present(on: 1, forward: true, next: false, focus: true)
        let field = try XCTUnwrap(session.presentation)
        XCTAssertEqual(effects.count, 2)
        guard case .stop(1) = effects.first, case .focusField(let target) = effects.last else {
            XCTFail("Opening an empty field should clear highlights and request field focus")
            return field
        }
        XCTAssertTrue(target === field)
        return field
    }

    private func search(
        _ effects: [Session.Effect], text: String = "alpha", forward: Bool = true, next: Bool = false,
        page: Int = 1
    ) throws -> Session.Request {
        XCTAssertEqual(effects.count, 1)
        return try XCTUnwrap(
            effects.compactMap { effect -> Session.Request? in
                guard case .search(let owner, let request, let value, let direction, let continuing) = effect else {
                    return nil
                }
                XCTAssertEqual(owner, page)
                XCTAssertEqual(Array(value.utf16), Array(text.utf16))
                XCTAssertEqual(direction, forward)
                XCTAssertEqual(continuing, next)
                return request
            }.first)
    }

    func testRepeatNeedsSameUTF16AndAnActiveRequest() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let first = try search(session.submit("alpha", from: field, next: true))
            XCTAssertTrue(session.receive(first, on: 1, total: 3, ordinal: 1, final: true))
            let backward = try search(
                session.present(on: 1, forward: false, next: true, focus: false), forward: false, next: true)
            XCTAssertTrue(session.presentation === field)
            XCTAssertFalse(session.receive(first, on: 1, total: 9, ordinal: 4, final: true))
            XCTAssertEqual(session.matches?.total, 3)
            XCTAssertNil(session.matches?.final)
            XCTAssertTrue(session.receive(backward, on: 1, total: -1, ordinal: 3, final: true))
            XCTAssertEqual(session.matches?.ordinal, 3)
            XCTAssertEqual(session.matches?.total, 3)

            let composed = try search(session.submit("é", from: field, next: true), text: "é")
            XCTAssertNil(session.matches?.total)
            let decomposed = "e\u{301}"
            _ = try search(session.submit(decomposed, from: field, next: true), text: decomposed)
            XCTAssertFalse(session.receive(composed, on: 1, total: 1, ordinal: 1, final: true))
        }
    }

    func testRejectedDispatchCannotContinueOrInvalidateItsSuccessor() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let failed = try search(session.submit("alpha", from: field))
            session.rejected(failed)
            XCTAssertNil(session.matches)
            let current = try search(session.submit("alpha", from: field, next: true))
            session.rejected(failed)
            XCTAssertTrue(session.receive(current, on: 1, total: 4, ordinal: 1, final: false))
            _ = try search(session.submit("alpha", from: field, next: true), next: true)
        }
    }

    func testNewDocumentStopsOldSearchBeforeRestartAndRemovalRetiresTheField() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let old = try search(session.submit("alpha", from: field))
            let replacement = session.present(on: 2, forward: true, next: true, focus: false)
            guard case .stop(1) = replacement.first else { return XCTFail("Expected old document stop") }
            let new = try search(Array(replacement.dropFirst()), page: 2)
            XCTAssertFalse(session.receive(old, on: 2, total: 7, ordinal: 3, final: true))
            let removed = session.pageChanged(to: nil)
            XCTAssertEqual(removed.count, 1)
            guard case .stop(2) = removed.first else { return XCTFail("Expected removed document stop") }
            XCTAssertFalse(session.receive(new, on: 2, total: 3, ordinal: 2, final: true))
        }
    }

    func testClearAndNoMatchHaveDistinctStates() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let token = try search(session.submit("alpha", from: field))
            XCTAssertNotNil(session.matches)
            XCTAssertNil(session.matches?.total)
            XCTAssertTrue(session.receive(token, on: 1, total: 0, ordinal: -1, final: false))
            XCTAssertEqual(session.matches?.total, 0)
            XCTAssertEqual(session.matches?.ordinal, 0)
            XCTAssertEqual(session.matches?.final, false)
            XCTAssertTrue(session.receive(token, on: 1, total: -1, ordinal: -1, final: true))
            XCTAssertEqual(session.matches?.final, true)
            XCTAssertEqual(session.query, "alpha")
            let clear = session.submit("", from: field)
            XCTAssertEqual(clear.count, 1)
            guard case .stop(1) = clear.first else { return XCTFail("Expected a stop") }
            XCTAssertNil(session.matches)
            XCTAssertTrue(session.query.isEmpty)
            XCTAssertTrue(session.presentation === field)
            XCTAssertFalse(session.receive(token, on: 1, total: 7, ordinal: 4, final: true))
            _ = try search(session.submit("alpha", from: field, next: true))
        }
    }

    func testPageReplacementRetiresExactlyOnceWithoutFocus() throws {
        for host in hosts {
            var session = Session(host: host)
            let old = try open(&session)
            let request = try search(session.submit("alpha", from: old))
            XCTAssertTrue(session.pageChanged(to: 1).isEmpty)
            XCTAssertFalse(session.receive(request, on: 2, total: 1, ordinal: 1, final: true))
            let effects = session.pageChanged(to: 2)
            XCTAssertEqual(effects.count, 1)
            guard case .stop(1) = effects.first else { return XCTFail("Expected stop on old document") }
            XCTAssertNil(session.presentation)
            XCTAssertNil(session.matches)
            XCTAssertTrue(session.pageChanged(to: nil).isEmpty)
            XCTAssertTrue(session.dismiss(old, returnFocusTo: 1).isEmpty)
            _ = try search(session.present(on: 2, forward: true, next: true, focus: false), page: 2)
            XCTAssertFalse(session.receive(request, on: 2, total: 1, ordinal: 1, final: true))
            let current = try XCTUnwrap(session.presentation)
            XCTAssertEqual(session.dismiss(current, returnFocusTo: 1).count, 1)
        }
    }

    func testReopenSameDocumentAndQueryRejectsRetiredFieldAndRequest() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let old = try search(session.submit("alpha", from: field))
            let effects = session.dismiss(field, returnFocusTo: 1)
            XCTAssertEqual(effects.count, 2)
            guard case .stop(1) = effects.first, case .focusPage(1) = effects.last else {
                return XCTFail("Expected stop and focus for the same page")
            }
            let fresh = try search(
                session.present(on: 1, forward: false, next: true, focus: false), forward: false)
            XCTAssertFalse(session.receive(old, on: 1, total: 3, ordinal: 1, final: true))
            XCTAssertTrue(session.submit("late edit", from: field).isEmpty)
            XCTAssertTrue(session.dismiss(field, returnFocusTo: 1).isEmpty)
            XCTAssertEqual(session.query, "alpha")
            XCTAssertTrue(session.receive(fresh, on: 1, total: 2, ordinal: 2, final: nil))
        }
    }

    func testRefocusAndPartialRepliesRespectHostRules() throws {
        for host in hosts {
            var session = Session(host: host)
            let field = try open(&session)
            let request = try search(session.submit("alpha", from: field))
            XCTAssertTrue(session.receive(request, on: 1, total: -1, ordinal: 2, final: nil))
            XCTAssertNil(session.matches?.total)
            XCTAssertEqual(session.matches?.ordinal, host == .windows ? 0 : 2)
            XCTAssertTrue(session.receive(request, on: 1, total: 0, ordinal: 1, final: nil))
            XCTAssertEqual(session.matches?.ordinal, host == .windows ? 0 : 1)
            let effects = session.present(on: 1, forward: true, next: false, focus: true)
            guard case .focusField(let target) = effects.last else { return XCTFail("Expected field focus") }
            XCTAssertTrue(field === target)
            if host == .windows {
                XCTAssertEqual(effects.count, 1)
                XCTAssertTrue(session.receive(request, on: 1, total: 3, ordinal: 1, final: true))
            } else {
                _ = try search(Array(effects.dropLast()))
                XCTAssertFalse(session.receive(request, on: 1, total: 3, ordinal: 1, final: true))
            }
        }
    }

    func testWindowsRejectsEmbeddedNullAndSessionsDoNotShareQueries() throws {
        var regular = Session(host: .windows)
        var other = Session(host: .windows)
        let field = try open(&regular)
        let request = try search(regular.submit("alpha", from: field))
        let otherField = try open(&other)
        XCTAssertTrue(other.query.isEmpty)
        XCTAssertTrue(other.submit("alpha", from: field).isEmpty)
        XCTAssertFalse(regular.receive(request, on: 2, total: 1, ordinal: 1, final: true))
        XCTAssertTrue(regular.dismiss(otherField, returnFocusTo: 1).isEmpty)
        guard case .stop(1) = regular.submit("a\0b", from: field).first else {
            return XCTFail("Windows stops instead of searching a prefix")
        }
        XCTAssertFalse(regular.receive(request, on: 1, total: 3, ordinal: 1, final: true))
        var mac = Session(host: .macOS)
        let macField = try open(&mac)
        _ = try search(mac.submit("a\0b", from: macField), text: "a\0b")
    }
}
