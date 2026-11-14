#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    final class WebKitWorkspace: ObservableObject {
        struct WorkspaceConfirmation: Identifiable {
            let id = UUID()
            let title: String
            let message: String
            let action: String
            var destructive = false
            let apply: () -> Void
        }

        @Published private(set) var workspace: Workspace
        @Published private(set) var isPrivate = false
        @Published var error: String?
        @Published var dialog: WebKitDialog?
        @Published var pendingWorkspaceChange: WorkspaceConfirmation?
        @Published var workspaceChangeMessage: String?

        private(set) var driver = WebKitDriver()
        private var regularWorkspace: Workspace?
        private var regularDriver: WebKitDriver?
        private var pages: [UUID: WebKitPage] = [:]
        private var regularPages: [UUID: WebKitPage] = [:]
        private var canSave = true
        private let stateURL: URL
        private let history: WebKitHistory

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
            #if DEBUG
                if !FileManager.default.fileExists(atPath: stateURL.path), testID != nil,
                    let seed = ProcessInfo.processInfo.environment["AVEN_UI_TEST_WORKSPACE_SEED"],
                    let payload = Data(base64Encoded: seed),
                    let initial = try? JSONDecoder().decode(Workspace.self, from: payload),
                    (try? initial.validate()) != nil
                {
                    try? initial.save(to: stateURL)
                }
            #endif
            history = WebKitHistory(directory: stateURL.deletingLastPathComponent().appendingPathComponent("History"))
            do {
                workspace = try Workspace.load(from: stateURL, migrateURLCredentials: true)
                workspace.applyMobileStartupSelection()
            } catch {
                workspace = Workspace()
                canSave = false
                self.error = "Could not open the saved workspace. Your file was kept. \(error.localizedDescription)"
            }
            prepareVisiblePages(restoringWorkspace: true)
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

        func addSpace(_ name: String, profile: UUID) {
            guard let id = workspace.addSpace(name: name, profileID: profile, isPrivate: isPrivate)
            else { return }
            selectSpace(id)
        }

        func addProfile(_ name: String, icon: String?, assignedTo spaceID: UUID?) {
            var updated = workspace
            guard let profile = updated.addProfile(name: name, icon: icon, isPrivate: isPrivate, spaceID: spaceID)
            else { return }
            if let spaceID {
                assignProfile(profile.id, to: spaceID, newProfile: profile)
            } else if let id = updated.addSpace(name: profile.name, profileID: profile.id, isPrivate: isPrivate) {
                workspace = updated
                selectSpace(id)
            }
        }

        func editSpace(_ id: UUID, draft: SpaceEditorDraft) {
            guard !isPrivate, let index = workspace.spaceIndex(id),
                workspace.editSpace(
                    id, name: draft.nameForCommit(fallback: workspace.spaces[index].name), symbol: draft.symbol,
                    themeColor: draft.tint, theme: draft.theme)
            else { return }
            save()
        }

        func moveSpace(_ id: UUID, by offset: Int) {
            if !isPrivate, workspace.moveSpace(id, by: offset) { save() }
        }

        func assignProfile(_ profile: UUID, to id: UUID, newProfile: AvenProfile? = nil) {
            guard !isPrivate, let index = workspace.spaceIndex(id) else { return }
            let original = workspace.spaces[index]
            guard original.profileID != profile,
                newProfile != nil || workspace.profileChangeSource(id, to: profile) != nil
            else { return }
            let inherited = original.tabs.filter { $0.profileID == nil }
            let ids = inherited.map(\.id)
            let documents = documents(for: ids)
            let apply = { [weak self] in
                guard let self else { return }
                guard !isPrivate, let index = workspace.spaceIndex(id),
                    workspace.spaces[index].profileID == original.profileID,
                    Set(workspace.spaces[index].tabs.filter { $0.profileID == nil }.map(\.id))
                        == Set(inherited.map(\.id)),
                    self.documents(for: ids) == documents
                else {
                    expireWorkspaceConfirmation()
                    return
                }
                var updated = workspace
                if let newProfile { updated.profiles.append(newProfile) }
                guard updated.profileChangeSource(id, to: profile) != nil else {
                    expireWorkspaceConfirmation()
                    return
                }
                for (previous, _) in updated.changeSpaceProfile(at: index, to: profile) {
                    updated.tabNavigation?.removeValue(forKey: previous)
                    retire(previous)
                }
                workspace = updated
                prepareVisiblePages()
                save()
            }
            if documents.isEmpty {
                apply()
            } else {
                pendingWorkspaceChange = WorkspaceConfirmation(
                    title: "Change Profile for “\(original.name)”?",
                    message:
                        "Open tabs using this Space’s profile will reopen with the new profile. Unsaved page changes may be lost.",
                    action: "Change Profile", apply: apply)
            }
        }

        func deleteSpace(_ id: UUID) {
            guard !isPrivate, workspace.canDeleteSpace, let index = workspace.spaceIndex(id) else { return }
            let original = workspace.spaces[index]
            let ids = original.tabs.map(\.id)
            let documents = documents(for: ids)
            pendingWorkspaceChange = WorkspaceConfirmation(
                title: "Delete “\(original.name)”?",
                message:
                    "Its folders, tabs, pins and Traffic Control rules will be removed. Unsaved page changes may be lost. Profiles and browsing data will stay.",
                action: "Delete Space", destructive: true
            ) { [weak self] in
                guard let self else { return }
                guard !isPrivate, workspace.canDeleteSpace, let index = workspace.spaceIndex(id),
                    workspace.spaces[index].hasSameTabs(as: original), self.documents(for: ids) == documents
                else {
                    expireWorkspaceConfirmation()
                    return
                }
                var updated = workspace
                for id in ids {
                    updated.tabNavigation?.removeValue(forKey: id)
                    retire(id)
                }
                updated.deleteSpace(at: index)
                workspace = updated
                prepareVisiblePages()
                save()
            }
        }

        func exportSpace(_ id: UUID, to target: UUID) {
            if !isPrivate, workspace.exportSpace(id, toSpace: target) { selectSpace(target) }
        }

        private struct OpenDocument: Equatable {
            let page: ObjectIdentifier
            let revision: UUID

            @MainActor init(_ page: WebKitPage) {
                self.page = ObjectIdentifier(page)
                revision = page.documentRevision
            }
        }

        private func documents(for ids: some Sequence<UUID>) -> [UUID: OpenDocument] {
            Dictionary(uniqueKeysWithValues: ids.compactMap { id in pages[id].map { (id, OpenDocument($0)) } })
        }

        private func approveDocuments(_ expected: [UUID: OpenDocument], for ids: some Sequence<UUID>) -> Bool {
            guard documents(for: ids) == expected else {
                expireWorkspaceConfirmation()
                return false
            }
            return true
        }

        private func expireWorkspaceConfirmation() {
            workspaceChangeMessage =
                "The tabs or destination changed while confirmation was open. Review them and try again."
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
            guard editingCurrent, let selectedTab else { return space.profileID }
            return selectedPage?.profile ?? workspace.profile(forTab: selectedTab.id) ?? space.profileID
        }

        private func commandPreferences(editingCurrent: Bool) -> ProfilePreferences {
            profilePreferences(commandProfileID(editingCurrent: editingCurrent))
        }

        func historyMatches(_ query: String, profile: UUID, limit: Int, offset: Int = 0) async throws -> [HistoryMatch]
        {
            guard !isPrivate, workspace.profiles.contains(where: { $0.id == profile }) else { return [] }
            let rows = try await history.matches(query, profile: profile, limit: limit, offset: offset)
            guard !isPrivate, workspace.profiles.contains(where: { $0.id == profile }) else { return [] }
            return rows
        }

        func clearHistory(profile: UUID) async throws {
            guard !isPrivate, workspace.profiles.contains(where: { $0.id == profile }) else { return }
            try await history.clear(profile: profile)
        }

        func openHistory(_ match: HistoryMatch, profile: UUID) {
            guard !isPrivate, workspace.profiles.contains(where: { $0.id == profile }) else { return }
            openTab(match.url, inheriting: profile)
        }

        func suggestionURL(_ query: String, profile: UUID) -> URL? {
            guard !isPrivate, let profile = workspace.profiles.first(where: { $0.id == profile }) else { return nil }
            return SearchSuggestions.address(query, preferences: profile.preferences ?? ProfilePreferences())
        }

        var preferences: BrowserPreferences {
            (isPrivate ? regularWorkspace?.preferences : workspace.preferences) ?? BrowserPreferences()
        }

        var sidebarPosition: SidebarPosition {
            (isPrivate ? regularWorkspace?.sidebarPosition : workspace.sidebarPosition) ?? .left
        }

        func updateGeneralPreferences(_ change: (inout BrowserPreferences) -> Void) throws {
            var updated = workspace
            guard updated.updateBrowserPreferences(change) != nil else { throw SettingsError.invalidPreference }
            try saveSettings(updated)
        }

        func setSidebarPosition(_ position: SidebarPosition) throws {
            var updated = workspace
            updated.sidebarPosition = position
            try saveSettings(updated)
        }

        func profilePreferences(_ id: UUID) -> ProfilePreferences {
            workspace.profiles.first { $0.id == id }?.preferences ?? ProfilePreferences()
        }

        func updateProfilePreferences(_ id: UUID, _ change: (inout ProfilePreferences) -> Void) throws {
            var updated = workspace
            guard updated.updateProfilePreferences(id, change) else { throw SettingsError.invalidPreference }
            try saveSettings(updated)
        }

        func saveProfile(_ profile: UUID?, name: String, icon: String?) throws -> UUID {
            var updated = workspace
            let id: UUID
            if let profile {
                guard updated.editProfile(profile, name: name, icon: icon) else { throw SettingsError.invalidProfile }
                id = profile
            } else {
                guard let created = updated.addProfile(name: name, icon: icon, isPrivate: isPrivate) else {
                    throw SettingsError.invalidProfile
                }
                id = created.id
            }
            try saveSettings(updated)
            return id
        }

        func removeProfile(_ id: UUID) throws {
            var updated = workspace
            guard updated.removeProfile(id, isImporting: false) else { throw SettingsError.profileInUse }
            try saveSettings(updated)
        }

        func saveSearchProvider(_ id: UUID?, name: String, address: String, profile: UUID) throws {
            let preferences = profilePreferences(profile)
            guard let provider = preferences.validatedProvider(name, address: address, editing: id)
            else { throw SettingsError.invalidSearchProvider }
            var providers = preferences.searchProviders
            if let id {
                guard let index = providers.firstIndex(where: { $0.id == id }) else {
                    throw SettingsError.invalidSearchProvider
                }
                providers[index] = provider
            } else {
                providers.append(provider)
            }
            try updateProfilePreferences(profile) { $0.searchProviders = providers }
        }

        func clearArchivedTabs(profile: UUID) throws {
            guard workspace.profiles.contains(where: { $0.id == profile }) else { throw SettingsError.invalidProfile }
            var updated = workspace
            updated.clearArchivedTabs(profile: profile)
            try saveSettings(updated)
        }

        func openNewDocument() {
            guard let url = URL(string: profilePreferences(space.profileID).newDocument),
                url.scheme == "https", url.host?.isEmpty == false, url.user == nil, url.password == nil
            else { return }
            openTab(url)
        }

        func archiveInactiveTabs(now: Date = Date()) {
            guard !isPrivate, canSave else { return }
            var updated = workspace
            guard updated.archiveUnloadedTabs(now: now, loaded: Set(pages.keys)) else { return }
            try? saveSettings(updated)
        }

        private func saveSettings(_ updated: Workspace) throws {
            guard !isPrivate, canSave else { throw SettingsError.unavailable }
            do {
                try updated.save(to: stateURL, includeSessionHistory: false)
                workspace = updated
            } catch {
                throw SettingsError.saveFailed
            }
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

        func canPlace(_ id: UUID, at target: WorkspacePlacement) -> Bool {
            guard target.isAvailable(for: id, in: workspace) else { return false }
            let request = TabTransfer(
                tabID: id, destinationID: target.space, placement: target.placement, before: target.before,
                activate: false)
            switch request.decide(in: workspace, isPrivate: isPrivate, hasLivePage: pages[id] != nil) {
            case .ready, .needsUnload: return true
            case .rejected, .unchanged: return false
            }
        }

        func placeTab(_ id: UUID, at target: WorkspacePlacement, activate: Bool = false) {
            guard target.isAvailable(for: id, in: workspace), let source = workspace.tabLocation(id) else { return }
            let sourceSpace = workspace.spaces[source.space]
            if sourceSpace.split(containing: id) != nil {
                if workspace.reorderSplit(id, before: target.before, inSpace: target.space) { save() }
                return
            }
            let request = TabTransfer(
                tabID: id, destinationID: target.space, placement: target.placement, before: target.before,
                activate: activate)
            applyTransfer(request, target: target)
        }

        private func applyTransfer(_ request: TabTransfer, target: WorkspacePlacement, approvedSource: UUID? = nil) {
            let id = request.tabID
            guard target.isAvailable(for: id, in: workspace) else { return }
            let page = pages[id]
            switch request.decide(
                in: workspace, isPrivate: isPrivate, hasLivePage: page != nil, approvedSource: approvedSource)
            {
            case .ready(let plan):
                guard
                    var updated = plan.applying(
                        to: workspace, replacementID: plan.replacesIdentity ? UUID() : id, hasLivePage: page != nil)
                else { return }
                if plan.replacesIdentity {
                    retire(id)
                    updated.tabNavigation?.removeValue(forKey: id)
                }
                workspace = updated
                prepareVisiblePages()
                save()
            case .needsUnload(let source):
                guard let page, let tab = tab(id),
                    let destination = workspace.spaceIndex(target.space).map({ workspace.spaces[$0] })
                else { return }
                let document = OpenDocument(page)
                let originalProfile = page.profile
                pendingWorkspaceChange = WorkspaceConfirmation(
                    title: "Move “\(tab.displayTitle)” to \(destination.name)?",
                    message: "This tab will reopen using the destination profile. Unsaved page changes may be lost.",
                    action: "Move Tab"
                ) { [weak self] in
                    guard let self else { return }
                    guard documents(for: [id]) == [id: document],
                        workspace.profile(forTab: id) == originalProfile,
                        workspace.spaceIndex(target.space).map({ self.workspace.spaces[$0].profileID })
                            == destination.profileID,
                        target.isAvailable(for: id, in: workspace),
                        workspace.tabLocation(id).map({ self.workspace.spaces[$0.space].id }) == source
                    else {
                        expireWorkspaceConfirmation()
                        return
                    }
                    applyTransfer(request, target: target, approvedSource: source)
                }
            case .rejected(.essentialsFull):
                error = "Essentials is full."
            case .rejected(.unavailable), .unchanged:
                break
            }
        }

        func addFolder(_ name: String, in spaceID: UUID) {
            if workspace.addFolder(name: name, inSpace: spaceID, isPrivate: isPrivate) { save() }
        }

        func canGroupTabs(_ moving: UUID, with pin: UUID, in spaceID: UUID) -> Bool {
            tabGrouping(moving, with: pin, name: "New Folder")?.destinationID == spaceID
        }

        func groupTabs(_ moving: UUID, with pin: UUID, name: String, finish: @escaping () -> Void) {
            guard let grouping = tabGrouping(moving, with: pin, name: name) else {
                finish()
                return
            }
            guard grouping.replacesIdentity, let page = pages[moving],
                let destination = workspace.spaces.first(where: { $0.id == grouping.destinationID })
            else {
                if commitGrouping(grouping, moving: moving, pin: pin) { finish() }
                return
            }
            let document = OpenDocument(page)
            let originalProfile = page.profile
            pendingWorkspaceChange = WorkspaceConfirmation(
                title: "Move Tab to “\(destination.name)”?",
                message:
                    "The tab will reopen using the destination profile before it joins the folder. Unsaved page changes may be lost.",
                action: "Move Tab and Create Folder"
            ) { [weak self] in
                guard let self else { return }
                guard documents(for: [moving]) == [moving: document],
                    workspace.profile(forTab: moving) == originalProfile,
                    workspace.spaces.first(where: { $0.id == destination.id })?.profileID == destination.profileID,
                    let current = tabGrouping(moving, with: pin, name: name),
                    current.sourceID == grouping.sourceID, current.destinationID == grouping.destinationID,
                    current.replacesIdentity
                else {
                    expireWorkspaceConfirmation()
                    return
                }
                if commitGrouping(current, moving: moving, pin: pin, approvedSource: current.sourceID) { finish() }
            }
        }

        private func tabGrouping(_ moving: UUID, with pin: UUID, name: String) -> TabGrouping? {
            guard !isPrivate, let grouping = TabGrouping(moving: moving, beside: pin, name: name, in: workspace),
                let source = workspace.spaceIndex(grouping.sourceID),
                workspace.spaces[source].split(containing: moving) == nil
            else { return nil }
            return grouping
        }

        private func commitGrouping(_ grouping: TabGrouping, moving: UUID, pin: UUID, approvedSource: UUID? = nil)
            -> Bool
        {
            var updated = workspace
            let folder = grouping.addFolder(to: &updated)
            for id in [pin, moving] {
                let request = TabTransfer(
                    tabID: id, destinationID: grouping.destinationID, placement: .folder(folder),
                    before: nil, activate: false)
                let hasPage = pages[id] != nil
                guard
                    case .ready(let plan) = request.decide(
                        in: updated, isPrivate: false, hasLivePage: hasPage,
                        approvedSource: id == moving ? approvedSource : nil
                    ),
                    let next = plan.applying(
                        to: updated, replacementID: plan.replacesIdentity ? UUID() : id, hasLivePage: hasPage
                    )
                else { return false }
                updated = next
            }
            if grouping.replacesIdentity {
                retire(moving)
                updated.tabNavigation?.removeValue(forKey: moving)
            }
            workspace = updated
            prepareVisiblePages()
            save()
            return true
        }

        func toggleFolder(_ id: UUID, in spaceID: UUID) {
            if !isPrivate, workspace.toggleFolder(id, inSpace: spaceID) { save() }
        }

        func editFolder(_ id: UUID, name: String, icon: String, in spaceID: UUID) {
            var updated = workspace
            guard !isPrivate, updated.renameFolder(id, name: name, inSpace: spaceID),
                updated.setFolderIcon(id, icon: icon, inSpace: spaceID)
            else { return }
            workspace = updated
            save()
        }

        func removeFolder(_ id: UUID, in spaceID: UUID) {
            if !isPrivate, workspace.removeFolder(id, inSpace: spaceID) { save() }
        }

        func dissolveSplit(_ id: UUID, in spaceID: UUID) {
            if workspace.dissolveSplit(id, inSpace: spaceID) {
                prepareVisiblePages()
                save()
            }
        }

        func closeSplit(_ split: AvenSplit) {
            for id in split.tabIDs { close(id) }
        }

        func clearTabs(in spaceID: UUID) {
            guard !isPrivate, pendingWorkspaceChange == nil, let index = workspace.spaceIndex(spaceID) else { return }
            let space = workspace.spaces[index]
            let candidates = Set(space.tabs.filter { !$0.pinned }.map(\.id))
            let initialDocuments = documents(for: candidates)
            guard !initialDocuments.isEmpty else {
                archiveTabs(candidates, in: spaceID, matching: initialDocuments)
                return
            }
            Task {
                let scanned = await clearableTabs(candidates, in: spaceID, matching: initialDocuments)
                let eligible = scanned.filter { pages[$0].map(OpenDocument.init) == initialDocuments[$0] }
                let expected = initialDocuments.filter { eligible.contains($0.key) }
                guard !isPrivate, pendingWorkspaceChange == nil else { return }
                if eligible.isDisjoint(with: initialDocuments.keys) {
                    archiveTabs(eligible, in: spaceID, matching: initialDocuments)
                } else {
                    pendingWorkspaceChange = WorkspaceConfirmation(
                        title: "Clear Tabs in “\(space.name)”?",
                        message:
                            "Open pages will close, and unsaved changes may be lost. Tabs can be reopened from Archived Tabs.",
                        action: "Archive Tabs", destructive: true
                    ) { [weak self] in
                        guard let self else { return }
                        Task {
                            guard self.approveDocuments(expected, for: eligible) else { return }
                            let current = await self.clearableTabs(eligible, in: spaceID, matching: expected)
                            guard self.approveDocuments(expected, for: eligible) else { return }
                            self.archiveTabs(current, in: spaceID, matching: expected)
                        }
                    }
                }
            }
        }

        private func clearableTabs(
            _ candidates: Set<UUID>, in spaceID: UUID, matching documents: [UUID: OpenDocument]
        )
            async -> Set<UUID>
        {
            guard !isPrivate, let index = workspace.spaceIndex(spaceID) else { return [] }
            let current = workspace.spaces[index].tabs.filter {
                candidates.contains($0.id) && !$0.pinned && pages[$0.id].map(OpenDocument.init) == documents[$0.id]
            }
            return await withTaskGroup(of: UUID?.self, returning: Set<UUID>.self) { group in
                for tab in current {
                    let view = pages[tab.id]?.view
                    group.addTask { @MainActor in
                        guard let view else { return tab.id }
                        let playback = await view.requestMediaPlaybackState()
                        guard playback != .playing, view.cameraCaptureState != .active,
                            view.microphoneCaptureState != .active
                        else { return nil }
                        return tab.id
                    }
                }
                var eligible: Set<UUID> = []
                for await id in group { if let id { eligible.insert(id) } }
                return eligible
            }
        }

        private func archiveTabs(_ eligible: Set<UUID>, in spaceID: UUID, matching documents: [UUID: OpenDocument]) {
            guard !isPrivate, let index = workspace.spaceIndex(spaceID) else { return }
            var updated = workspace
            for tab in workspace.spaces[index].tabs where eligible.contains(tab.id) && !tab.pinned {
                let page = pages[tab.id]
                guard page.map(OpenDocument.init) == documents[tab.id],
                    page?.view.cameraCaptureState != .active, page?.view.microphoneCaptureState != .active
                else { continue }
                _ = updated.finishClosing(tab, selectNext: false)
                retire(tab.id)
            }
            guard updated != workspace else { return }
            workspace = updated
            prepareVisiblePages()
            save()
        }

        func returnToPin(_ id: UUID) {
            guard let destination = tab(id)?.pinnedDestination else { return }
            selectTab(id)
            navigate(id, to: destination)
        }

        func renameTab(_ id: UUID, to name: String) {
            if workspace.renameTab(id, name: name) { save() }
        }

        func togglePrivate() {
            dismissDialog()
            selectedPage?.answerMediaPermission(allowed: false)
            pendingWorkspaceChange = nil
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

        private func prepareVisiblePages(restoringWorkspace: Bool = false) {
            for (id, page) in pages where id != space.selectedTabID {
                page.answerMediaPermission(allowed: false)
            }
            for id in space.visibleTabIDs where pages[id] == nil {
                guard let wanted = workspace.createdPage(for: id, isPrivate: isPrivate) else { continue }
                driver.createPage(id, profile: wanted.profile) { [self] page, failure in
                    guard let page else { error = failure; return }
                    workspace.acceptPageBinding(wanted)
                    pages[id] = page
                    if !isPrivate {
                        page.didFinishVisit = { [weak self, weak page] url, title, date in
                            guard let self, let page, self.acceptsHistory(from: page, tab: id) else { return }
                            let history = self.history
                            let profile = page.profile
                            Task { try? await history.record(url, title: title, profile: profile, visitedAt: date) }
                        }
                    }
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
                    page.canPresentMediaPermission = { [weak self, weak page] in
                        guard let self, let page else { return false }
                        return selectedPage === page
                    }
                    page.load(wanted.tab.url, restoringWorkspace: restoringWorkspace)
                }
            }
        }

        private func acceptsHistory(from page: WebKitPage, tab: UUID) -> Bool {
            if !isPrivate, pages[tab] === page { return workspace.profile(forTab: tab) == page.profile }
            return isPrivate && regularPages[tab] === page && regularWorkspace?.profile(forTab: tab) == page.profile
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
            pages[id]?.didFinishVisit = nil
            pages[id]?.openTab = nil
            pages[id]?.route = nil
            pages[id]?.dialog = nil
            dismissDialog()
            pages[id] = nil
            driver.closePage(id)
        }

        var recoveryWorkspaceFiles: [URL] {
            isPrivate ? [] : WorkspaceFileMigration.recoveryFiles(for: stateURL)
        }

        func applyWorkspaceMigration(_ change: WorkspaceFileMigration.Change) throws -> WorkspaceFileMigration.Outcome {
            guard !isPrivate else { throw WorkspaceMigrationError.unavailableWorkspace }
            let update = try WorkspaceFileMigration.apply(change, current: workspace, file: stateURL, canSave: canSave)
            if case .restored = update.outcome {
                for id in Array(pages.keys) { retire(id) }
                pendingWorkspaceChange = nil
                canSave = true
            }
            workspace = update.workspace
            if case .restored = update.outcome { prepareVisiblePages(restoringWorkspace: true) }
            return update.outcome
        }

        private func save() {
            guard !isPrivate, canSave else { return }
            do { try workspace.save(to: stateURL, includeSessionHistory: false) } catch {
                self.error = "Could not save the workspace. \(error.localizedDescription)"
            }
        }
    }
#endif
