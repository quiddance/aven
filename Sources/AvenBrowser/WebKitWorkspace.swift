#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI

    @MainActor
    final class WebKitWorkspace: ObservableObject {
        @Published private(set) var workspace: Workspace
        @Published private(set) var isPrivate = false
        @Published var error: String?
        @Published var dialog: WebKitDialog?

        private(set) var driver = WebKitDriver()
        private var regularWorkspace: Workspace?
        private var regularDriver: WebKitDriver?
        private var pages: [UUID: WebKitPage] = [:]
        private var regularPages: [UUID: WebKitPage] = [:]
        private var canSave = true
        private let stateURL: URL

        init() {
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            #if DEBUG
                let testID = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WORKSPACE"].flatMap(
                    UUID.init(uuidString:))
                stateURL = directory.appendingPathComponent(
                    testID.map { "UITests/\($0.uuidString)/workspace.json" } ?? "Aven/workspace.json")
            #else
                stateURL = directory.appendingPathComponent("Aven/workspace.json")
            #endif
            do {
                workspace = try Workspace.load(from: stateURL, migrateURLCredentials: true)
            } catch {
                workspace = Workspace()
                canSave = false
                self.error = "Could not open the saved workspace. Your file was kept. \(error.localizedDescription)"
            }
            prepareVisiblePages()
        }

        var spaceIndex: Int { workspace.spaceIndex(workspace.selectedSpaceID) ?? 0 }
        var space: AvenSpace { workspace.spaces[spaceIndex] }
        var selectedPage: WebKitPage? { space.selectedTabID.flatMap { pages[$0] } }
        var selectedTab: AvenTab? { space.tabs.first { $0.id == space.selectedTabID } }
        var downloads: WebKitDownloads { driver.downloads }
        var canSplit: Bool { selectedTab != nil && space.visibleTabIDs.count < SplitLayout.limit }

        func page(_ id: UUID) -> WebKitPage? { pages[id] }

        func selectTab(_ id: UUID) {
            guard workspace.selectTab(id, visitedAt: Date()) else { return }
            dismissDialog()
            prepareVisiblePages()
            save()
        }

        func selectSpace(_ id: UUID) {
            guard workspace.spaceIndex(id) != nil else { return }
            dismissDialog()
            workspace.selectedSpaceID = id
            prepareVisiblePages()
            save()
        }

        func addSpace(_ name: String) {
            guard let id = workspace.addSpace(name: name, profileID: space.profileID, isPrivate: isPrivate) else {
                return
            }
            selectSpace(id)
        }

        func addProfile(_ name: String) {
            guard let profile = workspace.addProfile(name: name, icon: nil, isPrivate: isPrivate),
                let id = workspace.addSpace(name: profile.name, profileID: profile.id, isPrivate: isPrivate)
            else { return }
            selectSpace(id)
        }

        var pageState: MenuPageState {
            var state = MenuPageState()
            state.exists = selectedPage != nil
            state.canGoBack = selectedPage?.view.canGoBack == true
            state.canGoForward = selectedPage?.view.canGoForward == true
            state.loading = selectedPage?.view.isLoading == true
            return state
        }

        func commandProfileID(editingCurrent: Bool) -> UUID {
            editingCurrent ? selectedPage?.profile ?? space.profileID : space.profileID
        }

        private func commandPreferences(editingCurrent: Bool) -> ProfilePreferences {
            let profile = commandProfileID(editingCurrent: editingCurrent)
            return workspace.profiles.first { $0.id == profile }?.preferences ?? ProfilePreferences()
        }

        func commandProviders(editingCurrent: Bool) -> [SearchProvider] {
            commandPreferences(editingCurrent: editingCurrent).searchProviders
        }

        func resolve(_ text: String, editingCurrent: Bool) -> NavigationInput? {
            NavigationInput.resolve(
                text, searchEngine: commandPreferences(editingCurrent: editingCurrent).searchEngine,
                applicationForURL: { _ in nil })
        }

        func submit(_ text: String, newTab: Bool, split: Bool) -> Bool {
            switch resolve(text, editingCurrent: !newTab) {
            case .page(let url), .search(let url):
                return submitURL(url, newTab: newTab, split: split)
            case .application, nil:
                error = "Enter a valid web address or search."
                return false
            }
        }

        func search(_ text: String, provider: SearchProvider?, newTab: Bool, split: Bool) -> Bool {
            guard
                let url = provider.map({ $0.url(for: text) })
                    ?? commandPreferences(editingCurrent: !newTab).searchEngine.url(text)
            else { return false }
            return submitURL(url, newTab: newTab, split: split)
        }

        private func submitURL(_ url: URL, newTab: Bool, split: Bool) -> Bool {
            guard WebKitPage.supports(url) else {
                error = "This address can’t open in WebKit."
                return false
            }
            if newTab || selectedTab == nil || split {
                openTab(url, beside: split ? space.selectedTabID : nil)
            } else if let id = space.selectedTabID {
                navigate(id, to: url)
            }
            error = nil
            return true
        }

        func addTabToSplit(_ id: UUID) {
            let members = space.visibleTabIDs
            guard canSplit, !members.contains(id) else { return }
            let ids = members + [id]
            if workspace.spaces[spaceIndex].applySplit(
                ids, layout: .automatic(tileCount: ids.count), focus: id, beside: nil)
            {
                selectTab(id)
            }
        }

        func togglePinnedSection(_ id: UUID) {
            if workspace.togglePinnedSection(inSpace: id) { save() }
        }

        func openTab(_ url: URL, beside anchor: UUID? = nil, inheriting profile: UUID? = nil) {
            let binding = workspace.websiteProfile(for: url, isPrivate: isPrivate) ?? profile
            let id = workspace.appendNavigationTab(url, profileID: binding, inSpace: spaceIndex)
            if let anchor, canSplit {
                let ids = space.visibleTabIDs + [id]
                _ = workspace.spaces[spaceIndex].applySplit(
                    ids, layout: .automatic(tileCount: ids.count), focus: id, beside: anchor)
            }
            selectTab(id)
        }

        private func navigate(_ id: UUID, to url: URL) {
            let page = pages[id]
            switch workspace.navigationAction(tab: id, to: url, originatingProfile: page?.profile, isPrivate: isPrivate)
            {
            case .replace(let binding):
                replacePage(id, url: url, profile: binding)
            case .load(let binding):
                workspace.prepareNavigation(tab: id, url: url, binding: binding, updatesURL: true, visitedAt: Date())
                if let page { page.load(url) } else { prepareVisiblePages() }
                save()
            case nil: break
            }
        }

        private func replacePage(_ id: UUID, url: URL, profile: UUID) {
            guard
                workspace.replaceNavigationTab(id, url: url, profile: profile, webLink: false, visitedAt: Date()) != nil
            else { return }
            retire(id)
            prepareVisiblePages()
            save()
        }

        func assignWebsite(_ id: UUID, to profile: UUID) {
            guard let tab = tab(id), let host = WebsiteProfile.host(of: tab.url),
                workspace.setWebsiteProfile(profile, for: host, isPrivate: isPrivate)
            else { return }
            navigate(id, to: tab.url)
        }

        func close(_ id: UUID) {
            guard let tab = tab(id), workspace.finishClosing(tab, selectNext: true) != nil else { return }
            retire(id)
            prepareVisiblePages()
            save()
        }

        func restore(_ archived: ArchivedTab) {
            guard let target = workspace.restorationSpace(for: archived),
                let id = workspace.restoreArchivedTab(archived, to: target)
            else { return }
            selectTab(id)
        }

        func togglePin(_ id: UUID) {
            guard let tab = tab(id), !isPrivate, space.split(containing: id) == nil else { return }
            let request = TabTransfer(
                tabID: id, destinationID: space.id, placement: tab.pinned ? .tabs : .pins, before: nil, activate: false)
            let loaded = pages[id] != nil
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: isPrivate, hasLivePage: loaded),
                let updated = plan.applying(to: workspace, replacementID: id, hasLivePage: loaded)
            else { return }
            workspace = updated
            save()
        }

        func toggleFolder(_ id: UUID) {
            if workspace.toggleFolder(id, inSpace: space.id) { save() }
        }

        func togglePrivate() {
            dismissDialog()
            if let saved = regularWorkspace, let savedDriver = regularDriver {
                for id in Array(pages.keys) { retire(id) }
                driver.downloads.discardPrivateDownloads()
                driver = savedDriver
                pages = regularPages
                workspace = saved
                regularWorkspace = nil
                regularDriver = nil
                regularPages = [:]
                isPrivate = false
            } else {
                regularWorkspace = workspace
                regularDriver = driver
                regularPages = pages
                pages = [:]
                driver = WebKitDriver(isPrivate: true)
                var session = Workspace()
                session.spaces[0].name = "Private Browsing"
                session.spaces[0].symbol = "eye.slash.fill"
                workspace = session
                isPrivate = true
            }
            prepareVisiblePages()
        }

        func dismissDialog(_ value: String? = nil) {
            guard let pending = dialog else { return }
            dialog = nil
            pending.finish(value)
        }

        func tab(_ id: UUID) -> AvenTab? {
            guard let position = workspace.tabLocation(id) else { return nil }
            return workspace.spaces[position.space].tabs[position.tab]
        }

        private func prepareVisiblePages() {
            for id in space.visibleTabIDs where pages[id] == nil {
                guard let wanted = workspace.createdPage(for: id, isPrivate: isPrivate) else { continue }
                driver.createPage(id, profile: wanted.profile) { [self] page, failure in
                    guard let page else { error = failure; return }
                    workspace.acceptPageBinding(wanted)
                    pages[id] = page
                    page.requestedClose = { [weak self, weak page] in
                        guard let self, let page, pages[id] === page else { return }
                        close(id)
                    }
                    page.didChange = { [weak self, weak page] in
                        guard let self, let page, pages[id] === page else { return }
                        objectWillChange.send()
                        if workspace.updateNavigation(
                            tab: id, from: page.snapshot(), isPrivate: isPrivate, restoreSession: false)
                        {
                            save()
                        }
                    }
                    page.openTab = { [weak self, weak page] url in
                        guard let self, let page, pages[id] === page, space.visibleTabIDs.contains(id) else { return }
                        openTab(url, inheriting: page.profile)
                    }
                    page.route = { [weak self, weak page] url, canReplay in
                        guard let self, let page, let target = profileToRoute(url, from: page.profile, tab: id) else {
                            return false
                        }
                        if canReplay, pages[id] === page {
                            Task { @MainActor in
                                guard self.pages[id] === page,
                                    self.profileToRoute(url, from: page.profile, tab: id) == target
                                else {
                                    return
                                }
                                self.replacePage(id, url: url, profile: target)
                            }
                        } else if pages[id] === page {
                            error = "This navigation was stopped because the website belongs to another profile."
                        }
                        return true
                    }
                    page.dialog = { [weak self, weak page] request in
                        guard let self, let page, pages[id] === page, space.selectedTabID == id, dialog == nil else {
                            request.finish(nil)
                            return
                        }
                        dialog = request
                    }
                    page.load(wanted.tab.url)
                }
            }
        }

        private func profileToRoute(_ url: URL, from profile: UUID, tab id: UUID) -> UUID? {
            if pages[id] != nil {
                return workspace.redirectProfile(for: url, originatingProfile: profile, isPrivate: isPrivate)
            }
            return regularWorkspace?.redirectProfile(for: url, originatingProfile: profile, isPrivate: false)
        }

        private func retire(_ id: UUID) {
            pages[id]?.requestedClose = nil
            pages[id]?.didChange = nil
            pages[id]?.openTab = nil
            pages[id]?.route = nil
            pages[id]?.dialog = nil
            dismissDialog()
            pages[id] = nil
            driver.closePage(id)
        }

        private func save() {
            guard !isPrivate, canSave else { return }
            do { try workspace.save(to: stateURL, includeSessionHistory: false) } catch {
                self.error = "Could not save the workspace. \(error.localizedDescription)"
            }
        }
    }
#endif
