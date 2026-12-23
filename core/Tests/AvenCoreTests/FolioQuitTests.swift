import Foundation
import XCTest

@testable import AvenCore

final class FolioQuitTests: XCTestCase {
    @MainActor
    func testCleanOrRecoveredFoliosNeedNoPrompt() async {
        var pending = [UUID(): 1]
        var writes = 0
        var results = [Bool]()
        for _ in 0..<2 {
            FolioQuit.confirm(
                pending: { pending },
                save: { id in
                    writes += 1
                    pending[id] = nil
                },
                ask: { _, _ in XCTFail("No pending changes") },
                checkPages: { $0(true) },
                completion: { results.append($0) })
        }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(results, [true, true])
    }

    @MainActor
    func testRetryOnlyWritesRemainingFailures() async {
        let first = UUID()
        let second = UUID()
        var pending = [first: 1, second: 1]
        var attempts = [UUID: Int]()
        var results = [Bool]()
        FolioQuit.confirm(
            pending: { pending },
            save: { id in
                attempts[id, default: 0] += 1
                if id == first || attempts[id] == 2 { pending[id] = nil }
            },
            ask: { count, respond in
                XCTAssertEqual(count, 1)
                respond(.retry)
            },
            checkPages: { $0(true) },
            completion: { results.append($0) })
        XCTAssertEqual(attempts, [first: 1, second: 2])
        XCTAssertEqual(results, [true])
    }

    @MainActor
    func testDiscardCannotApproveNewEditsOrNewDocuments() async {
        let first = UUID()
        var pending = [first: 1]
        var counts = [Int]()
        var results = [Bool]()
        var answer: (@MainActor (FolioQuit.Choice) -> Void)?
        FolioQuit.confirm(
            pending: { pending }, save: { _ in },
            ask: { count, respond in
                counts.append(count)
                answer = respond
            },
            checkPages: { _ in XCTFail("A stale or cancelled decision cannot approve quit") },
            completion: { results.append($0) })
        pending[first] = 2
        answer?(.discard)
        pending[UUID()] = 1
        answer?(.discard)
        XCTAssertEqual(counts, [1, 1, 2])
        XCTAssertTrue(results.isEmpty)
        answer?(.cancel)
        XCTAssertEqual(results, [false])
    }

    @MainActor
    func testPagesCheckAfterFolioChoiceAndCanStillVeto() async {
        var pageEdited = false
        var results = [Bool]()
        let pending = [UUID(): 1]
        FolioQuit.confirm(
            pending: { pending }, save: { _ in },
            ask: { _, respond in
                pageEdited = true
                respond(.discard)
            },
            checkPages: { respond in respond(!pageEdited) },
            completion: { results.append($0) })
        XCTAssertEqual(results, [false])
    }

    @MainActor
    func testFailureDuringPageConfirmationRequiresFreshApproval() async {
        let id = UUID()
        var pending = [UUID: Int]()
        var prompts = 0
        var checks = 0
        var results = [Bool]()
        FolioQuit.confirm(
            pending: { pending }, save: { _ in },
            ask: { _, respond in
                prompts += 1
                respond(.discard)
            },
            checkPages: { respond in
                checks += 1
                if checks == 1 { pending[id] = 1 }
                respond(true)
            },
            completion: { results.append($0) })
        XCTAssertEqual(prompts, 1)
        XCTAssertEqual(checks, 2)
        XCTAssertEqual(results, [true])
        XCTAssertEqual(pending[id], 1)
    }
}
