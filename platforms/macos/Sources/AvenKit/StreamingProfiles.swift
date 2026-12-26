import AvenBridge
import AvenCore
import WebKit

package struct PlaybackOption: Equatable {
    package let tab: UUID
    package let profile: UUID
    fileprivate let page: ObjectIdentifier
    fileprivate let document: String?
    package let url: URL
    package let host: String
    package let suggested: Bool
    package let playing: Bool
    package var automaticPrompt = false
    package let restriction: Restriction?

    package enum Restriction: Equatable {
        case loading, tab, storage, unavailable
        case network(SpaceNetworkPolicy.DirectRouteRestriction)
    }
}

extension AvenStore {
    package func canConfigureStreaming(_ profile: UUID) -> Bool {
        !isPrivate && engine?.connectReplicas != nil && isProfileAccessible(profile)
            && workspace.protectedSpace(forProfile: profile) == nil
            && workspace.profiles.contains { $0.id == profile }
    }

    package func clearPlaybackData(_ profile: UUID) async {
        guard canConfigureStreaming(profile) else { return }
        guard !engineOwner.pages.values.contains(where: { ($0 as? StreamingPage)?.profile == profile }) else {
            error = "Close this profile’s WebKit tabs before clearing site data."
            return
        }
        await localProfiles.clear(profile)
    }

    private func playbackRestriction(_ id: UUID, profile: UUID, url: URL) -> PlaybackOption.Restriction? {
        guard !isPrivate, !isShutDown, engine?.connectReplicas != nil,
            let space = space(containingTab: id), isProfileAccessible(profile)
        else { return .unavailable }
        guard localProfiles.removalTarget(profile) == nil, !localProfiles.clearing.contains(profile)
        else { return .storage }
        let network = spaceVPN.webKitRestriction(profile: profile, space: space.id)
        guard
            workspace.allowsStreaming(tab: id, profile: profile, url: url, isPrivate: isPrivate, direct: network == nil)
        else { return network.map(PlaybackOption.Restriction.network) ?? .tab }
        return nil
    }

    func playbackAllowed(_ id: UUID, profile: UUID, url: URL) -> Bool {
        playbackRestriction(id, profile: profile, url: url) == nil
    }

    package func playbackHost(_ id: UUID) -> String? { (pageForDisplay(id) as? StreamingPage)?.host }

    package func playbackCoverage(_ id: UUID) -> ProfileCookieSession.Coverage? {
        (pageForDisplay(id) as? StreamingPage)?.entryCoverage
    }

    package func playbackOriginal(_ id: UUID) -> URL? {
        guard selectedTab?.id == id, let page = pageForDisplay(id) as? StreamingPage,
            let url = page.entryURL, let current = tab(id)?.url, current != url,
            page.allows?(current) == true, StreamingRules.host(url) == page.host,
            playbackAllowed(id, profile: page.profile, url: url)
        else { return nil }
        return url
    }

    package func reopenPlaybackOriginal(_ id: UUID, url: URL) {
        guard playbackOriginal(id) == url else { return }
        engineOwner.returnToChromium(id, destination: url, original: true)
    }

    package func playbackOption(_ id: UUID) -> PlaybackOption? {
        guard !isPrivate, !isShutDown, selectedTab?.id == id, let profile = profile(forTab: id),
            let page = pageForDisplay(id), !page.accessLocked, !(page is StreamingPage)
        else { return nil }
        let load = pageLoad(for: id)
        // A visible destination can explain a pending navigation, but cannot authorize a switch.
        let visible = load?.url ?? page.url
        let committed = load?.committedURL ?? page.committedURL
        let loading = load?.loading == true || page.loading
        guard let url = page.url, let host = StreamingRules.host(url) else { return nil }
        let settled = !loading && visible == url && committed == url && page.committedURL == url
        let document = page.profileDocument
        let rules = localProfiles.rules(profile)
        let playing = page.mediaPlaying && page.mediaKind == .video
        let suggested =
            rules.suggestion(for: url, playing: playing) != nil
            && engineOwner.playbackSuggestions.shouldSuggest(profile: profile, host: host)
        var restriction = playbackRestriction(id, profile: profile, url: url)
        if restriction == nil && (!settled || document?.isEmpty != false) {
            restriction = loading ? .loading : .unavailable
        }
        return PlaybackOption(
            tab: id, profile: profile, page: ObjectIdentifier(page), document: document,
            url: url, host: host, suggested: suggested, playing: playing, restriction: restriction)
    }

    // A committed background player can start and pause before the tab finishes loading.
    func noteWorkingPlayback(_ id: UUID, page: AVPage) {
        guard let url = page.committedURL, page.url == url,
            let host = StreamingRules.playerHost(url), let profile = profile(forTab: id),
            engineOwner.playbackSuggestions.shouldSuggest(profile: profile, host: host),
            playbackAllowed(id, profile: profile, url: url)
        else { return }
        engineOwner.playbackSuggestions.acknowledge(profile: profile, host: host)
    }

    package func acknowledgePlayback(_ option: PlaybackOption) {
        engineOwner.playbackSuggestions.acknowledge(profile: option.profile, host: option.host)
    }

    package func canSwitch(_ option: PlaybackOption) -> Bool {
        guard option.restriction == nil, let current = playbackOption(option.tab) else { return false }
        if option.automaticPrompt,
            localProfiles.rules(current.profile).suggestion(for: current.url, playing: current.playing) == nil
        {
            return false
        }
        return current.restriction == nil && current.url == option.url && current.profile == option.profile
            && current.page == option.page && current.document == option.document
    }

    package func tryPlayback(_ option: PlaybackOption) {
        guard canSwitch(option), let page = pages[option.tab] else { return }
        confirmTabUnload(option.tab, page: page) { [weak self] in
            guard let self, canSwitch(option) else { return }
            if !engineOwner.installPlayback(option.tab, profile: option.profile, url: option.url) {
                error = "WebKit playback is unavailable. This tab is still in Chromium."
            }
        }
    }

    func automaticPlayback(_ id: UUID, profile: UUID, url: URL) -> Bool {
        !isPrivate && !localProfiles.clearing.contains(profile)
            && localProfiles.rules(profile).engine(for: url) == .webKit
            && playbackAllowed(id, profile: profile, url: url)
    }

    func beginAutomaticPlayback(_ id: UUID, from page: AVPage, profile: UUID, url: URL) -> Bool {
        guard automaticPlayback(id, profile: profile, url: url),
            (page as? StreamingPage)?.host != StreamingRules.host(url)
        else { return false }
        let source = page.committedURL
        confirmTabUnload(id, page: page) { [weak self, weak page] in
            guard let self, let page, pages[id] === page, page.committedURL == source,
                automaticPlayback(id, profile: profile, url: url)
            else { return }
            guard engineOwner.installPlayback(id, profile: profile, url: url) else {
                error = "WebKit playback is unavailable. Try opening this site in Chromium."
                return
            }
        }
        return true
    }

    private func permitsSession(_ profile: UUID, _ host: String) -> Bool {
        guard canConfigureStreaming(profile), !isShutDown,
            let url = URL(string: "https://" + host + "/"), StreamingRules.host(url) == host,
            workspace.redirectProfile(for: url, originatingProfile: profile, isPrivate: false) == nil
        else { return false }
        return spaceVPN.webKitRestriction(profile: profile) == nil
    }

    private func cookieSession(_ profile: UUID, _ host: String, store: WKWebsiteDataStore) -> ProfileCookieSession? {
        guard let engine else { return nil }
        return localProfiles.session(profile: profile, host: host, store: store, engine: engine) { [weak self] in
            self?.permitsSession(profile, host) == true
        }
    }

    func resumeCookieSessions() {
        guard self === engineOwner, !isPrivate, !isShutDown, engine?.connectReplicas != nil else { return }
        for profile in workspace.profiles.map(\.id) {
            for host in localProfiles.linkedSites(profile) where permitsSession(profile, host) {
                guard let store = localProfiles.existingStore(profile) else { continue }
                cookieSession(profile, host, store: store)?.synchronize { _ in }
            }
        }
    }

    package func allowNewSignIn(_ profile: UUID, host: String) {
        guard localProfiles.signedOutSites(profile).contains(host), permitsSession(profile, host),
            let store = localProfiles.existingStore(profile),
            let session = engineOwner.cookieSession(profile, host, store: store)
        else { return }
        session.synchronize(allowNewSignIn: true) { [weak self] success in
            if !success { self?.error = "Unable to confirm sign-out in both engines." }
        }
    }

    func installPlayback(_ id: UUID, profile: UUID, url: URL) -> Bool {
        guard self === engineOwner, let host = StreamingRules.host(url),
            playbackAllowed(id, profile: profile, url: url), let dataStore = localProfiles.dataStore(profile),
            let session = cookieSession(profile, host, store: dataStore)
        else { return false }
        let page = StreamingPage(id: id, profile: profile, host: host, dataStore: dataStore)
        page.session = session
        page.allows = { [weak self, weak page] address in
            guard let self, let page, pages[id] === page,
                StreamingRules.allowsNavigation(from: host, to: address)
            else { return false }
            return playbackAllowed(id, profile: profile, url: address)
        }
        page.changed = { [weak self, weak page] in
            guard let self, let page, pages[id] === page else { return }
            pageDidChange(id.uuidString)
        }
        page.leave = { [weak self, weak page] address in
            guard let self, let page, pages[id] === page else { return }
            returnToChromium(id, destination: address)
        }
        page.visit = { [weak self, weak page] visit, isTitleUpdate in
            guard let self, let page, pages[id] === page else { return }
            guard let address = URL(string: visit.url) else { return }
            engine?.profileSettings(profile.uuidString, changes: [:]) { [weak self] settings, failure in
                guard failure == nil, settings?["saveHistory"] as? Bool == true else { return }
                MainActor.assumeIsolated {
                    self?.storeVisit(
                        address, title: visit.title, time: visit.time, profile: profile, isTitleUpdate: isTitleUpdate)
                }
            }
        }
        if let previous = pages[id] {
            previous.setVisible(false)
            if !(previous is StreamingPage) {
                retiringChromiumPages.add(previous)
                engine?.closePage(previous.identifier)
            }
        }
        if let current = tab(id), current.url != url {
            workspace.prepareNavigation(
                tab: id, url: url, binding: current.profileID, updatesURL: true, visitedAt: Date())
            persist()
        }
        page.audioMuted = tab(id)?.muted ?? false
        pages[id] = page
        page.setVisible(pageShouldBeVisible(id))
        page.load(url)
        return true
    }

    package func returnToChromium(_ id: UUID, destination: URL? = nil) {
        if self !== engineOwner { engineOwner.returnToChromium(id, destination: destination); return }
        returnToChromium(id, destination: destination, original: false)
    }

    private func returnToChromium(_ id: UUID, destination: URL?, original: Bool) {
        guard let page = pages[id] as? StreamingPage, let session = page.session else { return }
        let revision = page.beginSwitch()
        session.synchronize { [weak self, weak page] success in
            guard let self, !isShutDown, let page, pages[id] === page, page.switchRevision == revision else { return }
            if original {
                guard let destination, page.entryURL == destination,
                    playbackAllowed(id, profile: page.profile, url: destination)
                else { return }
            }
            if !success { error = "Sign-in sharing paused. Check your account in Chromium." }
            finishReturn(id, destination: destination)
        }
    }

    private func finishReturn(_ id: UUID, destination: URL?) {
        guard let page = pages[id] as? StreamingPage, var tab = tab(id), profile(forTab: id) == page.profile
        else { return }
        if let destination {
            workspace.prepareNavigation(
                tab: id, url: destination, binding: tab.profileID, updatesURL: true, visitedAt: Date())
            tab.url = destination
        }
        playbackSuggestions.acknowledge(profile: page.profile, host: page.host)
        pages[id] = nil
        ensurePage(tab, chromium: true)
    }

    func invalidatePlaybackRoutes() {
        guard self === engineOwner else { return }
        if !isPrivate { localProfiles.stopSessions { !permitsSession($0, $1) } }
        for (id, active) in pages {
            guard let page = active as? StreamingPage,
                let address = page.committedURL ?? page.url ?? tab(id)?.url
            else { continue }
            // The entry host still owns the session while a sign-in host is visible.
            if permitsSession(page.profile, page.host), playbackAllowed(id, profile: page.profile, url: address) {
                continue
            }
            pages[id] = nil
            if let tab = tab(id), pageShouldBeVisible(id) { ensurePage(tab, chromium: true) }
        }
    }
}
