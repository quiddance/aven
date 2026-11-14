import AvenCore
import AvenWebKit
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

    func testMainFrameNavigationAndTerminationChangeDocumentRevision() throws {
        let page = try makePage(WebKitDriver(isPrivate: true), profile: UUID())
        let document = page.documentRevision
        let action = page.pageActionRevision
        page.webView(page.view, didStartProvisionalNavigation: nil)
        XCTAssertNotEqual(page.documentRevision, document)
        XCTAssertNotEqual(page.pageActionRevision, action)
        let inFlightDocument = page.documentRevision
        page.webView(page.view, didCommit: nil)
        XCTAssertEqual(page.documentRevision, inFlightDocument)
        page.webViewWebContentProcessDidTerminate(page.view)
        XCTAssertNotEqual(page.documentRevision, inFlightDocument)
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
