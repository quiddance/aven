import Foundation
import XCTest

@testable import AvenCore

final class PublicFeedbackTests: XCTestCase {
    private var draft: PublicFeedback {
        var value = PublicFeedback(version: "1.2.3", platform: .macos)
        value.title = "  Example  "
        value.details = "One\nTwo"
        return value
    }

    func testUsesDirectHTTPSOrigin() {
        XCTAssertEqual(PublicFeedback.endpoint.absoluteString, "https://origin.aven.space/api/feedback/v1")
    }

    func testConsentIsSpecificAndSingleUse() throws {
        var report = draft
        XCTAssertNil(report.begin())
        report.consent = true
        report.kind = .suggestion
        XCTAssertNil(report.begin())
        report.consent = true
        report.title = "Changed"
        XCTAssertNil(report.begin())
        report.consent = true
        report.details += "!"
        XCTAssertNil(report.begin())
        report.consent = true
        let body = try XCTUnwrap(report.begin())
        XCTAssertEqual(
            try JSONSerialization.jsonObject(with: body) as? NSDictionary,
            [
                "kind": "suggestion", "publish": true, "version": "1.2.3", "platform": "macos",
                "title": "Changed", "details": "One\nTwo!",
            ] as NSDictionary)
        XCTAssertFalse(report.consent)
        XCTAssertNil(report.begin())
        report.finish(status: 201, body: Data(#"{"number":45,"url":"https://example.org"}"#.utf8))
        XCTAssertEqual(report.state, .published(URL(string: "https://github.com/quiddance/aven/issues/45")!))
        XCTAssertTrue(report.title.isEmpty && report.details.isEmpty)
        report.finish(status: 500, body: Data())
        XCTAssertFalse(report.canPublish)
    }

    func testPrivacyAndBounds() {
        XCTAssertTrue(PublicFeedback.available(privateWindow: false, protectedSpace: false))
        XCTAssertFalse(PublicFeedback.available(privateWindow: true, protectedSpace: false))
        XCTAssertFalse(PublicFeedback.available(privateWindow: false, protectedSpace: true))
        XCTAssertEqual(PublicFeedback(version: "local/path", platform: .linux).version, "Development")
        for title in ["", " \n ", "two\nlines", String(repeating: "📌", count: 61)] {
            var report = draft
            report.title = title
            report.consent = true
            XCTAssertNil(report.begin())
        }
        for details in ["\t", "a\u{7f}b", String(repeating: "a", count: 3001)] {
            var report = draft
            report.details = details
            XCTAssertFalse(report.valid)
        }
    }

    func testSidebarDismissalDoesNotDisableFeedbackElsewhere() {
        XCTAssertTrue(PublicFeedback.showsSidebarRow(dismissed: false, hasSpaceSidebar: true, protectedSpace: false))
        XCTAssertFalse(PublicFeedback.showsSidebarRow(dismissed: false, hasSpaceSidebar: true, protectedSpace: true))
        for hasSidebar in [false, true] {
            for protected in [false, true] {
                XCTAssertFalse(
                    PublicFeedback.showsSidebarRow(
                        dismissed: true, hasSpaceSidebar: hasSidebar, protectedSpace: protected))
            }
        }
        XCTAssertFalse(PublicFeedback.showsSidebarRow(dismissed: false, hasSpaceSidebar: false, protectedSpace: false))
        XCTAssertTrue(PublicFeedback.available(privateWindow: false, protectedSpace: false))
    }

    func testRecoveryRequiresUserAction() {
        let cases: [(Int?, PublicFeedback.State)] = [
            (400, .invalid), (413, .invalid), (429, .limited), (503, .unavailable),
            (201, .uncertain), (502, .uncertain), (nil, .uncertain),
        ]
        for (code, expected) in cases {
            var report = draft
            report.consent = true
            XCTAssertNotNil(report.begin())
            report.finish(status: code, body: Data(#"{"number":-1}"#.utf8))
            XCTAssertEqual(report.state, expected)
            XCTAssertEqual(report.details, draft.details)
            XCTAssertNil(report.begin())
            report.consent = true
            XCTAssertEqual(report.canPublish, expected == .limited || expected == .unavailable)
        }
    }
}
