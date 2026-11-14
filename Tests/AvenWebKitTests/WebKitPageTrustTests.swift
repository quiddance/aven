import AvenCore
@testable import AvenWebKit
import PDFKit
import WebKit
import XCTest

@MainActor
final class WebKitPageTrustTests: XCTestCase {
    func testConnectionRequiresCommittedCertificateEvidenceAndSeparatesMixedAndFailedTLS() throws {
        let http = try XCTUnwrap(URL(string: "http://example.com"))
        let https = try XCTUnwrap(URL(string: "https://example.com"))
        XCTAssertTrue(WebKitConnection(url: http, secureContent: false).insecure)
        XCTAssertEqual(WebKitConnection(url: https, secureContent: true).security, .unknown)
        XCTAssertEqual(WebKitConnection(url: https, secureContent: false).security, .unknown)
        XCTAssertEqual(
            WebKitConnection(url: https, secureContent: true, certificates: ["example.com"]).security, .secure)
        XCTAssertEqual(
            WebKitConnection(url: https, secureContent: false, certificates: ["example.com"]).security, .warning)
        let failed = WebKitConnection(url: https, secureContent: nil, failedTLS: true)
        XCTAssertEqual(failed.security, .dangerous)
        XCTAssertTrue(failed.certificates.isEmpty)
        XCTAssertTrue(
            WebKitConnection.isTLSFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted))
        )
        XCTAssertFalse(
            WebKitConnection.isTLSFailure(NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)))
    }

    func testPageActionOriginContainsRoutesButRejectsDifferentOrigins() throws {
        let committed = try XCTUnwrap(URL(string: "https://example.com/start"))
        let same = ["https://example.com/start#detail", "https://EXAMPLE.com:443/settings?tab=1"]
        let different = ["http://example.com/start", "https://example.com:444/start", "https://other.example.com"]
        for address in same {
            XCTAssertTrue(
                WebKitPage.matchesCommittedOrigin(try XCTUnwrap(URL(string: address)), committedURL: committed))
        }
        for address in different {
            XCTAssertFalse(
                WebKitPage.matchesCommittedOrigin(try XCTUnwrap(URL(string: address)), committedURL: committed))
        }
    }

    func testLiveRouteRoundTripInvalidatesPendingCapturesAndPDFIncludesBelowFoldText() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/start"))
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let page = WebKitPage(
            configuration: configuration, profile: UUID(), downloads: WebKitDownloads(isPrivate: true))
        defer { page.close() }
        page.view.frame = CGRect(x: 0, y: 0, width: 420, height: 480)
        page.view.loadSimulatedRequest(
            URLRequest(url: url),
            responseHTML: """
                <!doctype html><html><body><h1>Page actions</h1>
                <div style="height:2400px"></div><p>PDF BELOW FOLD AVEN EXPORT MARKER</p>
                </body></html>
                """)
        guard await waitFor({ page.pageActionURL == url }) else {
            return XCTFail(page.failure ?? "WebKit did not commit the simulated fixture.")
        }
        let original = page.pageActionRevision
        let route = try XCTUnwrap(URL(string: "https://example.com/detail#section"))
        _ = try await page.view.evaluateJavaScript("history.pushState({}, '', '/detail#section'); null")
        let routeChanged = await waitFor { page.pageActionURL == route }
        XCTAssertTrue(routeChanged)
        XCTAssertNotEqual(page.pageActionRevision, original)
        XCTAssertEqual(page.committedURL, url)

        let intermediate = page.pageActionRevision
        _ = try await page.view.evaluateJavaScript("history.replaceState({}, '', '/start'); null")
        let routeRestored = await waitFor { page.pageActionURL == url }
        XCTAssertTrue(routeRestored)
        XCTAssertNotEqual(page.pageActionRevision, original)
        XCTAssertNotEqual(page.pageActionRevision, intermediate)

        let pdf = try await page.view.pdf()
        let rendered = try XCTUnwrap(PDFDocument(data: pdf))
        XCTAssertTrue(rendered.string?.contains("PDF BELOW FOLD AVEN EXPORT MARKER") == true)
    }

    private func waitFor(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(6)
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    func testMediaPermissionAnswersOnlyOnce() {
        var decisions: [String] = []
        let request = WebKitMediaPermission(
            origin: "https://camera.example.com", embeddingOrigin: "https://example.com", device: "camera"
        ) { decisions.append($0 == .grant ? "grant" : "deny") }
        request.finish(allowed: false)
        request.finish(allowed: true)
        XCTAssertEqual(decisions, ["deny"])
    }
}
