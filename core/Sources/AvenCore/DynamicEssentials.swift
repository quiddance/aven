import Foundation

public enum EssentialService: String, Codable, CaseIterable, Identifiable, Sendable {
    case meet, calendar, gmail, fastmail, docs, sheets, slides, drive
    case outlook, outlookCalendar, teams, office, konturTalk
    case github, gitlab, linear, jira, notion, figma, spotify, youtubeMusic

    public var id: Self { self }
    public var name: String {
        switch self {
        case .meet: "Google Meet"
        case .calendar: "Google Calendar"
        case .gmail: "Gmail"
        case .fastmail: "Fastmail"
        case .docs: "Google Docs"
        case .sheets: "Google Sheets"
        case .slides: "Google Slides"
        case .drive: "Google Drive"
        case .outlook: "Outlook Mail"
        case .outlookCalendar: "Outlook Calendar"
        case .teams: "Microsoft Teams"
        case .office: "Microsoft 365"
        case .konturTalk: "Kontur Talk"
        case .github: "GitHub"
        case .gitlab: "GitLab"
        case .linear: "Linear"
        case .jira: "Jira"
        case .notion: "Notion"
        case .figma: "Figma"
        case .spotify: "Spotify"
        case .youtubeMusic: "YouTube Music"
        }
    }
    public var music: Bool { self == .spotify || self == .youtubeMusic }
    public var heading: String {
        switch self {
        case .meet, .teams, .konturTalk: "Upcoming meetings"
        case .calendar, .outlookCalendar: "Agenda"
        case .gmail, .outlook, .fastmail: "Unread mail"
        case .github, .gitlab: "Reviews and updates"
        case .linear, .jira: "Your work"
        case .spotify, .youtubeMusic: "Now playing"
        default: "Recent files"
        }
    }
    public var filters: [EssentialFilter] {
        switch self {
        case .gmail, .outlook: [.automatic, .all, .starred]
        case .fastmail: [.automatic, .all]
        case .drive: [.automatic, .starred]
        case .github: [.automatic, .assigned, .reviews, .mentions]
        case .linear, .jira: [.automatic, .assigned]
        default: [.automatic]
        }
    }

    public static func detect(_ url: URL) -> Self? {
        guard safe(url), let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()
        switch host {
        case "meet.google.com": return .meet
        case "calendar.google.com": return .calendar
        case "mail.google.com": return .gmail
        case "app.fastmail.com", "app.beta.fastmail.com": return .fastmail
        case "docs.google.com":
            return path.hasPrefix("/spreadsheets") ? .sheets : path.hasPrefix("/presentation") ? .slides : .docs
        case "drive.google.com": return .drive
        case "outlook.live.com", "outlook.office.com", "outlook.office365.com":
            return path.contains("/calendar") ? .outlookCalendar : .outlook
        case "teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft": return .teams
        case "www.office.com", "office.com", "www.microsoft365.com", "microsoft365.com", "m365.cloud.microsoft":
            return .office
        case "github.com", "www.github.com": return .github
        case "gitlab.com", "www.gitlab.com": return .gitlab
        case "linear.app", "www.linear.app": return .linear
        case "notion.so", "www.notion.so", "notion.com", "www.notion.com": return .notion
        case "figma.com", "www.figma.com": return .figma
        case "open.spotify.com": return .spotify
        case "music.youtube.com": return .youtubeMusic
        default:
            if host == "ktalk.ru" || host.hasSuffix(".ktalk.ru") { return .konturTalk }
            if path == "/owa" || path.hasPrefix("/owa/") {
                return url.fragment?.lowercased().contains("/calendar") == true ? .outlookCalendar : .outlook
            }
            if host.hasSuffix(".atlassian.net") { return .jira }
            return nil
        }
    }

    public static func safe(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil && url.user == nil && url.password == nil
            && (url.port == nil || url.port == 443) && url.absoluteString.utf8.count <= 8192
    }
}

public enum EssentialFilter: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, all, starred, assigned, reviews, mentions
    public var id: Self { self }
    public var name: String {
        switch self {
        case .automatic: "Default"
        case .all: "All mail"
        case .starred: "Starred"
        case .assigned: "Assigned to me"
        case .reviews: "Review requests"
        case .mentions: "Mentions"
        }
    }
}

public struct EssentialPreviewSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var service: EssentialService?
    public var filter = EssentialFilter.automatic
    public var source: URL?
    public var limit = 5
    public init() {}
    private enum CodingKeys: String, CodingKey { case enabled, service, filter, source, limit }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decode(Bool.self, forKey: .enabled)) ?? true
        service = try? values.decode(EssentialService.self, forKey: .service)
        filter = (try? values.decode(EssentialFilter.self, forKey: .filter)) ?? .automatic
        source = (try? values.decode(URL.self, forKey: .source)).flatMap { EssentialService.safe($0) ? $0 : nil }
        limit = (try? values.decode(Int.self, forKey: .limit)).flatMap { (3...10).contains($0) ? $0 : nil } ?? 5
    }
    public var isValid: Bool { (3...10).contains(limit) && (source.map(EssentialService.safe) ?? true) }
}

public struct DynamicEssentialPreferences: Codable, Equatable, Sendable {
    public var enabled = true
    public var automaticRefresh = true
    public var refreshMinutes = 5
    public var badges = false
    public var disabledServices: Set<EssentialService> = []
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case enabled, automaticRefresh, refreshMinutes, badges, disabledServices
    }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        enabled = (try? values.decode(Bool.self, forKey: .enabled)) ?? true
        automaticRefresh = (try? values.decode(Bool.self, forKey: .automaticRefresh)) ?? true
        refreshMinutes =
            (try? values.decode(Int.self, forKey: .refreshMinutes)).flatMap { [1, 5, 15, 30].contains($0) ? $0 : nil }
            ?? 5
        badges = (try? values.decode(Bool.self, forKey: .badges)) ?? false
        disabledServices = Set(
            ((try? values.decode([String].self, forKey: .disabledServices)) ?? []).compactMap(
                EssentialService.init(rawValue:)))
    }
    public var isValid: Bool { [1, 5, 15, 30].contains(refreshMinutes) }
}

public struct EssentialSource: Equatable, Sendable {
    public static func preferenceKey(for tab: AvenTab) -> String {
        let url = tab.pinnedURL ?? tab.url
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        parts.user = nil
        parts.password = nil
        if url.path.lowercased() == "/owa" || url.path.lowercased().hasPrefix("/owa/") {
            parts.query = nil
            parts.fragment = url.fragment?.lowercased().contains("/calendar") == true ? "path=/calendar" : "path=/mail"
        } else {
            parts.fragment = nil
        }
        return parts.string ?? url.absoluteString
    }
    public let service: EssentialService
    public let url: URL
    public let settings: EssentialPreviewSettings

    public var previewHeading: String {
        switch settings.filter {
        case .all: "Inbox"
        case .starred: "Starred"
        default: service.heading
        }
    }

    public init?(tab: AvenTab) {
        var settings = tab.essentialPreview ?? EssentialPreviewSettings()
        let url = settings.source ?? tab.pinnedURL ?? tab.url
        guard tab.isEssential, settings.isValid, EssentialService.safe(url),
            let service = settings.service ?? EssentialService.detect(url)
        else { return nil }
        if service == .fastmail {
            guard EssentialService.detect(url) == .fastmail, Self.fastmailAccounts(url) != nil else { return nil }
        }
        if !service.filters.contains(settings.filter) { settings.filter = .automatic }
        self.service = service
        self.url = url
        self.settings = settings
    }

    package var githubWorkSource: LiveFolderSource? {
        guard service == .github,
            var source = LiveFolderWebsiteQuery.source(for: url)
        else { return nil }
        source.includeAssigned = settings.filter == .automatic || settings.filter == .assigned
        source.includeAuthored = settings.filter == .automatic
        source.includeMentions = settings.filter == .automatic || settings.filter == .mentions
        source.includeReviews = settings.filter == .automatic || settings.filter == .reviews
        if settings.filter == .reviews { source.includeIssues = false }
        return source
    }

    public var requestURL: URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if [.outlook, .outlookCalendar].contains(service),
            url.path.lowercased() == "/owa" || url.path.lowercased().hasPrefix("/owa/")
        {
            parts.path = "/owa/"
            parts.query = nil
            parts.fragment = service == .outlookCalendar ? "path=/calendar/view/WorkWeek" : "path=/mail/inbox"
            return parts.url ?? url
        }
        let account = Self.accountPath(url)
        if url.host?.hasSuffix(".google.com") == true {
            var query = parts.queryItems ?? []
            if !query.contains(where: { $0.name == "authuser" }) {
                query.append(
                    URLQueryItem(name: "authuser", value: account.split(separator: "/").last.map(String.init) ?? "0"))
            }
            parts.queryItems = query
        }
        switch service {
        case .gmail:
            parts.path = "/mail/" + account
            parts.fragment =
                settings.filter == .all
                ? "inbox" : settings.filter == .starred ? "starred" : "search/is:unread in:inbox"
        case .fastmail:
            parts.path = "/mail/Inbox/"
            parts.queryItems = parts.queryItems?.filter { $0.name == "u" }
            if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
            parts.fragment = nil
        case .calendar:
            parts.path = "/calendar/" + account + "r/agenda"
            parts.fragment = nil
        case .meet:
            parts.path = "/"; parts.fragment = nil
        case .konturTalk:
            parts.path = "/"; parts.query = nil; parts.fragment = nil
        case .docs, .sheets, .slides:
            let kind = service == .docs ? "document" : service == .sheets ? "spreadsheets" : "presentation"
            parts.path = "/\(kind)/" + account
            parts.fragment = nil
        case .drive:
            parts.path = "/drive/" + account + (settings.filter == .starred ? "starred" : "recent")
            parts.fragment = nil
        case .github:
            parts.path =
                settings.filter == .reviews
                ? "/pulls/review-requested" : settings.filter == .assigned ? "/issues/assigned" : "/notifications"
            if settings.filter == .mentions {
                parts.queryItems = [URLQueryItem(name: "query", value: "reason:mention")]
            }
        case .gitlab: parts.path = "/-/todos"; parts.fragment = nil
        case .outlook:
            let account = Self.outlookAccount(url).map { $0 + "/" } ?? ""
            parts.path = "/mail/" + account + "inbox"; parts.fragment = nil
        case .outlookCalendar:
            let account = Self.outlookAccount(url).map { $0 + "/" } ?? ""
            parts.path = "/calendar/" + account + "view/agenda"; parts.fragment = nil
        case .teams:
            parts.path = "/v2/"; parts.fragment = "/calendarv2"
        case .linear:
            if let workspace = url.pathComponents.dropFirst().first, !workspace.isEmpty {
                parts.path = "/\(workspace)/my-issues/assigned"; parts.fragment = nil
            }
        case .jira: parts.path = "/jira/your-work"; parts.fragment = nil
        case .figma: parts.path = "/files/recents-and-sharing"; parts.fragment = nil
        default: break
        }
        return parts.url ?? url
    }

    public static func accountPath(_ url: URL) -> String {
        let segments = url.pathComponents
        if let index = segments.firstIndex(of: "u"), segments.indices.contains(index + 1),
            !segments[index + 1].isEmpty
        {
            return "u/\(segments[index + 1])/"
        }
        return "u/0/"
    }

    public func acceptsPage(_ page: URL) -> Bool {
        guard EssentialService.safe(page), sameSite(page) else { return false }
        if service == .fastmail {
            guard let expected = Self.fastmailAccounts(url), let actual = Self.fastmailAccounts(page) else {
                return false
            }
            return ["/mail/Inbox", "/mail/Inbox/"].contains(page.path) && (expected.isEmpty || expected == actual)
        }
        if url.host?.hasSuffix(".google.com") == true {
            let wanted = account(url)
            return account(page) == wanted
        }
        if [.outlook, .outlookCalendar].contains(service), let account = Self.outlookAccount(url) {
            return Self.outlookAccount(page) == account
        }
        return true
    }

    private func sameSite(_ candidate: URL) -> Bool {
        let host = candidate.host?.lowercased()
        let origin = url.host?.lowercased()
        if host == origin { return true }
        let aliases: [String]
        switch service {
        case .github: aliases = ["github.com", "www.github.com"]
        case .gitlab: aliases = ["gitlab.com", "www.gitlab.com"]
        case .figma: aliases = ["figma.com", "www.figma.com"]
        case .notion: aliases = ["notion.com", "www.notion.com", "notion.so", "www.notion.so"]
        case .office:
            aliases = [
                "office.com", "www.office.com", "microsoft365.com", "www.microsoft365.com", "m365.cloud.microsoft",
            ]
        case .outlook, .outlookCalendar: aliases = ["outlook.office.com", "outlook.office365.com"]
        case .teams: aliases = ["teams.microsoft.com", "teams.cloud.microsoft"]
        default: aliases = []
        }
        return host.map(aliases.contains) == true && origin.map(aliases.contains) == true
    }

    fileprivate static func fastmailAccounts(_ url: URL) -> [String]? {
        let accounts = (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { $0.name == "u" }.map { $0.value ?? "" }
        guard accounts.count <= 1,
            accounts.allSatisfy({ $0.range(of: "^[A-Za-z0-9_-]{1,128}$", options: .regularExpression) != nil })
        else { return nil }
        return accounts
    }

    private static func outlookAccount(_ url: URL) -> String? {
        let parts = url.pathComponents
        guard parts.count > 2, parts[1] == "mail" || parts[1] == "calendar",
            parts[2].contains("@") || Int(parts[2]) != nil
        else { return nil }
        return parts[2]
    }

    private func account(_ url: URL) -> String {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "authuser" }?.value
            ?? Self.accountPath(url).split(separator: "/").last.map(String.init) ?? "0"
    }

    private func acceptsMailbox(_ page: URL) -> Bool {
        guard page.path.range(of: #"^/mail(?:/u/[^/]+)?/?$"#, options: .regularExpression) != nil,
            account(page) == account(url)
        else { return false }
        let selectors =
            URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.filter {
                $0.name == "authuser"
            } ?? []
        guard selectors.count <= 1, selectors.allSatisfy({ $0.value?.isEmpty == false }) else { return false }
        if page.pathComponents.contains("u"), let value = selectors.first?.value, Int(value) != nil {
            return Self.accountPath(page) == "u/\(value)/"
        }
        return true
    }

    /// Reuse only a compatible live document. Preserve the loaded Gmail URL
    /// byte for byte outside its fragment, including the account and query.
    public func inPageURL(for item: URL, on page: URL) -> URL? {
        guard acceptsItem(item), EssentialService.safe(page), item.host?.lowercased() == page.host?.lowercased(),
            sameSite(page)
        else { return nil }
        if service == .fastmail {
            guard let current = Self.fastmailAccounts(page), current == Self.fastmailAccounts(navigationURL(for: item)),
                page.path.hasPrefix("/mail/")
            else { return nil }
        } else if !acceptsPage(page) {
            return nil
        }
        if service == .gmail {
            guard acceptsMailbox(page), var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else {
                return nil
            }
            parts.fragment = item.fragment
            return parts.url
        }
        if [.outlook, .outlookCalendar].contains(service),
            Self.outlookAccount(page) != Self.outlookAccount(navigationURL(for: item))
        {
            return nil
        }
        return navigationURL(for: item)
    }

    public func navigationURL(for item: URL) -> URL {
        if service == .fastmail, var parts = URLComponents(url: item, resolvingAgainstBaseURL: false) {
            let account = Self.fastmailAccounts(url)?.first ?? Self.fastmailAccounts(item)?.first
            parts.queryItems = account.map { [URLQueryItem(name: "u", value: $0)] }
            parts.fragment = nil
            return parts.url ?? item
        }
        if [.outlook, .outlookCalendar].contains(service), let account = Self.outlookAccount(url),
            Self.outlookAccount(item) == nil, var parts = URLComponents(url: item, resolvingAgainstBaseURL: false)
        {
            let prefix = service == .outlook ? "/mail/" : "/calendar/"
            if parts.path.hasPrefix(prefix) { parts.path = prefix + account + "/" + parts.path.dropFirst(prefix.count) }
            return parts.url ?? item
        }
        guard item.host?.hasSuffix(".google.com") == true,
            var parts = URLComponents(url: item, resolvingAgainstBaseURL: false)
        else { return item }
        var query = parts.queryItems?.filter { $0.name != "authuser" } ?? []
        query.append(URLQueryItem(name: "authuser", value: account(url)))
        parts.queryItems = query
        return parts.url ?? item
    }

    public func acceptsItem(_ item: URL) -> Bool {
        guard EssentialService.safe(item), let host = item.host?.lowercased() else { return false }
        let sameHost = sameSite(item)
        let path = item.path.lowercased()
        switch service {
        case .meet:
            return host == "meet.google.com"
                && path.range(of: "^/[a-z]{3}-[a-z]{4}-[a-z]{3}$", options: .regularExpression) != nil
        case .calendar:
            return (sameHost && (path.contains("/event") || item.query?.contains("eid=") == true))
                || EssentialService.detect(item) == .meet
        case .gmail:
            return sameHost && acceptsMailbox(item)
                && item.fragment?.range(of: #"^(inbox|starred)/[a-zA-Z0-9_-]{1,256}$"#, options: .regularExpression)
                    != nil
        case .fastmail:
            guard sameHost, let expected = Self.fastmailAccounts(url), let actual = Self.fastmailAccounts(item),
                expected.isEmpty || actual.isEmpty || expected == actual
            else { return false }
            return item.path.range(
                of: "^/mail/Inbox/[A-Z][A-Za-z0-9_-]{7,}(?:\\.[A-Z][A-Za-z0-9_-]{7,})?/?$", options: .regularExpression)
                != nil
        case .docs, .sheets, .slides:
            let kind = service == .docs ? "/document/d/" : service == .sheets ? "/spreadsheets/d/" : "/presentation/d/"
            return host == "docs.google.com" && path.hasPrefix(kind)
        case .drive:
            return (host == "drive.google.com" && path.contains("/file/d/"))
                || (host == "docs.google.com" && path.contains("/d/"))
        case .outlook:
            if sameHost && path.hasPrefix("/owa") {
                let query = URLComponents(url: item, resolvingAgainstBaseURL: false)?.queryItems ?? []
                return query.contains { $0.name.lowercased() == "itemid" && $0.value?.isEmpty == false }
                    && !query.contains { $0.name == "path" && $0.value?.contains("/calendar") == true }
            }
            return sameHost && (path.contains("/id/") || path.contains("/deeplink/read/"))
        case .outlookCalendar:
            if sameHost && path.hasPrefix("/owa") {
                let parts = URLComponents(url: item, resolvingAgainstBaseURL: false)
                return parts?.queryItems?.contains { $0.name.lowercased() == "itemid" } == true
                    && parts?.queryItems?.contains { $0.name == "path" && $0.value == "/calendar/item" } == true
            }
            return sameHost && (path.contains("/item/") || path.contains("/deeplink/compose/"))
        case .konturTalk:
            let reserved = [
                "calendar", "contacts", "artifacts", "settings", "management", "login", "logout", "signout", "signin",
                "auth", "oauth2", "api", "admin", "profile", "account", "help", "invite", "rooms", "recordings",
            ]
            return sameHost && item.pathComponents.count == 2
                && !reserved.contains(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
                && path.range(of: "^/[a-zA-Z0-9_-]{2,}/?$", options: .regularExpression) != nil
        case .teams:
            return ["teams.microsoft.com", "teams.live.com", "teams.cloud.microsoft"].contains(host)
                && (path.contains("/meet/") || path.contains("/l/meetup-join/"))
        case .office:
            return host.hasSuffix(".sharepoint.com") || (host == "onedrive.live.com" && item.query != nil)
                || (host == "docs.google.com" && path.contains("/d/"))
        case .github:
            return sameHost
                && (path.range(of: "^/[^/]+/[^/]+/(pull|issues)/[0-9]+", options: .regularExpression) != nil
                    || path.contains("/actions/runs/"))
        case .gitlab:
            return sameHost
                && (path.contains("/-/merge_requests/") || path.contains("/-/issues/")
                    || path.contains("/-/pipelines/"))
        case .linear: return sameHost && path.contains("/issue/")
        case .jira: return sameHost && path.contains("/browse/")
        case .notion:
            return sameHost
                && path.range(of: "[a-f0-9]{32}|[a-f0-9]{8}-[a-f0-9-]{27,}", options: .regularExpression) != nil
        case .figma: return sameHost && ["/file/", "/design/", "/board/", "/slides/"].contains(where: path.hasPrefix)
        case .spotify: return sameHost && ["/track/", "/episode/"].contains(where: path.hasPrefix)
        case .youtubeMusic: return sameHost && path == "/watch" && item.query != nil
        }
    }
}

public struct EssentialPreviewItem: Codable, Identifiable, Equatable, Sendable {
    public var id: String { url.absoluteString }
    public var url: URL
    public var title: String
    public var detail: String
    public var unread: Bool?
    public var starred: Bool?
    public var startsAt: Double?
    public var endsAt: Double?
    public var closed: Bool?
    public init(url: URL, title: String, detail: String = "") {
        self.url = url; self.title = title; self.detail = detail
    }
}

public struct EssentialPageSnapshot: Decodable, Sendable {
    public let url: URL
    public let title: String
    public let signedOut: Bool
    public let signedIn: Bool?
    public var account: String? = nil
    public let items: [EssentialPreviewItem]
    public let mediaTitle: String?
    public let mediaArtist: String?

    package init(
        url: URL, title: String, signedOut: Bool, signedIn: Bool?, account: String? = nil,
        items: [EssentialPreviewItem], mediaTitle: String?, mediaArtist: String?
    ) {
        self.url = url
        self.title = title
        self.signedOut = signedOut
        self.signedIn = signedIn
        self.account = account
        self.items = items
        self.mediaTitle = mediaTitle
        self.mediaArtist = mediaArtist
    }

    public func preview(for source: EssentialSource, now: Date = Date()) -> [EssentialPreviewItem] {
        guard source.acceptsPage(url), !signedOut else { return [] }
        var seen = Set<URL>()
        return items.prefix(200).compactMap { item in
            guard source.acceptsItem(item.url), !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                seen.insert(item.url).inserted
            else { return nil }
            if source.service == .fastmail {
                guard let pageAccount = EssentialSource.fastmailAccounts(url),
                    let itemAccount = EssentialSource.fastmailAccounts(item.url),
                    pageAccount.isEmpty || itemAccount.isEmpty || pageAccount == itemAccount
                else { return nil }
                if source.settings.filter == .automatic && item.unread != true { return nil }
            }
            if source.service == .outlook {
                if source.settings.filter == .automatic && item.unread != true { return nil }
                if source.settings.filter == .starred && item.starred != true { return nil }
            }
            if source.service == .gmail {
                let view = (url.fragment?.removingPercentEncoding ?? url.fragment ?? "").replacingOccurrences(
                    of: "+", with: " ")
                if source.settings.filter == .automatic {
                    if item.unread == false
                        || (!(view.hasPrefix("search/") && view.contains("is:unread")) && item.unread != true)
                    {
                        return nil
                    }
                }
                if source.settings.filter == .starred && view != "starred" && item.starred != true { return nil }
            }
            if [.meet, .calendar, .teams, .outlookCalendar, .konturTalk].contains(source.service),
                let end = item.endsAt, end.isFinite, end <= now.timeIntervalSince1970 * 1000
            {
                return nil
            }
            var result = item
            result.title = String(item.title.prefix(180))
            result.detail = String(item.detail.prefix(280))
            return result
        }.prefix(source.settings.limit).map { $0 }
    }
}

extension Workspace {
    package mutating func updateDynamicEssentialPreferences(
        inSpace id: UUID, _ change: (inout DynamicEssentialPreferences) -> Void
    ) -> Bool {
        guard let index = spaceIndex(id),
            spaces[index].protection?.storageVersion == nil || unsealedSpaces.contains(id)
        else { return false }
        var next = spaces[index].dynamicEssentials ?? .init()
        change(&next)
        guard next.isValid else { return false }
        spaces[index].dynamicEssentials = next
        return true
    }
}
