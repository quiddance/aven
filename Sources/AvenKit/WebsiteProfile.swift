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

extension AvenStore {
    public func websiteProfile(for url: URL) -> UUID? {
        guard !isPrivate, let host = WebsiteProfile.host(of: url), WebsiteProfile.allowsAssignment(for: host)
        else { return nil }
        return workspace.websiteProfiles?[host]
    }

    public func profile(forTab id: UUID) -> UUID? {
        guard let space = space(containingTab: id), let tab = tab(id) else { return nil }
        return tab.profileID ?? space.profileID
    }

    public var commandProfileID: UUID {
        commandBarEditsCurrentTab ? selectedProfileID : space.profileID
    }

    public var selectedProfileID: UUID { selectedTab?.profileID ?? space.profileID }

    @discardableResult
    public func setWebsiteProfile(_ profile: UUID?, for input: String) -> Bool {
        guard !isPrivate, let host = WebsiteProfile.host(from: input),
            profile == nil || WebsiteProfile.allowsAssignment(for: host),
            profile.map({ id in workspace.profiles.contains { $0.id == id } }) ?? true
        else { return false }
        var rules = workspace.websiteProfiles ?? [:]
        rules[host] = profile
        workspace.websiteProfiles = rules.isEmpty ? nil : rules
        persist()
        return true
    }
}
