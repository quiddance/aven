import XCTest

@testable import AvenCore

final class BrowserImportSelectionTests: XCTestCase {
    private func selection(
        _ checked: Set<BrowserImportCategory>, service: String? = "Fixture", extensions: Set<String> = []
    ) -> BrowserImportSelection {
        BrowserImportSelection(
            source: "Browser", service: service, available: [.bookmarks, .passwords, .cookies, .extensions],
            selected: checked, eligibleExtensions: ["one"], checkedExtensions: extensions,
            copySettings: true, diaPins: [UUID()])
    }

    func testOrdinaryAndNonKeychainImportsBypassApproval() {
        var activity = ImportActivity()
        XCTAssertEqual(activity.review(selection([.bookmarks, .spaces])), [.bookmarks])
        XCTAssertEqual(activity.review(selection([.cookies], service: nil)), [.cookies])
        XCTAssertNil(activity.review(selection([.extensions], extensions: ["unavailable"])))
        XCTAssertNil(activity.approval)
        XCTAssertNil(activity.current)
    }

    func testProtectedOnlyCanSkipWithoutStartingAJob() throws {
        for selected: Set<BrowserImportCategory> in [[.passwords], [.cookies], [.passwords, .cookies]] {
            var activity = ImportActivity()
            let plan = selection(selected.union([.extensions]), extensions: ["unavailable"])
            XCTAssertFalse(plan.copySettings)
            XCTAssertNil(activity.review(plan))
            let approval = try XCTUnwrap(activity.approval)
            XCTAssertEqual(Set(approval.selection.protectedCategories), selected)
            XCTAssertEqual(activity.resolve(approval, decision: .skip, currentSelection: plan), [])
            XCTAssertNil(activity.approval)
            XCTAssertNil(activity.current)
        }
    }

    func testBackAndSkipPreserveIndependentChoicesAndRejectStaleActions() throws {
        let plan = selection([.cookies, .extensions, .bookmarks], extensions: ["one", "unavailable"])
        var activity = ImportActivity()
        XCTAssertNil(activity.review(plan))
        let approval = try XCTUnwrap(activity.approval)
        XCTAssertNil(activity.review(plan))
        XCTAssertNil(activity.begin(.reading))
        XCTAssertNil(activity.resolve(approval, decision: .back, currentSelection: plan))
        XCTAssertNil(activity.review(plan))
        let next = try XCTUnwrap(activity.approval)
        XCTAssertNil(activity.resolve(approval, decision: .include, currentSelection: plan))
        XCTAssertEqual(next.selection.extensions, ["one"])
        XCTAssertTrue(next.selection.copySettings)
        XCTAssertEqual(activity.resolve(next, decision: .skip, currentSelection: plan), [.bookmarks, .extensions])
        XCTAssertNil(activity.resolve(next, decision: .include, currentSelection: plan))
    }

    func testConfirmationIsBoundToTheReviewedSelectionAndSingleUse() throws {
        var activity = ImportActivity()
        let plan = selection([.bookmarks, .passwords])
        for changed in [selection([.cookies]), selection([.bookmarks, .passwords], service: "Other")] {
            XCTAssertNil(activity.review(plan))
            let approval = try XCTUnwrap(activity.approval)
            XCTAssertNil(activity.resolve(approval, decision: .include, currentSelection: changed))
            XCTAssertNil(activity.approval)
        }
        XCTAssertNil(activity.review(plan))
        let cancelled = try XCTUnwrap(activity.approval)
        activity.dismiss()
        XCTAssertNil(activity.resolve(cancelled, decision: .include, currentSelection: plan))
        XCTAssertNil(activity.review(plan))
        let approved = try XCTUnwrap(activity.approval)
        XCTAssertEqual(
            activity.resolve(approved, decision: .include, currentSelection: plan), [.bookmarks, .passwords])
        XCTAssertNil(activity.resolve(approved, decision: .include, currentSelection: plan))
    }
}
