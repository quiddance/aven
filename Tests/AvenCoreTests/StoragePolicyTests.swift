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
        let exported = try WorkspaceSnapshot.decode(WorkspaceSnapshot.encode(workspace, includeSessionHistory: false))
        XCTAssertEqual(saved.workspace.spaces[0].tabs[0].url.absoluteString, "https://example.test/")
        XCTAssertEqual(exported.workspace.spaces, saved.workspace.spaces)
        XCTAssertEqual(saved.workspace.primaryWindowHidden, true)
        XCTAssertNil(exported.workspace.primaryWindowHidden)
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
