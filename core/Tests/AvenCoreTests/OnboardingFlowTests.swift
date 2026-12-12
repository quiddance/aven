import XCTest

@testable import AvenCore

final class OnboardingFlowTests: XCTestCase {
    func testStandaloneMigrationHasNoPreferenceSteps() {
        var flow = OnboardingFlow()
        XCTAssertEqual(flow.step, .source)
        XCTAssertTrue(flow.showReview())
        XCTAssertEqual(flow.step, .review)
        XCTAssertFalse(flow.beginPreferences(importOnly: true))
        XCTAssertEqual(flow.step, .review)
        XCTAssertTrue(flow.backFromReview())
        XCTAssertEqual(flow.step, .source)
        XCTAssertFalse(flow.beginPreferences(importOnly: true))
    }

    func testOnboardingPreferencesFollowImportAndReturnToTheSameResults() {
        var flow = OnboardingFlow()
        XCTAssertTrue(flow.showReview())
        XCTAssertTrue(flow.beginPreferences(importOnly: false))
        XCTAssertEqual(flow.step, .blocking)
        flow.backSetup(from: .blocking, hasImportResult: true)
        XCTAssertEqual(flow.step, .review)
        XCTAssertTrue(flow.beginPreferences(importOnly: false))
        XCTAssertFalse(flow.advanceSetup(from: .blocking))
        XCTAssertEqual(flow.step, .defaultBrowser)
        XCTAssertFalse(flow.advanceSetup(from: .defaultBrowser))
        XCTAssertEqual(flow.step, .search)
        XCTAssertTrue(flow.advanceSetup(from: .search))
        XCTAssertEqual(flow.step, .search, "Wait for preference persistence before entering the tour")
        flow.preferencesSaved()
        XCTAssertEqual(flow.step, .source)
        flow.backFromTour()
        XCTAssertEqual(flow.step, .search)
        flow.backSetup(from: .search, hasImportResult: true)
        flow.backSetup(from: .defaultBrowser, hasImportResult: true)
        flow.backSetup(from: .blocking, hasImportResult: true)
        XCTAssertEqual(flow.step, .review)
    }

    func testSkippingImportAndStaleActionsNeverRestartOrAdvanceTheWrongStep() {
        var flow = OnboardingFlow()
        XCTAssertTrue(flow.beginPreferences(importOnly: false))
        XCTAssertFalse(flow.showReview())
        XCTAssertFalse(flow.backFromReview())
        XCTAssertFalse(flow.advanceSetup(from: .search))
        flow.backSetup(from: .defaultBrowser, hasImportResult: false)
        flow.preferencesSaved()
        XCTAssertEqual(flow.step, .blocking)
        flow.backSetup(from: .blocking, hasImportResult: false)
        XCTAssertEqual(flow.step, .source)
        XCTAssertTrue(flow.beginPreferences(importOnly: false))
        XCTAssertFalse(flow.beginPreferences(importOnly: false))
    }
}
