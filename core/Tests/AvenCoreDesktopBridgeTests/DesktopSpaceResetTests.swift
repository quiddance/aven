import AvenCore
import Foundation
import XCTest

@testable import AvenCoreDesktopBridge

final class DesktopSpaceResetTests: XCTestCase {
    private typealias Reset = DesktopSpaceReset

    private func fixture(_ body: (DesktopWorkspace, Reset.Context, Workspace) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        var workspace = Workspace()
        let url = try XCTUnwrap(URL(string: "https://draft.example.test"))
        let selected = AvenTab(url: url, pinned: true)
        workspace.spaces[0].tabs = [selected]
        workspace.spaces[0].selectedTabID = selected.id
        var target = AvenSpace(name: "Reading", profileID: workspace.profiles[0].id)
        var pin = AvenTab(url: url, title: "Draft", pinned: true)
        pin.pinnedURL = try XCTUnwrap(URL(string: "https://saved.example.test"))
        pin.pinnedTitle = "Saved"
        var essential = AvenTab(url: url, title: "Other", pinned: true)
        essential.essential = true
        essential.pinnedTitle = "Essential"
        let ordinary = AvenTab(url: url)
        target.tabs = [pin, essential, ordinary]
        target.selectedTabID = ordinary.id
        workspace.spaces.append(target)
        try JSONEncoder().encode(workspace).write(to: file)
        let owner = try DesktopWorkspace(path: file.path)
        let context = Reset.Context(
            window: owner.primaryWindowID, opening: UUID(), space: target.id, revision: owner.revision,
            rows: owner.revision, admitted: true,
            pages: [
                pin.id: [.init(page: UUID(), document: UUID()), .init(page: UUID(), document: UUID())],
                essential.id: [],
            ])
        try body(owner, context, try XCTUnwrap(owner.rawSnapshot))
    }

    func testNoncurrentConsentVetoThenRetryKeepsSelectionAndSleepingEssential() throws {
        try fixture { owner, context, before in
            let pins = before.spaces[1].pinResetIDs
            let pages = try XCTUnwrap(context.pages[pins[0]])
            for approve in [false, true] {
                let reset = Reset(owner: owner, window: context.window)
                XCTAssertTrue(reset.begin(in: context))
                let consent = try XCTUnwrap(reset.request(in: context))
                XCTAssertEqual(consent.prompt, .reset("Reading"))
                XCTAssertEqual(reset.answer(consent, allowed: true, in: context), .awaitingUnload)
                XCTAssertEqual(reset.answer(consent, allowed: false, in: context), .ignored)
                let first = try XCTUnwrap(reset.request(in: context))
                XCTAssertEqual(first.prompt, .unload(pages[0]))
                XCTAssertEqual(reset.answer(first, allowed: true, in: context), .awaitingUnload)
                let last = try XCTUnwrap(reset.request(in: context))
                XCTAssertEqual(last.prompt, .unload(pages[1]))
                XCTAssertEqual(reset.answer(first, allowed: false, in: context), .ignored)
                XCTAssertEqual(owner.rawSnapshot, before)
                XCTAssertEqual(
                    reset.answer(last, allowed: approve, in: context), approve ? .committed(pins) : .cancelled)
                XCTAssertEqual(reset.answer(last, allowed: true, in: context), .ignored)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
                if !approve { XCTAssertEqual(owner.rawSnapshot, before) }
            }
            var expected = before
            expected.spaces[1].tabs[0].url = try XCTUnwrap(expected.spaces[1].tabs[0].pinnedURL)
            expected.spaces[1].tabs[0].title = "Saved"
            expected.spaces[1].tabs[1].title = "Essential"
            XCTAssertEqual(owner.rawSnapshot, expected)
        }
    }

    func testRefusalDismissalAndOwnershipLoss() throws {
        try fixture { owner, context, before in
            let reset = Reset(owner: owner, window: context.window)
            XCTAssertTrue(reset.begin(in: context))
            let consent = try XCTUnwrap(reset.request(in: context))
            XCTAssertEqual(reset.answer(consent, allowed: false, in: context), .cancelled)
            let next = Reset(owner: owner, window: context.window)
            XCTAssertTrue(next.begin(in: context))
            let stale = try XCTUnwrap(next.request(in: context))
            next.dismiss()
            XCTAssertEqual(next.answer(stale, allowed: true, in: context), .ignored)
            for change: (inout Reset.Context) -> Void in [
                { $0.opening = UUID() }, { $0.window = UUID() }, { $0.admitted = false },
                { $0.space = before.spaces[0].id }, { $0.pages = [:] },
            ] {
                let attempt = Reset(owner: owner, window: context.window)
                XCTAssertTrue(attempt.begin(in: context))
                let request = try XCTUnwrap(attempt.request(in: context))
                var updated = context
                change(&updated)
                XCTAssertEqual(attempt.answer(request, allowed: true, in: updated), .cancelled)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
            }
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testChangedDocumentOrPinCannotComplete() throws {
        try fixture { owner, context, before in
            let id = before.spaces[1].tabs[0].id
            for changePin in [false, true] {
                let reset = Reset(owner: owner, window: context.window)
                XCTAssertTrue(reset.begin(in: context))
                let consent = try XCTUnwrap(reset.request(in: context))
                XCTAssertEqual(reset.answer(consent, allowed: true, in: context), .awaitingUnload)
                let unload = try XCTUnwrap(reset.request(in: context))
                var current = context
                if changePin {
                    try owner.mutate { $0.spaces[1].tabs[0].pinnedTitle = "New" }
                } else {
                    let page = try XCTUnwrap(current.pages[id]?.first?.page)
                    current.pages[id]?[0] = .init(page: page, document: UUID())
                }
                let snapshot = owner.rawSnapshot
                XCTAssertEqual(reset.answer(unload, allowed: true, in: current), .cancelled)
                XCTAssertEqual(owner.rawSnapshot, snapshot)
                XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
            }
            XCTAssertFalse(Reset(owner: owner, window: context.window).begin(in: context))
        }
    }

    func testBusyOwnerAndStaleConsentCannotDisplaceAnotherPlan() throws {
        try fixture { owner, context, before in
            func reserve() throws -> UInt64 {
                try owner.prepareSpaceChange(
                    in: nil, operation: .deleteSpace, space: context.space, name: "", method: nil
                ).token
            }
            let busy = try reserve()
            XCTAssertFalse(Reset(owner: owner, window: context.window).begin(in: context))
            _ = try owner.finishSpaceChange(in: nil, token: busy, authenticated: false, commit: false)
            let reset = Reset(owner: owner, window: context.window)
            XCTAssertTrue(reset.begin(in: context))
            let answer = try XCTUnwrap(reset.request(in: context))
            let newer = try reserve()
            XCTAssertEqual(reset.answer(answer, allowed: true, in: context), .cancelled)
            _ = try owner.finishSpaceChange(in: nil, token: newer, authenticated: false, commit: false)
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }
    func testVisitorDoesNotConsumeConsentAndLateRefusalCannotCancelRetry() throws {
        try fixture { owner, context, before in
            let reset = Reset(owner: owner, window: context.window)
            XCTAssertTrue(reset.begin(in: context))
            XCTAssertFalse(reset.begin(in: context))
            let consent = try XCTUnwrap(reset.request(in: context))
            owner.visiting = true
            XCTAssertNil(reset.request(in: context))
            XCTAssertEqual(reset.answer(consent, allowed: true, in: context), .ignored)
            owner.visiting = false
            XCTAssertTrue(reset.request(in: context) === consent)
            owner.visiting = true
            reset.dismiss()
            owner.visiting = false
            XCTAssertTrue(reset.begin(in: context))
            let newer = try XCTUnwrap(reset.request(in: context))
            XCTAssertEqual(reset.answer(consent, allowed: false, in: context), .ignored)
            XCTAssertTrue(reset.request(in: context) === newer)
            XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
            XCTAssertEqual(owner.rawSnapshot, before)
        }
    }

    func testClosedRegularWindowAndIncompletePageInventory() throws {
        try fixture { owner, original, _ in
            let child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            let reset = Reset(owner: owner, window: child.id)
            XCTAssertFalse(reset.begin(in: original))
            var context = original
            context.window = child.id
            context.revision = owner.revision
            context.rows = try XCTUnwrap(owner.commandRevisions(in: child.id)).rows
            var missing = context
            missing.pages = [:]
            XCTAssertFalse(reset.begin(in: missing))
            XCTAssertTrue(reset.begin(in: context))
            let consent = try XCTUnwrap(reset.request(in: context))
            owner.closeRegularWindow(child.id)
            XCTAssertEqual(reset.answer(consent, allowed: true, in: context), .cancelled)
            XCTAssertTrue(owner.spaceProfilePlans.isEmpty)
        }
    }

    func testSleepingPinsOnlyNeedSpaceConsentAndNativeAdmission() throws {
        try fixture { owner, original, before in
            let reset = Reset(owner: owner, window: original.window)
            var context = original
            context.pages = context.pages.mapValues { _ in [] }
            context.admitted = false
            XCTAssertFalse(reset.begin(in: context))
            context.admitted = true
            XCTAssertTrue(reset.begin(in: context))
            let consent = try XCTUnwrap(reset.request(in: context))
            XCTAssertEqual(consent.prompt, .reset(before.spaces[1].name))
            XCTAssertEqual(reset.answer(consent, allowed: true, in: context), .committed(before.spaces[1].pinResetIDs))
            XCTAssertEqual(owner.rawSnapshot?.selectedSpaceID, before.selectedSpaceID)
            XCTAssertEqual(owner.rawSnapshot?.spaces[1].tabs[0].title, "Saved")
        }
    }
}
