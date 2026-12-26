import Foundation

/// Device-local choices for one logical Aven profile. Membership is exact, including www.
package struct StreamingRules: Equatable, Codable {
    package static let suggestions = [
        "www.netflix.com", "netflix.com", "www.disneyplus.com", "www.primevideo.com", "www.hulu.com",
        "play.max.com", "tv.apple.com",
    ]
    package var suggestPlayback = true
    package private(set) var automatic: [String] = []

    package init() {}

    package static func host(_ url: URL) -> String? { ProfileSite.host(url) }
    package static func parse(_ input: String) -> String? { ProfileSite.parse(input) }

    // Only for top-level navigation within an existing playback tab. This does
    // not grant automatic routing, cookie sharing or access to saved logins.
    private static let hboSignInHosts: Set<String> = ["www.hbomax.com", "auth.hbomax.com", "hbomax.com"]

    package static func allowsNavigation(from entryHost: String, to url: URL) -> Bool {
        guard let destination = host(url) else { return false }
        return destination == entryHost
            || (hboSignInHosts.contains(entryHost) && hboSignInHosts.contains(destination))
    }

    @discardableResult
    package mutating func add(_ input: String) -> Bool {
        guard let host = Self.parse(input), !automatic.contains(host), automatic.count < 100 else { return false }
        automatic.append(host)
        automatic.sort()
        return true
    }

    package mutating func remove(_ host: String) { automatic.removeAll { $0 == host } }

    package func engine(for url: URL) -> BrowserEngine {
        guard let host = Self.host(url), automatic.contains(host) else { return .chromium }
        return .webKit
    }

    /// A video element, feed preview or player URL on its own is not a DRM signal.
    /// Prefer a missed suggestion over interrupting ordinary browsing.
    package func suggestion(for url: URL, playing: Bool) -> String? {
        suggestPlayback && !playing ? Self.playerHost(url) : nil
    }

    package static func playerHost(_ url: URL) -> String? {
        guard let host = Self.host(url), suggestions.contains(host) else { return nil }
        var path = url.path.split(separator: "/")[...]
        if let first = path.first, first.wholeMatch(of: #/[a-zA-Z]{2}(-[a-zA-Z]{2})?/#) != nil {
            path = path.dropFirst()
        }
        guard path.count >= 2, let route = path.first?.lowercased(),
            ["watch", "play", "player", "video"].contains(route)
        else { return nil }
        return host
    }
}

/// At most one offer per known service and profile while Aven is running.
/// This groups suggestions only. Routing and storage still require exact hosts.
package struct PlaybackSuggestions {
    private struct Service: Hashable {
        let profile: UUID
        let name: String

        init(profile: UUID, host: String) {
            self.profile = profile
            name = host == "www.netflix.com" ? "netflix.com" : host
        }
    }

    private var seen: Set<Service> = []
    package init() {}

    package func shouldSuggest(profile: UUID, host: String) -> Bool {
        StreamingRules.suggestions.contains(host) && !seen.contains(Service(profile: profile, host: host))
    }

    package mutating func acknowledge(profile: UUID, host: String) {
        guard StreamingRules.suggestions.contains(host) else { return }
        seen.insert(Service(profile: profile, host: host))
    }
}

extension Workspace {
    package func allowsStreaming(tab id: UUID, profile: UUID, url: URL, isPrivate: Bool, direct: Bool) -> Bool {
        direct && streamingHost(tab: id, profile: profile, url: url, isPrivate: isPrivate) != nil
    }

    /// Identifies the site for a playback disclosure. This does not authorize a network route or engine change.
    package func streamingHost(tab id: UUID, profile: UUID, url: URL, isPrivate: Bool) -> String? {
        guard !isPrivate, let position = tabLocation(id),
            profiles.contains(where: { $0.id == profile }), protectedSpace(forProfile: profile) == nil,
            self.profile(forTab: id) == profile, let host = StreamingRules.host(url),
            redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
        else { return nil }
        let space = spaces[position.space]
        let tab = space.tabs[position.tab]
        guard space.protection == nil, tab.folioID == nil, tab.liveItem == nil, tab.keepsSourceProfile != true
        else { return nil }
        return host
    }
}
