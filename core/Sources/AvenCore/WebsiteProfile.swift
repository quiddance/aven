import Foundation

public enum WebsiteProfile {
    public static func allowsAssignment(for host: String) -> Bool {
        // The Web Store manages installations in the profile that opened it.
        host != "chromewebstore.google.com"
    }

    public static func host(of url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host(percentEncoded: false)?.lowercased()
        else { return nil }
        let normalized = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard !normalized.isEmpty else { return nil }
        return normalized.contains(":") ? "[\(normalized)]" : normalized
    }

    public static func host(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
            let url = URL(string: text.contains("://") ? text : "https://" + text),
            url.user == nil, url.password == nil
        else { return nil }
        return host(of: url)
    }
}

extension Workspace {
    package func websiteProfile(for url: URL, isPrivate: Bool) -> UUID? {
        guard !isPrivate, let host = WebsiteProfile.host(of: url), WebsiteProfile.allowsAssignment(for: host)
        else { return nil }
        guard let profile = websiteProfiles?[host], protectedSpace(forProfile: profile) == nil else { return nil }
        return profile
    }

    package func profile(forTab id: UUID) -> UUID? {
        guard let position = tabLocation(id) else { return nil }
        let space = spaces[position.space]
        if space.tabs[position.tab].liveItem != nil { return space.profileID }
        return space.tabs[position.tab].profileID ?? space.profileID
    }

    package mutating func setWebsiteProfile(_ profile: UUID?, for input: String, isPrivate: Bool) -> Bool {
        guard !isPrivate, let host = WebsiteProfile.host(from: input),
            profile == nil || WebsiteProfile.allowsAssignment(for: host),
            profile.map({ id in profiles.contains { $0.id == id } && protectedSpace(forProfile: id) == nil }) ?? true
        else { return false }
        var rules = websiteProfiles ?? [:]
        rules[host] = profile
        websiteProfiles = rules.isEmpty ? nil : rules
        return true
    }
}
