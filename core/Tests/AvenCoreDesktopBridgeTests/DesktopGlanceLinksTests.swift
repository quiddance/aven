import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopGlanceLinksTests: XCTestCase {
    private let address = URL(string: "https://destination.owned.test/path")!
    private func fixture(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        try body(DesktopWorkspace(path: file.path), file)
    }
    private func source(_ owner: DesktopWorkspace) throws -> (UUID, UUID, UUID) {
        let profile = owner.snapshot!.profiles[0].id, page = UUID()
        let id = try XCTUnwrap(
            owner.beginGlance(
                from: nil, profile: profile, page: page,
                independent: true, externalURL: URL(string: "https://source.owned.test/")))
        XCTAssertTrue(
            owner.glances.update(
                id, page: page, navigation: .init(url: URL(string: "https://source.owned.test/")!, title: "Draft")))
        return (id, page, profile)
    }
    private func plan(
        _ owner: DesktopWorkspace, source: UUID, page: UUID, profile: UUID,
        flags: UInt32 = 1
    ) -> DesktopGlanceLinkPlan? {
        guard let context = owner.glances.openContext(for: source, page: page), let url = context.navigation?.url else {
            return nil
        }
        let plan = DesktopGlanceLinkPlan(
            owner: owner, sourceID: source, sourcePage: page, profile: profile,
            revision: context.navigationRevision, sourceURL: url, address: address, flags: flags)
        if let plan { owner.glances.linkPlans[plan.id] = WeakGlanceLinkPlan(plan) }
        return plan
    }
    func testSharedModifiersPriorityAndOrdinaryNewPageFallbackUseRealGlanceIdentity() throws {
        try fixture { owner, file in
            let (id, page, profile) = try source(owner), bytes = try Data(contentsOf: file)
            XCTAssertTrue(try XCTUnwrap(plan(owner, source: id, page: page, profile: profile)).quickView)
            XCTAssertFalse(try XCTUnwrap(plan(owner, source: id, page: page, profile: profile, flags: 16)).quickView)
            XCTAssertFalse(try XCTUnwrap(plan(owner, source: id, page: page, profile: profile, flags: 2 | 4)).quickView)
            XCTAssertFalse(try XCTUnwrap(plan(owner, source: id, page: page, profile: profile, flags: 8 | 4)).quickView)
            XCTAssertNil(plan(owner, source: id, page: page, profile: profile, flags: 2))
            XCTAssertNil(plan(owner, source: id, page: page, profile: profile, flags: 1 | 16))
            XCTAssertNil(plan(owner, source: id, page: page, profile: profile, flags: 32))
            XCTAssertNil(plan(owner, source: id, page: UUID(), profile: profile))
            XCTAssertNil(plan(owner, source: id, page: page, profile: UUID()))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
    func testPreviewIsEphemeralAndExactWebsitePolicyRechecksBeforeSingleBegin() throws {
        try fixture { owner, file in
            let (id, page, profile) = try source(owner), target = AvenProfile(name: "Assigned")
            let initial = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile))
            try owner.mutate {
                $0.profiles.append(target);
                _ = $0.setWebsiteProfile(target.id, for: "destination.owned.test", isPrivate: false)
            }
            XCTAssertFalse(initial.valid())
            let next = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile)),
                bytes = try Data(contentsOf: file)
            XCTAssertEqual(next.record.profileID, target.id)
            let previewPage = UUID(), preview = try XCTUnwrap(owner.beginGlanceLink(next, page: previewPage))
            XCTAssertNil(owner.beginGlanceLink(next, page: UUID()))
            let session = try XCTUnwrap(owner.glances.openContext(for: preview, page: previewPage))
            XCTAssertTrue(session.kind.isQuickView); XCTAssertEqual(owner.glances.owner(of: preview), id)
            XCTAssertEqual(owner.glances.preview(for: id), preview)
            XCTAssertEqual(try Data(contentsOf: file), bytes); XCTAssertNil(owner.rawSnapshot?.glances)
            let handle = Unmanaged.passUnretained(owner).toOpaque()
            XCTAssertEqual(
                preview.uuidString.withCString { id in
                    previewPage.uuidString.withCString { page in
                        target.id.uuidString.withCString {
                            canArchiveDesktopLinksGlance(handle, id, page, $0, 2_000_000_000)
                        }
                    }
                }, 0)
        }
    }
    func testChildCloseVetoKeepsParentAndPreviewAndParentCannotAcquireTokenEarly() throws {
        try fixture { owner, file in
            let (id, page, profile) = try source(owner),
                pending = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile)), previewPage = UUID()
            let preview = try XCTUnwrap(owner.beginGlanceLink(pending, page: previewPage))
            XCTAssertTrue(
                owner.glances.update(
                    preview, page: previewPage, navigation: .init(url: address, title: "Preview draft")))
            let bytes = try Data(contentsOf: file), model = owner.rawSnapshot
            XCTAssertNil(owner.glances.requestClose(id, page: page))
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            let token = try XCTUnwrap(owner.glances.requestClose(preview, page: previewPage))
            XCTAssertTrue(owner.glances.finishClose(preview, page: previewPage, token: token, closed: false))
            XCTAssertNotNil(owner.glances.openContext(for: preview, page: previewPage))
            XCTAssertNotNil(owner.glances.openContext(for: id, page: page))
            XCTAssertEqual(owner.rawSnapshot, model); XCTAssertEqual(try Data(contentsOf: file), bytes)
            let approved = try XCTUnwrap(owner.glances.requestClose(preview, page: previewPage))
            XCTAssertTrue(owner.glances.finishClose(preview, page: previewPage, token: approved, closed: true))
            XCTAssertNotNil(owner.glances.requestClose(id, page: page))
        }
    }
    func testReplacementSurvivesOnlyItsExactConsentedSourceCloseAndReusesRootOwner() throws {
        try fixture { owner, file in
            let (id, page, profile) = try source(owner),
                opening = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile)), previewPage = UUID()
            let preview = try XCTUnwrap(owner.beginGlanceLink(opening, page: previewPage))
            XCTAssertTrue(
                owner.glances.update(preview, page: previewPage, navigation: .init(url: address, title: "Preview")))
            let next = try XCTUnwrap(plan(owner, source: preview, page: previewPage, profile: profile)),
                bytes = try Data(contentsOf: file)
            XCTAssertEqual(next.ownerID, id)
            let token = try XCTUnwrap(owner.glances.requestClose(preview, page: previewPage))
            XCTAssertFalse(next.valid())
            XCTAssertTrue(owner.glances.finishClose(preview, page: previewPage, token: token, closed: true))
            XCTAssertTrue(next.valid())
            let secondPage = UUID(), second = try XCTUnwrap(owner.beginGlanceLink(next, page: secondPage))
            XCTAssertEqual(owner.glances.owner(of: second), id); XCTAssertEqual(owner.glances.preview(for: id), second)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
    func testChangedSourceCannotReviveAStaleReplacementAfterConsentAndOwnerChangeRefuses() throws {
        try fixture { owner, _ in
            let (id, page, profile) = try source(owner),
                opening = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile)), previewPage = UUID()
            let preview = try XCTUnwrap(owner.beginGlanceLink(opening, page: previewPage))
            XCTAssertTrue(
                owner.glances.update(preview, page: previewPage, navigation: .init(url: address, title: "Before")))
            let stale = try XCTUnwrap(plan(owner, source: preview, page: previewPage, profile: profile))
            XCTAssertTrue(
                owner.glances.update(preview, page: previewPage, navigation: .init(url: address, title: "Changed")))
            let token = try XCTUnwrap(owner.glances.requestClose(preview, page: previewPage))
            XCTAssertTrue(owner.glances.finishClose(preview, page: previewPage, token: token, closed: true))
            XCTAssertFalse(stale.valid()); XCTAssertNil(owner.beginGlanceLink(stale, page: UUID()))
            let current = try XCTUnwrap(plan(owner, source: id, page: page, profile: profile))
            XCTAssertTrue(
                owner.glances.update(
                    id, page: page,
                    navigation: .init(url: URL(string: "https://changed.owned.test/")!, title: "Changed owner")))
            XCTAssertFalse(current.valid())
        }
    }

    func testPolicyRefusalStaysConsumedAndBlankGlanceHasAnExactCloseRevision() throws {
        try fixture { owner, file in
            let (id, page, profile) = try source(owner),
                session = try XCTUnwrap(owner.glances.openContext(for: id, page: page))
            let handle = Unmanaged.passUnretained(owner).toOpaque(); var mode: Int32 = 0
            let bytes = try Data(contentsOf: file)
            let stale = id.uuidString.withCString { id in
                page.uuidString.withCString { page in
                    profile.uuidString.withCString { profile in
                        session.navigation!.url.absoluteString.withCString { source in
                            address.absoluteString.withCString {
                                createDesktopGlanceLinkPlan(
                                    handle, id, page, profile, session.navigationRevision + 1, source, $0, 1, &mode)
                            }
                        }
                    }
                }
            }
            XCTAssertNil(stale); XCTAssertEqual(mode, 1); XCTAssertEqual(try Data(contentsOf: file), bytes)
            let blankPage = UUID(),
                blank = try XCTUnwrap(
                    owner.beginGlance(from: nil, profile: profile, page: blankPage, independent: true))
            var revision: UInt64 = 999
            XCTAssertEqual(
                blank.uuidString.withCString { id in
                    blankPage.uuidString.withCString { page in
                        profile.uuidString.withCString {
                            desktopGlanceLinkRevision(handle, id, page, $0, &revision)
                        }
                    }
                }, 1)
            XCTAssertEqual(revision, 0)
            let token = try XCTUnwrap(owner.glances.requestClose(blank, page: blankPage))
            XCTAssertTrue(owner.glances.finishClose(blank, page: blankPage, token: token, closed: false))
            XCTAssertNotNil(owner.glances.openContext(for: blank, page: blankPage));
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
}
