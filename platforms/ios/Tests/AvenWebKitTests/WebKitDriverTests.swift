import AvenCore
@testable import AvenWebKit
import WebKit
import XCTest

@MainActor
final class WebKitDriverTests: XCTestCase {
    func testProfileStoresAndPageLifetime() async throws {
        let driver = WebKitDriver()
        let id = UUID()
        let profile = UUID()
        let first = try makePage(driver, id: id, profile: profile)
        let second = try makePage(driver, profile: profile)
        let other = try makePage(driver, profile: UUID())
        XCTAssertEqual(driver.engine, .webKit)
        XCTAssertTrue(first === (try makePage(driver, id: id, profile: profile)))
        XCTAssertTrue(first.view.configuration.websiteDataStore === second.view.configuration.websiteDataStore)
        XCTAssertNotEqual(
            first.view.configuration.websiteDataStore.identifier, other.view.configuration.websiteDataStore.identifier)
        driver.createPage(id, profile: UUID()) { page, failure in
            XCTAssertNil(page)
            XCTAssertNotNil(failure)
        }
        driver.closePage(id)
        XCTAssertNil(first.view.navigationDelegate)
        XCTAssertFalse(first === (try makePage(driver, id: id, profile: profile)))
    }

    func testPrivateStoreDoesNotEscapeSession() async throws {
        let profile = UUID()
        let firstSession = WebKitDriver(isPrivate: true)
        let first = try makePage(firstSession, profile: profile)
        let second = try makePage(firstSession, profile: profile)
        let other = try makePage(WebKitDriver(isPrivate: true), profile: profile)
        let store = first.view.configuration.websiteDataStore
        XCTAssertFalse(store.isPersistent)
        XCTAssertTrue(store === second.view.configuration.websiteDataStore)
        XCTAssertFalse(store === other.view.configuration.websiteDataStore)
        XCTAssertFalse(first.load(try XCTUnwrap(URL(string: "file:///private/test.html"))))
        XCTAssertNotNil(first.failure)
    }

    func testArchivedInteractionRequiresABodylessGETOutsideFormSubmission() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/fixture"))
        let get = URLRequest(url: url)
        XCTAssertTrue(WebKitPage.isEligibleForArchivedInteraction(get, type: .linkActivated))
        XCTAssertTrue(WebKitPage.isEligibleForArchivedInteraction(get, type: .backForward))
        XCTAssertFalse(WebKitPage.isEligibleForArchivedInteraction(get, type: .formSubmitted))
        XCTAssertFalse(WebKitPage.isEligibleForArchivedInteraction(get, type: .formResubmitted))

        var post = get
        post.httpMethod = "POST"
        XCTAssertFalse(WebKitPage.isEligibleForArchivedInteraction(post, type: .other))
        var body = get
        body.httpBody = Data("fixture".utf8)
        XCTAssertFalse(WebKitPage.isEligibleForArchivedInteraction(body, type: .other))
        var stream = get
        stream.httpBodyStream = InputStream(data: Data("fixture".utf8))
        XCTAssertFalse(WebKitPage.isEligibleForArchivedInteraction(stream, type: .other))

        XCTAssertEqual(WebKitPage.routedNavigation(get, type: .linkActivated), .ordinaryGET)
        XCTAssertEqual(WebKitPage.routedNavigation(get, type: .formSubmitted), .formGET)
        XCTAssertEqual(WebKitPage.routedNavigation(get, type: .formResubmitted), .formGET)
        XCTAssertEqual(WebKitPage.routedNavigation(post, type: .formSubmitted), .unsupported)
        XCTAssertEqual(WebKitPage.routedNavigation(body, type: .other), .unsupported)
        XCTAssertEqual(WebKitPage.routedNavigation(stream, type: .other), .unsupported)
    }

    func testMainFrameNavigationAndTerminationChangeDocumentRevision() throws {
        let page = try makePage(WebKitDriver(isPrivate: true), profile: UUID())
        let document = page.documentRevision
        let action = page.pageActionRevision
        XCTAssertFalse(page.hasCommittedDocument)
        page.webView(page.view, didStartProvisionalNavigation: nil)
        XCTAssertNotEqual(page.documentRevision, document)
        XCTAssertNotEqual(page.pageActionRevision, action)
        XCTAssertFalse(page.hasCommittedDocument)
        let inFlightDocument = page.documentRevision
        page.webView(page.view, didCommit: nil)
        XCTAssertEqual(page.documentRevision, inFlightDocument)
        XCTAssertTrue(page.hasCommittedDocument)
        page.webView(page.view, didStartProvisionalNavigation: nil)
        XCTAssertFalse(page.hasCommittedDocument)
        page.webView(page.view, didCommit: nil)
        XCTAssertTrue(page.hasCommittedDocument)
        let replacement = page.documentRevision
        page.webViewWebContentProcessDidTerminate(page.view)
        XCTAssertNotEqual(page.documentRevision, replacement)
        XCTAssertFalse(page.hasCommittedDocument)
    }

    func testWebInspectionDefaultsOffAndNativeViewRevokesItAcrossLifetimeChanges() throws {
        let driver = WebKitDriver()
        let profile = UUID()
        let selected = try makePage(driver, profile: profile)
        let other = try makePage(driver, profile: profile)
        let privatePage = try makePage(WebKitDriver(isPrivate: true), profile: profile)
        XCTAssertFalse(selected.view.isInspectable)
        XCTAssertFalse(other.view.isInspectable)
        XCTAssertFalse(privatePage.view.isInspectable)

        selected.view.isInspectable = true
        XCTAssertTrue(selected.load(try XCTUnwrap(URL(string: "about:blank"))))
        XCTAssertFalse(selected.view.isInspectable)

        selected.view.isInspectable = true
        selected.webView(selected.view, didStartProvisionalNavigation: nil)
        XCTAssertFalse(selected.view.isInspectable)

        selected.view.isInspectable = true
        selected.webViewWebContentProcessDidTerminate(selected.view)
        XCTAssertFalse(selected.view.isInspectable)

        selected.view.isInspectable = true
        selected.close()
        XCTAssertFalse(selected.view.isInspectable)
        XCTAssertFalse(other.view.isInspectable)
        XCTAssertFalse(privatePage.view.isInspectable)
    }

    func testRejectedInteractionRetriesInFreshViewAndDoesNotOverrideSameURLNavigation() async throws {
        let source = WKWebView()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let other = directory.appendingPathComponent("archive.html")
        try Data("<title>Archive fixture</title>".utf8).write(to: other)
        source.loadFileURL(other, allowingReadAccessTo: directory)
        let current = NSPredicate { _, _ in source.backForwardList.currentItem?.url == other && !source.isLoading }
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: current, object: nil)], timeout: 5)
        let state = try XCTUnwrap(source.interactionState)
        let expected = try XCTUnwrap(URL(string: "about:blank"))
        let id = UUID()
        let profile = UUID()
        let driver = WebKitDriver(isPrivate: true)
        let rejected = try makePage(driver, id: id, profile: profile)
        let retried = expectation(description: "Retry in a clean WebKit view")
        var clean: WebKitPage?
        rejected.restoreInteraction(state, at: expected) {
            driver.closePage(id)
            clean = try? self.makePage(driver, id: id, profile: profile)
            XCTAssertNil(clean?.view.backForwardList.currentItem)
            XCTAssertTrue(clean?.load(expected) == true)
            retried.fulfill()
        }
        XCTAssertTrue(rejected.isRestoringArchivedInteraction)
        XCTAssertEqual(rejected.view.backForwardList.currentItem?.url, other)
        await fulfillment(of: [retried], timeout: 5)
        let page = try XCTUnwrap(clean)
        XCTAssertFalse(page === rejected)
        XCTAssertNil(rejected.view.navigationDelegate)
        XCTAssertEqual(page.requestedURL, expected)
        XCTAssertFalse(page.view.canGoBack)
        XCTAssertFalse(page.view.canGoForward)

        let superseded = try makePage(driver, profile: profile)
        let staleRetry = expectation(description: "No retry after a new request to the same URL")
        staleRetry.isInverted = true
        superseded.restoreInteraction(state, at: expected) { staleRetry.fulfill() }
        XCTAssertTrue(superseded.isRestoringArchivedInteraction)
        XCTAssertTrue(superseded.load(expected))
        XCTAssertFalse(superseded.isRestoringArchivedInteraction)
        await fulfillment(of: [staleRetry], timeout: 0.25)
    }

    private func makePage(_ driver: WebKitDriver, id: UUID = UUID(), profile: UUID) throws -> WebKitPage {
        var created: WebKitPage?
        driver.createPage(id, profile: profile) { page, failure in
            XCTAssertNil(failure)
            created = page
        }
        return try XCTUnwrap(created)
    }
}
