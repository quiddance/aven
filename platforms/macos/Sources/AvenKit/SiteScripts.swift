import AvenBridge
import AvenCore
import Foundation

extension AvenStore {
    package var siteScriptProfile: AvenProfile? {
        guard !isShutDown, !isPrivate, profileStorageAvailable, siteScripts.available,
            space.protection == nil, workspace.protectedSpace(forProfile: selectedProfileID) == nil
        else { return nil }
        return workspace.profiles.first { $0.id == selectedProfileID }
    }

    package var currentSiteScript: SiteScriptKey? {
        // Load progress may update without republishing the window.
        _ = selectedPageLoad?.loading
        _ = selectedPageLoad?.site
        _ = selectedPageLoad?.committedURL
        guard let page = selectedPage, !page.loading else { return nil }
        return scriptTarget(page)
    }

    private func scriptTarget(_ page: AVPage) -> SiteScriptKey? {
        guard let profile = siteScriptProfile, let tab = selectedTab,
            displaysPage(tab.id), pageForDisplay(tab.id) === page, readerArticle == nil, librarySection == nil,
            !page.accessLocked, !page.ignoresSiteStyles, page.failure == nil,
            let origin = page.siteScriptOrigin ?? nil
        else { return nil }
        return SiteScriptKey(profile: profile.id, origin: origin)
    }

    public func approvedSiteScript(_ page: AVPage, origin: String, profile: String) -> String? {
        let owner = regularWindows?.eventStore(for: page.identifier) ?? self
        guard let key = owner.scriptTarget(page), key.origin == origin,
            key.profile == UUID(uuidString: profile)
        else { return nil }
        return owner.siteScripts.approvedCode(for: key)
    }

    package func updateSiteScript(
        _ change: SiteScripts.Change, key: SiteScriptKey, original: SiteScripts.Entry?
    ) throws {
        guard siteScriptProfile?.id == key.profile else { throw SiteScripts.Failure.unavailable }
        if case .confirmed = change, currentSiteScript != key { throw SiteScripts.Failure.unavailable }
        try siteScripts.apply(change, to: key, replacing: original)
    }
}
