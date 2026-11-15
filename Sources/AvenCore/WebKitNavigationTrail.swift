import Foundation

package struct WebKitNavigationTrail: Codable, Equatable, Sendable {
    package let profile: UUID
    package let addresses: [URL]
    package let index: Int

    package init?(profile: UUID, addresses: [URL], index: Int) {
        self.profile = profile
        self.addresses = addresses
        self.index = index
        guard isValid else { return nil }
    }

    var isValid: Bool {
        (2...49).contains(addresses.count) && addresses.indices.contains(index) && addresses.allSatisfy(Self.supports)
    }

    package var current: URL? { addresses.indices.contains(index) ? addresses[index] : nil }

    package func step(forward: Bool) -> Self? {
        Self(profile: profile, addresses: addresses, index: index + (forward ? 1 : -1))
    }

    package static func supports(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 8192, WebsiteProfile.host(of: url) != nil,
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return false }
        return parts.user == nil && parts.password == nil && parts.percentEncodedFragment == nil
    }
}

extension Workspace {
    package func usableWebKitTrail(for tab: AvenTab, profile: UUID) -> WebKitNavigationTrail? {
        guard let trail = webKitNavigation?[tab.id], trail.current == tab.url,
            allowsWebKitTrail(trail, for: tab.id, profile: profile)
        else { return nil }
        return trail
    }

    package func allowsWebKitTrail(_ trail: WebKitNavigationTrail, for tab: UUID, profile: UUID) -> Bool {
        preferences?.restoreSession != false && trail.profile == profile && self.profile(forTab: tab) == profile
            && trail.addresses.allSatisfy({
                redirectProfile(for: $0, originatingProfile: profile, isPrivate: false) == nil
            })
    }

    package mutating func pruneWebKitTrails() {
        guard let webKitNavigation else { return }
        let retained = webKitNavigation.filter { id, trail in
            guard let position = tabLocation(id) else { return false }
            return usableWebKitTrail(for: spaces[position.space].tabs[position.tab], profile: trail.profile) != nil
        }
        self.webKitNavigation = retained.isEmpty ? nil : retained
    }

    package mutating func setWebKitTrail(_ trail: WebKitNavigationTrail?, for tab: UUID) -> Bool {
        guard webKitNavigation?[tab] != trail else { return false }
        if let trail {
            if webKitNavigation == nil { webKitNavigation = [:] }
            webKitNavigation?[tab] = trail
        } else {
            webKitNavigation?.removeValue(forKey: tab)
        }
        return true
    }
}
