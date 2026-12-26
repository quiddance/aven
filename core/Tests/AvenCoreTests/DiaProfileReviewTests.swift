import Foundation
import XCTest

@testable import AvenCore

final class DiaProfileReviewTests: XCTestCase {
    private func layout() throws -> BrowserOrganizationImport {
        try DiaMarkdownImport(
            data: Data("# Work\n## Tabs\n- https://one.test/\n# Work\n## Tabs\n- https://two.test/".utf8)
        ).layout
    }

    func testOnlyExplicitAssignmentsFromThisScanCanShare() throws {
        let source = try layout()
        let review = DiaProfileReview(
            layout: source, sources: [("Default", "Dia — Work"), ("Profile 2", "Dia — Work")])
        XCTAssertEqual(Set(review.options.map(\.name)).count, 2)
        let ids = source.spaces.map { $0.space.id }
        XCTAssertEqual(review.applying([:], to: source).profileIDs.count, 2)
        let selected = [ids[0]: "Default", ids[1]: "Profile 3", UUID(): "Default"]
        XCTAssertEqual(review.validated(selected), [ids[0]: "Default"])
        let partial = review.applying(selected, to: source)
        XCTAssertEqual(partial.spaces.map(\.profile), ["Default", source.spaces[1].profile])
        let both = review.applying([ids[0]: "Default", ids[1]: "Default"], to: source)
        XCTAssertEqual(both.profileIDs, ["Default"])
        XCTAssertEqual(both.spaces.map { $0.space.id }, ids)
        let replacement = try layout()
        XCTAssertEqual(review.applying(selected, to: replacement).profileIDs, replacement.profileIDs)
        XCTAssertEqual(source.profileIDs.count, 2)
    }

    func testCountIncludesOnlyUnlinkedSelectedProfilesAndHonorsLimit() throws {
        let two = try layout()
        let review = DiaProfileReview(layout: two, sources: [("Default", "Personal"), ("Profile 2", "Work")])
        let chosen = Dictionary(uniqueKeysWithValues: two.spaces.map { ($0.space.id, "Default") })
        let plan = review.destinations(chosen, selectedSources: ["Default", "Profile 2", "Unknown"])
        XCTAssertEqual(plan.count, 2)
        XCTAssertEqual(plan.additional.map(\.id), ["Profile 2"])
        let text = String(repeating: "# Home\n## Tabs\n", count: 256)
        let full = try DiaMarkdownImport(data: Data(text.utf8)).layout
        let limit = DiaProfileReview(layout: full, sources: [("Default", "Work")])
        XCTAssertFalse(limit.destinations([:], selectedSources: []).exceedsLimit)
        XCTAssertTrue(limit.destinations([:], selectedSources: ["Default"]).exceedsLimit)
        XCTAssertFalse(
            limit.destinations([full.spaces[0].space.id: "Default"], selectedSources: ["Default"]).exceedsLimit)
    }

    func testChangingProfileInvalidatesApprovalAndUncheckingSpacesDiscardsMapping() throws {
        let space = UUID()
        func selection(_ profile: String, includeSpaces: Bool = true) -> BrowserImportSelection {
            BrowserImportSelection(
                source: "Dia", service: "Fixture", available: [.spaces, .cookies],
                selected: includeSpaces ? [.spaces, .cookies] : [.cookies], eligibleExtensions: [],
                checkedExtensions: [], copySettings: false, diaPins: [], diaProfiles: [space: profile])
        }
        var activity = ImportActivity()
        XCTAssertNil(activity.review(selection("Default")))
        let approval = try XCTUnwrap(activity.approval)
        XCTAssertNil(activity.resolve(approval, decision: .include, currentSelection: selection("Profile 2")))
        XCTAssertTrue(selection("Default", includeSpaces: false).diaProfiles.isEmpty)
    }
}
