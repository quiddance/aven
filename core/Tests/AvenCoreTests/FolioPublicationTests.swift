import Foundation
import XCTest

@testable import AvenCore

final class FolioPublicationTests: XCTestCase {
    func testExistingJournalFieldsRoundTrip() throws {
        let bytes = Data(
            """
            {"id":"old","visibility":"invite","revision":3,"key":"AQ==","synced":"Ag==",
             "pendingWrite":"Aw==","visitorNames":{"visitor":"Example"}}
            """.utf8)
        var record = try JSONDecoder().decode(FolioPublication.self, from: bytes)
        XCTAssertTrue(record.canSync())
        XCTAssertEqual(record.pendingWrite, Data([3]))
        XCTAssertNil(record.pendingInstall)
        let saved = try JSONEncoder().encode(record)
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: bytes) as? NSDictionary,
            try JSONSerialization.jsonObject(with: saved) as? NSDictionary)
        record.withdrawalPending = true
        XCTAssertFalse(record.canSync())
    }

    func testUploadRetryBudgetAndBusy() {
        var retry = FolioPublicationRetry()
        XCTAssertEqual(retry.delay, .milliseconds(500))
        for seconds in [1, 2, 4, 8, 16] {
            XCTAssertEqual(retry.failed(ManagedError.unavailable), .retry)
            XCTAssertEqual(retry.delay, .seconds(seconds))
            XCTAssertEqual(retry.failed(FolioPublicationError.busy), .busy)
            XCTAssertEqual(retry.delay, .seconds(seconds))
        }
        XCTAssertEqual(retry.failed(ManagedError.unavailable), .stop)
        retry = FolioPublicationRetry()
        XCTAssertEqual(retry.failed(ManagedError.refused), .stop)
        XCTAssertEqual(retry.failed(FolioPublicationError.conflict), .stop)
        XCTAssertEqual(retry.failed(FolioPublicationError.missingMedia), .stop)
        XCTAssertEqual(retry.delay, .milliseconds(500))
    }

    func testReconnectRechecksEvenWhenRevisionIsUnchanged() {
        var retry = FolioSubscriptionRetry()
        func needsUpdate() -> Bool {
            retry.needsUpdate(head: 7, revision: 7, pending: false, previewReady: true)
        }
        XCTAssertTrue(needsUpdate())
        retry.updated()
        XCTAssertFalse(needsUpdate())
        XCTAssertTrue(retry.needsUpdate(head: 8, revision: 7, pending: false, previewReady: true))
        XCTAssertTrue(retry.needsUpdate(head: 7, revision: 7, pending: true, previewReady: true))
        for delay in [1, 2, 4, 8, 16, 30, 30] {
            XCTAssertEqual(retry.disconnected(), .seconds(delay))
            XCTAssertTrue(needsUpdate())
        }
        retry.received()
        XCTAssertEqual(retry.disconnected(), .seconds(1))
    }

    func testPagePreviewRetainsVisibleDataOnly() throws {
        let url = try XCTUnwrap(URL(string: "https://example.test/"))
        let page = FolioLinkCache(
            url: url, preview: Data([1]), response: Data([2]), mime: "text/html", summary: "Page")
        let bytes = try FolioLinkCache.pagePreview(PropertyListEncoder().encode(page))
        let preview = try PropertyListDecoder().decode(FolioLinkCache.self, from: bytes)
        XCTAssertNil(preview.response)
        XCTAssertNil(preview.mime)
        XCTAssertEqual(preview.preview, page.preview)
        XCTAssertEqual(preview.url, url)
        XCTAssertEqual(preview.summary, page.summary)
        XCTAssertFalse(FolioLinkCache.allowed(URL(fileURLWithPath: "/private/example")))
    }

    @MainActor
    func testCheckpointRoundTripUsesHostOnlyForDrawingAndAssets() async throws {
        let drawing = Data(
            """
            {"version":1,"drawing":{"version":1,"rectangles":[{"id":42}],"connectors":[]},"groups":[]}
            """.utf8)
        let id = UUID().uuidString
        let doc = FolioShareDocument(
            title: "Sample", drawing: drawing, assets: [:], objectIDs: .init(keys: ["42": id]))
        let bytes = try FolioCheckpoint.encode(
            doc, revision: 5, actor: UUID(), previous: nil, manifest: FolioMediaManifest(files: [:]))
        var resolved = false
        let restored = try FolioCheckpoint.decode(
            bytes, revision: 5,
            resolve: { manifest in
                XCTAssertTrue(manifest.files.isEmpty)
                resolved = true
                return [:]
            }, normalize: { $0 })
        XCTAssertTrue(resolved)
        XCTAssertEqual(restored.objectIDs?.keys["1"], id)
        XCTAssertEqual(restored.title, doc.title)
        XCTAssertThrowsError(
            try FolioCheckpoint.decode(
                bytes, revision: 4,
                resolve: { _ in
                    XCTFail("Stale checkpoint reached cache"); return [:]
                },
                normalize: { $0 }))
    }
}
