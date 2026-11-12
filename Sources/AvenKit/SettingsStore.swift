import AppKit
import AvenBridge

public enum LinkPresentation: Equatable { case glance, quickView }

public enum ExtensionPage: String {
    case webStore = "https://chromewebstore.google.com/"
    case manager = "chrome://extensions"
    case shortcuts = "chrome://extensions/shortcuts"
}

extension AvenStore {
    public func makeDefaultBrowser() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "https") {
            [weak self] failure in
            if let failure {
                Task { @MainActor in self?.error = failure.localizedDescription }
            } else {
                NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http") {
                    [weak self] failure in
                    if let failure { Task { @MainActor in self?.error = failure.localizedDescription } }
                }
            }
        }
    }
    public var preferences: BrowserPreferences { workspace.preferences ?? BrowserPreferences() }
    public func updatePreferences(_ change: (inout BrowserPreferences) -> Void) {
        var next = preferences; change(&next)
        guard [0, 1, 6, 12, 24, 168, 720].contains(next.glanceArchiveHours),
            next.grain.isFinite, (0...1).contains(next.grain),
            Set(next.siteTransparencyRules.map(\.host)).count == next.siteTransparencyRules.count,
            next.siteTransparencyRules.allSatisfy({
                SiteTransparencyRule.normalizedHost($0.host) == $0.host && $0.hasValidContent
            }),
            Set(next.contentBlocking.exceptions.map(\.host)).count == next.contentBlocking.exceptions.count,
            next.contentBlocking.exceptions.allSatisfy({
                SiteBlockingException.normalizedHost($0.host) == $0.host && ($0.allowAds || $0.allowTrackers)
            }),
            ["ivory", "cobalt", "midnight", "ember"].contains(next.icon),
            next.trafficRules.allSatisfy({ rule in
                !rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && workspace.spaces.contains(where: { $0.id == rule.spaceID })
            })
        else { return }
        let transparencyChanged =
            next.transparentWebContent != preferences.transparentWebContent
            || next.siteTransparencyRules != preferences.siteTransparencyRules
        let contentBlockingChanged = next.contentBlocking != preferences.contentBlocking
        let styleUpdateScheduleChanged = next.automaticSiteStyleUpdates != preferences.automaticSiteStyleUpdates
        if !next.restoreSession { workspace.tabNavigation = nil }
        workspace.preferences = next; persist()
        if transparencyChanged { refreshTransparency() }
        if contentBlockingChanged { refreshContentBlocking() }
        if styleUpdateScheduleChanged, !isPrivate, engine != nil {
            if next.automaticSiteStyleUpdates { styleUpdates.start() } else { styleUpdates.stop() }
        }
    }
    public func profilePreferences(_ id: UUID) -> ProfilePreferences {
        workspace.profiles.first { $0.id == id }?.preferences ?? ProfilePreferences()
    }
    public func updateProfilePreferences(_ id: UUID, _ change: (inout ProfilePreferences) -> Void) {
        guard let index = workspace.profiles.firstIndex(where: { $0.id == id }) else { return }
        var next = profilePreferences(id); change(&next)
        guard [0, 12, 24, 168, 720].contains(next.archiveHours),
            let document = URL(string: next.newDocument), document.scheme == "https", document.host != nil
        else { return }
        workspace.profiles[index].preferences = next; persist()
    }
    public func createProfile(_ name: String, icon: String? = nil) -> UUID? {
        guard !isPrivate else { return nil }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, icon == nil || icon?.count == 1 else { return nil }
        let profile = AvenProfile(name: name, icon: icon)
        workspace.profiles.append(profile)
        engine?.observeDownloads(forProfiles: [profile.id.uuidString]); refreshProfileSettings(profile.id); persist()
        return profile.id
    }
    public func renameProfile(_ id: UUID, name: String) {
        editProfile(id, name: name, icon: workspace.profiles.first { $0.id == id }?.icon)
    }
    public func editProfile(_ id: UUID, name: String, icon: String?) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, icon == nil || icon?.count == 1,
            let index = workspace.profiles.firstIndex(where: { $0.id == id })
        else { return }
        workspace.profiles[index].name = name
        workspace.profiles[index].icon = icon
        persist()
    }
    public func removeProfile(_ id: UUID) -> Bool {
        guard !profilesImporting.contains(id), workspace.profiles.count > 1,
            !workspace.spaces.contains(where: { $0.profileID == id }),
            !workspace.spaces.contains(where: { $0.tabs.contains { $0.profileID == id } }),
            !(workspace.glances ?? []).contains(where: { $0.profileID == id }),
            !(workspace.archivedTabs ?? []).contains(where: { $0.profileID == id })
        else { return false }
        workspace.profiles.removeAll { $0.id == id }
        workspace.websiteProfiles = workspace.websiteProfiles?.filter { $0.value != id }
        if workspace.websiteProfiles?.isEmpty == true { workspace.websiteProfiles = nil }
        persist()
        return true
    }
    public func openSettingsPage(_ address: String, profileID: UUID) {
        guard address.hasPrefix("chrome://"), let url = URL(string: address) else { return }
        openProfileURL(url, profileID: profileID)
    }
    public func clearArchivedTabs(for profileID: UUID) {
        guard !isPrivate, workspace.profiles.contains(where: { $0.id == profileID }),
            let archive = workspace.archivedTabs
        else { return }
        let retained = archive.filter { $0.profileID != profileID }
        guard retained.count < archive.count else { return }
        workspace.archivedTabs = retained.isEmpty ? nil : retained
        pruneSavedNavigation()
        persist()
    }
    public func openProfileURL(_ url: URL, profileID: UUID) {
        guard NavigationInput.isAllowed(url), workspace.profiles.contains(where: { $0.id == profileID }) else { return }
        if let space = workspace.spaces.first(where: { $0.profileID == profileID }) {
            selectSpace(space.id)
        } else {
            addSpace(name: workspace.profiles.first { $0.id == profileID }!.name, profileID: profileID)
        }
        librarySection = nil; commandBarEditsCurrentTab = false; navigate(url.absoluteString); focusBrowser()
    }
    public func openExtensionPage(_ page: ExtensionPage, profileID: UUID? = nil) {
        let profileID = profileID ?? selectedProfileID
        guard !isPrivate, workspace.profiles.contains(where: { $0.id == profileID }),
            let url = URL(string: page.rawValue)
        else { return }
        librarySection = nil
        commandBarEditsCurrentTab = false
        commandBarPresented = false
        openTab(url, profileID: profileID)
        focusBrowser()
    }
    public func search(_ query: String, provider: SearchProvider? = nil, addingSplit: Bool = false) {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let url: URL
        if let provider {
            guard let address = provider.url(for: query) else { return }
            url = address
        } else {
            url =
                engine?.searchURL(for: query, profile: commandProfileID.uuidString)
                ?? profilePreferences(commandProfileID).searchEngine.url(query)
        }
        navigate(url.absoluteString, addingSplit: addingSplit)
    }
    public func linkPresentation(
        _ url: URL, opener id: UUID, modifiers: NSEvent.ModifierFlags, fromContextMenu: Bool = false,
        opensNewPage: Bool = false
    ) -> LinkPresentation? {
        guard !fromContextMenu, ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            return nil
        }
        let flags = modifiers.intersection(ShortcutBinding.modifierMask)
        if preferences.glanceModifierClick && flags.isSuperset(of: [.command, .option]) { return .glance }
        if preferences.quickViewShiftClick && flags == .shift { return .quickView }
        if preferences.quickViewPinnedLinks, let tab = tab(id), tab.pinned, opensNewPage, flags.isEmpty {
            return .quickView
        }
        return nil
    }
    public func trafficSpace(for url: URL) -> AvenSpace? {
        for rule in preferences.trafficRules where rule.matches(url) {
            if let space = workspace.spaces.first(where: { $0.id == rule.spaceID }) { return space }
        }
        return nil
    }
    public func openURL(_ url: URL, inSpace id: UUID) {
        guard NavigationInput.isAllowed(url), workspace.spaces.contains(where: { $0.id == id }) else { return }
        selectSpace(id); librarySection = nil; commandBarEditsCurrentTab = false; navigate(url.absoluteString)
    }
    public func adoptPage(_ page: AVPage, profileID: UUID, inSpace id: UUID) -> Bool {
        guard let si = workspace.spaces.firstIndex(where: { $0.id == id }),
            let tabID = UUID(uuidString: page.identifier), tab(tabID) == nil
        else { return false }
        let url = page.url.flatMap { NavigationInput.isAllowed($0) ? $0 : nil } ?? URL(string: "about:blank")!
        let binding = websiteProfile(for: url)
        guard profileID == (binding ?? workspace.spaces[si].profileID) else { return false }
        var tab = AvenTab(id: tabID, url: url, title: page.title); tab.lastVisitedAt = Date()
        tab.profileID = binding
        workspace.glances?.removeAll { $0.id == tabID }
        workspace.spaces[si].tabs.append(tab); pages[tabID] = page
        librarySection = nil; selectTab(tabID); return true
    }
    public func saveGlance(_ record: GlanceRecord) {
        guard workspace.profiles.contains(where: { $0.id == record.profileID }), NavigationInput.isAllowed(record.url)
        else { return }
        if workspace.glances == nil { workspace.glances = [] }
        if let index = workspace.glances?.firstIndex(where: { $0.id == record.id }) {
            workspace.glances?[index] = record
        } else {
            workspace.glances?.append(record)
        }
        persist()
    }
    public func removeGlance(_ id: UUID, archive: Bool) {
        guard let record = workspace.glances?.first(where: { $0.id == id }) else { return }
        if archive, record.url.absoluteString != "about:blank" {
            if workspace.archivedTabs == nil { workspace.archivedTabs = [] }
            workspace.archivedTabs?.append(
                ArchivedTab(
                    tab: AvenTab(url: record.url, title: record.title), spaceID: space.id, profileID: record.profileID))
        }
        workspace.glances?.removeAll { $0.id == id }; persist()
    }
    public func archiveInactiveTabs(now: Date = Date()) {
        let candidates = workspace.spaces.flatMap { space -> [AvenTab] in
            return space.tabs.filter {
                let hours = profilePreferences($0.profileID ?? space.profileID).archiveHours
                return hours > 0 && !$0.pinned && $0.id != space.selectedTabID && space.split(containing: $0.id) == nil
                    && regularWindows?.isSelected($0.id) != true
                    && now.timeIntervalSince($0.lastVisitedAt ?? now) >= Double(hours) * 3600
                    && pages[$0.id]?.audible != true
                    && pages[$0.id]?.meeting != true && pages[$0.id]?.pictureInPicture != true
            }
        }
        for tab in candidates {
            // Leave pages with unload handlers alone rather than interrupting with a periodic prompt.
            if pages[tab.id]?.requiresCloseConfirmation != true { finishClosing(tab) }
        }
    }
}
