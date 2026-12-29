import Foundation

package struct PageCreationRequests {
    package struct Request: Equatable {
        package let tab: UUID
        package let profile: UUID
        let generation: UUID
    }

    package enum Completion: Equatable {
        case obsolete, discard, install
    }

    private var active = [UUID: Request]()
    private var discarded = Set<UUID>()

    package init() {}

    package func contains(_ tab: UUID) -> Bool { active[tab] != nil }
    package func isDiscarded(_ tab: UUID) -> Bool { discarded.contains(tab) }

    package mutating func begin(tab: UUID, profile: UUID) -> Request? {
        guard active[tab] == nil else { return nil }
        let request = Request(tab: tab, profile: profile, generation: UUID())
        active[tab] = request
        return request
    }

    package mutating func discard(_ tab: UUID) {
        if active[tab] != nil { discarded.insert(tab) }
    }

    package mutating func finish(_ request: Request, visible: Bool) -> Completion {
        guard active[request.tab] == request else { return .obsolete }
        active[request.tab] = nil
        return discarded.remove(request.tab) != nil && !visible ? .discard : .install
    }
}

package struct PageNavigationSnapshot {
    let url: URL?
    let committedURL: URL?
    let title: String
    let favicon: Data?
    let muted: Bool
    let loading: Bool
    let failed: Bool
    let history: TabNavigation?

    package init(
        url: URL?, committedURL: URL?, title: String, favicon: Data?, muted: Bool, loading: Bool, failed: Bool,
        history: TabNavigation?
    ) {
        self.url = url
        self.committedURL = committedURL
        self.title = title
        self.favicon = favicon
        self.muted = muted
        self.loading = loading
        self.failed = failed
        self.history = history
    }
}

package enum TabNavigationAction: Equatable {
    case load(binding: UUID?), replace(binding: UUID)
}

// A tab-backed document PiP remains interactive even while its opener is
// hidden. Select the child directly so the call never becomes visible first.
package enum RendererTabPresentation: Int32 {
    case background = 0
    case foreground = 1
    case pictureInPicture = 2

    package init(foreground: Bool, fromPictureInPicture: Bool, hasTabOpener: Bool) {
        if fromPictureInPicture && hasTabOpener {
            self = .pictureInPicture
        } else {
            self = foreground ? .foreground : .background
        }
    }

    package var selectsTab: Bool { self != .background }
}

package enum RendererTabAdoption: Equatable {
    case duplicate, rejected, adopted(spaceID: UUID)
}

package struct CreatedPage {
    package let tab: AvenTab
    let fallbackProfile: UUID
    let binding: UUID?

    package var profile: UUID { binding ?? fallbackProfile }
    package var replacementBinding: UUID? { binding ?? tab.profileID }
    package var isWebLink: Bool { tab.pendingWebNavigation == true }
    package var changesBinding: Bool { binding != nil && binding != tab.profileID }
}

extension Workspace {
    package func navigationAction(
        tab id: UUID, to url: URL, originatingProfile: UUID?, isPrivate: Bool
    ) -> TabNavigationAction? {
        guard let current = profile(forTab: id), let position = tabLocation(id) else { return nil }
        let tab = spaces[position.space].tabs[position.tab]
        guard tab.folioID == nil else { return nil }
        if tab.isSharedEssential || tab.liveItem != nil || tab.keepsSourceProfile == true {
            return .load(binding: nil)
        }
        if protectedSpace(forProfile: current) != nil { return .load(binding: nil) }
        let binding = websiteProfile(for: url, isPrivate: isPrivate)
        if let binding, binding != (originatingProfile ?? current) { return .replace(binding: binding) }
        return .load(binding: binding)
    }

    package func redirectProfile(for url: URL, originatingProfile: UUID, isPrivate: Bool) -> UUID? {
        guard protectedSpace(forProfile: originatingProfile) == nil,
            let target = websiteProfile(for: url, isPrivate: isPrivate), target != originatingProfile else {
            return nil
        }
        return target
    }

    package mutating func appendNavigationTab(_ url: URL, profileID: UUID?, inSpace index: Int) -> UUID {
        var tab = AvenTab(url: url, title: url.host ?? "New Tab")
        tab.profileID = navigationProfile(profileID, inSpace: index)
        spaces[index].tabs.append(tab)
        return tab.id
    }

    package mutating func prepareNavigation(
        tab id: UUID, url: URL, binding: UUID?, updatesURL: Bool, visitedAt: Date
    ) {
        guard let position = tabLocation(id), spaces[position.space].tabs[position.tab].folioID == nil else { return }
        if let binding { spaces[position.space].tabs[position.tab].profileID = navigationProfile(binding, inSpace: position.space) }
        if updatesURL { spaces[position.space].tabs[position.tab].url = url }
        spaces[position.space].tabs[position.tab].pendingWebNavigation = nil
        spaces[position.space].tabs[position.tab].lastVisitedAt = visitedAt
    }

    package mutating func replaceNavigationTab(
        _ id: UUID, url: URL, profile: UUID?, webLink: Bool, visitedAt: Date
    ) -> AvenTab? {
        guard let position = tabLocation(id) else { return nil }
        var tab = spaces[position.space].tabs[position.tab]
        guard tab.folioID == nil, !tab.isSharedEssential || profile == nil else { return nil }
        tab.id = UUID()
        tab.pendingWebNavigation = webLink ? true : nil
        tab.profileID = navigationProfile(profile, inSpace: position.space)
        tab.url = url
        tab.title = url.host ?? "New Tab"
        tab.faviconData = nil
        tab.lastVisitedAt = visitedAt
        let pinnedOrder = spaces[position.space].pinnedOrder
        let nested = spaces[position.space].nestedOrder
        spaces[position.space].tabs[position.tab] = tab
        spaces[position.space].nestedOrder = nested?.map { $0 == .tab(id) ? .tab(tab.id) : $0 }
        spaces[position.space].pinnedOrder = pinnedOrder?.map { $0 == .tab(id) ? .tab(tab.id) : $0 }
        spaces[position.space].replaceSplitTab(id, with: tab.id)
        if spaces[position.space].selectedTabID == id { spaces[position.space].selectedTabID = tab.id }
        tabNavigation?.removeValue(forKey: id)
        webKitNavigation?.removeValue(forKey: id)
        return tab
    }

    package func createdPage(for id: UUID, isPrivate: Bool) -> CreatedPage? {
        guard let position = tabLocation(id) else { return nil }
        let space = spaces[position.space]
        let tab = space.tabs[position.tab]
        guard tab.folioID == nil else { return nil }
        return CreatedPage(
            tab: tab,
            fallbackProfile: space.protection == nil && tab.liveItem == nil
                ? tab.profileID ?? space.profileID : space.profileID,
            binding: space.protection == nil && tab.liveItem == nil && !tab.isSharedEssential
                && tab.keepsSourceProfile != true
                ? websiteProfile(for: tab.url, isPrivate: isPrivate) : nil)
    }

    package mutating func acceptPageBinding(_ page: CreatedPage) {
        guard let binding = page.binding, let position = tabLocation(page.tab.id),
            navigationProfile(binding, inSpace: position.space) == binding
        else { return }
        spaces[position.space].tabs[position.tab].profileID = binding
        if page.profile != page.fallbackProfile {
            spaces[position.space].tabs[position.tab].faviconData = nil
            spaces[position.space].tabs[position.tab].title = page.tab.url.host ?? "New Tab"
            tabNavigation?.removeValue(forKey: page.tab.id)
            webKitNavigation?.removeValue(forKey: page.tab.id)
        }
    }

    package func restorableHistory(for tab: AvenTab, isPrivate: Bool, restoreSession: Bool) -> TabNavigation? {
        guard !isPrivate, restoreSession, let history = tabNavigation?[tab.id], history.matches(tab.url) else {
            return nil
        }
        return history
    }

    package mutating func updateNavigation(
        tab id: UUID, from snapshot: PageNavigationSnapshot, isPrivate: Bool, restoreSession: Bool
    ) -> Bool {
        guard let position = tabLocation(id) else { return false }
        var tab = spaces[position.space].tabs[position.tab]
        guard tab.folioID == nil else { return false }
        let original = tab
        if (tab.muted ?? false) != snapshot.muted { tab.muted = snapshot.muted }
        if let favicon = snapshot.favicon { tab.faviconData = favicon }
        if !snapshot.title.isEmpty { tab.title = snapshot.title }
        let pendingWebNavigation = tab.pendingWebNavigation == true
        let committed =
            !snapshot.loading && !snapshot.failed && snapshot.url == snapshot.committedURL
            && snapshot.committedURL.flatMap(WebsiteProfile.host(of:)) != nil
        if pendingWebNavigation && committed { tab.pendingWebNavigation = nil }
        if let url = snapshot.url, NavigationInput.isAllowed(url), tab.url != url, !pendingWebNavigation || committed {
            tab.url = url
        }
        if !snapshot.loading, !tab.isSharedEssential, let url = snapshot.url, tab.profileID == nil,
            let binding = websiteProfile(for: url, isPrivate: isPrivate), spaces[position.space].profileID == binding
        {
            tab.profileID = binding
        }
        let updatedTab = tab != original
        if updatedTab { spaces[position.space].tabs[position.tab] = tab }
        guard !isPrivate, restoreSession, !snapshot.loading, let url = snapshot.url else { return updatedTab }
        let matching = snapshot.history.flatMap { $0.matches(url) ? $0 : nil }
        guard tabNavigation?[id] != matching else { return updatedTab }
        if let matching {
            if tabNavigation == nil { tabNavigation = [:] }
            tabNavigation?[id] = matching
        } else {
            tabNavigation?.removeValue(forKey: id)
        }
        return true
    }

    package mutating func adoptRendererTab(
        _ id: UUID, opener: UUID?, profile: UUID?, url: URL?, title: String
    ) -> RendererTabAdoption {
        if tabLocation(id) != nil { return .duplicate }
        guard let opener, let profile, self.profile(forTab: opener) == profile, let position = tabLocation(opener)
        else { return .rejected }
        let address = url.flatMap { NavigationInput.isAllowed($0) ? $0 : nil } ?? URL(string: "about:blank")!
        var tab = AvenTab(id: id, url: address, title: title.isEmpty ? "New Tab" : title)
        tab.profileID = spaces[position.space].tabs[position.tab].profileID
        spaces[position.space].insertConnectedTab(tab, after: position.tab)
        return .adopted(spaceID: spaces[position.space].id)
    }
}
