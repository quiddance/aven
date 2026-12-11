import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopGlanceReloadTests: XCTestCase {
    private func fixture(_ body: (DesktopWorkspace, URL, UUID, UUID, UUID, UUID) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        let owner = try DesktopWorkspace(path: file.path), target = AvenProfile(name: "Reload destination")
        let space = AvenSpace(name: "Reload Space", profileID: target.id)
        try owner.mutate {
            $0.profiles.append(target); $0.spaces.append(space)
        }
        let profile = owner.snapshot!.profiles[0].id, page = UUID(),
            url = URL(string: "https://reload.owned.test/draft")!
        let id = try XCTUnwrap(
            owner.beginGlance(from: nil, profile: profile, page: page, independent: true, externalURL: url))
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: .init(url: url, title: "Draft")))
        try body(owner, file, id, page, profile, space.id)
    }
    func testSaveRefusalKeepsEntireOriginalStateAndOwnedRollbackRestoresIt() throws {
        try fixture { owner, file, id, page, profile, space in
            let plan = try XCTUnwrap(
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: space))
            let before = owner.rawSnapshot, bytes = try Data(contentsOf: file)
            var refused = false
            owner.visitSnapshot { _ in do { _ = try plan.save(in: nil) } catch { refused = true } }
            XCTAssertTrue(refused)
            XCTAssertEqual(owner.rawSnapshot, before); XCTAssertEqual(try Data(contentsOf: file), bytes)
            let tab = try plan.save(in: nil), saved = try XCTUnwrap(owner.rawSnapshot)
            XCTAssertNil(saved.spaces.first(where: { $0.id == space })?.selectedTabID)
            XCTAssertEqual(saved.selectedSpaceID, before?.selectedSpaceID)
            XCTAssertTrue(
                try XCTUnwrap(saved.spaces.first(where: { $0.id == space })?.tabs.first(where: { $0.id == tab }))
                    .pendingWebNavigation == true)
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page)); XCTAssertTrue(plan.ready())
            try plan.rollback()
            XCTAssertEqual(owner.rawSnapshot, before)
            // Rollback rewrites the JSON; object key order is not persisted state.
            XCTAssertEqual(
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary),
                try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? NSDictionary))
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
        }
    }
    func testRollbackRefusesToDeleteNewerUserStateAndRetainsWorkingSource() throws {
        try fixture { owner, file, id, page, profile, space in
            let plan = try XCTUnwrap(
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: space))
            let tab = try plan.save(in: nil)
            try owner.mutate { workspace in
                let position = workspace.tabLocation(tab)!
                workspace.spaces[position.space].tabs[position.tab].title = "Newer user work"
            }
            let model = owner.rawSnapshot, bytes = try Data(contentsOf: file)
            XCTAssertThrowsError(try plan.rollback()); XCTAssertFalse(plan.ready())
            XCTAssertEqual(owner.rawSnapshot, model); XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
        }
    }
    func testPreparedRowSurvivesConsentedSourceRetirementAndRechecksMappedTarget() throws {
        try fixture { owner, _, id, page, profile, space in
            let plan = try XCTUnwrap(
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: space))
            let tab = try plan.save(in: nil), token = try XCTUnwrap(owner.glances.requestClose(id, page: page))
            XCTAssertTrue(owner.glances.finishClose(id, page: page, token: token, closed: true));
            XCTAssertTrue(plan.ready())
            try owner.mutate { _ = $0.setWebsiteProfile(profile, for: "reload.owned.test", isPrivate: false) }
            XCTAssertFalse(plan.ready())
            XCTAssertNotNil(owner.rawSnapshot?.tabLocation(tab))
        }
    }

    func testUnrelatedEditsSurviveRowOnlyRollbackAndNewerSelectionPreventsPublication() throws {
        try fixture { owner, _, id, page, profile, space in
            let plan = try XCTUnwrap(
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: space))
            let tab = try plan.save(in: nil)
            XCTAssertEqual(tab, plan.pendingTabID)
            try owner.mutate { workspace in
                workspace.spaces[0].name = "Newer unrelated name"
                workspace.preferences = BrowserPreferences(); workspace.preferences?.showFullURL = true
            }
            XCTAssertTrue(plan.ready()); try plan.rollback()
            XCTAssertEqual(owner.rawSnapshot?.spaces[0].name, "Newer unrelated name")
            XCTAssertEqual(owner.rawSnapshot?.preferences?.showFullURL, true)
            XCTAssertNil(owner.rawSnapshot?.tabLocation(tab))
            let second = try XCTUnwrap(
                DesktopGlanceReload(owner: owner, source: id, page: page, profile: profile, space: space))
            let row = try second.save(in: nil)
            try owner.mutate { $0.selectedSpaceID = space }
            let newer = owner.rawSnapshot
            XCTAssertFalse(second.ready()); XCTAssertThrowsError(try second.rollback())
            XCTAssertEqual(owner.rawSnapshot, newer); XCTAssertNotNil(owner.rawSnapshot?.tabLocation(row))
        }
    }
}
