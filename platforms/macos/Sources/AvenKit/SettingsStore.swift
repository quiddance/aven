import AppKit
import AvenBridge
import AvenCore

public typealias LinkPresentation = AvenCore.LinkPresentation

public enum ExtensionPage: String {
    case webStore = "https://chromewebstore.google.com/"
    case manager = "chrome://extensions"
    case shortcuts = "chrome://extensions/shortcuts"
}

extension AvenStore {
    package var settingsWindowID: UUID { sessionWindowID }

    package func browserSettingsSource(_ id: UUID?) -> AvenStore? {
        guard let id, id != sessionWindowID else { return isShutDown ? nil : self }
        return regularWindows?.settingsSource(id)
    }

    package var canToggleSharedEssentials: Bool {
        !isShutDown && !isPrivate && !isTabWindow && space.protection == nil
            && (workspace.sharesEssentials || workspace.canShareEssentials(in: space.id))
    }

    package func setSharedEssentials(_ enabled: Bool) {
        guard canToggleSharedEssentials, enabled != workspace.sharesEssentials else { return }
        updatePreferences { $0.shareEssentials = enabled }
    }

    public func makeDefaultBrowser() { makeDefaultBrowser(completion: nil) }
    public func makeDefaultBrowser(completion: (@MainActor @Sendable (Bool) -> Void)?) {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "https") {
            [weak self] failure in
            if let failure {
                Task { @MainActor in
                    self?.error = failure.localizedDescription; completion?(false)
                }
            } else {
                NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http") {
                    [weak self] failure in
                    Task { @MainActor in
                        if let failure { self?.error = failure.localizedDescription }
                        completion?(failure == nil)
                    }
                }
            }
        }
    }
    public var preferences: BrowserPreferences { workspace.preferences ?? BrowserPreferences() }
    public func updatePreferences(_ change: (inout BrowserPreferences) -> Void) {
        var updated = workspace
        guard let effects = updated.updateBrowserPreferences(change) else { return }
        workspace = updated
        persist()
        if effects.transparencyChanged { refreshTransparency() }
        if effects.contentBlockingChanged { refreshContentBlocking() }
        if let automaticStyles = effects.automaticStyles, !isPrivate, engine != nil {
            if automaticStyles { styleUpdates.start() } else { styleUpdates.stop() }
        }
    }
    public func profilePreferences(_ id: UUID) -> ProfilePreferences {
        guard isProfileAccessible(id) else { return ProfilePreferences() }
        return workspace.profiles.first { $0.id == id }?.preferences ?? ProfilePreferences()
    }
    public func updateProfilePreferences(_ id: UUID, _ change: (inout ProfilePreferences) -> Void) {
        guard isProfileAccessible(id) else { return }
        var updated = workspace
        guard updated.updateProfilePreferences(id, change) else { return }
        workspace = updated
        persist()
    }
    public func createProfile(_ name: String, icon: String? = nil) -> UUID? {
        guard let profile = applyWorkspace({ $0.addProfile(name: name, icon: icon, isPrivate: isPrivate) })
        else { return nil }
        engineOwner.observeProfileIfNeeded(profile.id)
        persist()
        return profile.id
    }
    public func renameProfile(_ id: UUID, name: String) {
        editProfile(id, name: name, icon: workspace.profiles.first { $0.id == id }?.icon)
    }
    public func editProfile(_ id: UUID, name: String, icon: String?) {
        guard isProfileAccessible(id) else { return }
        if applyWorkspace({ $0.editProfile(id, name: name, icon: icon) }) { persist() }
    }
    public func removeProfile(_ id: UUID) -> Bool {
        let importing = engineOwner.profilesImporting.contains(id)
        var updated = workspace
        guard updated.removeProfile(id, isImporting: importing) else {
            error = "Reassign this profile’s Spaces and remove its tabs, archived tabs, and Glance windows first."
            return false
        }
        do {
            try siteScripts.removeProfile(id)
        } catch {
            self.error = "Couldn’t delete this profile’s site scripts. The profile was kept."
            return false
        }
        workspace = updated
        persist()
        return true
    }
    package func openCommandSettings(_ address: String, profile: UUID) {
        guard !isPrivate, profile == commandProfileID, isProfileAccessible(profile),
            let url = URL(string: address), url.scheme == "chrome", url.host == "settings",
            url.user == nil, url.password == nil, url.port == nil
        else { return }
        librarySection = nil
        commandBarEditsCurrentTab = false
        commandBarPresented = false
        openTab(url, profileID: profile == space.profileID ? nil : profile)
        focusBrowser()
    }

    public func openSettingsPage(_ address: String, profileID: UUID) {
        guard address.hasPrefix("chrome://"), let url = URL(string: address) else { return }
        openProfileURL(url, profileID: profileID)
    }
    public func openSiteSettings(forTab id: UUID) {
        guard let tab = tab(id), let profile = profile(forTab: id),
            let url = PageActionPresentation.siteSettingsURL(for: tab.url)
        else { return }
        librarySection = nil
        commandBarEditsCurrentTab = false
        commandBarPresented = false
        openTab(url, profileID: profile == space.profileID ? nil : profile)
        focusBrowser()
    }
    public func clearArchivedTabs(for profileID: UUID) {
        guard !isPrivate, isProfileAccessible(profileID), workspace.profiles.contains(where: { $0.id == profileID }),
            let archive = workspace.archivedTabs
        else { return }
        guard archive.contains(where: { $0.profileID == profileID }) else { return }
        workspace.clearArchivedTabs(profile: profileID)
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
        let flags = modifiers.intersection(ShortcutBinding.modifierMask)
        return preferences.linkPresentation(
            url, openerPinned: tab(id)?.pinned == true, openerEssential: tab(id)?.isEssential == true,
            glanceChord: flags.isSuperset(of: [.command, .option]),
            shiftOnly: flags == .shift, noModifiers: flags.isEmpty, fromContextMenu: fromContextMenu,
            opensNewPage: opensNewPage)
    }
    public func trafficSpace(for url: URL) -> AvenSpace? {
        workspace.trafficSpace(for: url)
    }
    public func openURL(_ url: URL, inSpace id: UUID) {
        guard NavigationInput.isAllowed(url), workspace.spaces.contains(where: { $0.id == id }) else { return }
        selectSpace(id); librarySection = nil; commandBarEditsCurrentTab = false; navigate(url.absoluteString)
    }
    public func adoptPage(
        _ page: AVPage, profileID: UUID, inSpace id: UUID, splitSource: UUID? = nil
    ) -> Bool {
        guard !isSpaceLocked(id), isProfileAccessible(profileID), workspace.canUseProfile(profileID, inSpace: id),
            let tabID = UUID(uuidString: page.identifier),
            applyWorkspace({
                $0.adoptAuxiliaryTab(
                    tabID, url: page.url, title: page.title, profile: profileID, inSpace: id, isPrivate: isPrivate,
                    visitedAt: Date(), splitSource: splitSource)
            })
        else { return false }
        engineOwner.pages[tabID] = page
        librarySection = nil
        selectTab(tabID)
        return true
    }
    public func saveGlance(_ record: GlanceRecord) {
        if applyWorkspace({ $0.saveGlance(record) }) { persist() }
    }
    public func removeGlance(_ id: UUID, archive: Bool) {
        if applyWorkspace({ $0.removeGlance(id, archive: archive) }) { persist() }
    }
    public func archiveInactiveTabs(now: Date = Date()) {
        let candidates = workspace.archivableTabs(
            now: now, isSelected: { regularWindows?.isSelected($0) == true },
            hasProtectedMedia: { id in
                if let profile = workspace.profile(forTab: id), !isProfileAccessible(profile) { return true }
                let page = pages[id]
                return page is StreamingPage || page?.audible == true || page?.meeting == true
                    || page?.pictureInPicture == true
                    || page?.capturingCamera == true || page?.capturingMicrophone == true
            })
        var changed = false
        for tab in candidates {
            // Never open a periodic unload prompt. Each close still runs the
            // page teardown and session invalidation for that particular tab.
            guard !session.hasQuickView(for: tab.id), pages[tab.id]?.requiresCloseConfirmation != true,
                self.tab(tab.id) != nil
            else { continue }
            finishClosing(tab, refresh: false)
            changed = true
        }
        if changed {
            refreshWindowPages()
            persist(deferWrite: true)
        }
    }
}
