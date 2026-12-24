import Foundation

public enum LinkPresentation: Equatable { case glance, quickView }

public enum AuxiliarySessionKind {
    case glance(source: UUID?), quickView(source: UUID?)

    package var isQuickView: Bool {
        if case .quickView = self { return true }
        return false
    }

    package var sourceID: UUID? {
        switch self {
        case .glance(let source), .quickView(let source): return source
        }
    }

    // The engine must be able to retarget the original navigation without replaying it.
    package func reusesNewTabLink(_ url: URL, modified: Bool) -> Bool {
        guard isQuickView, !modified, url.host != nil else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    package func owner(of sessionID: UUID) -> UUID? { isQuickView ? sourceID : sessionID }
}

package enum AuxiliaryBrowsing {
    package enum ExternalDestination {
        case space(UUID), glance
    }

    package enum Open {
        case unavailable, existing(UUID), create(GlanceRecord)
    }

    package enum Promotion {
        case animate, reload, adopt
    }

    package enum Escape {
        case ignore, highlight, close
    }

    // The caller supplies its eligible site binding. Protected destinations
    // always use their own profile, even when the public site has a binding.
    package static func destination(
        in space: AvenSpace, websiteProfile: UUID?
    ) -> (profile: UUID, binding: UUID?) {
        let binding = space.protection == nil ? websiteProfile : nil
        return (binding ?? space.profileID, binding)
    }

    package static func promotion(
        sourceProfile: UUID, destinationProfile: UUID, isQuickView: Bool, isMaximized: Bool
    ) -> Promotion {
        if sourceProfile != destinationProfile { return .reload }
        if isQuickView && !isMaximized { return .animate }
        return .adopt
    }

    package static func escape(eligible: Bool, highlighted: Bool, rendererUnhandled: Bool) -> Escape {
        guard eligible else { return .ignore }
        return highlighted || rendererUnhandled ? .close : .highlight
    }
}

extension BrowserPreferences {
    package func linkPresentation(
        _ url: URL, openerPinned: Bool, openerEssential: Bool = false,
        glanceChord: Bool, shiftOnly: Bool, noModifiers: Bool,
        fromContextMenu: Bool, opensNewPage: Bool
    ) -> LinkPresentation? {
        guard !fromContextMenu, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            return nil
        }
        if glanceModifierClick && glanceChord { return .glance }
        if quickViewShiftClick && shiftOnly { return .quickView }
        if openerEssential && opensNewPage { return .quickView }
        if quickViewPinnedLinks && openerPinned && opensNewPage && noModifiers { return .quickView }
        return nil
    }
}

extension Workspace {
    package func externalDestination(
        for url: URL, glanceChord: Bool, currentSpace: UUID? = nil
    ) -> AuxiliaryBrowsing.ExternalDestination {
        if let target = trafficSpace(for: url) { return .space(target.id) }
        let preferences = self.preferences ?? BrowserPreferences()
        if preferences.externalLinksInGlance || (preferences.glanceModifierClick && glanceChord) { return .glance }
        let configured = preferences.defaultLinkSpaceID.flatMap(spaceIndex).map { spaces[$0].id }
        let current = currentSpace.flatMap(spaceIndex).map { spaces[$0].id }
        return .space(configured ?? current ?? selectedSpaceID)
    }

    package func auxiliaryOpen(
        _ url: URL?, profileID: UUID?, quickView: Bool, isPrivate: Bool, onboarding: Bool, webLink: Bool,
        existingGlances: [GlanceRecord]
    ) -> AuxiliaryBrowsing.Open {
        guard !onboarding, !isPrivate || quickView, let selected = spaceIndex(selectedSpaceID) else {
            return .unavailable
        }
        let url = url ?? URL(string: "about:blank")!
        guard NavigationInput.isAllowed(url) else { return .unavailable }
        let origin = profileID ?? spaces[selected].profileID
        let profile = protectedSpace(forProfile: origin) == nil
            ? websiteProfile(for: url, isPrivate: isPrivate) ?? origin : origin
        if !quickView, url.absoluteString != "about:blank",
            let existing = existingGlances.first(where: { $0.profileID == profile && $0.url == url })
        {
            return .existing(existing.id)
        }
        var record = GlanceRecord(url: url, title: url.host ?? "Glance", profileID: profile)
        record.pendingWebNavigation = webLink ? true : nil
        return .create(record)
    }

    package func maximizeDestination(for record: GlanceRecord, isPrivate: Bool) -> AvenSpace? {
        guard let index = spaceIndex(selectedSpaceID) else { return nil }
        let selected = spaces[index]
        if websiteProfile(for: record.url, isPrivate: isPrivate) == record.profileID
            || selected.profileID == record.profileID
        {
            return selected
        }
        return spaces.first { $0.profileID == record.profileID }
    }

    package func auxiliaryDestinationProfile(for url: URL, inSpace id: UUID, isPrivate: Bool) -> UUID? {
        guard let index = spaceIndex(id) else { return nil }
        let destination = AuxiliaryBrowsing.destination(
            in: spaces[index], websiteProfile: websiteProfile(for: url, isPrivate: isPrivate))
        return canUseProfile(destination.profile, inSpace: id) ? destination.profile : nil
    }

    package func canSplitQuickView(
        from source: UUID, url: URL?, profile: UUID, isPrivate: Bool
    ) -> Bool {
        guard let index = spaceIndex(selectedSpaceID), let url, NavigationInput.isAllowed(url),
            auxiliaryDestinationProfile(for: url, inSpace: selectedSpaceID, isPrivate: isPrivate) == profile
        else { return false }
        let space = spaces[index]
        return space.selectedTabID == source && space.tabs.contains { $0.id == source }
            && space.visibleTabIDs.count < SplitLayout.limit
    }

    package mutating func adoptAuxiliaryTab(
        _ tabID: UUID, url: URL?, title: String, profile: UUID, inSpace id: UUID, isPrivate: Bool, visitedAt: Date,
        splitSource: UUID? = nil
    ) -> Bool {
        guard let index = spaceIndex(id), tabLocation(tabID) == nil, canUseProfile(profile, inSpace: id)
        else { return false }
        if let splitSource {
            guard id == selectedSpaceID,
                canSplitQuickView(from: splitSource, url: url, profile: profile, isPrivate: isPrivate)
            else { return false }
        }
        let url = url.flatMap { NavigationInput.isAllowed($0) ? $0 : nil } ?? URL(string: "about:blank")!
        let destination = AuxiliaryBrowsing.destination(
            in: spaces[index], websiteProfile: websiteProfile(for: url, isPrivate: isPrivate))
        guard profile == destination.profile else { return false }
        var tab = AvenTab(id: tabID, url: url, title: title)
        tab.lastVisitedAt = visitedAt
        tab.profileID = destination.binding
        var space = spaces[index]
        space.tabs.append(tab)
        if let splitSource {
            let ids = space.visibleTabIDs + [tabID]
            guard space.applySplit(ids, layout: .automatic(tileCount: ids.count), focus: tabID, beside: splitSource)
            else { return false }
            space.prunePinnedOrder()
        }
        spaces[index] = space
        glances?.removeAll { $0.id == tabID }
        return true
    }

    package mutating func saveGlance(_ record: GlanceRecord) -> Bool {
        guard profiles.contains(where: { $0.id == record.profileID }), NavigationInput.isAllowed(record.url)
        else { return false }
        if glances == nil { glances = [] }
        if let index = glances?.firstIndex(where: { $0.id == record.id }) {
            glances?[index] = record
        } else {
            glances?.append(record)
        }
        return true
    }

    package mutating func removeGlance(_ id: UUID, archive: Bool) -> Bool {
        guard let record = glances?.first(where: { $0.id == id }) else { return false }
        if archive, record.url.absoluteString != "about:blank" {
            if archivedTabs == nil { archivedTabs = [] }
            archivedTabs?.append(
                ArchivedTab(
                    tab: AvenTab(url: record.url, title: record.title), spaceID: selectedSpaceID,
                    profileID: record.profileID))
        }
        glances?.removeAll { $0.id == id }
        return true
    }
}

extension GlanceRecord {
    package func resolved(profile: UUID?) -> GlanceRecord {
        guard let profile, profile != profileID else { return self }
        var record = self
        record.profileID = profile
        record.title = url.host ?? "Glance"
        return record
    }

    package mutating func pageChanged(url: URL?, title: String, committedURL: URL?, loading: Bool, failed: Bool) {
        let pending = pendingWebNavigation == true
        if let url, NavigationInput.isAllowed(url),
            !pending || (!loading && !failed && committedURL == url && WebsiteProfile.host(of: url) != nil)
        {
            self.url = url
            pendingWebNavigation = nil
        }
        if !title.isEmpty { self.title = title }
    }

    package func shouldRestore(now: Date, hours: Int, restoreSession: Bool) -> Bool {
        restoreSession && !isInactive(now: now, hours: hours)
    }

    package func isInactive(now: Date, hours: Int) -> Bool {
        hours > 0 && now.timeIntervalSince(updatedAt) > Double(hours) * 3600
    }

    package func shouldArchive(
        now: Date, hours: Int, quickView: Bool, keyWindow: Bool, audible: Bool, meeting: Bool,
        pictureInPicture: Bool, requiresConfirmation: Bool
    ) -> Bool {
        !quickView && !keyWindow && !audible && !meeting && !pictureInPicture && !requiresConfirmation
            && isInactive(now: now, hours: hours)
    }
}

package struct HoverPreviewTarget: Equatable {
    package let tab: UUID
    package let url: URL

    package init?(tab: UUID, url: URL?, overSource: Bool) {
        guard overSource, let url, WebsiteProfile.host(of: url) != nil else { return nil }
        self.tab = tab
        self.url = url
    }

    package static func canFollowRedirect(assignedProfile: UUID?, requestedProfile: UUID, canReopen: Bool) -> Bool {
        canReopen && assignedProfile == requestedProfile
    }
}
