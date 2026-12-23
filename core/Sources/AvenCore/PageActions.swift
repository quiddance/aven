import Foundation

package enum PageSecurity: Int {
    case unknown, secure, warning, dangerous

    package func isInsecure(for url: URL?) -> Bool {
        guard let scheme = url?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return false }
        return scheme == "http" || self == .warning || self == .dangerous
    }

    package func title(tabURL: URL?, pageURL: URL?) -> String {
        switch self {
        case .secure: return "Connection is secure"
        case .warning: return "Connection is not secure"
        case .dangerous: return "Connection is dangerous"
        case .unknown:
            if isInsecure(for: pageURL ?? tabURL) { return "Connection is not secure" }
            if (pageURL ?? tabURL)?.isFileURL == true { return "Local file" }
            return (pageURL ?? tabURL)?.scheme?.lowercased() == "chrome"
                ? "Aven internal page" : "Connection information unavailable"
        }
    }
}

package struct PageConnection {
    package let security: PageSecurity
    package let symbol: String
    package let title: String
    package let detail: String
    package let canInspect: Bool

    init(_ page: PageActionPresentation) {
        let scheme = (page.pageURL ?? page.tabURL)?.scheme?.lowercased()
        security = page.security == .secure && scheme != "https" ? .unknown : page.security
        symbol =
            switch security {
            case .secure: "connection.secure"
            case .dangerous: "exclamationmark.triangle.fill"
            case .warning where scheme != "http": "exclamationmark.triangle"
            default: scheme == "http" ? "connection.insecure" : "info.circle"
            }
        title = security.title(tabURL: page.tabURL, pageURL: page.pageURL)
        if security == .secure {
            detail = "Your connection to this site is encrypted."
        } else if page.insecure {
            detail = "Avoid entering sensitive information here."
        } else {
            detail = ""
        }
        canInspect = scheme == "https" && page.hasCertificate
    }
}

package struct PageActionPresentation {
    package var tabURL: URL?
    package var pageURL: URL?
    package var security = PageSecurity.unknown
    package var isPrivate = false
    package var hasPage = false
    package var hasCertificate = false
    package var canRead = false
    package var reading = false
    package var meeting = false
    package var zoom = 1.0

    package init() {}

    package var insecure: Bool { security.isInsecure(for: pageURL ?? tabURL) }
    package var connection: PageConnection { PageConnection(self) }
    package var securityTitle: String { connection.title }
    package var readerTitle: String { reading ? "Exit Reader Mode" : "Reader Mode" }
    package var pictureInPictureTitle: String { meeting ? "Float Meeting" : "Picture in Picture" }
    package var zoomPercent: Int { Int((zoom * 100).rounded()) }
    package var transparencyHost: String? {
        isPrivate ? nil : tabURL.flatMap { SiteTransparencyRule.normalizedHost($0.absoluteString) }
    }
    package var blockingHost: String? { tabURL.flatMap { SiteBlockingException.normalizedHost($0.absoluteString) } }

    package var siteSettingsAddress: String? { tabURL.flatMap(Self.siteSettingsURL)?.absoluteString }

    package static func siteSettingsURL(for tabURL: URL) -> URL? {
        guard ["https", "http"].contains(tabURL.scheme ?? "") else { return nil }
        var address = URLComponents(string: "chrome://settings/content/siteDetails")!
        address.queryItems = [URLQueryItem(name: "site", value: tabURL.absoluteString)]
        return address.url
    }

    package func displayAddress(showFullURL: Bool) -> String? {
        guard let tabURL else { return nil }
        guard let host = tabURL.host, !host.isEmpty, !showFullURL else { return tabURL.absoluteString }
        return host
    }
}

package struct PermissionPromptState<RequestID: Equatable> {
    private var current: RequestID?
    private var opened: RequestID?
    private var answered: RequestID?

    package init() {}

    package mutating func observe(_ request: RequestID?) {
        guard current != request else { return }
        current = request
        opened = nil
        answered = nil
    }

    package func presented(_ request: RequestID?, quiet: Bool, keyWindow: Bool) -> Bool {
        guard let request, request != answered else { return false }
        return keyWindow && (!quiet || opened == request)
    }

    package mutating func open(_ request: RequestID) {
        if current == request { opened = request }
    }

    package mutating func answer(_ request: RequestID, once: Bool, allowsOnce: Bool) -> Bool {
        guard current == request, answered != request, !once || allowsOnce else { return false }
        answered = request
        return true
    }
}

package struct ExtensionActionDescriptor: Identifiable {
    package let id: String
    package let name: String
    package let title: String
    package let badge: String
    package let enabled: Bool

    package init?(_ snapshot: [String: Any]) {
        guard let id = snapshot["id"] as? String, ProfilePreferences.isExtensionID(id),
            let name = snapshot["name"] as? String, !name.isEmpty
        else { return nil }
        self.id = id
        self.name = name
        title = snapshot["title"] as? String ?? name
        badge = snapshot["badge"] as? String ?? ""
        enabled = snapshot["enabled"] as? Bool ?? false
    }

    package var compactBadge: String { String(badge.prefix(4)) }
    package func available(hasPage: Bool) -> Bool { enabled && hasPage }
}

extension ProfilePreferences {
    package func visibleExtensionPins(in space: UUID, availableIDs: Set<String>) -> [String] {
        extensionPins(in: space).filter { availableIDs.contains($0) }
    }
}

package struct ExtensionActionLifetime<Identity: Equatable> {
    package struct Request: Equatable {
        let page: Identity
        let profile: UUID
        let generation: UUID
    }

    package enum Completion {
        case accept, discard, ignore
    }

    private var current: Request?
    private var installedPopup: Identity?

    package init() {}

    package mutating func begin(page: Identity, profile: UUID) -> Request {
        let request = Request(page: page, profile: profile, generation: UUID())
        current = request
        return request
    }

    package mutating func cancel() { current = nil }

    package mutating func finish(
        _ request: Request, page: Identity?, profile: UUID, popup: Identity?
    ) -> Completion {
        guard current == request, request.page == page, request.profile == profile else {
            return popup == installedPopup ? .ignore : .discard
        }
        current = nil
        installedPopup = popup
        return .accept
    }
}
