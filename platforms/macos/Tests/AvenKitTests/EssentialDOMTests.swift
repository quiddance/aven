import AvenCore
import WebKit
import XCTest

final class EssentialDOMTests: XCTestCase {
    @MainActor
    func testFastmailReadsOnlyVisibleMailRowsAndRetainsTheCurrentAccount() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: config)
        web.loadHTMLString(
            """
            <body><nav><a href="https://app.fastmail.com/mail/Inbox/">Inbox</a></nav>
            <main><div role="list">
              <a class="u-list-link is-unread" href="https://app.fastmail.com/mail/Inbox/M0123456789">Unread subject</a>
              <div class="v-MailboxItem v-MailboxItem-unread"><a href="https://app.fastmail.com/mail/Inbox/T0123456789.M0123456789">Legacy unread</a></div>
              <div role="listitem" data-is-unread="false"><a href="https://app.fastmail.com/mail/Inbox/M9876543210?u=accountA">Read subject</a></div>
              <a class="u-list-link is-unread" hidden href="https://app.fastmail.com/mail/Inbox/M1111111111">Hidden secret</a>
              <a class="u-list-link is-unread" href="https://app.fastmail.com/mail/Inbox/M2222222222?u=accountB">Wrong account</a>
              <a class="u-list-link is-unread" href="https://app.fastmail.com/mail/Inbox/M3333333333?u=accountA&amp;u=accountB">Ambiguous account</a>
              <a class="u-list-link is-unread" href="https://app.fastmail.com/mail/Inbox/compose">Compose</a>
              <a class="u-list-link is-unread" href="https://other.example.test/mail/Inbox/M4444444444">External</a>
            </div><article><a href="https://app.fastmail.com/mail/Inbox/M5555555555">Message body link</a></article>
            <input value="Never read this input"><input type="password" hidden value="Never read this password"></main></body>
            """, baseURL: nil)
        try await ready(web)
        let address = "https://app.fastmail.com/mail/Inbox/?u=accountA"
        let snapshot = try await read(web, script: adapterScript(), address: address)
        XCTAssertEqual(snapshot.items.map(\.title), ["Unread subject", "Legacy unread", "Read subject"])
        XCTAssertTrue(snapshot.items.allSatisfy { $0.url.query == "u=accountA" })
        var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true); tab.essential = true
        XCTAssertEqual(
            snapshot.preview(for: try XCTUnwrap(EssentialSource(tab: tab))).map(\.title),
            ["Unread subject", "Legacy unread"])
        var settings = EssentialPreviewSettings(); settings.filter = .all; tab.essentialPreview = settings
        XCTAssertEqual(snapshot.preview(for: try XCTUnwrap(EssentialSource(tab: tab))).count, 3)
        XCTAssertFalse(snapshot.signedOut)
        XCTAssertNil(web.window)
    }

    @MainActor
    func testOutlookCalendarAndSelfHostedMailRowsAndTalkScheduleExcludePastCalls() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: config)
        let fixtures: [(String, String, String)] = [
            (
                "https://email.example.test/owa/#path=/mail/inbox",
                "<div role='option' data-itemid='message/id' data-is-unread='true'>Unread subject</div><div role='option' data-itemid='read-id' data-is-unread='false'>Read subject</div>",
                "Unread subject"
            ),
            (
                "https://email.example.test/owa/#path=/calendar/view/WorkWeek",
                "<button data-itemid='event/id'>Future meeting<time datetime='2099-01-01T10:00:00Z'></time><time datetime='2099-01-01T11:00:00Z'></time></button><button data-itemid='past-id'>Past meeting<time datetime='2000-01-01T10:00:00Z'></time><time datetime='2000-01-01T11:00:00Z'></time></button>",
                "Future meeting"
            ),
            (
                "https://outlook.office.com/calendar/view/agenda",
                "<button data-eventid='future-id'>Future meeting<time datetime='2099-01-01T10:00:00Z'></time><time datetime='2099-01-01T11:00:00Z'></time></button>",
                "Future meeting"
            ),
            (
                "https://acme.ktalk.ru/",
                "<section aria-label='Meetings (today)'><ul><li><a href='https://acme.ktalk.ru/future-room'>Future meeting</a><time datetime='2099-01-01T10:00:00Z'></time><time datetime='2099-01-01T11:00:00Z'></time></li><li><a href='https://acme.ktalk.ru/past-room'>Past meeting</a><time datetime='2000-01-01T10:00:00Z'></time><time datetime='2000-01-01T11:00:00Z'></time></li><li><a href='https://other.ktalk.ru/foreign-room'>Wrong workspace</a></li></ul></section><section aria-label='Meetings (recent / favorites)'><a href='https://acme.ktalk.ru/recent-room'>Recent call</a></section>",
                "Future meeting"
            ),
        ]
        for (address, html, title) in fixtures {
            web.loadHTMLString("<body>\(html)</body>", baseURL: nil)
            try await ready(web)
            let snapshot = try await read(web, script: adapterScript(), address: address)
            var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true); tab.essential = true
            let source = try XCTUnwrap(EssentialSource(tab: tab))
            XCTAssertEqual(snapshot.preview(for: source).map(\.title), [title], address)
            if source.service == .konturTalk {
                XCTAssertFalse(snapshot.items.contains { $0.title == "Recent call" })
            }
        }
        web.loadHTMLString(
            "<body><section aria-label='Meetings (today)'>No calendar events</section><section aria-label='Meetings (recent / favorites)'><a href='https://acme.ktalk.ru/recent-room'>Recent call</a></section></body>",
            baseURL: nil)
        try await ready(web)
        let empty = try await read(web, script: adapterScript(), address: "https://acme.ktalk.ru/")
        XCTAssertTrue(empty.items.isEmpty, "An empty connected schedule must not fall back to recent call history")
    }

    @MainActor
    func testServiceRowsAndGitHubPaginationPrecedeTheBoundedGenericLinkFallback() async throws {
        let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: configuration)
        let navigation = (0..<250).map { "<a href='https://example.test/nav/\($0)'>Navigation \($0)</a>" }.joined()
        let address = "https://github.com/search?type=pullrequests&q=is%3Aopen%20review-requested%3A%40me"
        let next = address + "&amp;p=2"
        web.loadHTMLString(
            """
            <head><meta name='user-login' content='fixture'></head><body><nav>\(navigation)</nav><main>
              <h3><a href='https://github.com/a/b/pull/1'>First review</a></h3>
              <h3><a href='https://github.com/a/b/pull/2'>Second review</a></h3>
              <a href='\(next)'>Next</a>
            </main></body>
            """, baseURL: nil)
        try await ready(web)
        let snapshot = try await read(web, script: adapterScript(), address: address)
        XCTAssertEqual(snapshot.items.count, 200)
        XCTAssertEqual(Array(snapshot.items.prefix(3).map(\.title)), ["First review", "Second review", "Next"])
        var source = try XCTUnwrap(LiveFolderWebsiteQuery.source(for: URL(string: address)!))
        source.activityPeriod = .allTime
        let query = try XCTUnwrap(LiveFolderWebsiteQuery.queries(for: source).first)
        XCTAssertEqual(query.items(in: snapshot).count, 2)
        XCTAssertNotNil(query.nextPage(in: snapshot))

        web.loadHTMLString(
            """
            <body><nav>\(navigation)</nav><table><tr data-legacy-thread-id='abcdef123'>
              <td role='link'>Unread subject</td></tr></table></body>
            """, baseURL: nil)
        try await ready(web)
        let mail = try await read(
            web, script: adapterScript(), address: "https://mail.google.com/mail/u/0/#search/is:unread")
        XCTAssertEqual(mail.items.first?.title, "Unread subject")
        XCTAssertEqual(mail.items.count, 1)
    }

    @MainActor
    func testReadOnlyDOMAdapterFindsLinksRowsAndMediaWithoutReadingHiddenOrInputContents() async throws {
        let script = try adapterScript()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: configuration)
        web.loadHTMLString(
            """
            <html><body>
              <a href="https://github.com/example/project/pull/1">Review this change</a>
              <a hidden href="https://github.com/example/project/pull/2">Hidden secret</a>
              <a style="visibility:hidden" href="https://github.com/example/project/pull/3">Invisible secret</a>
              <a href="javascript:alert('unsafe')">Bad link</a>
              <input type="password" hidden value="never-capture-this-password">
              <input value="never-capture-this-input">
              <div role="row" data-is-unread="true"><a href="https://outlook.office.com/mail/inbox/id/1">Unread subject</a></div>
            </body></html>
            """, baseURL: nil)
        try await ready(web)
        let snapshot = try await read(web, script: script, address: "https://github.com/", music: true)
        XCTAssertEqual(snapshot.items.count, 2)
        XCTAssertEqual(snapshot.items.first?.title, "Review this change")
        XCTAssertTrue(snapshot.items.last?.unread == true)
        XCTAssertFalse(snapshot.signedOut)
        XCTAssertEqual(snapshot.mediaTitle, "Fixture track")
        XCTAssertEqual(snapshot.mediaArtist, "Fixture artist")
        XCTAssertFalse(snapshot.items.contains { $0.title.contains("secret") || $0.detail.contains("password") })
    }

    @MainActor
    func testGmailOnlyShowsVisibleThreadsAndNeverNavigationLabels() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        web.loadHTMLString(
            """
            <nav>
            <a href="#category/purchases" aria-label="Purchases 272 unread has menu">Purchases</a>
            <a href="#label/Notes" aria-label="Notes has menu">Notes</a>
            </nav>
            <table><tr class="zE"><td><span email="example">Sender</span></td>
            <td><span data-thread-id="thread" data-legacy-thread-id="abc123">Real subject</span></td></tr>
            <tr class="yO"><td><span data-legacy-thread-id="def456">Already read</span></td></tr>
            <tr hidden><td><span data-legacy-thread-id="bad">Hidden</span></td></tr>
            <tr><td><a href="#inbox/FMfcgzTest123">Another subject</a></td></tr></table>
            """, baseURL: nil)
        try await ready(web)
        let address = "https://mail.google.com/mail/u/1/#search/is:unread%20in:inbox"
        let snapshot = try await read(web, script: adapterScript(), address: address)
        var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true)
        tab.essential = true
        let items = snapshot.preview(for: try XCTUnwrap(EssentialSource(tab: tab)))
        XCTAssertEqual(items.map(\.title), ["Real subject", "Another subject"])
        XCTAssertEqual(items.first?.detail, "Sender")
        XCTAssertEqual(items.map(\.url.fragment), ["inbox/abc123", "inbox/FMfcgzTest123"])
        XCTAssertEqual(snapshot.items.count, 3)
        XCTAssertNil(web.window)
    }

    @MainActor
    func testGmailActivatesTheLiveConversationBeforeChangingTheFragment() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        let address = "https://mail.google.com/mail/u/1/?theme=dark#label/Work"
        web.loadHTMLString(
            """
            <input id="draft" value="unsent">
            <table onclick="window.wrong=true">
              <tr hidden><td data-legacy-thread-id="abc123">Hidden</td></tr>
              <tr><td data-legacy-thread-id="abc1234">Same subject</td></tr>
              <tr><td><button data-legacy-thread-id="abc123">Archive</button></td></tr>
            </table>
            <table><tr onclick="window.opened++;history.pushState(null,'','#label/Work/ThreadToken')">
              <td><input type="checkbox" onclick="window.wrong=true"></td>
              <td><span data-legacy-thread-id="abc123">Same subject</span></td>
            </tr></table>
            <script>
              window.opened = 0;
              window.wrong = false;
              window.addEventListener('hashchange', () => window.wrong = true);
            </script>
            """, baseURL: try XCTUnwrap(URL(string: address)))
        try await ready(web)
        let script = try adapterScript(name: "open")
        let handled: Bool = try await withCheckedThrowingContinuation { continuation in
            web.evaluateJavaScript(
                "(\(script))(location.href, new URL('#inbox/abc123', location.href).href)", in: nil,
                in: .defaultClient
            ) { result in
                continuation.resume(with: result.map { $0 as? Bool == true })
            }
        }
        XCTAssertTrue(handled)
        let result = try await web.evaluateJavaScript(
            """
            window.opened === 1 && !window.wrong && location.hash === '#label/Work/ThreadToken' &&
              document.querySelector('#draft').value === 'unsent'
            """)
        XCTAssertEqual(result as? Bool, true)
        XCTAssertNil(web.window)
    }

    @MainActor
    func testItemActivationUsesLiveHashOrExactServiceLink() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 700), configuration: configuration)
        web.loadHTMLString(
            """
            <div role="option" data-itemid="abc/123" onclick="window.mail=true">Message</div>
            <div role="row" data-id="abcdefghijklmnop" onclick="window.doc=true">Document</div>
            <div data-eventid="meeting" onclick="window.eventOpened=true">Event</div>
            <a href="https://github.com/o/p/pull/1" hidden onclick="window.wrong=true">Hidden</a>
            <a href="https://github.com/o/p/pull/1" target="_blank" onclick="window.wrong=true">New tab</a>
            <a href="https://github.com/o/p/pull/1" onclick="window.clicked=true;return false">Open</a>
            """, baseURL: nil)
        try await ready(web)
        let script = try adapterScript(name: "open")
        let result = try await web.evaluateJavaScript(
            """
            (() => {
              const location = new URL('https://mail.google.com/mail/u/1/?theme=dark#inbox');
              const open = \(script);
              const hash = open(location.href, location.href + '/abc123') && location.hash === '#inbox/abc123';
              location.href = 'https://outlook.office.com/mail/';
              const mail = open(location.href, location.href + 'inbox/id/abc%2F123') && window.mail;
              location.href = 'https://docs.google.com/';
              const doc = open(location.href, location.href + 'document/d/abcdefghijklmnop/edit') && window.doc;
              location.href = 'https://calendar.google.com/';
              const event = open(location.href, location.href + 'calendar/u/0/r/eventedit/meeting') && window.eventOpened;
              location.href = 'https://github.com/';
              const refused = !open(location.href, 'https://example.org/') &&
                !open('https://github.com/old', 'https://github.com/o/p/pull/1') &&
                !open(location.href, 'https://github.com/o/p/pull/2');
              return hash && mail && doc && event && refused && open(location.href, 'https://github.com/o/p/pull/1') &&
                window.clicked && !window.wrong;
            })()
            """)
        XCTAssertEqual(result as? Bool, true)
        XCTAssertNil(web.window)
    }

    @MainActor
    func testGmailCalendarDriveAndOutlookRowsProduceBoundedSafeNavigationTargets() async throws {
        let script = try adapterScript()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: configuration)
        let fixtures: [(String, String, String)] = [
            (
                "https://mail.google.com/mail/u/1/?authuser=1#search/is%3Aunread",
                "<table><tr data-legacy-thread-id='abcdef123'><td role='link'>Message subject</td></tr></table>",
                "#inbox/abcdef123"
            ),
            (
                "https://calendar.google.com/calendar/u/1/r/agenda?authuser=1",
                "<button data-eventid='fixture-event' aria-label='Planning meeting'>Planning meeting</button>",
                "/r/eventedit/fixture-event"
            ),
            (
                "https://docs.google.com/document/u/1/?authuser=1",
                "<div role='row' data-id='abcdefghijklmnopqrst'>Project document</div>",
                "/document/d/abcdefghijklmnopqrst/edit"
            ),
            (
                "https://outlook.office.com/mail/inbox",
                "<div role='option' data-convid='fixture-conversation' data-is-unread='true'>Unread message</div>",
                "/mail/inbox/id/fixture-conversation"
            ),
        ]
        for (address, html, target) in fixtures {
            web.loadHTMLString("<html><body>\(html)</body></html>", baseURL: nil)
            try await ready(web)
            let snapshot = try await read(web, script: script, address: address)
            XCTAssertEqual(snapshot.items.count, 1, address)
            XCTAssertTrue(snapshot.items[0].url.absoluteString.contains(target), address)
            XCTAssertTrue(EssentialService.safe(snapshot.items[0].url))
            var tab = AvenTab(url: try XCTUnwrap(URL(string: address)), pinned: true)
            tab.essential = true
            XCTAssertEqual(snapshot.preview(for: try XCTUnwrap(EssentialSource(tab: tab))).count, 1, address)
        }
    }

    @MainActor
    func testSignedOutAndLargePagesAreBounded() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: configuration)
        let links = (0..<400).map { "<a href='https://github.com/a/b/pull/\($0)'>Item \($0)</a>" }.joined()
        web.loadHTMLString("<body><input type='password'>\(links)</body>", baseURL: nil)
        try await ready(web)
        let snapshot = try await read(web, script: adapterScript(), address: "https://github.com/")
        XCTAssertTrue(snapshot.signedOut)
        XCTAssertEqual(snapshot.items.count, 200)
        XCTAssertFalse(snapshot.signedIn == true)
    }

    @MainActor
    func testWebsiteIdentityAndExplicitClosedStateComeFromPublicDOMWithoutExposingAccountMetadata() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: config)
        web.loadHTMLString(
            "<head><meta name='user-login' content='fixture-user'></head><body><li data-state='closed'><a href='https://github.com/a/b/pull/1'>Closed change</a></li></body>",
            baseURL: nil)
        try await ready(web)
        let snapshot = try await read(web, script: adapterScript(), address: "https://github.com/search")
        XCTAssertTrue(snapshot.signedIn == true)
        XCTAssertEqual(snapshot.account, "github.com:fixture-user")
        XCTAssertTrue(snapshot.items.first?.closed == true)
        XCTAssertFalse(snapshot.items.contains { $0.title.contains("fixture-user") })
    }

    @MainActor
    func testPublicContentLinksAndForeignAccountControlsDoNotCountAsSignInEvidence() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 900), configuration: config)
        web.loadHTMLString(
            "<body><main><article><a href='https://linear.app/acme/my-issues/assigned'>My Issues</a><button data-user-id='foreign' aria-haspopup='menu'>Example account</button></article></main><nav><button data-testid='user-menu-toggle' data-user-id='other-service'>Example control</button></nav></body>",
            baseURL: nil)
        try await ready(web)
        let github = try await read(web, script: adapterScript(), address: "https://github.com/example/public")
        XCTAssertFalse(github.signedIn == true)
        XCTAssertNil(github.account)
        let linear = try await read(web, script: adapterScript(), address: "https://linear.app/acme/issue/ACME-1")
        XCTAssertFalse(linear.signedIn == true)
        XCTAssertNil(linear.account)
    }

    private func adapterScript(name: String = "preview") throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let preview = name == "preview"
        let path =
            preview
            ? "platforms/desktop/chromium/aven_essential_preview_script.inc"
            : "platforms/macos/chromium/embedder/aven_essential_open_script.inc"
        let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        let delimiter = preview ? "aven_essential" : "aven_open"
        return try XCTUnwrap(
            text.components(separatedBy: "R\"\(delimiter)(\n").last?.components(separatedBy: ")\(delimiter)\"")
                .first)
    }
    @MainActor
    private func ready(_ web: WKWebView) async throws {
        for _ in 0..<100 {
            if !web.isLoading, (try? await web.evaluateJavaScript("document.readyState")) as? String == "complete" {
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Fixture document did not load")
    }
    @MainActor
    private func read(_ web: WKWebView, script: String, address: String, music: Bool = false) async throws
        -> EssentialPageSnapshot
    {
        let url = try XCTUnwrap(URL(string: address))
        let location: [String: String] = ["href": address, "hostname": url.host ?? "", "pathname": url.path]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: location), as: UTF8.self)
        let media = music ? "{mediaSession:{metadata:{title:'Fixture track',artist:'Fixture artist'}}}" : "{}"
        let wrapped = "((location, navigator) => { return \(script); })(\(json), \(media))"
        let value = try await web.evaluateJavaScript(wrapped)
        let text = try XCTUnwrap(value as? String)
        return try JSONDecoder().decode(EssentialPageSnapshot.self, from: Data(text.utf8))
    }
}
