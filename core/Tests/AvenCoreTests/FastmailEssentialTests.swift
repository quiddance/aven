import Foundation
import XCTest
@testable import AvenCore

final class FastmailEssentialTests: XCTestCase {
    func testOnlyFastmailWebmailIsDetectedAndPreviewLoadsInboxWithoutOpeningAMessage() throws {
        for host in ["app.fastmail.com", "app.beta.fastmail.com"] {
            let source = try source("https://\(host)/mail/Inbox/M0123456789?u=accountA&other=discard#message")
            XCTAssertEqual(source.service, .fastmail)
            XCTAssertEqual(source.requestURL.absoluteString, "https://\(host)/mail/Inbox/?u=accountA")
            XCTAssertEqual(source.service.filters, [.automatic, .all])
            XCTAssertTrue(source.acceptsPage(source.requestURL))
            XCTAssertFalse(source.acceptsPage(source.url), "A returned message is not a safe preview list")
        }
        for address in [
            "https://www.fastmail.com/", "https://app.fastmail.com.evil.test/mail/Inbox/", "http://app.fastmail.com/",
            "https://app.fastmail.com:444/",
        ] {
            XCTAssertNil(EssentialService.detect(try XCTUnwrap(URL(string: address))))
        }
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://example.test/")), pinned: true)
        tab.essential = true
        var settings = EssentialPreviewSettings(); settings.service = .fastmail
        tab.essentialPreview = settings
        XCTAssertNil(EssentialSource(tab: tab))
    }

    func testAccountRoutesRejectAmbiguityAndKeepNavigationOnTheSelectedAccount() throws {
        let source = try source("https://app.fastmail.com/mail/Inbox/?u=accountA")
        let item = try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/T0123456789.M0123456789"))
        XCTAssertTrue(source.acceptsItem(item))
        XCTAssertEqual(source.navigationURL(for: item).query, "u=accountA")
        for address in [
            "https://app.fastmail.com/mail/Inbox/?u=accountB", "https://app.fastmail.com/mail/Inbox/",
            "https://app.fastmail.com/mail/Inbox/?u=accountA&u=accountB", "https://app.fastmail.com/login",
            "https://app.beta.fastmail.com/mail/Inbox/?u=accountA",
        ] { XCTAssertFalse(source.acceptsPage(try XCTUnwrap(URL(string: address))), address) }
        for address in [
            "https://app.fastmail.com/mail/Inbox/M0123456789?u=accountB",
            "https://app.fastmail.com/mail/Inbox/M0123456789?u=accountA&u=accountA",
            "https://app.fastmail.com/mail/Inbox/compose", "https://app.fastmail.com/mail/Inbox/",
            "https://app.fastmail.com/settings/security", "https://app.fastmail.com/logout",
            "https://app.fastmail.com/mail/Inbox/settings", "https://app.fastmail.com/mail/Drafts/M0123456789",
            "https://app.fastmail.com.evil.test/mail/Inbox/M0123456789",
            "https://user:password@app.fastmail.com/mail/Inbox/M0123456789",
        ] { XCTAssertFalse(source.acceptsItem(try XCTUnwrap(URL(string: address))), address) }
        for query in ["u=", "u=accountA&u=accountB", "u=bad%20account"] {
            var tab = AvenTab(
                url: try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/?\(query)")), pinned: true)
            tab.essential = true
            XCTAssertNil(EssentialSource(tab: tab))
        }
    }

    func testUnreadAndAllMailViewsNeverMixAccountsOrDisplaySignedOutContents() throws {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/")), pinned: true)
        tab.essential = true
        var unread = EssentialPreviewItem(
            url: try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/M0123456789?u=accountA")),
            title: "Unread")
        unread.unread = true
        var read = EssentialPreviewItem(
            url: try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/M9876543210?u=accountA")), title: "Read"
        )
        read.unread = false
        var foreign = EssentialPreviewItem(
            url: try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/M1111111111?u=accountB")),
            title: "Other account")
        foreign.unread = true
        let url = try XCTUnwrap(URL(string: "https://app.fastmail.com/mail/Inbox/?u=accountA"))
        let snapshot = EssentialPageSnapshot(
            url: url, title: "Inbox", signedOut: false, signedIn: true, items: [unread, read, foreign], mediaTitle: nil,
            mediaArtist: nil)
        XCTAssertEqual(snapshot.preview(for: try XCTUnwrap(EssentialSource(tab: tab))).map(\.title), ["Unread"])
        var settings = EssentialPreviewSettings(); settings.filter = .all; tab.essentialPreview = settings
        let source = try XCTUnwrap(EssentialSource(tab: tab))
        XCTAssertEqual(snapshot.preview(for: source).map(\.title), ["Unread", "Read"])
        let signedOut = EssentialPageSnapshot(
            url: url, title: "Sign in", signedOut: true, signedIn: false, items: [unread], mediaTitle: nil,
            mediaArtist: nil)
        XCTAssertTrue(signedOut.preview(for: source).isEmpty)
        XCTAssertEqual(
            try JSONDecoder().decode(EssentialPreviewSettings.self, from: JSONEncoder().encode(settings)), settings)
    }

    private func source(_ address: String) throws -> EssentialSource {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true)
        tab.essential = true
        return try XCTUnwrap(EssentialSource(tab: tab))
    }
}
