import AvenCore
import Foundation

public typealias WebsiteProfile = AvenCore.WebsiteProfile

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
