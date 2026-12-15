import Foundation
import XCTest
@testable import AvenCore

final class DynamicEssentialTests: XCTestCase {
    func testGitHubEssentialUsesTheSamePersonalFeedsAndHonorsItsSelectedView() throws {
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        for (filter, count, reason) in [
            (EssentialFilter.automatic, 7, nil), (.reviews, 1, "Review requested"),
            (.assigned, 2, "Assigned"), (.mentions, 2, "Mentioned"),
        ] {
            var settings = EssentialPreviewSettings(); settings.filter = filter
            tab.essentialPreview = settings
            let source = try XCTUnwrap(EssentialSource(tab: tab)?.githubWorkSource)
            let queries = LiveFolderWebsiteQuery.queries(for: source)
            XCTAssertEqual(queries.count, count)
            if let reason { XCTAssertTrue(queries.allSatisfy { $0.reason == reason }) }
        }
    }

    let examples: [(EssentialService, String, String)] = [
        (.meet, "https://meet.google.com/", "https://meet.google.com/abc-defg-hij"),
        (
            .calendar, "https://calendar.google.com/calendar/u/1/r",
            "https://calendar.google.com/calendar/u/1/r/eventedit/abc"
        ),
        (.gmail, "https://mail.google.com/mail/u/1/", "https://mail.google.com/mail/u/1/#inbox/abc"),
        (
            .fastmail, "https://app.fastmail.com/mail/Inbox/?u=accountA",
            "https://app.fastmail.com/mail/Inbox/M0123456789?u=accountA"
        ),
        (.docs, "https://docs.google.com/document/u/1/", "https://docs.google.com/document/d/abc/edit"),
        (.sheets, "https://docs.google.com/spreadsheets/u/1/", "https://docs.google.com/spreadsheets/d/abc/edit"),
        (.slides, "https://docs.google.com/presentation/u/1/", "https://docs.google.com/presentation/d/abc/edit"),
        (.drive, "https://drive.google.com/drive/u/1/", "https://drive.google.com/file/d/abc/view"),
        (.outlook, "https://outlook.office.com/mail/", "https://outlook.office.com/mail/inbox/id/abc"),
        (.outlookCalendar, "https://outlook.office.com/calendar/", "https://outlook.office.com/calendar/item/abc"),
        (.konturTalk, "https://acme.ktalk.ru/", "https://acme.ktalk.ru/planning-room"),
        (.teams, "https://teams.microsoft.com/", "https://teams.microsoft.com/l/meetup-join/abc"),
        (.office, "https://www.microsoft365.com/", "https://example.sharepoint.com/Documents/report.docx"),
        (.github, "https://github.com/", "https://github.com/example/project/pull/123"),
        (.gitlab, "https://gitlab.com/", "https://gitlab.com/example/project/-/merge_requests/123"),
        (.linear, "https://linear.app/example/my-issues", "https://linear.app/example/issue/EX-1/title"),
        (.jira, "https://example.atlassian.net/", "https://example.atlassian.net/browse/EX-1"),
        (.notion, "https://www.notion.so/", "https://www.notion.so/Example-1234567890abcdef1234567890abcdef"),
        (.figma, "https://www.figma.com/", "https://www.figma.com/design/abc/Example"),
        (.spotify, "https://open.spotify.com/", "https://open.spotify.com/track/abc"),
        (.youtubeMusic, "https://music.youtube.com/", "https://music.youtube.com/watch?v=abc"),
    ]

    func testEveryServiceHasDetectionAndOnlyAcceptsRelevantHTTPSItems() throws {
        XCTAssertEqual(Set(examples.map(\.0)), Set(EssentialService.allCases))
        for (service, address, item) in examples {
            let source = try source(address)
            XCTAssertEqual(source.service, service)
            XCTAssertTrue(source.acceptsItem(try XCTUnwrap(URL(string: item))), service.name)
            for unsafe in [
                "http://example.test/", "https://github.com.evil.test/a/pull/1", "javascript:alert(1)",
                "file:///etc/passwd", "https://user:secret@github.com/a/b/pull/1",
            ] {
                XCTAssertFalse(source.acceptsItem(try XCTUnwrap(URL(string: unsafe))), service.name)
            }
        }
    }

    func testReadingMailAndMeetingsNeverLoadsTheMessageOrJoinsTheMeeting() throws {
        let gmail = try source("https://mail.google.com/mail/u/2/#inbox/abc")
        XCTAssertEqual(gmail.requestURL.path, "/mail/u/2")
        XCTAssertTrue(gmail.requestURL.fragment?.hasPrefix("search/") == true)
        XCTAssertFalse(gmail.requestURL.absoluteString.contains("%253A"), "Search operators must not be double encoded")
        XCTAssertTrue(gmail.requestURL.fragment?.removingPercentEncoding?.contains("is:unread in:inbox") == true)
        let outlook = try source("https://outlook.office.com/mail/me@example.test/inbox/id/abc")
        XCTAssertEqual(outlook.requestURL.path, "/mail/me@example.test/inbox")
        let meet = try source("https://meet.google.com/abc-defg-hij?authuser=2")
        XCTAssertEqual(meet.requestURL.path, "/")
        XCTAssertEqual(
            URLComponents(url: meet.requestURL, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "2")
    }

    func testSelfHostedOutlookAndTalkKeepTheirOwnOriginAndLoadOnlyLists() throws {
        let mail = try source("https://mail.example.test/owa/#path=/mail/inbox")
        let calendar = try source("https://mail.example.test/owa/#path=/calendar/view/Month")
        XCTAssertEqual(mail.service, .outlook)
        XCTAssertEqual(calendar.service, .outlookCalendar)
        XCTAssertEqual(mail.requestURL.host, "mail.example.test")
        XCTAssertEqual(mail.requestURL.fragment, "path=/mail/inbox")
        XCTAssertEqual(calendar.requestURL.fragment, "path=/calendar/view/WorkWeek")
        let event = URL(string: "https://mail.example.test/owa/?itemid=event&exvsurl=1&path=/calendar/item")!
        let message = URL(string: "https://mail.example.test/owa/?itemid=mail&exvsurl=1&path=/mail/deeplink/read")!
        XCTAssertTrue(calendar.acceptsItem(event)); XCTAssertFalse(mail.acceptsItem(event))
        XCTAssertTrue(mail.acceptsItem(message)); XCTAssertFalse(calendar.acceptsItem(message))
        let talk = try source("https://acme.ktalk.ru/meeting-room")
        XCTAssertEqual(talk.requestURL.absoluteString, "https://acme.ktalk.ru/")
        XCTAssertFalse(talk.acceptsItem(URL(string: "https://other.ktalk.ru/meeting-room")!))
        for path in ["calendar", "contacts", "logout", "settings", "api"] {
            XCTAssertFalse(talk.acceptsItem(URL(string: "https://acme.ktalk.ru/" + path)!))
        }
        XCTAssertNil(EssentialService.detect(URL(string: "https://acme.ktalk.ru.evil.test/")!))
        var first = AvenTab(url: mail.url, pinned: true); first.essential = true
        var second = AvenTab(url: calendar.url, pinned: true); second.essential = true
        XCTAssertNotEqual(EssentialSource.preferenceKey(for: first), EssentialSource.preferenceKey(for: second))
    }

    func testGoogleAccountScopeSurvivesRefreshAndItemNavigation() throws {
        let source = try source("https://docs.google.com/document/u/2/")
        XCTAssertTrue(
            source.acceptsPage(try XCTUnwrap(URL(string: "https://docs.google.com/document/u/2/?authuser=2"))))
        XCTAssertFalse(source.acceptsPage(try XCTUnwrap(URL(string: "https://docs.google.com/document/u/0/"))))
        XCTAssertFalse(source.acceptsPage(try XCTUnwrap(URL(string: "https://accounts.google.com/ServiceLogin"))))
        let item = try XCTUnwrap(URL(string: "https://docs.google.com/document/d/abc/edit?authuser=0"))
        let query = URLComponents(url: source.navigationURL(for: item), resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.filter { $0.name == "authuser" }.map(\.value), ["2"])
    }

    func testKnownCanonicalRedirectsAreAcceptedWithoutBroadeningEnterpriseOrigins() throws {
        for (origin, redirected) in [
            ("https://www.github.com/", "https://github.com/"),
            ("https://office.com/", "https://m365.cloud.microsoft/"), ("https://notion.com/", "https://www.notion.so/"),
        ] {
            XCTAssertTrue(try source(origin).acceptsPage(XCTUnwrap(URL(string: redirected))))
        }
        var tab = AvenTab(url: URL(string: "https://code.example.test/")!, pinned: true)
        tab.essential = true
        var settings = EssentialPreviewSettings()
        settings.service = .gitlab
        tab.essentialPreview = settings
        let source = try XCTUnwrap(EssentialSource(tab: tab))
        XCTAssertFalse(source.acceptsPage(URL(string: "https://gitlab.com/")!))
    }

    func testSnapshotRejectsWrongAccountsAndLimitsDeduplicatesAndBoundsText() throws {
        let source = try source("https://github.com/")
        let items = (0..<20).map {
            EssentialPreviewItem(
                url: URL(string: "https://github.com/a/b/pull/\($0)")!, title: String(repeating: "a", count: 400),
                detail: String(repeating: "b", count: 600))
        }
        let snapshot = EssentialPageSnapshot(
            url: source.url, title: "", signedOut: false, signedIn: nil, items: items + items, mediaTitle: nil,
            mediaArtist: nil)
        let preview = snapshot.preview(for: source)
        XCTAssertEqual(preview.count, 5)
        XCTAssertEqual(Set(preview.map(\.id)).count, 5)
        XCTAssertTrue(preview.allSatisfy { $0.title.count == 180 && $0.detail.count == 280 })
        let wrong = EssentialPageSnapshot(
            url: URL(string: "https://github.com.evil.test/")!, title: "", signedOut: false, signedIn: nil,
            items: items,
            mediaTitle: nil, mediaArtist: nil)
        XCTAssertTrue(wrong.preview(for: source).isEmpty)
    }

    func testOutlookUnreadAndFlaggedFiltersAndExpiredEvents() throws {
        let source = try source("https://outlook.office.com/mail/")
        var unread = EssentialPreviewItem(
            url: URL(string: "https://outlook.office.com/mail/inbox/id/1")!, title: "Unread")
        unread.unread = true
        let read = EssentialPreviewItem(url: URL(string: "https://outlook.office.com/mail/inbox/id/2")!, title: "Read")
        let snapshot = EssentialPageSnapshot(
            url: source.url, title: "", signedOut: false, signedIn: nil, items: [unread, read], mediaTitle: nil,
            mediaArtist: nil)
        XCTAssertEqual(snapshot.preview(for: source).map(\.title), ["Unread"])
        let calendar = try self.source("https://calendar.google.com/calendar/u/0/r/agenda")
        var ended = EssentialPreviewItem(
            url: URL(string: "https://calendar.google.com/calendar/u/0/r/eventedit/abc")!, title: "Ended")
        ended.endsAt = 1000
        let events = EssentialPageSnapshot(
            url: calendar.url, title: "", signedOut: false, signedIn: nil, items: [ended], mediaTitle: nil,
            mediaArtist: nil)
        XCTAssertTrue(events.preview(for: calendar, now: Date(timeIntervalSince1970: 2)).isEmpty)
    }

    func testSettingsMigrateWithoutChangingOldWorkspaceBehaviorAndRoundTrip() throws {
        let preferences = try JSONDecoder().decode(ProfilePreferences.self, from: Data("{}".utf8))
        XCTAssertTrue(preferences.dynamicEssentials.enabled)
        XCTAssertFalse(preferences.dynamicEssentials.badges)
        var tab = AvenTab(url: URL(string: "https://github.com/")!, pinned: true)
        tab.essential = true
        var settings = EssentialPreviewSettings()
        settings.limit = 7
        settings.filter = .reviews
        tab.essentialPreview = settings
        XCTAssertEqual(try JSONDecoder().decode(AvenTab.self, from: JSONEncoder().encode(tab)), tab)
        var invalid = preferences
        invalid.dynamicEssentials.refreshMinutes = -1
        let recovered = try JSONDecoder().decode(ProfilePreferences.self, from: JSONEncoder().encode(invalid))
        XCTAssertEqual(recovered.dynamicEssentials.refreshMinutes, 5)
        let future = Data(#"{"dynamicEssentials":{"enabled":false,"disabledServices":["gmail","futureService"]}}"#.utf8)
        let migrated = try JSONDecoder().decode(ProfilePreferences.self, from: future)
        XCTAssertFalse(migrated.dynamicEssentials.enabled)
        XCTAssertEqual(migrated.dynamicEssentials.disabledServices, [.gmail])
        let futureSettings = try JSONDecoder().decode(
            EssentialPreviewSettings.self,
            from: Data(#"{"service":"futureService","filter":"futureFilter","limit":900}"#.utf8))
        XCTAssertNil(futureSettings.service)
        XCTAssertEqual(futureSettings.limit, 5)
    }

    func testGmailRejectsLabelsAndPreservesTheActiveMailboxDocument() throws {
        let gmail = try source("https://mail.google.com/mail/u/1/#inbox")
        let thread = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/1/?authuser=1#inbox/abc123"))
        let page = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/1/?theme=dark#label/Notes"))
        for fragment in ["label/Notes", "category/purchases", "settings/general", "search/unread", "inbox/a/b"] {
            XCTAssertFalse(gmail.acceptsItem(URL(string: "https://mail.google.com/mail/u/1/#" + fragment)!))
        }
        XCTAssertEqual(
            gmail.inPageURL(for: thread, on: page)?.absoluteString,
            "https://mail.google.com/mail/u/1/?theme=dark#inbox/abc123")
        for address in [
            "https://mail.google.com/mail/u/0/", "https://mail.google.com/mail/u/0/?authuser=1",
            "https://mail.google.com/mail/u/1/?authuser=1&authuser=2",
            "https://accounts.google.com/mail/u/1/", "https://mail.google.com/other/u/1/",
        ] {
            XCTAssertNil(gmail.inPageURL(for: thread, on: URL(string: address)!))
        }
    }

    func testInPageTargetsRequireTheMatchingServiceAndAccount() throws {
        let fastmail = try source("https://app.fastmail.com/mail/Inbox/?u=work")
        let item = URL(string: "https://app.fastmail.com/mail/Inbox/M123456789?u=work")!
        XCTAssertEqual(fastmail.inPageURL(for: item, on: fastmail.url), item)
        XCTAssertNil(fastmail.inPageURL(for: item, on: URL(string: "https://app.fastmail.com/mail/Inbox/?u=home")!))
        let github = try source("https://github.com/")
        let pull = URL(string: "https://github.com/example/project/pull/42")!
        XCTAssertEqual(github.inPageURL(for: pull, on: github.url), pull)
        XCTAssertNil(github.inPageURL(for: pull, on: URL(string: "https://elsewhere.example/")!))
        let drive = try source("https://drive.google.com/drive/u/0/")
        XCTAssertNil(drive.inPageURL(for: URL(string: "https://docs.google.com/document/d/abc/edit")!, on: drive.url))
    }

    private func source(_ address: String) throws -> EssentialSource {
        var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true)
        tab.essential = true
        return try XCTUnwrap(EssentialSource(tab: tab))
    }
}
