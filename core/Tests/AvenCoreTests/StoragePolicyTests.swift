import AvenCore
import Foundation
import XCTest

final class StoragePolicyTests: XCTestCase {
    func testPortableExportStripsCredentialsAndWindowMetadata() throws {
        var workspace = Workspace()
        let address = try XCTUnwrap(URL(string: "https://test:secret@example.test/"))
        workspace.spaces[0].tabs = [AvenTab(url: address)]
        workspace.primaryWindowHidden = true
        let saved = try WorkspaceSnapshot.decode(WorkspaceSnapshot.encode(workspace, includeSessionHistory: true))
        let exported = try WorkspaceSnapshot.decode(WorkspaceSnapshot.export(workspace))
        XCTAssertEqual(saved.workspace.spaces[0].tabs[0].url.absoluteString, "https://example.test/")
        XCTAssertEqual(exported.workspace.spaces, saved.workspace.spaces)
        XCTAssertEqual(saved.workspace.primaryWindowHidden, true)
        XCTAssertNil(exported.workspace.primaryWindowHidden)
    }

    func testExportExcludesProtectedSpacesAndAllTheirAssociatedWorkspaceData() throws {
        var workspace = Workspace()
        let regular = workspace.spaces[0].id
        let profile = AvenProfile(name: "sensitive-profile")
        var space = AvenSpace(name: "sensitive-space", profileID: profile.id)
        let privateURL = try XCTUnwrap(URL(string: "https://sensitive.example.test/"))
        let tab = AvenTab(url: privateURL, title: "sensitive-tab")
        space.tabs = [tab]; space.selectedTabID = tab.id
        space.folders = [AvenFolder(name: "sensitive-folder")]
        workspace.profiles.append(profile); workspace.spaces.append(space)
        XCTAssertTrue(workspace.setSpaceProtection(.password, space: space.id, profile: profile.id))
        workspace.selectedSpaceID = space.id
        workspace.archivedTabs = [
            ArchivedTab(tab: AvenTab(url: privateURL), spaceID: space.id, profileID: profile.id),
            ArchivedTab(
                tab: AvenTab(url: try XCTUnwrap(URL(string: "https://ordinary.example.test/"))),
                spaceID: regular, profileID: workspace.profiles[0].id),
        ]
        workspace.glances = [GlanceRecord(url: privateURL, title: "sensitive-glance", profileID: profile.id)]
        workspace.tabNavigation = [
            tab.id: try XCTUnwrap(
                TabNavigation(snapshot: [
                    "urls": ["https://sensitive.example.test/first", privateURL.absoluteString], "selectedIndex": 1,
                ]))
        ]
        workspace.regularWindowStates = [RegularWindowState(id: UUID(), placement: nil, workspace: workspace)]
        var preferences = BrowserPreferences()
        preferences.defaultLinkSpaceID = space.id
        preferences.trafficRules = [TrafficRule(pattern: "sensitive-routing", spaceID: space.id)]
        workspace.preferences = preferences
        let original = workspace
        let bytes = try WorkspaceSnapshot.export(workspace)
        let text = String(decoding: bytes, as: UTF8.self)
        let exported = try WorkspaceSnapshot.decode(bytes).workspace
        XCTAssertEqual(exported.spaces.map(\.id), [regular])
        XCTAssertEqual(exported.profiles.map(\.id), [workspace.profiles[0].id])
        XCTAssertEqual(exported.selectedSpaceID, regular)
        XCTAssertEqual(exported.archivedTabs?.count, 1)
        XCTAssertTrue(exported.glances?.isEmpty == true)
        XCTAssertNil(exported.tabNavigation)
        XCTAssertNil(exported.regularWindowStates)
        XCTAssertNil(exported.preferences?.defaultLinkSpaceID)
        XCTAssertTrue(exported.preferences?.trafficRules.isEmpty == true)
        for secret in [
            "sensitive", space.id.uuidString, profile.id.uuidString,
            try XCTUnwrap(workspace.spaces.last?.protection).credentialID.uuidString,
        ] {
            XCTAssertFalse(text.contains(secret))
        }
        XCTAssertEqual(workspace, original)
        XCTAssertFalse(workspace.canExportSpace(workspace.spaces[1]))
        XCTAssertFalse(workspace.exportSpace(space.id, toSpace: regular))
        XCTAssertEqual(workspace, original)
    }

    func testAllProtectedExportProducesAnEmptyRegularWorkspace() throws {
        var workspace = Workspace()
        let original = workspace.spaces[0].id, profile = workspace.profiles[0].id
        workspace.spaces[0].name = "sensitive-only-space"
        XCTAssertTrue(workspace.setSpaceProtection(.deviceOwner, space: original, profile: profile))
        let bytes = try WorkspaceSnapshot.export(workspace)
        let result = try WorkspaceSnapshot.decode(bytes).workspace
        try result.validate()
        XCTAssertEqual(result.spaces.count, 1)
        XCTAssertNotEqual(result.spaces[0].id, original)
        XCTAssertNotEqual(result.profiles[0].id, profile)
        XCTAssertNil(result.spaces[0].protection)
        XCTAssertTrue(result.spaces[0].tabs.isEmpty)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("sensitive"))
    }

    func testProfileImportOwnershipRejectsDuplicateAndPrivateRequests() throws {
        let workspace = Workspace()
        let profile = workspace.profiles[0].id
        var activity = ProfileImportActivity()
        XCTAssertThrowsError(try activity.begin(profile, in: workspace, privateSession: true, compatibleEngine: true))
        XCTAssertThrowsError(try activity.begin(UUID(), in: workspace, privateSession: false, compatibleEngine: true))
        try activity.begin(profile, in: workspace, privateSession: false, compatibleEngine: true)
        XCTAssertTrue(activity.contains(profile))
        XCTAssertThrowsError(try activity.begin(profile, in: workspace, privateSession: false, compatibleEngine: true))
        activity.finish(profile)
        XCTAssertFalse(activity.contains(profile))
    }

    func testPortableCookieParserKeepsBooleanAndNumberTypesDistinct() throws {
        let rows = """
            [
              {"domain":"example.test","name":"good","value":"fixture","path":"/",
               "hostOnly":true,"secure":true,"httpOnly":true,"sameSite":"lax"},
              {"domain":"example.test","name":"numeric flag","value":"fixture","path":"/",
               "hostOnly":1,"secure":true,"httpOnly":true,"sameSite":"lax"},
              {"domain":"example.test","name":"boolean expiry","value":"fixture","path":"/",
               "hostOnly":true,"secure":true,"httpOnly":true,"sameSite":"lax","expirationDate":true}
            ]
            """
        let result = try BrowserCookieImport(json: Data(rows.utf8), now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(result.cookies.map(\.name), ["good"])
        XCTAssertEqual(result.skipped, 2)
        let overflow = rows.replacingOccurrences(of: #""expirationDate":true"#, with: #""expirationDate":1e999"#)
        XCTAssertThrowsError(try BrowserCookieImport(json: Data(overflow.utf8), now: Date(timeIntervalSince1970: 100)))
    }

    func testStaleDownloadPageDoesNotReleaseTheCurrentQuery() throws {
        var queries = DownloadQueries()
        let old = try XCTUnwrap(queries.beginPage(hasMore: true))
        let replacement = queries.reset()
        XCTAssertEqual(queries.beginPage(hasMore: true), replacement)
        queries.finishPage(old)
        XCTAssertFalse(queries.isCurrent(old))
        XCTAssertNil(queries.beginPage(hasMore: true))
        queries.finishPage(replacement)
        XCTAssertEqual(queries.beginPage(hasMore: true), replacement)
    }

    func testPreparedUpdateRequiresSelectedVersionAndLiveApproval() throws {
        let offer = BrowserUpdateOffer(version: "2.0", notes: "Offered", downloadSize: 1)
        let event = try UpdaterEvent.read(Data(#"{"type":"ready","version":"2.0","expiresAt":100}"#.utf8))
        let staged = try event.stage(offer)
        XCTAssertEqual(staged.notes.markdown, "Offered")
        let before = Date(timeIntervalSince1970: 99)
        XCTAssertTrue(staged.isAvailable(approvalPending: true, helperRunning: true, now: before))
        XCTAssertFalse(staged.isAvailable(approvalPending: false, helperRunning: true, now: before))
        XCTAssertFalse(staged.isAvailable(approvalPending: true, helperRunning: false, now: before))
        XCTAssertFalse(
            staged.isAvailable(approvalPending: true, helperRunning: true, now: before.addingTimeInterval(1)))
        XCTAssertThrowsError(try event.stage(BrowserUpdateOffer(version: "3.0", notes: "", downloadSize: 1)))
    }
}
