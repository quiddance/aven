import AvenCore
import Foundation

public typealias WebsiteProfile = AvenCore.WebsiteProfile

extension AvenStore {
    public func websiteProfile(for url: URL) -> UUID? {
        workspace.websiteProfile(for: url, isPrivate: isPrivate)
    }

    public func profile(forTab id: UUID) -> UUID? {
        workspace.profile(forTab: id)
    }

    public var commandProfileID: UUID {
        commandBarEditsCurrentTab ? selectedProfileID : space.profileID
    }

    public var selectedProfileID: UUID { selectedTab?.profileID ?? space.profileID }

    @discardableResult
    public func setWebsiteProfile(_ profile: UUID?, for input: String) -> Bool {
        guard applyWorkspace({ $0.setWebsiteProfile(profile, for: input, isPrivate: isPrivate) }) else { return false }
        persist()
        return true
    }
}
