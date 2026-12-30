import Foundation
import XCTest
@testable import AvenCore

final class PageLinkTests: XCTestCase {
    func testCopyAvailabilityAndPerPlatformNames() throws {
        var state = BrowserMenuState()
        state.browserIsKey = true
        var page = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")))
        for command in [BrowserCommand.copyURL, .copyExactURL] {
            state.selectedTab = nil
            XCTAssertFalse(state.status(for: command).enabled)
            page.pendingWebNavigation = true
            state.selectedTab = page
            XCTAssertFalse(state.status(for: command).enabled)
            page.pendingWebNavigation = nil
            state.selectedTab = page
            XCTAssertTrue(state.status(for: command).enabled)
            state.selectedTab?.folioID = UUID()
            XCTAssertFalse(state.status(for: command).enabled)
        }
        XCTAssertEqual(BrowserCommand.copyURL.title(on: .macOS), "Copy Clean Link")
        XCTAssertEqual(BrowserCommand.copyURL.title(on: .windows), "Copy Current URL")
        XCTAssertEqual(BrowserCommand.copyURL.title(on: .linux), "Copy Current URL")
    }

    func testOnlyTrackingFieldsChange() throws {
        let prefix = "https://EXAMPLE.test:443/a%2fb?"
        let original = prefix + "UtM_Source=x&q=a+b&fbclid=y&q=%2f%26&empty=&GCLID=3&flag#part?utm_medium=keep"
        let address = try XCTUnwrap(URL(string: original))
        let result = try XCTUnwrap(BrowserCommand.copyURL.pageLink(address, title: "Test"))
        XCTAssertEqual(result.text, prefix + "q=a+b&q=%2f%26&empty=&flag#part?utm_medium=keep")
        XCTAssertEqual(result.confirmation, "Clean link copied")
        XCTAssertEqual(address.absoluteString, original)
        XCTAssertEqual(BrowserCommand.copyExactURL.pageLink(address, title: "Test")?.text, original)
        XCTAssertEqual(BrowserCommand.copyMarkdown.pageLink(address, title: "Test")?.text, "[Test](\(original))")
        XCTAssertEqual(BrowserCommand.copyQuote.pageLink(address, title: "Test")?.text, "> Test\n\(original)")
        XCTAssertNil(BrowserCommand.reload.pageLink(address, title: "Test"))
    }

    func testProtectedNavigationParametersAlsoPreserveManualCopies() throws {
        for key in ["RelayState", "checkout", "client_id", "id_token", "session-token", "download"] {
            let url = try XCTUnwrap(URL(string: "https://example.org/?fbclid=1&\(key)=opaque"))
            XCTAssertEqual(PageLink.clean(url), url.absoluteString)
        }
    }

    func testTrackingOnlyLeavesNoQueryDelimiter() throws {
        for suffix in ["", "#", "#here"] {
            let address = try XCTUnwrap(URL(string: "http://a.test/?utm_medium=email&gclid=abc&gclid=xyz" + suffix))
            XCTAssertEqual(PageLink.clean(address), "http://a.test/" + suffix)
        }
    }

    func testPreserveSignedAmbiguousAndNonWebLinks() throws {
        for address in [
            "https://a.test/?q=utm_source&ref=123#?fbclid=z",
            "https://a.test/?utm_campaign=x&X-Amz-Signature=s",
            "https://a.test/?utm_campaign=x&X-Goog-Credential=c",
            "https://a.test/?fbclid=x&sig=s",
            "https://a.test/?Signature=s&utm_source=z",
            "https://a.test/?utm_medium=1&%73ig=s",
            "https://a.test/?utm_medium=1&&a=2",
            "https://a.test/?utm_medium=1;id=1",
            "https://a.test/?next=https://b.test/?id=a&utm_source=b",
            "https://a.test/?code=1&state=2&gclid=3",
            "https://user@a.test/?gclid=1",
            "https://a.test/#?utm_source=1",
            "file:///tmp/test?utm_source=x", "app://test/?gclid=x", "about:blank",
        ] {
            let url = try XCTUnwrap(URL(string: address))
            let result = try XCTUnwrap(BrowserCommand.copyURL.pageLink(url, title: "Test"))
            XCTAssertEqual(result.text, address)
            XCTAssertEqual(result.confirmation, "Link copied")
        }
    }
}
