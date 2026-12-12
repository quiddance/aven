import AvenCore
import AvenWebKit
import Foundation
import WebKit
import XCTest

final class WebKitCookieImportTests: XCTestCase {
    @MainActor
    func testPortableCookiesPreserveRepresentableAttributesAndRefuseAnOccupiedStore() async throws {
        let expiry = floor(Date().timeIntervalSince1970) + 3600
        let source = try BrowserCookieImport(
            json: Data(
                """
                [
                    {"domain":"example.test","name":"host", "value":"synthetic","path":"/scoped","hostOnly":true,
                     "secure":true,"httpOnly":true,"sameSite":"strict","expirationDate":\(expiry + 0.5)},
                    {"domain":".example.test","name":"domain", "value":"synthetic","path":"/","hostOnly":false,
                     "secure":true,"httpOnly":false,"sameSite":"lax","session":true},
                    {"domain":"example.test","name":"host", "value":"duplicate","path":"/scoped","hostOnly":true,
                     "secure":true,"httpOnly":true,"sameSite":"strict","expirationDate":\(expiry)},
                    {"domain":"example.test","name":"none", "value":"synthetic","path":"/","hostOnly":true,
                     "secure":true,"httpOnly":true,"sameSite":"no_restriction","session":true},
                    {"domain":"example.test","name":"unspecified", "value":"synthetic","path":"/","hostOnly":true,
                     "secure":true,"httpOnly":true,"sameSite":"unspecified","session":true},
                    {"domain":".co.uk","name":"suffix", "value":"synthetic","path":"/","hostOnly":false,
                     "secure":true,"httpOnly":true,"sameSite":"strict","session":true},
                    {"domain":"example.test","name":"invalid", "value":"synthetic;attribute","path":"/","hostOnly":true,
                     "secure":true,"httpOnly":true,"sameSite":"strict","session":true}
                ]
                """.utf8), now: Date())
        let bundle = WebKitCookieImport(source, now: Date())
        XCTAssertEqual(bundle.count, 2)
        XCTAssertEqual(bundle.unsupported, 4)
        XCTAssertEqual(bundle.duplicates, 1)
        let id = UUID()
        let store = WKWebsiteDataStore(forIdentifier: id)
        let imported = try await bundle.stage(in: store)
        XCTAssertEqual(imported, ProfileImportSummary(imported: 2, skipped: 5))
        let result = await store.httpCookieStore.allCookies()
        let host = try XCTUnwrap(result.first { $0.name == "host" })
        XCTAssertEqual(host.domain, "example.test")
        XCTAssertEqual(host.path, "/scoped")
        XCTAssertEqual(host.sameSitePolicy?.rawValue, "strict")
        XCTAssertTrue(host.isSecure)
        XCTAssertTrue(host.isHTTPOnly)
        XCTAssertEqual(host.expiresDate?.timeIntervalSince1970, expiry)
        XCTAssertFalse(host.isSessionOnly)
        XCTAssertEqual(host.value, "synthetic")
        let domain = try XCTUnwrap(result.first { $0.name == "domain" })
        XCTAssertEqual(domain.domain, ".example.test")
        XCTAssertEqual(domain.sameSitePolicy?.rawValue, "lax")
        XCTAssertTrue(domain.isSessionOnly)
        do {
            _ = try await bundle.stage(in: store)
            XCTFail("An occupied cookie store must refuse import")
        } catch {
            XCTAssertEqual(
                error.localizedDescription, WorkspaceMigrationError.unavailableWorkspace.localizedDescription)
        }
        let unchanged = await store.httpCookieStore.allCookies()
        XCTAssertEqual(unchanged.map(\.name).sorted(), ["domain", "host"])
        XCTAssertEqual(unchanged.first { $0.name == "host" }?.value, "synthetic")
        await WebKitCookieImport.clearStagedCookies(in: store)
        let cleared = await store.httpCookieStore.allCookies()
        XCTAssertTrue(cleared.isEmpty)
    }
}
