import Foundation

extension AvenTab {
    package var spaceWebLink: URL? {
        // A pending navigation is a request, not a loaded page. A saved pin
        // can still contribute its independent destination and saved title.
        guard pendingWebNavigation != true || (pinned && pinnedURL != nil) else { return nil }
        let url = pinnedURL ?? url
        guard folioID == nil, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            url.host?.isEmpty == false
        else { return nil }
        let clean = NavigationInput.withoutCredentials(url)
        return clean.host?.isEmpty == false && clean.user == nil && clean.password == nil ? clean : nil
    }

    // A fallback page title can itself be the original URL with credentials.
    package var spaceLinkTitle: String {
        let title =
            pendingWebNavigation == true
            ? pinnedTitle ?? spaceWebLink?.absoluteString ?? ""
            : activeCustomTitle ?? pinnedTitle ?? displayTitle
        if let address = URL(string: title), address.user != nil || address.password != nil {
            return spaceWebLink?.absoluteString ?? ""
        }
        return title
    }
}

extension AvenSpace {
    package var canShareWebLinks: Bool {
        protection == nil && tabs.contains { $0.spaceWebLink != nil }
    }

    package var webLinksText: String? {
        guard protection == nil else { return nil }
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let links = selectionOrder(includingHidden: true).compactMap { id -> String? in
            guard let tab = byID[id], let url = tab.spaceWebLink else { return nil }
            return "\(tab.spaceLinkTitle)\n\(url.absoluteString)"
        }
        guard !links.isEmpty else { return nil }
        return ([name] + links).joined(separator: "\n\n")
    }
}
