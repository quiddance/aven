import XCTest

@testable import AvenUI

final class FeedbackTransportTests: XCTestCase {
    func testDoesNotUseBrowserOrSystemStorage() {
        let config = FeedbackTransport.configuration()
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNil(config.urlCache)
        XCTAssertEqual(config.timeoutIntervalForResource, 25)
    }
}
