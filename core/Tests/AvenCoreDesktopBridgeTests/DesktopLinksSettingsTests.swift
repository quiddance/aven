import AvenCore
import Foundation
import XCTest
@testable import AvenCoreDesktopBridge

final class DesktopLinksSettingsTests: XCTestCase {
    private func withWorkspace(_ body: (DesktopWorkspace, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("workspace.json")
        try JSONEncoder().encode(Workspace()).write(to: file)
        try body(DesktopWorkspace(path: file.path), file)
    }
    private func handle(_ owner: DesktopWorkspace) -> UnsafeMutableRawPointer {
        Unmanaged.passUnretained(owner).toOpaque()
    }
    func testAllPreferenceEffectsPersistCASAndExternalDefaultClearsAtomically() throws {
        try withWorkspace { owner, file in
            let origin = owner.rawSnapshot!
            try owner.mutate {
                $0.preferences = BrowserPreferences(); $0.preferences?.defaultLinkSpaceID = origin.spaces[0].id
            }
            let before = try Data(contentsOf: file)
            XCTAssertNotEqual(setDesktopLinksPreference(handle(owner), 2, 0, 0, nil), 0)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 2, 1, 0, nil), 0)
            XCTAssertNil(owner.rawSnapshot?.preferences?.defaultLinkSpaceID)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 0, 0, 1, nil), 0)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 1, 1, 0, nil), 0)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 3, 1, 0, nil), 0)
            XCTAssertEqual(setDesktopGlanceArchiveHours(handle(owner), 6, 720, nil), 0)
            let p = try XCTUnwrap(try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: file)).preferences)
            XCTAssertTrue(p.glanceGlobalShortcut); XCTAssertFalse(p.glanceModifierClick)
            XCTAssertFalse(p.externalLinksInGlance); XCTAssertFalse(p.quickViewPinnedLinks);
            XCTAssertEqual(p.glanceArchiveHours, 720)
            let bytes = try Data(contentsOf: file)
            for hours in [-1, 2, 721] {
                XCTAssertNotEqual(setDesktopGlanceArchiveHours(handle(owner), 720, Int32(hours), nil), 0)
            }
            XCTAssertNotEqual(setDesktopLinksPreference(handle(owner), 99, 0, 1, nil), 0)
            owner.visitSnapshot { _ in XCTAssertNotEqual(setDesktopLinksPreference(handle(owner), 0, 1, 0, nil), 0) }
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
    func testModifierPinnedAndExternalPreferencesDriveExistingSharedPresentationPolicy() throws {
        try withWorkspace { owner, _ in
            var p = BrowserPreferences()
            let url = URL(string: "https://owned.test/")!
            XCTAssertEqual(
                p.linkPresentation(
                    url, openerPinned: true, glanceChord: false, shiftOnly: false,
                    noModifiers: true, fromContextMenu: false, opensNewPage: true), .quickView)
            p.quickViewPinnedLinks = false
            XCTAssertNil(
                p.linkPresentation(
                    url, openerPinned: true, glanceChord: false, shiftOnly: false,
                    noModifiers: true, fromContextMenu: false, opensNewPage: true))
            XCTAssertEqual(
                p.linkPresentation(
                    url, openerPinned: false, glanceChord: true, shiftOnly: false,
                    noModifiers: false, fromContextMenu: false, opensNewPage: false), .glance)
            p.glanceModifierClick = false
            XCTAssertNil(
                p.linkPresentation(
                    url, openerPinned: false, glanceChord: true, shiftOnly: false,
                    noModifiers: false, fromContextMenu: false, opensNewPage: false))
            try owner.mutate { $0.preferences = p }
            if case .glance = owner.rawSnapshot?.externalDestination(for: url, glanceChord: false) {
            } else {
                XCTFail("Default external policy did not select Glance")
            }
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 2, 1, 0, nil), 0)
            if case .space(let selected) = owner.rawSnapshot?.externalDestination(for: url, glanceChord: false) {
                XCTAssertEqual(selected, owner.rawSnapshot?.selectedSpaceID)
            } else {
                XCTFail("Disabled external Glance did not use the existing Space policy")
            }
        }
    }
    private func registered(_ owner: DesktopWorkspace, now: Date) throws -> (UUID, UUID, UUID) {
        let profile = owner.rawSnapshot!.profiles[0].id, page = UUID(), id = UUID()
        var record = GlanceRecord(url: URL(string: "https://owned.test/archive")!, title: "Owned", profileID: profile)
        record.id = id; record.updatedAt = now.addingTimeInterval(-7 * 3600)
        XCTAssertTrue(
            owner.glances.register(
                id, in: owner.primaryWindowID, profile: profile, page: page, independent: true, record: record))
        XCTAssertTrue(owner.glances.update(id, page: page, navigation: .init(url: record.url, title: record.title)))
        return (id, page, profile)
    }
    private func canArchive(_ owner: DesktopWorkspace, _ ids: (UUID, UUID, UUID), now: Date) -> Int32 {
        ids.0.uuidString.withCString { id in
            ids.1.uuidString.withCString { page in
                ids.2.uuidString.withCString {
                    canArchiveDesktopLinksGlance(handle(owner), id, page, $0, now.timeIntervalSince1970)
                }
            }
        }
    }
    private func archive(
        _ owner: DesktopWorkspace, _ ids: (UUID, UUID, UUID), token: UUID, now: Date,
        url: String = "https://owned.test/archive"
    ) -> Int32 {
        ids.0.uuidString.withCString { id in
            ids.1.uuidString.withCString { page in
                ids.2.uuidString.withCString { profile in
                    token.uuidString.withCString { token in
                        url.withCString { url in
                            "Owned".withCString {
                                archiveDesktopLinksGlance(
                                    handle(owner), id, page, profile, token, url, $0, now.timeIntervalSince1970, nil)
                            }
                        }
                    }
                }
            }
        }
    }
    func testGlanceArchiveRespectsNeverAndRenewsTheFullIntervalOnUse() throws {
        try withWorkspace { owner, file in
            let now = Date(timeIntervalSince1970: 2_000_000_000)
            let ids = try registered(owner, now: now)
            let workspace = handle(owner)
            XCTAssertEqual(setDesktopGlanceArchiveHours(workspace, 6, 0, nil), 0)
            XCTAssertEqual(canArchive(owner, ids, now: now.addingTimeInterval(365 * 86400)), 0)
            let saved = try Data(contentsOf: file)
            XCTAssertNotEqual(setDesktopGlanceArchiveHours(workspace, 6, 1, nil), 0)
            XCTAssertNotEqual(setDesktopGlanceArchiveHours(workspace, 0, 2, nil), 0)
            XCTAssertEqual(try Data(contentsOf: file), saved)
            XCTAssertEqual(setDesktopGlanceArchiveHours(workspace, 0, 1, nil), 0)
            XCTAssertEqual(canArchive(owner, ids, now: now), 1)
            let touched = ids.0.uuidString.withCString { id in
                ids.1.uuidString.withCString { page in
                    ids.2.uuidString.withCString { profile in
                        touchDesktopLinksGlance(workspace, id, page, profile, now.timeIntervalSince1970)
                    }
                }
            }
            XCTAssertEqual(touched, 1)
            XCTAssertEqual(canArchive(owner, ids, now: now.addingTimeInterval(3600)), 0)
            XCTAssertEqual(canArchive(owner, ids, now: now.addingTimeInterval(3601)), 1)
        }
    }
    func testArchiveUsesExistingAgeCloseTokenAndCurrentPageAndNeverDuplicates() throws {
        try withWorkspace { owner, file in
            let now = Date(timeIntervalSince1970: 2_000_000_000),
                ids = try registered(owner, now: Date(timeIntervalSince1970: 2_000_000_000))
            XCTAssertEqual(canArchive(owner, ids, now: now), 1)
            XCTAssertEqual(canArchive(owner, (ids.0, UUID(), ids.2), now: now), 0)
            let before = try Data(contentsOf: file)
            XCTAssertNotEqual(archive(owner, ids, token: UUID(), now: now), 0)
            XCTAssertEqual(try Data(contentsOf: file), before)
            let token = try XCTUnwrap(owner.glances.requestClose(ids.0, page: ids.1))
            XCTAssertNotEqual(archive(owner, ids, token: token, now: now, url: "https://changed.test/"), 0)
            XCTAssertEqual(try Data(contentsOf: file), before)
            XCTAssertEqual(archive(owner, ids, token: token, now: now), 0)
            XCTAssertEqual(owner.rawSnapshot?.archivedTabs?.last?.tab.id, ids.0)
            let saved = try Data(contentsOf: file)
            XCTAssertNotEqual(archive(owner, ids, token: token, now: now), 0)
            XCTAssertEqual(try Data(contentsOf: file), saved)
            XCTAssertTrue(owner.glances.finishClose(ids.0, page: ids.1, token: token, closed: true))
            XCTAssertNil(owner.glances.openContext(for: ids.0, page: ids.1))
        }
    }
    func testArchiveSaveRefusalRetainsEntireModelAndPageSessionCanCancel() throws {
        try withWorkspace { owner, file in
            let now = Date(timeIntervalSince1970: 2_000_000_000),
                ids = try registered(owner, now: Date(timeIntervalSince1970: 2_000_000_000))
            let token = try XCTUnwrap(owner.glances.requestClose(ids.0, page: ids.1)), before = owner.rawSnapshot
            let bytes = try Data(contentsOf: file)
            owner.visitSnapshot { _ in XCTAssertNotEqual(archive(owner, ids, token: token, now: now), 0) }
            XCTAssertEqual(owner.rawSnapshot, before); XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertTrue(owner.glances.finishClose(ids.0, page: ids.1, token: token, closed: false))
            XCTAssertNotNil(owner.glances.openContext(for: ids.0, page: ids.1))
            XCTAssertTrue(owner.glances.touch(ids.0, page: ids.1, profile: ids.2, at: now))
            XCTAssertEqual(canArchive(owner, ids, now: now), 0)
            XCTAssertEqual(setDesktopGlanceArchiveHours(handle(owner), 6, 0, nil), 0)
            XCTAssertEqual(canArchive(owner, ids, now: now.addingTimeInterval(100_000_000)), 0)
        }
    }
    func testArchiveIOFailureKeepsDurableBytesAndExactOpenSession() throws {
        try withWorkspace { owner, file in
            let now = Date(timeIntervalSince1970: 2_000_000_000),
                ids = try registered(owner, now: Date(timeIntervalSince1970: 2_000_000_000))
            let token = try XCTUnwrap(owner.glances.requestClose(ids.0, page: ids.1))
            let snapshot = owner.rawSnapshot, bytes = try Data(contentsOf: file)
            // Windows can hold the containing directory open. Block just the disposable
            // workspace path and preserve the original bytes beside it for comparison.
            let retained = file.appendingPathExtension("retained")
            try FileManager.default.moveItem(at: file, to: retained)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            XCTAssertNotEqual(archive(owner, ids, token: token, now: now), 0)
            XCTAssertEqual(owner.rawSnapshot, snapshot)
            XCTAssertEqual(try Data(contentsOf: retained), bytes)
            XCTAssertTrue(owner.glances.finishClose(ids.0, page: ids.1, token: token, closed: false))
            XCTAssertNotNil(owner.glances.openContext(for: ids.0, page: ids.1))
        }
    }

    func testWebsiteProfileCASRefusesStaleTargetAndRetainsOtherPreferences() throws {
        try withWorkspace { owner, file in
            let id = owner.rawSnapshot!.profiles[0].id
            XCTAssertEqual(
                id.uuidString.withCString { id in
                    "www.owned.test".withCString { assignDesktopLinksWebsite(handle(owner), $0, nil, id, nil) }
                }, 0)
            let bytes = try Data(contentsOf: file)
            XCTAssertNotEqual(
                "www.owned.test".withCString { assignDesktopLinksWebsite(handle(owner), $0, nil, nil, nil) }, 0)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(
                id.uuidString.withCString { id in
                    "www.owned.test".withCString { assignDesktopLinksWebsite(handle(owner), $0, id, nil, nil) }
                }, 0)
            XCTAssertNil(owner.rawSnapshot?.websiteProfiles?["www.owned.test"])
        }
    }

    func testWebsiteAssignmentNormalizesHostAndRejectsInvalidInputWithoutWriting() throws {
        try withWorkspace { owner, file in
            let profile = owner.rawSnapshot!.profiles[0].id
            try profile.uuidString.withCString { id in
                XCTAssertEqual(
                    " https://WWW.Example.test./path ".withCString {
                        assignDesktopLinksWebsite(handle(owner), $0, nil, id, nil)
                    }, 0)
                XCTAssertEqual(owner.rawSnapshot?.websiteProfiles?["www.example.test"], profile)
                let saved = try Data(contentsOf: file)
                for host in [
                    "https://user:password@example.test", "file:///tmp/example", "chrome://settings",
                    "chromewebstore.google.com", "",
                ] {
                    XCTAssertNotEqual(
                        host.withCString {
                            assignDesktopLinksWebsite(handle(owner), $0, nil, id, nil)
                        }, 0)
                    XCTAssertEqual(try Data(contentsOf: file), saved)
                }
                owner.visitSnapshot { _ in
                    XCTAssertNotEqual(
                        "www.example.test".withCString {
                            assignDesktopLinksWebsite(handle(owner), $0, id, nil, nil)
                        }, 0)
                }
                XCTAssertEqual(try Data(contentsOf: file), saved)
            }
        }
    }

    private func link(
        _ owner: DesktopWorkspace, child: DesktopRegularWindow? = nil,
        source: UUID, profile: UUID, flags: UInt32 = 16, expected: UUID? = nil, page: UUID? = nil
    ) -> UUID? {
        source.uuidString.withCString { source in
            profile.uuidString.withCString { profile in
                "https://links.owned.test/path".withCString { address in
                    let expectedString = expected?.uuidString, pageString = page?.uuidString
                    func call(_ expected: UnsafePointer<CChar>?, _ page: UnsafePointer<CChar>?) -> UUID? {
                        let result = requestDesktopLinkGlance(
                            handle(owner), child.map { OpaquePointer(Unmanaged.passUnretained($0).toOpaque()) },
                            source, profile, address, flags, expected, page)
                        defer { disposeString(result) }
                        return result.flatMap { UUID(uuidString: String(cString: $0)) }
                    }
                    if let expectedString, let pageString {
                        return expectedString.withCString { expected in pageString.withCString { call(expected, $0) } }
                    }
                    return call(nil, nil)
                }
            }
        }
    }
    func testInternalLinkIntentResolvesActualWebsiteProfileAndBeginsOnceWithoutDurableWrite() throws {
        try withWorkspace { owner, file in
            let target = AvenProfile(name: "Link target"),
                tab = AvenTab(url: URL(string: "https://source.owned.test/")!)
            try owner.mutate { workspace in
                workspace.profiles.append(target)
                workspace.spaces[0].tabs = [tab]; workspace.spaces[0].selectedTabID = tab.id
                _ = workspace.setWebsiteProfile(target.id, for: "links.owned.test", isPrivate: false)
            }
            let source = owner.rawSnapshot!.spaces[0].profileID, bytes = try Data(contentsOf: file)
            XCTAssertEqual(link(owner, source: tab.id, profile: source), target.id)
            XCTAssertNil(link(owner, source: tab.id, profile: source, flags: 16 | 8))
            XCTAssertNil(link(owner, source: tab.id, profile: source, flags: 16 | 1))
            XCTAssertNil(link(owner, source: tab.id, profile: source, flags: 32))
            XCTAssertNil(link(owner, source: tab.id, profile: target.id))
            let page = UUID()
            XCTAssertNil(link(owner, source: tab.id, profile: source, expected: source, page: page))
            let id = try XCTUnwrap(link(owner, source: tab.id, profile: source, expected: target.id, page: page))
            XCTAssertEqual(owner.glances.openContext(for: id, page: page)?.profile, target.id)
            XCTAssertNil(link(owner, source: tab.id, profile: source, expected: target.id, page: page))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
    func testInternalLinkIntentRechecksChildSelectionPreferenceAndTargetCAS() throws {
        try withWorkspace { owner, file in
            let tab = AvenTab(url: URL(string: "https://source.owned.test/")!)
            try owner.mutate {
                $0.spaces[0].tabs = [tab]; $0.spaces[0].selectedTabID = tab.id
            }
            let profile = owner.rawSnapshot!.spaces[0].profileID,
                child = try XCTUnwrap(owner.openRegularWindow(from: nil))
            try owner.selectRegularWindow(id: child.id, action: 3, target: tab.id.uuidString)
            XCTAssertEqual(link(owner, child: child, source: tab.id, profile: profile), profile)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 1, 1, 0, nil), 0)
            let bytes = try Data(contentsOf: file)
            XCTAssertNil(link(owner, child: child, source: tab.id, profile: profile, expected: profile, page: UUID()))
            XCTAssertEqual(try Data(contentsOf: file), bytes)
            XCTAssertEqual(setDesktopLinksPreference(handle(owner), 1, 0, 1, nil), 0)
            owner.closeRegularWindow(child.id)
            XCTAssertNil(link(owner, child: child, source: tab.id, profile: profile))
            XCTAssertNil(link(owner, source: UUID(), profile: profile))
        }
    }
}
