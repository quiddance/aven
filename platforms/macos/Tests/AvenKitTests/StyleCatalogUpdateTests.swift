import XCTest
@testable import AvenKit

final class StyleCatalogUpdateTests: XCTestCase {
    private static let source = Data(
        #"{"website":{"+example.com.css":{"z-clean $ Keep this order":"footer { display: none; }","transparency":"body { background: transparent; }","a-clean":"main::after { content: \"{quoted}\"; }"}},"mapping":{"+example.com.css":["alias.example"]}}"#
            .utf8)

    func testSourceParsingKeepsCascadeOrderAndAliases() throws {
        let catalog = try SiteStyleCatalog.parse(Self.source)
        XCTAssertEqual(catalog.styles["example.com"], "body { background: transparent; }")
        XCTAssertEqual(catalog.cleanupFeatures(for: "example.com").map(\.id), ["z-clean $ Keep this order", "a-clean"])
        XCTAssertEqual(catalog.cleanupFeatures(for: "alias.example"), catalog.cleanupFeatures(for: "example.com"))
        XCTAssertTrue(catalog.cleanupFeatures(for: "example.com.evil.test").isEmpty)
        XCTAssertTrue(
            catalog.resolvedCSS(for: SiteTransparencyRule(host: "alias.example"), transparent: true).hasSuffix(
                "main::after { content: \"{quoted}\"; }"))
    }

    func testInvalidPayloadsCannotReplaceCatalog() {
        for input in [
            "{}", "<html>unavailable</html>", #"{"website":{}}"#,
            #"{"website":{"https://example.com.css":{"transparency":"body{}"}}}"#,
            #"{"website":{"example.com.css":{"transparency":""}}}"#,
            #"{"website":{"example.com.css":{"transparency":"body{}","transparency":"main{}"}}}"#,
            #"{"website":{"example.com.css":{"transparency":false}}}"#,
            #"{"website":{"example.com.css":{"transparency":"body{}"}},"mapping":{"example.com.css":["user:pass@example.org"]}}"#,
        ] {
            XCTAssertThrowsError(try SiteStyleCatalog.parse(Data(input.utf8)))
        }
        XCTAssertThrowsError(try SiteStyleCatalog.parse(Data(repeating: 32, count: 8_000_001)))
    }

    func testCaptionUpdatesPreserveSavedFeatureChoices() throws {
        let changed = String(decoding: Self.source, as: UTF8.self).replacingOccurrences(
            of: "Keep this order", with: "New caption")
        let catalog = try SiteStyleCatalog.parse(Data(changed.utf8))
        let rule = SiteTransparencyRule(
            host: "example.com", cleanup: ["z-clean $ Keep this order": false, "a-clean": false])
        XCTAssertEqual(catalog.resolvedCSS(for: rule, transparent: true), catalog.styles["example.com"])
        let feature = try XCTUnwrap(catalog.cleanupFeatures(for: "example.com").first)
        XCTAssertFalse(rule.cleanupEnabled(feature, defaultEnabled: true))
    }

    @MainActor
    func testFailedAutomaticCheckRetriesAfterAnHour() async {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let server = StyleServer(responses: [(Data(), 503, nil), (Self.source, 200, nil)])
        let updates = SiteStyleUpdates(cacheURL: cache, fetch: { try await server.respond($0) })
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        await updates.check(force: false, now: date)
        XCTAssertNotNil(updates.updateError)
        await updates.check(force: false, now: date.addingTimeInterval(3599))
        let beforeRetry = await server.count()
        XCTAssertEqual(beforeRetry, 1)
        await updates.check(force: false, now: date.addingTimeInterval(3600))
        let afterRetry = await server.count()
        XCTAssertEqual(afterRetry, 2)
        XCTAssertNil(updates.updateError)
        XCTAssertNotNil(updates.lastChecked)
    }

    @MainActor
    func testDailyChecksConditionalRequestsAndManualForceUpdate() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = StyleServer(responses: [(Self.source, 200, "v1"), (Data(), 304, nil), (Self.source, 200, "v1")])
        let cache = directory.appendingPathComponent("styles.json")
        let updates = SiteStyleUpdates(cacheURL: cache, fetch: { try await server.respond($0) })
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        var installs = 0
        updates.onUpdate = { installs += 1 }
        await updates.check(force: false, now: date)
        XCTAssertNil(updates.updateError)
        XCTAssertEqual(updates.catalog, try SiteStyleCatalog.parse(Self.source))
        XCTAssertEqual(installs, 1)
        await updates.check(force: false, now: date.addingTimeInterval(60))
        let count = await server.count()
        XCTAssertEqual(count, 1)
        await updates.check(force: false, now: date.addingTimeInterval(SiteStyleUpdates.checkInterval))
        XCTAssertEqual(installs, 1)
        XCTAssertEqual(updates.lastChecked, date.addingTimeInterval(SiteStyleUpdates.checkInterval))
        let requests = await server.requests
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "If-None-Match"), "v1")
        await updates.check(force: true, now: date.addingTimeInterval(SiteStyleUpdates.checkInterval + 1))
        let afterForce = await server.requests
        let forced = try XCTUnwrap(afterForce.last)
        XCTAssertNil(forced.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(forced.value(forHTTPHeaderField: "Cache-Control"), "no-cache")
        let restored = SiteStyleUpdates(cacheURL: cache)
        XCTAssertEqual(restored.catalog, updates.catalog)
        XCTAssertEqual(restored.lastChecked, updates.lastChecked)
    }

    @MainActor
    func testFailedUpdateRetainsLastWorkingStylesAndCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = StyleServer(responses: [(Self.source, 200, nil), (Data("bad JSON".utf8), 200, nil)])
        let cache = directory.appendingPathComponent("styles.json")
        let updates = SiteStyleUpdates(cacheURL: cache, fetch: { try await server.respond($0) })
        await updates.check(force: true)
        let previous = updates.catalog, lastChecked = updates.lastChecked
        let saved = try Data(contentsOf: cache)
        await updates.check(force: true)
        XCTAssertNotNil(updates.updateError)
        XCTAssertEqual(updates.catalog, previous)
        XCTAssertEqual(updates.lastChecked, lastChecked)
        XCTAssertEqual(try Data(contentsOf: cache), saved)
        XCTAssertFalse(updates.updating)
    }

    @MainActor
    func testCorruptCacheFallsBackAndUnavailableCacheDoesNotClaimSuccess() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let cache = directory.appendingPathComponent("styles.json")
        try Data("bad cache".utf8).write(to: cache)
        let fallback = SiteStyleUpdates(cacheURL: cache)
        XCTAssertEqual(fallback.catalog, TransparencyCatalog.bundled)
        XCTAssertNil(fallback.lastChecked)
        let server = StyleServer(responses: [(Self.source, 200, nil)])
        let unavailable = SiteStyleUpdates(cacheURL: directory, fetch: { try await server.respond($0) })
        await unavailable.check(force: true)
        XCTAssertNotNil(unavailable.updateError)
        XCTAssertNil(unavailable.lastChecked)
        XCTAssertEqual(unavailable.catalog, TransparencyCatalog.bundled)
    }

    @MainActor
    func testOldBackgroundCacheDoesNotApplyWithoutAFreshUpdate() throws {
        struct LegacyCache: Encodable {
            let data: Data
            let checkedAt: Date
        }
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let old = try JSONEncoder().encode(LegacyCache(data: Self.source, checkedAt: Date()))
        try old.write(to: cache)
        let updates = SiteStyleUpdates(cacheURL: cache)
        XCTAssertNil(updates.lastChecked)
        XCTAssertEqual(updates.catalog, TransparencyCatalog.bundled)
    }

    @MainActor
    func testStoppingBeforeStartupTaskRunsDoesNotStartADownload() async {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let server = StyleServer(responses: [])
        let updates = SiteStyleUpdates(cacheURL: cache, fetch: { try await server.respond($0) })
        updates.start()
        updates.stop()
        for _ in 0..<10 { await Task.yield() }
        let requests = await server.count()
        XCTAssertEqual(requests, 0)
        XCTAssertFalse(updates.updating)
        XCTAssertNil(updates.updateError)
    }

    @MainActor
    func testConcurrentChecksCoalesceAndShutdownCancelsRequest() async {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let updates = SiteStyleUpdates(
            cacheURL: cache,
            fetch: { _ in
                try await Task.sleep(for: .seconds(60))
                throw URLError(.timedOut)
            })
        let first = Task { await updates.check(force: true) }
        while !updates.updating { await Task.yield() }
        await updates.check(force: true)
        updates.stop()
        await first.value
        XCTAssertFalse(updates.updating)
        XCTAssertNil(updates.updateError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
    }
}

private actor StyleServer {
    var requests: [URLRequest] = []
    private var responses: [(Data, Int, String?)]
    init(responses: [(Data, Int, String?)]) { self.responses = responses }
    func count() -> Int { requests.count }
    func respond(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else { throw URLError(.badServerResponse) }
        let (data, status, etag) = responses.removeFirst()
        let headers = etag.map { ["ETag": $0] } ?? [:]
        return (
            data,
            try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers))
        )
    }
}
