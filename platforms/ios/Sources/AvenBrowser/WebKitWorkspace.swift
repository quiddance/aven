#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    public final class WebKitWorkspace: ObservableObject {
        struct WorkspaceConfirmation: Identifiable {
            let id = UUID()
            let title: String
            let message: String
            let action: String
            var destructive = false
            let apply: () -> Void
        }

        struct AuxiliaryCloseRequest: Identifiable {
            let id = UUID()
            let session: UUID
            let revision: UUID
            let page: ObjectIdentifier
            let title: String
            let action: String
            let apply: () -> Void
        }

        enum ArchiveRestoreError: LocalizedError {
            case profileChanged, saveFailed

            var errorDescription: String? {
                switch self {
                case .profileChanged:
                    "This live Glance still uses its original profile. Restore the previous website profile assignment to reopen it without losing the page."
                case .saveFailed:
                    "Aven couldn’t save the restored tab. The archive was kept."
                }
            }
        }

        enum RegularWindowExternalOpenResult: Equatable {
            case opened, navigationPaused, saveFailed, glanceUnavailable, unavailable
        }

        private struct HistoryStep {
            let stagingID: UUID
            let window: UUID
            let tab: UUID
            let source: WebKitPage
            let revision: UUID
            let original: WebKitNavigationTrail
            let destination: WebKitNavigationTrail
            let byGesture: Bool
        }

        struct PrivateIncomingLink: Identifiable {
            let id = UUID()
            let url: URL
        }

        struct WebInspectionRequest: Identifiable {
            let id = UUID()
            let host: String
            fileprivate weak var page: WebKitPage?
            fileprivate let revision: UUID
            fileprivate let url: URL
        }

        @Published private(set) var workspace: Workspace {
            didSet {
                // Existing workspace commands still write the sole regular window's persisted selection.
                if regularWorkspace == nil {
                    primarySelection = RegularWindowSelection(workspace: workspace)
                    reconcileRegularWindows(from: oldValue, in: workspace)
                }
                if let page = inspectedPage ?? webInspectionRequest?.page,
                    workspace.selectedSpaceID != oldValue.selectedSpaceID || selectedPage !== page
                        || space.selectedTabID.flatMap(workspace.profile(forTab:)) != page.profile
                {
                    stopWebInspection(for: page)
                }
                if workspace.websiteProfiles != oldValue.websiteProfiles {
                    for (id, page) in pages {
                        if let trail = page.restoredNavigationTrail,
                            !workspace.allowsWebKitTrail(trail, for: id, profile: page.profile)
                        {
                            page.restoredNavigationTrail = nil
                        }
                    }
                }
                cancelObsoleteHistoryStep()
            }
        }
        @Published private(set) var isPrivate = false
        @Published var error: String?
        @Published private(set) var onboardingPresented = false
        @Published private(set) var onboardingInProgress = false
        private(set) var onboardingShowsIntro = false
        private var startup = BrowserStartup()
        @Published var dialog: WebKitDialog?
        @Published private(set) var pendingWorkspaceChange: WorkspaceConfirmation?
        @Published var workspaceChangeNotice: (title: String, message: String)?
        @Published var auxiliary: MobileAuxiliarySession? {
            didSet { if auxiliary != nil { stopWebInspection() } }
        }
        @Published var auxiliaryPromotion: MobileAuxiliaryPromotion?
        @Published private(set) var auxiliaryCloseRequest: AuxiliaryCloseRequest?
        @Published var auxiliaryCloseFailure: String?
        @Published private(set) var privateIncomingLink: PrivateIncomingLink?
        @Published private(set) var blockingPending = true
        @Published private(set) var blockingFailure: String?
        @Published private(set) var webInspectionRequest: WebInspectionRequest?

        private weak var inspectedPage: WebKitPage?
        private(set) var driver = WebKitDriver()
        private var extensionOwner: AnyObject?
        private var restoreExtensionsTask: Task<Void, Never>?

        @available(iOS 18.4, *)
        var extensions: MobileExtensions? { extensionOwner as? MobileExtensions }
        let primaryWindowID = UUID()
        private var primarySelection: RegularWindowSelection
        private var primaryWindowRegistered = true
        private var secondarySelections: [UUID: RegularWindowSelection] = [:]
        private var regularWorkspace: Workspace?
        private var regularDriver: WebKitDriver?
        private var pages: [UUID: WebKitPage] = [:]
        private var pendingHistoryStep: HistoryStep?
        private var auxiliaryPages: [UUID: MobileAuxiliarySession] = [:]
        private var regularAuxiliaryPages: [UUID: MobileAuxiliarySession] = [:]
        private var retainedGlances: [UUID: MobileAuxiliarySession] = [:]
        private var auxiliaryOpening: UUID?
        private var regularPages: [UUID: WebKitPage] = [:]
        private var canSave = true
        private let stateURL: URL
        private let history: WebKitHistory
        private var profileImportActivity = ProfileImportActivity()
        private var cookieImportRunning = false
        private var reservedCookieProfiles = Set<UUID>()
        private let contentBlocker = WebKitContentBlocker()
        private var blockingTask: Task<Void, Never>?
        private var activeContentRules: [WKContentRuleList] = []
        private var tabsRestoringAfterBlocking: Set<UUID> = []
        private var pendingRoutedForms: [UUID: URL] = [:]
        #if DEBUG
            var sentTestIncomingURL = false
            var sentTestPrivateIncomingLinks = 0
            private var isTestingRegularWindows = false

            func beginRegularWindowTrial() {
                isTestingRegularWindows = true
            }
            private var failNextSettingsSave =
                ProcessInfo.processInfo.environment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] == "once"
            private var failContentBlocking =
                ProcessInfo.processInfo.environment["AVEN_UI_TEST_WORKSPACE"]
                    .flatMap(UUID.init(uuidString:)) == nil
                ? nil : ProcessInfo.processInfo.environment["AVEN_UI_TEST_FAIL_BLOCKING"]
        #endif

        public init() {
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
                    try? initial.saveMobile(to: stateURL)
                }
            #endif
            history = WebKitHistory(directory: stateURL.deletingLastPathComponent().appendingPathComponent("History"))
            let workspaceExists = FileManager.default.fileExists(atPath: stateURL.path)
            #if DEBUG
                let bypassOnboarding =
                    testID != nil
                    && ProcessInfo.processInfo.environment["AVEN_UI_TEST_SHOW_ONBOARDING"] != "1"
            #else
                let bypassOnboarding = false
            #endif
            var initial: Workspace
            var startupError: String?
            do {
                initial = try Workspace.loadMobile(from: stateURL, migrateURLCredentials: true)
                if !workspaceExists && !bypassOnboarding { initial.onboardingPending = true }
                initial.applyMobileStartupSelection()
            } catch {
                initial = Workspace()
                canSave = false
                startupError = "Could not open the saved workspace. Your file was kept. \(error.localizedDescription)"
            }
            workspace = initial
            primarySelection = RegularWindowSelection(workspace: initial)
            error = startupError
            if BrowserStartup.destination(
                engineAvailable: true, previewUpdate: false, onboardingPending: workspace.onboardingPending == true,
                startupError: error != nil, smoke: bypassOnboarding) == .onboarding
            {
                presentOnboarding()
            }
            if #available(iOS 18.4, *), canSave {
                let owner = MobileExtensions(
                    directory: stateURL.deletingLastPathComponent().appendingPathComponent("Extensions"),
                    refreshStyles: { [weak self] profile in self?.driver.refreshWebsiteStyles(in: profile) }
                ) { [weak self] entries in
                    guard let self else { throw SettingsError.unavailable }
                    var updated = workspace
                    updated.mobileExtensionInstallations = entries.isEmpty ? nil : entries
                    try saveSettings(updated)
                }
                extensionOwner = owner
                driver = WebKitDriver { profile, url in owner.styles(for: url, in: profile) }
                let registrations = initial.mobileExtensionInstallations ?? []
                restoreExtensionsTask = Task { await owner.restore(registrations) }
            }
            refreshBlocking(restoringWorkspace: true)
            if canSave, let pending = try? pendingCookieProfileMarkers(), !pending.isEmpty {
                Task { [weak self] in
                    guard let self else { return }
                    for file in pending { await clearPendingCookieProfile(file) }
                }
            }
        }

        var canPresentOnboarding: Bool { canSave && !isPrivate && !onboardingInProgress }

        func presentOnboarding() {
            guard canPresentOnboarding else { return }
            stopWebInspection()
            startup.presentOnboarding()
            onboardingInProgress = true
            onboardingShowsIntro = workspace.onboardingPending == true && workspace.onboardingIntroSeen != true
            if onboardingShowsIntro {
                var updated = workspace
                updated.onboardingIntroSeen = true
                // Completion still requires a successful write if recording the intro fails.
                try? saveSettings(updated)
            }
            onboardingPresented = true
        }

        func completeOnboarding() throws {
            guard onboardingPresented else { return }
            if workspace.onboardingPending == true {
                var updated = workspace
                updated.onboardingPending = nil
                updated.onboardingIntroSeen = nil
                try saveSettings(updated)
            }
            onboardingPresented = false
        }

        func deferExternalOpen(_ url: URL) -> Bool {
            startup.deferExternalOpen(.init(url: url, modifiers: 0))
        }

        func onboardingDidDismiss() {
            guard onboardingInProgress, !onboardingPresented else { return }
            onboardingInProgress = false
        }

        func takeDeferredExternalOpens() -> [BrowserStartup.ExternalOpen] {
            // Keep the queue while the browser exposes its normal content blocking retry.
            guard startup.showingOnboarding, !onboardingInProgress, !isPrivate, allowsNetworkNavigation else {
                return []
            }
            return startup.finishOnboarding()
        }

        func registerRegularWindow(_ window: UUID) -> Bool {
            guard !isPrivate, !onboardingInProgress, canSave else { return false }
            if window == primaryWindowID {
                if !primaryWindowRegistered {
                    guard conflictingWindow(for: space.visibleTabIDs, outside: window) == nil else { return false }
                    objectWillChange.send()
                    primaryWindowRegistered = true
                    prepareVisiblePages()
                }
                return true
            }
            if secondarySelections[window] != nil { return true }
            objectWillChange.send()
            secondarySelections[window] = RegularWindowSelection(workspace: workspace, keepSelection: false)
            return true
        }

        func unregisterRegularWindow(_ window: UUID) {
            if window == primaryWindowID {
                guard primaryWindowRegistered else { return }
                objectWillChange.send()
                primaryWindowRegistered = false
            } else {
                guard secondarySelections[window] != nil else { return }
                objectWillChange.send()
                secondarySelections.removeValue(forKey: window)
            }
        }

        private var regularWindowIDs: [UUID] {
            (primaryWindowRegistered ? [primaryWindowID] : [])
                + secondarySelections.keys.sorted { $0.uuidString < $1.uuidString }
        }

        private var allowsUnscopedPagePresentation: Bool {
            #if DEBUG
                if isTestingRegularWindows { return false }
            #endif
            return secondarySelections.isEmpty
        }

        func workspace(in window: UUID) -> Workspace? {
            if window == primaryWindowID { return primaryWindowRegistered ? workspace : nil }
            guard !isPrivate else { return nil }
            return secondarySelections[window]?.applying(to: workspace)
        }

        func space(in window: UUID) -> AvenSpace? {
            if window == primaryWindowID { return primaryWindowRegistered ? space : nil }
            guard !isPrivate else { return nil }
            return secondarySelections[window]?.activeSpace(in: workspace)
        }

        var spaceIndex: Int {
            workspace.spaceIndex(isPrivate ? workspace.selectedSpaceID : primarySelection.spaceID) ?? 0
        }

        var space: AvenSpace {
            let active = workspace.spaces[spaceIndex]
            return isPrivate ? active : primarySelection.activeSpace(in: workspace) ?? active
        }

        var selectedPage: WebKitPage? { selectedPage(in: primaryWindowID) }
        var selectedTab: AvenTab? { selectedTab(in: primaryWindowID) }
        var downloads: WebKitDownloads { driver.downloads }
        var canSplit: Bool { selectedTab != nil && space.visibleTabIDs.count < SplitLayout.limit }

        func selectedTab(in window: UUID) -> AvenTab? {
            guard let active = space(in: window) else { return nil }
            return active.tabs.first { $0.id == active.selectedTabID }
        }

        func selectedPage(in window: UUID) -> WebKitPage? {
            space(in: window)?.selectedTabID.flatMap { pages[$0] }
        }

        func page(_ id: UUID) -> WebKitPage? { pages[id] }

        func conflictingWindow(selectingTab id: UUID, in origin: UUID) -> UUID? {
            guard space(in: origin) != nil, let location = workspace.tabLocation(id) else { return nil }
            var target = workspace.spaces[location.space]
            target.selectedTabID = id
            return conflictingWindow(for: target.visibleTabIDs, outside: origin)
        }

        func conflictingWindow(selectingSpace id: UUID, in origin: UUID) -> UUID? {
            guard space(in: origin) != nil, let index = workspace.spaceIndex(id) else { return nil }
            var target = workspace.spaces[index]
            if let selection = secondarySelections[origin] { target.selectedTabID = selection.selectedTab(in: target) }
            return conflictingWindow(for: target.visibleTabIDs, outside: origin)
        }

        private func conflictingWindow(for tabs: [UUID], outside origin: UUID) -> UUID? {
            let requested = Set(tabs)
            return regularWindowIDs.first { id in
                guard id != origin, let active = space(in: id) else { return false }
                return !requested.isDisjoint(with: active.visibleTabIDs)
            }
        }

        private func reconcileRegularWindows(
            from previous: Workspace, in updated: Workspace, replacing: [UUID: UUID] = [:],
            retiring: Set<UUID> = []
        ) {
            guard !secondarySelections.isEmpty else { return }
            let primary = RegularWindowSelection(workspace: updated)
            var occupied = Set(primaryWindowRegistered ? primary.activeSpace(in: updated)?.visibleTabIDs ?? [] : [])
            for id in regularWindowIDs {
                guard var selection = secondarySelections[id] else { continue }
                selection.reconcile(from: previous, in: updated, replacing: replacing, retiring: retiring)
                if let active = selection.activeSpace(in: updated) {
                    if occupied.isDisjoint(with: active.visibleTabIDs) {
                        occupied.formUnion(active.visibleTabIDs)
                    } else {
                        selection.clearTab(in: active.id)
                    }
                }
                secondarySelections[id] = selection
            }
        }

        private func publishWorkspace(
            _ updated: Workspace, replacing: [UUID: UUID] = [:], retiring: Set<UUID> = []
        ) {
            if !replacing.isEmpty || !retiring.isEmpty {
                reconcileRegularWindows(from: workspace, in: updated, replacing: replacing, retiring: retiring)
            }
            workspace = updated
        }

        func canInspectOnMac(_ page: WebKitPage) -> Bool { webInspectionURL(for: page) != nil }

        func requestWebInspection(for page: WebKitPage) {
            guard webInspectionRequest == nil, !page.view.isInspectable,
                let url = webInspectionURL(for: page), let host = WebsiteProfile.host(of: url)
            else { return }
            webInspectionRequest = WebInspectionRequest(
                host: host, page: page, revision: page.pageActionRevision, url: url)
        }

        func resolveWebInspection(_ request: WebInspectionRequest, allow: Bool) {
            guard webInspectionRequest?.id == request.id else { return }
            webInspectionRequest = nil
            guard allow, let page = request.page, request.revision == page.pageActionRevision,
                webInspectionURL(for: page) == request.url,
                page.view.window?.windowScene?.activationState == .foregroundActive
            else { return }
            inspectedPage = page
            page.view.isInspectable = true
        }

        func stopWebInspection(for page: WebKitPage? = nil) {
            if let request = webInspectionRequest, page == nil || request.page === page {
                webInspectionRequest = nil
            }
            if let target = inspectedPage, page == nil || target === page {
                objectWillChange.send()
                target.view.isInspectable = false
                inspectedPage = nil
            }
        }

        private func webInspectionURL(for page: WebKitPage) -> URL? {
            guard !isPrivate, !onboardingInProgress, auxiliary == nil, auxiliaryOpening == nil,
                selectedPage === page, allowsNetworkNavigation, !page.isRestoringArchivedInteraction,
                space.selectedTabID.flatMap(workspace.profile(forTab:)) == page.profile,
                page.view.configuration.websiteDataStore.isPersistent,
                let url = page.pageActionURL, url.user == nil, url.password == nil
            else { return nil }
            return url
        }

        func selectTab(_ id: UUID) {
            selectTab(id, in: primaryWindowID)
        }

        @discardableResult
        func selectTab(_ id: UUID, in window: UUID) -> Bool {
            guard space(in: window) != nil, conflictingWindow(selectingTab: id, in: window) == nil else {
                return false
            }
            var updated = workspace
            if isPrivate {
                guard window == primaryWindowID, updated.selectTab(id, visitedAt: Date()) else { return false }
            } else {
                guard var selection = window == primaryWindowID ? primarySelection : secondarySelections[window],
                    selection.selectTab(id, in: &updated, visitedAt: Date())
                else { return false }
                if window == primaryWindowID {
                    updated = selection.applying(to: updated)
                } else {
                    secondarySelections[window] = selection
                }
            }
            workspace = updated
            if window == primaryWindowID { dismissDialog() }
            prepareVisiblePages()
            save()
            return true
        }

        func selectSpace(_ id: UUID) {
            selectSpace(id, in: primaryWindowID)
        }

        @discardableResult
        func selectSpace(_ id: UUID, in window: UUID) -> Bool {
            guard space(in: window) != nil, workspace.spaceIndex(id) != nil,
                conflictingWindow(selectingSpace: id, in: window) == nil
            else { return false }
            if window == primaryWindowID {
                dismissDialog()
                workspace.selectedSpaceID = id
                prepareVisiblePages()
                save()
            } else {
                guard var selection = secondarySelections[window], selection.selectSpace(id, in: workspace) else {
                    return false
                }
                objectWillChange.send()
                secondarySelections[window] = selection
                prepareVisiblePages()
            }
            return true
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
                let replacements = Dictionary(uniqueKeysWithValues: updated.changeSpaceProfile(at: index, to: profile))
                let retired = Array(replacements.keys)
                for id in retired { updated.tabNavigation?.removeValue(forKey: id) }
                _ = commitWorkspaceChange(updated, retiring: retired, replacing: replacements)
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
                for id in ids { updated.tabNavigation?.removeValue(forKey: id) }
                updated.deleteSpace(at: index)
                _ = commitWorkspaceChange(updated, retiring: ids)
            }
        }

        func exportSpace(_ id: UUID, to target: UUID) {
            guard !isPrivate else { return }
            var updated = workspace
            guard updated.exportSpace(id, toSpace: target) else { return }
            updated.selectedSpaceID = target
            if commitWorkspaceChange(updated, retiring: []) { dismissDialog() }
        }

        private struct OpenDocument: Equatable {
            let page: ObjectIdentifier
            let revision: UUID

            @MainActor init(_ page: WebKitPage) {
                self.page = ObjectIdentifier(page)
                revision = page.pageActionRevision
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

        func resolveWorkspaceConfirmation(_ id: UUID, approve: Bool) {
            guard let pending = pendingWorkspaceChange, pending.id == id else { return }
            pendingWorkspaceChange = nil
            if approve { pending.apply() }
        }

        private func expireWorkspaceConfirmation() {
            workspaceChangeNotice = (
                "Confirmation Expired",
                "The tabs or destination changed while confirmation was open. Review them and try again."
            )
        }

        var pageState: MenuPageState { pageState(in: primaryWindowID) }

        func pageState(in window: UUID) -> MenuPageState {
            let page = selectedPage(in: window)
            var state = MenuPageState()
            let ready = page?.isRestoringArchivedInteraction == false
            let stepping = pendingHistoryStep?.window == window
            state.exists = ready
            state.canGoBack =
                ready && allowsNetworkNavigation && !stepping
                && (page?.view.canGoBack == true || restoredHistory(in: window)?.step(forward: false) != nil)
            state.canGoForward =
                ready && allowsNetworkNavigation && !stepping
                && (page?.view.canGoForward == true || restoredHistory(in: window)?.step(forward: true) != nil)
            state.loading = stepping || page?.view.isLoading == true
            return state
        }

        private func restoredHistory(in window: UUID) -> WebKitNavigationTrail? {
            guard !isPrivate, canSave, allowsNetworkNavigation, !onboardingInProgress, allowsUnscopedPagePresentation,
                let selected = selectedTab(in: window), let page = pages[selected.id],
                page.canUseRestoredNavigationTrail, page.pageActionURL == selected.url,
                let trail = usableWebKitTrail(for: selected, profile: page.profile),
                page.navigationTrail == trail
            else { return nil }
            return trail
        }

        private func usableWebKitTrail(for tab: AvenTab, profile: UUID) -> WebKitNavigationTrail? {
            guard let trail = workspace.usableWebKitTrail(for: tab, profile: profile),
                trail.addresses.allSatisfy({ WebKitHistory.historyAddress($0) == $0 })
            else { return nil }
            return trail
        }

        func travelHistory(forward: Bool) {
            let window = primaryWindowID
            guard allowsNetworkNavigation, pendingHistoryStep == nil, let source = selectedPage(in: window),
                !source.isRestoringArchivedInteraction
            else { return }
            if forward, source.view.canGoForward {
                source.view.goForward()
                return
            }
            if !forward, source.view.canGoBack {
                source.view.goBack()
                return
            }
            savedHistoryStep(from: source, forward: forward)?()
        }

        func savedHistoryStep(from source: WebKitPage, forward: Bool, byGesture: Bool = false) -> (() -> Void)? {
            let window = primaryWindowID
            guard pendingHistoryStep == nil, selectedPage(in: window) === source,
                !byGesture || canUseHistoryGesture(from: source),
                let tab = selectedTab(in: window), let trail = restoredHistory(in: window),
                let destination = trail.step(forward: forward)
            else { return nil }

            let revision = source.pageActionRevision
            return { [weak self, weak source] in
                guard let self, let source, pendingHistoryStep == nil,
                    selectedPage(in: window) === source, source.pageActionRevision == revision,
                    restoredHistory(in: window) == trail, !byGesture || canUseHistoryGesture(from: source)
                else { return }
                beginHistoryStep(
                    HistoryStep(
                        stagingID: UUID(), window: window, tab: tab.id, source: source, revision: revision,
                        original: trail, destination: destination, byGesture: byGesture))
            }
        }

        private func canUseHistoryGesture(from source: WebKitPage) -> Bool {
            pendingWorkspaceChange == nil && dialog == nil && auxiliary == nil
                && source.view.findInteraction?.isFindNavigatorVisible != true
        }

        private func beginHistoryStep(_ attempt: HistoryStep) {
            guard let url = attempt.destination.current else { return }
            let source = attempt.source
            let window = attempt.window
            let trail = attempt.original
            objectWillChange.send()
            pendingHistoryStep = attempt
            let stagingDriver = driver
            stagingDriver.createPage(attempt.stagingID, profile: trail.profile) {
                [weak self, weak stagingDriver] page, _ in
                guard let self, pendingHistoryStep?.stagingID == attempt.stagingID,
                    selectedPage(in: window) === source, source.pageActionRevision == attempt.revision,
                    restoredHistory(in: window) == trail, !attempt.byGesture || canUseHistoryGesture(from: source)
                else {
                    stagingDriver?.closePage(attempt.stagingID)
                    self?.endHistoryStep(attempt.stagingID)
                    return
                }
                guard let page else { endHistoryStep(attempt.stagingID, reportFailure: true); return }
                page.collectsNavigationTrail = true
                page.loadSavedHistoryAddress(url) { [weak self, weak page] loaded in
                    guard let self, let page, pendingHistoryStep?.stagingID == attempt.stagingID else { return }
                    finishHistoryStep(attempt, page: page, loaded: loaded)
                }
            }
        }

        func reloadSelectedPage() {
            guard allowsNetworkNavigation, let page = selectedPage, !page.isRestoringArchivedInteraction else { return }
            if let attempt = pendingHistoryStep { endHistoryStep(attempt.stagingID) }
            page.view.reload()
        }

        func stopPageLoading() {
            if let attempt = pendingHistoryStep {
                endHistoryStep(attempt.stagingID)
            } else {
                selectedPage?.view.stopLoading()
            }
        }

        private func cancelObsoleteHistoryStep() {
            guard let attempt = pendingHistoryStep else { return }
            if selectedPage(in: attempt.window) !== attempt.source
                || attempt.source.pageActionRevision != attempt.revision
                || restoredHistory(in: attempt.window) != attempt.original
            {
                endHistoryStep(attempt.stagingID)
            }
        }

        private func finishHistoryStep(_ attempt: HistoryStep, page: WebKitPage, loaded: Bool) {
            guard selectedPage(in: attempt.window) === attempt.source,
                attempt.source.pageActionRevision == attempt.revision,
                restoredHistory(in: attempt.window) == attempt.original,
                pendingWorkspaceChange == nil, dialog == nil, auxiliary == nil,
                !attempt.byGesture || attempt.source.view.findInteraction?.isFindNavigatorVisible != true
            else { endHistoryStep(attempt.stagingID); return }
            guard loaded else { endHistoryStep(attempt.stagingID, reportFailure: true); return }
            page.completeSavedHistoryLoad()
            page.restoredNavigationTrail = attempt.destination
            guard page.navigationTrail == attempt.destination else {
                endHistoryStep(attempt.stagingID, reportFailure: true)
                return
            }
            var updated = workspace
            _ = updated.updateNavigation(
                tab: attempt.tab, from: page.snapshot(), isPrivate: false, restoreSession: false)
            _ = updated.setWebKitTrail(attempt.destination, for: attempt.tab)
            do {
                try writeSettings(updated)
            } catch {
                endHistoryStep(attempt.stagingID, reportFailure: true)
                return
            }

            pendingHistoryStep = nil
            retire(attempt.tab)
            driver.reidentifyPage(attempt.stagingID, as: attempt.tab)
            installTabPage(page, id: attempt.tab)
            workspace = updated
            if let address = attempt.destination.current {
                page.didFinishVisit?(address, page.view.title ?? "", Date())
            }
        }

        private func endHistoryStep(_ stagingID: UUID, reportFailure: Bool = false) {
            guard pendingHistoryStep?.stagingID == stagingID else { return }
            objectWillChange.send()
            pendingHistoryStep = nil
            driver.closePage(stagingID)
            if reportFailure { error = "Couldn’t open that saved history page. The current page was kept." }
        }

        func commandProfileID(editingCurrent: Bool) -> UUID {
            commandProfileID(editingCurrent: editingCurrent, in: primaryWindowID) ?? space.profileID
        }

        func commandProfileID(editingCurrent: Bool, in window: UUID) -> UUID? {
            guard let active = space(in: window) else { return nil }
            guard editingCurrent, let id = active.selectedTabID else { return active.profileID }
            return pages[id]?.profile ?? workspace.profile(forTab: id) ?? active.profileID
        }

        private func commandPreferences(editingCurrent: Bool, in window: UUID) -> ProfilePreferences? {
            commandProfileID(editingCurrent: editingCurrent, in: window).map(profilePreferences)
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
            var updated = workspace
            let retained = updated.webKitNavigation?.filter { $0.value.profile != profile }
            if updated.webKitNavigation != retained {
                updated.webKitNavigation = retained
                try saveSettings(updated)
            }
            for page in pages.values where page.profile == profile { page.clearNavigationTrail() }
            try await history.clear(profile: profile)
        }

        func importHistory(_ source: WebKitHistory.HistoryImport, profile: UUID) async throws -> ProfileImportSummary {
            try profileImportActivity.begin(
                profile, in: workspace, privateSession: isPrivate, compatibleEngine: canSave)
            defer { profileImportActivity.finish(profile) }
            return try await history.importHistory(source, profile: profile)
        }

        private var pendingCookieProfiles: URL {
            stateURL.deletingLastPathComponent().appendingPathComponent("Pending Cookie Profiles", isDirectory: true)
        }

        private func pendingCookieProfileMarkers() throws -> [URL] {
            do {
                return try FileManager.default.contentsOfDirectory(
                    at: pendingCookieProfiles, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            } catch let error as CocoaError where [.fileReadNoSuchFile, .fileNoSuchFile].contains(error.code) {
                return []
            }
        }

        private func pendingCookieProfileIDs() throws -> Set<UUID> {
            try Set(pendingCookieProfileMarkers().compactMap { UUID(uuidString: $0.lastPathComponent) })
        }

        func importCookies(_ source: WebKitCookieImport, profileName: String) async throws -> ProfileImportSummary {
            guard !isPrivate, canSave else { throw WorkspaceMigrationError.unavailableWorkspace }
            guard !cookieImportRunning else { throw ProfileDataImportError.alreadyImporting }
            cookieImportRunning = true
            defer { cookieImportRunning = false }
            var pending = workspace
            guard let profile = pending.addProfile(name: profileName, icon: nil, isPrivate: isPrivate) else {
                throw SettingsError.invalidProfile
            }
            try profileImportActivity.begin(
                profile.id, in: pending, privateSession: isPrivate, compatibleEngine: canSave)
            defer { profileImportActivity.finish(profile.id) }
            reservedCookieProfiles.insert(profile.id)
            defer { reservedCookieProfiles.remove(profile.id) }
            let registered = await WKWebsiteDataStore.allDataStoreIdentifiers
            guard !isPrivate, canSave, !registered.contains(profile.id) else {
                throw WorkspaceMigrationError.unavailableWorkspace
            }
            try FileManager.default.createDirectory(at: pendingCookieProfiles, withIntermediateDirectories: true)
            let file = pendingCookieProfiles.appendingPathComponent(profile.id.uuidString)
            try writeCookieMarker(.staged, to: file)
            do {
                let result = try await source.stage(in: WKWebsiteDataStore(forIdentifier: profile.id))
                if result.imported == 0 {
                    reservedCookieProfiles.remove(profile.id)
                    await clearPendingCookieProfile(file)
                    return result
                }
                guard !isPrivate, canSave else { throw WorkspaceMigrationError.unavailableWorkspace }
                var updated = workspace
                updated.profiles.append(profile)
                try updated.validate()
                try writeCookieMarker(.publishing, to: file)
                do {
                    try saveSettings(updated)
                } catch {
                    if let saved = try? WorkspaceSnapshot.decode(Data(contentsOf: stateURL)).workspace,
                        !saved.profiles.contains(where: { $0.id == profile.id })
                    {
                        try? writeCookieMarker(.staged, to: file)
                    }
                    throw error
                }
                try? FileManager.default.removeItem(at: file)
                return result
            } catch {
                reservedCookieProfiles.remove(profile.id)
                await clearPendingCookieProfile(file)
                throw error
            }
        }

        private func writeCookieMarker(_ marker: WorkspaceFileMigration.CookieProfileMarker, to file: URL) throws {
            try Data(marker.rawValue.utf8).write(to: file, options: .atomic)
        }

        private func clearPendingCookieProfile(_ file: URL) async {
            guard let id = UUID(uuidString: file.lastPathComponent),
                let data = try? WorkspaceFile.readLocal(file, maximumSize: 16),
                let marker = WorkspaceFileMigration.CookieProfileMarker(
                    rawValue: String(decoding: data, as: UTF8.self)),
                reservedCookieProfiles.insert(id).inserted
            else { return }
            defer { reservedCookieProfiles.remove(id) }
            let exists = (await WKWebsiteDataStore.allDataStoreIdentifiers).contains(id)
            guard let regular = isPrivate ? regularWorkspace : workspace, canSave else { return }
            if regular.profiles.contains(where: { $0.id == id }) {
                try? FileManager.default.removeItem(at: file)
                return
            }
            guard marker.permitsDiscard(id, in: regular) else { return }
            if !exists {
                try? FileManager.default.removeItem(at: file)
                return
            }
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                try? FileManager.default.removeItem(at: file)
            } catch {
                // A store can remain registered while the network process holds it. Clear its staged data now.
                let latest = isPrivate ? regularWorkspace : workspace
                guard canSave, marker.permitsDiscard(id, in: latest)
                else { return }
                await WebKitCookieImport.clearStagedCookies(in: WKWebsiteDataStore(forIdentifier: id))
            }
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

        var browserShortcuts: [MobileBrowserShortcut] {
            MobileBrowserShortcut.resolve(
                isPrivate ? regularWorkspace?.mobileShortcutOverrides : workspace.mobileShortcutOverrides)
        }

        func updateBrowserShortcut(_ command: BrowserCommand, override value: ShortcutOverride?) throws {
            var updated = workspace
            updated.mobileShortcutOverrides = try MobileBrowserShortcut.updating(
                workspace.mobileShortcutOverrides, command: command, override: value)
            try saveSettings(updated)
        }

        func updateGeneralPreferences(_ change: (inout BrowserPreferences) -> Void) throws {
            var updated = workspace
            let restoredSession = preferences.restoreSession
            guard let effects = updated.updateBrowserPreferences(change) else { throw SettingsError.invalidPreference }
            try saveSettings(updated)
            if preferences.restoreSession != restoredSession {
                for page in pages.values {
                    page.collectsNavigationTrail = preferences.restoreSession
                    page.clearNavigationTrail()
                }
            }
            if effects.contentBlockingChanged { refreshBlocking() }
        }

        func setBlockingException(_ input: SiteBlockingException) throws {
            let rule = try input.normalized()
            try updateGeneralPreferences { $0.contentBlocking.replaceException(rule) }
        }

        func removeBlockingException(_ host: String) throws {
            try updateGeneralPreferences { $0.contentBlocking.removeException(host) }
        }

        func retryContentBlocking() {
            guard !blockingPending else { return }
            refreshBlocking()
        }

        var allowsNetworkNavigation: Bool { !blockingPending && blockingFailure == nil }

        var blockingNavigationMessage: String {
            blockingFailure ?? "Aven is preparing content blocking. Try again when it’s ready."
        }

        private func refreshBlocking(restoringWorkspace: Bool = false) {
            if let attempt = pendingHistoryStep { endHistoryStep(attempt.stagingID) }
            if restoringWorkspace {
                tabsRestoringAfterBlocking = Set(workspace.spaces.flatMap { $0.tabs.map(\.id) })
            }
            blockingTask?.cancel()
            blockingPending = true
            blockingFailure = nil
            driver.setAllowsNetworkNavigation(false)
            regularDriver?.setAllowsNetworkNavigation(false)
            let settings = preferences.contentBlocking
            #if DEBUG
                let simulateFailure =
                    (settings.blockAds || settings.blockTrackers)
                    && (failContentBlocking == "every" || (restoringWorkspace && failContentBlocking == "initial")
                        || (!restoringWorkspace && failContentBlocking == "update"))
                if simulateFailure && failContentBlocking != "every" { failContentBlocking = nil }
            #endif
            blockingTask = Task { @MainActor [weak self, contentBlocker] in
                guard !Task.isCancelled else { return }
                do {
                    #if DEBUG
                        if simulateFailure { throw CocoaError(.fileReadCorruptFile) }
                    #endif
                    let rules: [WKContentRuleList]
                    if !settings.blockAds && !settings.blockTrackers {
                        rules = []
                    } else if let contentBlocker {
                        rules = try await contentBlocker.rules(for: settings)
                    } else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    guard let self, !Task.isCancelled else { return }
                    activeContentRules = rules
                    driver.applyContentRules(rules)
                    regularDriver?.applyContentRules(rules)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    blockingFailure =
                        activeContentRules.isEmpty
                        ? "Content blocking is unavailable. Page loads are paused until Aven can prepare the filters."
                        : "Couldn’t update content blocking. Page navigation is paused. Open pages can still make "
                            + "requests under the previous filters."
                }
                await self?.restoreExtensionsTask?.value
                guard let self, !Task.isCancelled else { return }
                restoreExtensionsTask = nil
                blockingPending = false
                guard allowsNetworkNavigation else { return }
                driver.setAllowsNetworkNavigation(true)
                regularDriver?.setAllowsNetworkNavigation(true)
                prepareVisiblePages()
            }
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
            guard !(try pendingCookieProfileIDs()).contains(id),
                updated.removeProfile(id, isImporting: profileImportActivity.contains(id))
            else {
                throw SettingsError.profileInUse
            }
            try saveSettings(updated)
            if #available(iOS 18.4, *) { extensions?.discardProfiles([id]) }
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

        func clearArchivedTabs(profile: UUID? = nil) throws {
            if let profile {
                guard !isPrivate, workspace.profiles.contains(where: { $0.id == profile }) else {
                    throw SettingsError.invalidProfile
                }
            }
            let removedIDs = (workspace.archivedTabs ?? []).filter { profile == nil || $0.profileID == profile }
                .map(\.id)
            var updated = workspace
            updated.clearArchivedTabs(profile: profile)
            if isPrivate { workspace = updated } else { try saveSettings(updated) }
            driver.discardArchivedInteractions(removedIDs)
            if !isPrivate { discardRetainedGlances(removedIDs) }
        }

        var retainedGlanceArchiveIDs: Set<UUID> { isPrivate ? [] : Set(retainedGlances.keys) }

        func hasRetainedGlances(profile: UUID? = nil) -> Bool {
            !isPrivate && retainedGlances.values.contains { profile == nil || $0.page.profile == profile }
        }

        private func discardRetainedGlances(_ archiveIDs: [UUID]) {
            for archiveID in archiveIDs {
                if let session = retainedGlances.removeValue(forKey: archiveID) { driver.closePage(session.id) }
            }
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
            var protected = Set(pages.keys)
            for selection in secondarySelections.values { protected.formUnion(selection.selectedTabIDs) }
            guard updated.archiveUnloadedTabs(now: now, loaded: protected) else { return }
            try? saveSettings(updated)
        }

        private func saveSettings(
            _ updated: Workspace, retiring ids: [UUID] = [], replacing replacements: [UUID: UUID] = [:]
        ) throws {
            try writeSettings(updated)
            for id in ids { retire(id) }
            publishWorkspace(updated, replacing: replacements, retiring: Set(ids))
        }

        private func writeSettings(_ updated: Workspace) throws {
            guard !isPrivate, canSave else { throw SettingsError.unavailable }
            #if DEBUG
                let environment = ProcessInfo.processInfo.environment
                if environment["AVEN_UI_TEST_WORKSPACE"].flatMap(UUID.init(uuidString:)) != nil,
                    environment["AVEN_UI_TEST_FAIL_SETTINGS_SAVE"] == "1" || failNextSettingsSave
                {
                    failNextSettingsSave = false
                    throw SettingsError.saveFailed
                }
            #endif
            do {
                try updated.saveMobile(
                    to: stateURL, includeSessionHistory: false, includeWebKitHistory: true,
                    includeMobileExtensions: true)
            } catch {
                throw SettingsError.saveFailed
            }
        }

        private func commitWorkspaceChange(
            _ updated: Workspace, retiring ids: [UUID], replacing replacements: [UUID: UUID] = [:]
        ) -> Bool {
            do {
                try saveSettings(updated, retiring: ids, replacing: replacements)
            } catch {
                workspaceChangeNotice = (
                    "Couldn’t Save Workspace Changes", "Your tabs and Spaces are still in place. Try again."
                )
                return false
            }
            prepareVisiblePages()
            return true
        }

        func commandProviders(editingCurrent: Bool, in window: UUID? = nil) -> [SearchProvider] {
            commandPreferences(editingCurrent: editingCurrent, in: window ?? primaryWindowID)?.searchProviders ?? []
        }

        func resolve(_ text: String, editingCurrent: Bool, in window: UUID? = nil) -> NavigationInput? {
            guard let preferences = commandPreferences(editingCurrent: editingCurrent, in: window ?? primaryWindowID)
            else { return nil }
            return NavigationInput.resolve(
                text, searchEngine: preferences.searchEngine, applicationForURL: { _ in nil })
        }

        func submit(_ text: String, newTab: Bool, split: Bool, in window: UUID? = nil) -> Bool {
            let origin = window ?? primaryWindowID
            guard space(in: origin) != nil else { return false }
            switch resolve(text, editingCurrent: !newTab, in: origin) {
            case .page(let url), .search(let url):
                return submitURL(url, newTab: newTab, split: split, in: origin)
            case .application, nil:
                return rejectLocation("Enter a valid web address or search.", in: origin)
            }
        }

        func search(_ text: String, provider: SearchProvider?, newTab: Bool, split: Bool, in window: UUID? = nil)
            -> Bool
        {
            let origin = window ?? primaryWindowID
            guard let preferences = commandPreferences(editingCurrent: !newTab, in: origin),
                let url = provider.map({ $0.url(for: text) }) ?? preferences.searchEngine.url(text)
            else { return false }
            return submitURL(url, newTab: newTab, split: split, in: origin)
        }

        private func submitURL(_ url: URL, newTab: Bool, split: Bool, in window: UUID) -> Bool {
            guard let active = space(in: window),
                !split || (window == primaryWindowID && allowsUnscopedPagePresentation)
            else { return false }
            guard WebKitPage.supports(url) else {
                return rejectLocation("This address can’t open in WebKit.", in: window)
            }
            if newTab || active.selectedTabID == nil || split {
                if window == primaryWindowID {
                    openTab(url, beside: split ? active.selectedTabID : nil)
                } else if !openTab(url, in: window) {
                    return false
                }
            } else if let id = active.selectedTabID {
                guard navigate(id, to: url, in: window) else {
                    return rejectLocation(blockingNavigationMessage, in: window)
                }
            }
            if window == primaryWindowID { error = nil }
            return true
        }

        private func rejectLocation(_ message: String, in window: UUID) -> Bool {
            if window == primaryWindowID { error = message }
            return false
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

        func openExternal(_ url: URL) {
            guard WebsiteProfile.host(of: url) != nil else { return }
            if isPrivate {
                if privateIncomingLink == nil { privateIncomingLink = PrivateIncomingLink(url: url) }
                return
            }
            switch workspace.externalDestination(for: url, glanceChord: false) {
            case .space(let id):
                afterClosingQuickView(action: "Open in Space") { [weak self] in
                    self?.dismissAuxiliaryPresentation()
                    self?.openTab(url, inSpace: id)
                }
            case .glance:
                openAuxiliary(url, mode: .glance)
            }
        }

        func openExternal(_ url: URL, in window: UUID) -> RegularWindowExternalOpenResult {
            guard !isPrivate, !onboardingInProgress, let active = space(in: window),
                WebsiteProfile.host(of: url) != nil, url.user == nil, url.password == nil
            else { return .unavailable }
            guard
                case .space(let target) = workspace.externalDestination(
                    for: url, glanceChord: false, currentSpace: active.id)
            else { return .glanceUnavailable }
            guard allowsNetworkNavigation else { return .navigationPaused }
            guard let index = workspace.spaceIndex(target) else { return .unavailable }
            do {
                return try openRegularTab(url, in: window, at: index) ? .opened : .unavailable
            } catch {
                return .saveFailed
            }
        }

        func resolvePrivateIncomingLink(_ request: PrivateIncomingLink, open: Bool) {
            guard isPrivate, privateIncomingLink?.id == request.id else { return }
            privateIncomingLink = nil
            guard open else { return }
            dismissAuxiliaryPresentation()
            openTab(request.url)
        }

        func openAuxiliary(
            _ url: URL? = nil, mode: LinkPresentation, profile: UUID? = nil, source: UUID? = nil,
            webLink: Bool = false
        ) {
            let quick = mode == .quickView
            let records = workspace.glances ?? []
            switch workspace.auxiliaryOpen(
                url, profileID: profile, quickView: quick, isPrivate: isPrivate, onboarding: false,
                webLink: webLink, existingGlances: records)
            {
            case .unavailable:
                break
            case .existing(let id):
                reopenGlance(id)
            case .create(let record):
                let owner: UUID?
                if quick, let active = auxiliary, active.id == source {
                    owner = active.kind.owner(of: active.id)
                } else {
                    owner = source
                }
                afterClosingQuickView(action: quick ? "Open Next Quick View" : "Open in Glance") { [weak self] in
                    self?.dismissAuxiliaryPresentation()
                    self?.createAuxiliary(record, kind: quick ? .quickView(source: owner) : .glance(source: source))
                }
            }
        }

        var availableGlances: [GlanceRecord] {
            guard !isPrivate else { return [] }
            return (workspace.glances ?? []).sorted { $0.updatedAt > $1.updatedAt }
        }

        func reopenGlance(_ id: UUID) {
            guard !isPrivate, auxiliary?.id != id else { return }
            afterClosingQuickView(action: "Open Glance") { [weak self] in
                guard let self, let record = workspace.glances?.first(where: { $0.id == id }) else { return }
                dismissAuxiliaryPresentation()
                if let session = auxiliaryPages[id] {
                    touchAuxiliary(session)
                    auxiliary = session
                } else {
                    createAuxiliary(record, kind: .glance(source: nil))
                }
            }
        }

        private func createAuxiliary(_ record: GlanceRecord, kind: AuxiliarySessionKind) {
            let opening = UUID()
            auxiliaryOpening = opening
            createAuxiliary(record, kind: kind, opening: opening)
        }

        private func createAuxiliary(_ record: GlanceRecord, kind: AuxiliarySessionKind, opening: UUID) {
            guard auxiliaryOpening == opening else { return }
            guard !blockingPending else {
                let originalDriver = driver
                let task = blockingTask
                Task { @MainActor [weak self] in
                    await task?.value
                    guard let self, driver === originalDriver else { return }
                    createAuxiliary(record, kind: kind, opening: opening)
                }
                return
            }
            guard allowsNetworkNavigation else {
                auxiliaryOpening = nil
                return
            }
            driver.createPage(record.id, profile: record.profileID) { [self] page, failure in
                guard auxiliaryOpening == opening else { return }
                auxiliaryOpening = nil
                guard let page else { error = failure; return }
                let session = MobileAuxiliarySession(record: record, kind: kind, page: page)
                auxiliaryPages[session.id] = session
                auxiliary = session
                installAuxiliaryPage(session)
                touchAuxiliary(session)
                if record.url.absoluteString != "about:blank" { _ = page.load(record.url) }
            }
        }

        private func touchAuxiliary(_ session: MobileAuxiliarySession) {
            session.record.updatedAt = Date()
            if !session.kind.isQuickView, workspace.saveGlance(session.record) { save() }
        }

        func archiveInactiveGlances(now: Date = Date(), while canArchive: () -> Bool) async {
            guard !isPrivate, canSave else { return }
            let hours = (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours
            let inactive = availableGlances.filter { $0.isInactive(now: now, hours: hours) }
            let originalDriver = driver
            for record in inactive {
                guard canArchive(), !isPrivate, driver === originalDriver, auxiliary == nil, auxiliaryOpening == nil
                else { return }
                guard (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours == hours else { return }
                guard workspace.glances?.contains(record) == true else { continue }
                guard let session = auxiliaryPages[record.id] else {
                    closeAuxiliary(record.id)
                    continue
                }
                let page = session.page
                guard session.dialog == nil, page.mediaPermission == nil, page.pageActionURL == record.url else {
                    continue
                }
                let revision = page.pageActionRevision
                let playback = await page.view.requestMediaPlaybackState()
                guard canArchive(), !isPrivate, driver === originalDriver, auxiliary == nil, auxiliaryOpening == nil
                else { return }
                guard auxiliaryPages[record.id] === session, workspace.glances?.contains(record) == true,
                    (workspace.preferences ?? BrowserPreferences()).glanceArchiveHours == hours,
                    page.pageActionRevision == revision, page.pageActionURL == record.url,
                    session.dialog == nil, page.mediaPermission == nil,
                    page.view.cameraCaptureState == .none, page.view.microphoneCaptureState == .none,
                    page.view.fullscreenState == .notInFullscreen, playback == .none || playback == .paused
                else { continue }
                archiveLiveGlance(session)
            }
        }

        private func archiveLiveGlance(_ session: MobileAuxiliarySession) {
            var updated = workspace
            guard updated.removeGlance(session.id, archive: true), let archived = updated.archivedTabs?.last else {
                return
            }
            do { try saveSettings(updated) } catch { return }
            auxiliaryPages.removeValue(forKey: session.id)
            retainedGlances[archived.id] = session
            // Keep the current document in place until the archive is restored or explicitly cleared.
            session.page.route = { _, _ in true }
            session.page.view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
        }

        func parentGlance(for session: MobileAuxiliarySession) -> MobileAuxiliarySession? {
            guard session.kind.isQuickView, let source = session.kind.owner(of: session.id),
                let parent = auxiliaryPages[source], !parent.kind.isQuickView
            else { return nil }
            return parent
        }

        func closePresentedAuxiliary() {
            afterClosingQuickView(action: "Close Quick View") { [weak self] in
                self?.returnFromPresentedAuxiliary()
            }
        }

        private func returnFromPresentedAuxiliary() {
            let parent = auxiliary.flatMap(parentGlance(for:))
            dismissAuxiliaryPresentation()
            auxiliary = parent
        }

        func archiveGlance(_ id: UUID) {
            guard let session = auxiliaryPages[id] else { closeAuxiliary(id); return }
            afterConfirmingClose(session, action: "Archive Glance") { [weak self] in
                self?.closeAuxiliary(id)
            }
        }

        func needsCloseWarning(_ session: MobileAuxiliarySession) -> Bool {
            session.page.committedURL.flatMap(WebsiteProfile.host(of:)) != nil
        }

        private func afterClosingQuickView(action: String, perform: @escaping () -> Void) {
            guard let session = auxiliary, session.kind.isQuickView else { perform(); return }
            afterConfirmingClose(session, action: action, perform: perform)
        }

        private func afterConfirmingClose(
            _ session: MobileAuxiliarySession, action: String, perform: @escaping () -> Void
        ) {
            guard auxiliaryCloseRequest == nil else { return }
            guard needsCloseWarning(session) else { perform(); return }
            auxiliaryCloseFailure = nil
            auxiliaryCloseRequest = AuxiliaryCloseRequest(
                session: session.id, revision: session.page.pageActionRevision, page: ObjectIdentifier(session.page),
                title: session.kind.isQuickView ? "Close This Quick View?" : "Archive This Glance?",
                action: action, apply: perform)
        }

        func resolveAuxiliaryClose(_ request: AuxiliaryCloseRequest, close: Bool) {
            guard auxiliaryCloseRequest?.id == request.id else { return }
            auxiliaryCloseRequest = nil
            guard close else { return }
            guard let session = auxiliaryPages[request.session], ObjectIdentifier(session.page) == request.page,
                session.page.pageActionRevision == request.revision
            else {
                auxiliaryCloseFailure = "The page changed. Review it and try again."
                return
            }
            request.apply()
        }

        private func dismissAuxiliaryPresentation() {
            auxiliaryOpening = nil
            auxiliaryCloseRequest = nil
            auxiliaryCloseFailure = nil
            guard let current = auxiliary else { return }
            current.page.answerMediaPermission(allowed: false)
            current.dismissDialog()
            auxiliary = nil
            auxiliaryPromotion = nil
            if current.kind.isQuickView {
                closeAuxiliary(current.id, archive: false)
            } else {
                touchAuxiliary(current)
            }
        }

        private func closeAuxiliary(_ id: UUID, archive: Bool = true) {
            if archive, !isPrivate {
                var updated = workspace
                if updated.removeGlance(id, archive: true) {
                    do {
                        try saveSettings(updated)
                    } catch {
                        auxiliaryCloseFailure = "Aven couldn’t save the archive. The Glance is still available."
                        return
                    }
                }
            }
            if auxiliary?.id == id {
                auxiliary = nil
                auxiliaryPromotion = nil
            }
            if let session = auxiliaryPages.removeValue(forKey: id) {
                session.dismissDialog()
                driver.closePage(id)
            }
        }

        private func retireAuxiliaryPages() {
            auxiliaryOpening = nil
            auxiliaryCloseRequest = nil
            auxiliaryCloseFailure = nil
            if let auxiliary { auxiliary.dismissDialog() }
            auxiliary = nil
            auxiliaryPromotion = nil
            for id in auxiliaryPages.keys { driver.closePage(id) }
            auxiliaryPages.removeAll()
        }

        func navigateAuxiliary(_ session: MobileAuxiliarySession, text: String) {
            guard auxiliary === session,
                let resolution = NavigationInput.resolve(
                    text, searchEngine: profilePreferences(session.page.profile).searchEngine,
                    applicationForURL: { _ in nil })
            else { session.message = "Enter a web address or search terms."; return }
            switch resolution {
            case .page(let url), .search(let url):
                guard WebKitPage.supports(url) else {
                    session.message = "This address cannot open in Glance."
                    return
                }
                guard allowsNetworkNavigation else {
                    session.message = blockingNavigationMessage
                    return
                }
                session.record.pendingWebNavigation = nil
                _ = session.page.load(url)
            case .application:
                session.message = "This address cannot open in Glance."
            }
        }

        func promoteAuxiliary(_ session: MobileAuxiliarySession, into destination: UUID) {
            guard auxiliary === session, let index = workspace.spaceIndex(destination),
                let url = session.page.pageActionURL
            else { return }
            let binding = workspace.websiteProfile(for: url, isPrivate: isPrivate)
            let profile = binding ?? workspace.spaces[index].profileID
            guard !isPrivate || profile == session.page.profile else { return }
            switch AuxiliaryBrowsing.promotion(
                sourceProfile: session.page.profile, destinationProfile: profile,
                isQuickView: session.kind.isQuickView, isMaximized: true)
            {
            case .reload:
                auxiliaryPromotion = MobileAuxiliaryPromotion(
                    session: session.id, name: workspace.spaces[index].name, destination: destination, profile: profile,
                    url: url, binding: binding, pageActionRevision: session.page.pageActionRevision)
            case .adopt, .animate:
                var updated = workspace
                guard
                    updated.adoptAuxiliaryTab(
                        session.id, url: url, title: session.page.view.title ?? session.record.title,
                        profile: session.page.profile, inSpace: destination, isPrivate: isPrivate, visitedAt: Date())
                else { return }
                _ = updated.selectTab(session.id, visitedAt: Date())
                guard commitAuxiliaryPromotion(updated, keeping: session) else { return }
                session.dismissDialog()
                session.page.view.removeFromSuperview()
                auxiliaryPages.removeValue(forKey: session.id)
                auxiliary = nil
                installTabPage(session.page, id: session.id)
                dismissDialog()
                prepareVisiblePages()
            }
        }

        func confirmAuxiliaryPromotion(_ request: MobileAuxiliaryPromotion) {
            auxiliaryPromotion = nil
            guard let session = auxiliary, session.id == request.session,
                auxiliaryPages[session.id] === session
            else { return }
            let binding = workspace.websiteProfile(for: request.url, isPrivate: isPrivate)
            guard !isPrivate, let index = workspace.spaceIndex(request.destination),
                session.page.pageActionRevision == request.pageActionRevision,
                session.page.pageActionURL == request.url, binding == request.binding,
                (binding ?? workspace.spaces[index].profileID) == request.profile
            else {
                session.message = "The page or destination changed. Review it and try opening it again."
                return
            }
            var updated = workspace
            let id = updated.appendNavigationTab(request.url, profileID: binding, inSpace: index)
            _ = updated.selectTab(id, visitedAt: Date())
            _ = updated.removeGlance(session.id, archive: false)
            guard commitAuxiliaryPromotion(updated, keeping: session) else { return }
            closeAuxiliary(session.id, archive: false)
            dismissDialog()
            prepareVisiblePages()
        }

        private func commitAuxiliaryPromotion(_ updated: Workspace, keeping session: MobileAuxiliarySession) -> Bool {
            if isPrivate {
                workspace = updated
                return true
            }
            do {
                try saveSettings(updated)
                return true
            } catch {
                session.message = "Aven couldn’t save the destination tab. This page is still open."
                return false
            }
        }

        private func installAuxiliaryPage(_ session: MobileAuxiliarySession) {
            let page = session.page
            page.requestedClose = { [weak self, weak session] in
                guard let self, let session, auxiliaryPages[session.id] === session else { return }
                if auxiliary === session, session.kind.isQuickView {
                    returnFromPresentedAuxiliary()
                } else {
                    closeAuxiliary(session.id)
                }
            }
            page.didChange = { [weak self, weak session] in
                guard let self, let session, auxiliaryPages[session.id] === session else { return }
                let page = session.page
                var updated = session.record
                updated.pageChanged(
                    url: page.pageActionURL, title: page.failure == nil ? page.view.title ?? "" : "",
                    committedURL: page.committedURL, loading: page.view.isLoading, failed: page.failure != nil)
                if updated != session.record {
                    session.record = updated
                    touchAuxiliary(session)
                } else {
                    session.objectWillChange.send()
                }
            }
            page.route = { [weak self, weak session] url, _ in
                guard let self, let session else { return false }
                if regularAuxiliaryPages[session.id] === session {
                    return regularWorkspace?.redirectProfile(
                        for: url, originatingProfile: session.page.profile, isPrivate: false) != nil
                }
                guard
                    workspace.redirectProfile(for: url, originatingProfile: session.page.profile, isPrivate: isPrivate)
                        != nil
                else { return false }
                session.message = "This navigation was stopped because the website belongs to another profile."
                return true
            }
            page.dialog = { [weak self, weak session] request in
                guard let self, let session, auxiliary === session, session.dialog == nil else {
                    request.finish(nil)
                    return
                }
                session.dialog = request
            }
            page.canPresentMediaPermission = { [weak self, weak session] in
                self?.auxiliary === session && session != nil
            }
            page.linkPreview = { [weak self, weak session] url, mode in
                guard let self, let session, auxiliary === session else { return }
                openAuxiliary(url, mode: mode, profile: session.page.profile, source: session.id, webLink: true)
            }
            page.allowsGlance = { [weak self] in self?.isPrivate == false }
            page.openTab = { [weak self, weak session] url in
                guard let self, let session, auxiliary === session else { return }
                let profile = session.page.profile
                afterClosingQuickView(action: "Open Link in New Tab") { [weak self] in
                    self?.dismissAuxiliaryPresentation()
                    self?.openTab(url, inheriting: profile)
                }
            }
        }

        func openTab(
            _ url: URL, beside anchor: UUID? = nil, inheriting profile: UUID? = nil, inSpace target: UUID? = nil
        ) {
            let binding = workspace.websiteProfile(for: url, isPrivate: isPrivate) ?? profile
            let index = target.flatMap(workspace.spaceIndex) ?? spaceIndex
            let id = workspace.appendNavigationTab(url, profileID: binding, inSpace: index)
            if let anchor, canSplit {
                let ids = space.visibleTabIDs + [id]
                _ = workspace.spaces[spaceIndex].applySplit(
                    ids, layout: .automatic(tileCount: ids.count), focus: id, beside: anchor)
            }
            selectTab(id)
        }

        @discardableResult
        func openTab(_ url: URL, in window: UUID, inheriting profile: UUID? = nil) -> Bool {
            guard let active = space(in: window), let index = workspace.spaceIndex(active.id), WebKitPage.supports(url),
                profile.map({ id in workspace.profiles.contains { $0.id == id } }) ?? true
            else { return false }
            if window == primaryWindowID {
                openTab(url, inheriting: profile)
                return true
            }
            return (try? openRegularTab(url, in: window, at: index, inheriting: profile)) ?? false
        }

        private func openRegularTab(
            _ url: URL, in window: UUID, at index: Int, inheriting profile: UUID? = nil
        ) throws -> Bool {
            guard var selection = window == primaryWindowID ? primarySelection : secondarySelections[window]
            else { return false }
            let binding = workspace.websiteProfile(for: url, isPrivate: false) ?? profile
            var updated = workspace
            let id = updated.appendNavigationTab(url, profileID: binding, inSpace: index)
            guard selection.selectTab(id, in: &updated, visitedAt: Date()) else { return false }
            if window == primaryWindowID { updated = selection.applying(to: updated) }
            try writeSettings(updated)
            if window != primaryWindowID { secondarySelections[window] = selection }
            workspace = updated
            prepareVisiblePages()
            return true
        }

        @discardableResult
        private func navigate(_ id: UUID, to url: URL, in window: UUID? = nil) -> Bool {
            if let attempt = pendingHistoryStep, attempt.tab == id { endHistoryStep(attempt.stagingID) }
            let page = pages[id]
            guard page == nil || allowsNetworkNavigation else { return false }
            switch workspace.navigationAction(tab: id, to: url, originatingProfile: page?.profile, isPrivate: isPrivate)
            {
            case .replace(let binding):
                let secondaryLocation = window.map { $0 != primaryWindowID } ?? false
                return replacePage(id, url: url, profile: binding, saveBeforeRetiring: secondaryLocation)
            case .load(let binding):
                pendingRoutedForms[id] = nil
                tabsRestoringAfterBlocking.remove(id)
                driver.discardArchivedInteraction(id)
                workspace.prepareNavigation(tab: id, url: url, binding: binding, updatesURL: true, visitedAt: Date())
                if let page, !page.isRestoringArchivedInteraction {
                    page.load(url)
                } else {
                    if page != nil { retire(id) }
                    prepareVisiblePages()
                }
                save()
            case nil: return false
            }
            return true
        }

        @discardableResult
        private func replacePage(
            _ id: UUID, url: URL, profile: UUID, routedForm: Bool = false, saveBeforeRetiring: Bool = false
        ) -> Bool {
            var updated = workspace
            guard
                let replacement = updated.replaceNavigationTab(
                    id, url: url, profile: profile, webLink: false, visitedAt: Date())
            else { return false }
            if saveBeforeRetiring {
                do { try writeSettings(updated) } catch { return false }
            }
            retire(id)
            if routedForm { pendingRoutedForms[replacement.id] = url }
            publishWorkspace(updated, replacing: [id: replacement.id])
            prepareVisiblePages()
            if !saveBeforeRetiring { save() }
            return true
        }

        func assignWebsite(_ id: UUID, host: String, to profile: UUID) {
            guard !isPrivate else { return }
            guard let url = websiteAssignmentURL(id, host: host), let sourceProfile = workspace.profile(forTab: id),
                let target = workspace.profiles.first(where: { $0.id == profile })
            else {
                expireWorkspaceConfirmation()
                return
            }
            let page = pages[id]
            let document = page.map(OpenDocument.init)
            let rule = workspace.websiteProfiles?[host]
            let changingProfile = (page?.profile ?? sourceProfile) != profile
            let reopening = changingProfile && document != nil
            guard !reopening || allowWebsiteProfileReopen() else { return }

            let apply = { [weak self] in
                guard let self else { return }
                guard !isPrivate, websiteAssignmentURL(id, host: host) == url,
                    workspace.profile(forTab: id) == sourceProfile, workspace.websiteProfiles?[host] == rule,
                    pages[id].map(OpenDocument.init) == document, let position = workspace.tabLocation(id)
                else {
                    expireWorkspaceConfirmation()
                    return
                }
                guard !reopening || allowWebsiteProfileReopen() else { return }
                var updated = workspace
                guard updated.setWebsiteProfile(profile, for: host, isPrivate: false) else {
                    expireWorkspaceConfirmation()
                    return
                }
                updated.pruneWebKitTrails()
                if changingProfile {
                    guard
                        let replacement = updated.replaceNavigationTab(
                            id, url: url, profile: profile, webLink: false, visitedAt: Date())
                    else { return }
                    _ = commitWorkspaceChange(updated, retiring: [id], replacing: [id: replacement.id])
                } else {
                    updated.spaces[position.space].tabs[position.tab].profileID = profile
                    _ = commitWorkspaceChange(updated, retiring: [])
                }
            }

            if reopening {
                pendingWorkspaceChange = WorkspaceConfirmation(
                    title: "Change Website Profile for “\(host)”?",
                    message:
                        "This tab will reopen in \(target.name) with that profile’s website data. Unsaved changes may be lost.",
                    action: "Change Profile", apply: apply)
            } else {
                apply()
            }
        }

        private func websiteAssignmentURL(_ id: UUID, host: String) -> URL? {
            guard let tab = tab(id), tab.assignableWebsiteHost == host else { return nil }
            let url = pages[id]?.view.url ?? tab.url
            return WebsiteProfile.host(of: url) == host ? url : nil
        }

        private func allowWebsiteProfileReopen() -> Bool {
            guard allowsNetworkNavigation else {
                workspaceChangeNotice = (
                    "Navigation Paused", "Resolve content blocking before reopening this website in another profile."
                )
                return false
            }
            return true
        }

        func close(_ id: UUID, requestedByPage: Bool = false, didClose: (() -> Void)? = nil) {
            guard let tab = tab(id) else { return }
            if tab.pinned {
                resetPin(tab, confirm: !requestedByPage, didClose: didClose)
                return
            }
            guard workspace.finishClosing(tab, selectNext: true) != nil else { return }
            captureArchivedInteraction(of: id, in: workspace)
            retire(id)
            prepareVisiblePages()
            save()
            didClose?()
        }

        private func resetPin(_ original: AvenTab, confirm: Bool, didClose: (() -> Void)?) {
            guard !isPrivate, pendingWorkspaceChange == nil else { return }
            let id = original.id
            let expected = documents(for: [id])
            let apply = { [weak self] in
                guard let self, !isPrivate, let current = tab(id), current.pinned,
                    current.pinnedURL == original.pinnedURL
                else {
                    self?.expireWorkspaceConfirmation()
                    return
                }
                guard approveDocuments(expected, for: [id]) else { return }
                var updated = workspace
                guard updated.finishClosing(current, selectNext: true) != nil,
                    commitWorkspaceChange(updated, retiring: [id])
                else { return }
                didClose?()
            }
            if expected.isEmpty || !confirm {
                apply()
            } else {
                pendingWorkspaceChange = WorkspaceConfirmation(
                    title: "Reset Pin?",
                    message: "The page will close and the pin will stay. Unsaved page changes may be lost.",
                    action: "Reset Pin", destructive: true, apply: apply)
            }
        }

        func canRemoveUnloadedPin(_ id: UUID) -> Bool {
            !isPrivate && pages[id] == nil && tab(id)?.pinned == true
        }

        func removeUnloadedPin(_ id: UUID) {
            guard canRemoveUnloadedPin(id), let tab = tab(id) else { return }
            var updated = workspace
            guard updated.finishClosing(tab.removedPin(), selectNext: true) != nil else { return }
            updated.tabNavigation?.removeValue(forKey: id)
            _ = commitWorkspaceChange(updated, retiring: [id])
        }

        private func captureArchivedInteraction(of id: UUID, in workspace: Workspace) {
            guard let archived = workspace.archivedTabs?.last, archived.tab.id == id else { return }
            driver.archiveInteraction(from: id, as: archived.id, at: archived.tab.url)
        }

        func restoreArchivedTab(_ archiveID: UUID, addingSplit: Bool = false) throws -> Bool {
            var updated = workspace
            guard var archived = updated.archivedTabs?.first(where: { $0.id == archiveID }),
                WebKitPage.supports(archived.tab.url)
            else { return false }
            let retained = isPrivate ? nil : retainedGlances[archiveID]
            let live = retained.flatMap { $0.page.failure == nil ? $0 : nil }
            if let live {
                guard let url = live.page.pageActionURL, NavigationInput.isAllowed(url) else { return false }
                archived.tab.url = url
            }
            if addingSplit { archived.tab.profileID = archived.profileID }
            guard
                let target = (addingSplit ? workspace.selectedSpaceID : updated.restorationSpace(for: archived))
                    ?? updated.addSpace(name: "Restored Tabs", profileID: archived.profileID, isPrivate: isPrivate),
                let id = updated.restoreArchivedTab(archived, to: target),
                updated.selectTab(id, visitedAt: Date())
            else { return false }
            if addingSplit {
                let members = space.visibleTabIDs + [id]
                guard canSplit,
                    updated.spaces[spaceIndex].applySplit(
                        members, layout: .automatic(tileCount: members.count), focus: id, beside: nil)
                else { return false }
            }
            if let live {
                guard let wanted = updated.createdPage(for: id, isPrivate: false), wanted.profile == live.page.profile
                else { throw ArchiveRestoreError.profileChanged }
                updated.acceptPageBinding(wanted)
            }
            do {
                if isPrivate { workspace = updated } else { try saveSettings(updated) }
            } catch {
                throw ArchiveRestoreError.saveFailed
            }
            if let live {
                retainedGlances.removeValue(forKey: archiveID)
                driver.reidentifyPage(live.id, as: id)
                installTabPage(live.page, id: id)
                live.page.view.setAllMediaPlaybackSuspended(false, completionHandler: nil)
            } else {
                if !isPrivate { discardRetainedGlances([archiveID]) }
                driver.prepareArchivedInteraction(archiveID, for: id)
            }
            dismissDialog()
            prepareVisiblePages()
            return true
        }

        func togglePin(_ id: UUID) {
            guard !isPrivate, let location = workspace.tabLocation(id) else { return }
            let owner = workspace.spaces[location.space]
            let placement: AvenCore.TabPlacement = owner.tabs[location.tab].pinned ? .tabs : .pins
            guard owner.split(containing: id) != nil else {
                placeTab(id, at: .init(space: owner.id, placement: placement))
                return
            }
            // Keep the split's backing row in place while applying the normal pin metadata.
            let next = owner.tabs.dropFirst(location.tab + 1).first?.id
            let request = TabTransfer(
                tabID: id, destinationID: owner.id, placement: placement, before: next, activate: false)
            let hasLivePage = pages[id] != nil
            guard case .ready(let plan) = request.decide(in: workspace, isPrivate: isPrivate, hasLivePage: hasLivePage),
                let updated = plan.applying(to: workspace, replacementID: id, hasLivePage: hasLivePage)
            else { return }
            _ = commitWorkspaceChange(updated, retiring: [])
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

        func canMoveSelectedTab(by direction: Int) -> Bool { selectedTabMove(by: direction) != nil }

        func moveSelectedTab(by direction: Int) {
            guard let (id, origin, split) = selectedTabMove(by: direction) else { return }
            _ = moveTab(id, by: direction, within: origin, split: split)
        }

        private func selectedTabMove(by direction: Int) -> (UUID, WorkspacePlacement, AvenSplit?)? {
            guard let selectedTab else { return nil }
            let split = space.activeSplit
            let row = split.flatMap { tab($0.anchor) } ?? selectedTab
            guard space.sidebarTabIDs.contains(row.id),
                let target = WorkspacePlacement.reorder(row, by: direction, in: space),
                target.isAvailable(for: row.id, in: workspace)
            else { return nil }
            return (selectedTab.id, WorkspacePlacement(space: target.space, placement: target.placement), split)
        }

        func moveTab(_ id: UUID, by direction: Int, within origin: WorkspacePlacement, split originalSplit: AvenSplit?)
            -> Bool
        {
            let row = originalSplit?.anchor ?? id
            guard let location = workspace.tabLocation(row) else { return false }
            let space = workspace.spaces[location.space]
            let tab = space.tabs[location.tab]
            let split = space.split(containing: id)
            guard space.id == origin.space, WorkspacePlacement.section(for: tab, in: space) == origin.placement,
                split?.id == originalSplit?.id, split?.anchor == originalSplit?.anchor,
                split.map({ Set($0.tabIDs) }) == originalSplit.map({ Set($0.tabIDs) }),
                let target = WorkspacePlacement.reorder(tab, by: direction, in: space),
                target.isAvailable(for: row, in: workspace)
            else { return false }

            var updated = workspace
            if split != nil {
                guard updated.reorderSplit(row, before: target.before, inSpace: target.space) else { return false }
            } else {
                let request = TabTransfer(
                    tabID: row, destinationID: target.space, placement: target.placement, before: target.before,
                    activate: false)
                let hasLivePage = pages[row] != nil
                guard
                    case .ready(let plan) = request.decide(
                        in: workspace, isPrivate: isPrivate, hasLivePage: hasLivePage),
                    !plan.replacesIdentity,
                    let moved = plan.applying(to: workspace, replacementID: row, hasLivePage: hasLivePage)
                else { return false }
                updated = moved
            }
            guard let moved = updated.tabLocation(row), moved.space == location.space, moved.tab != location.tab
            else { return false }
            if isPrivate {
                workspace = updated
                prepareVisiblePages()
                return true
            }
            return commitWorkspaceChange(updated, retiring: [])
        }

        func placeTab(_ id: UUID, at target: WorkspacePlacement, activate: Bool = false) {
            guard target.isAvailable(for: id, in: workspace), let source = workspace.tabLocation(id) else { return }
            let sourceSpace = workspace.spaces[source.space]
            if sourceSpace.split(containing: id) != nil {
                var updated = workspace
                guard updated.reorderSplit(id, before: target.before, inSpace: target.space) else { return }
                if isPrivate {
                    workspace = updated
                } else {
                    _ = commitWorkspaceChange(updated, retiring: [])
                }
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
                let replacement = plan.replacesIdentity ? UUID() : id
                guard var updated = plan.applying(to: workspace, replacementID: replacement, hasLivePage: page != nil)
                else { return }
                if isPrivate {
                    workspace = updated
                    prepareVisiblePages()
                } else if plan.replacesIdentity {
                    updated.tabNavigation?.removeValue(forKey: id)
                    _ = commitWorkspaceChange(updated, retiring: [id], replacing: [id: replacement])
                } else {
                    _ = commitWorkspaceChange(updated, retiring: [])
                }
            case .needsUnload(let source):
                guard let page, let tab = tab(id),
                    let originalPlacement = WorkspacePlacement.source(of: id, in: workspace),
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
                        WorkspacePlacement.source(of: id, in: workspace) == originalPlacement,
                        target.isAvailable(for: id, in: workspace),
                        request.decide(in: workspace, isPrivate: isPrivate, hasLivePage: true)
                            == .needsUnload(sourceID: source)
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

        func addFolder(_ name: String, in spaceID: UUID) -> Bool {
            var updated = workspace
            guard updated.addFolder(name: name, inSpace: spaceID, isPrivate: isPrivate) else { return false }
            return commitWorkspaceChange(updated, retiring: [])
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
                let originalPlacement = WorkspacePlacement.source(of: moving, in: workspace),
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
                    WorkspacePlacement.source(of: moving, in: workspace) == originalPlacement,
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
            var replacements = [UUID: UUID]()
            for id in [pin, moving] {
                let request = TabTransfer(
                    tabID: id, destinationID: grouping.destinationID, placement: .folder(folder),
                    before: nil, activate: false)
                let hasPage = pages[id] != nil
                guard
                    case .ready(let plan) = request.decide(
                        in: updated, isPrivate: false, hasLivePage: hasPage,
                        approvedSource: id == moving ? approvedSource : nil)
                else { return false }
                let replacement = plan.replacesIdentity ? UUID() : id
                guard let next = plan.applying(to: updated, replacementID: replacement, hasLivePage: hasPage)
                else { return false }
                updated = next
                if plan.replacesIdentity { replacements[id] = replacement }
            }
            let retired = Array(replacements.keys)
            for id in retired { updated.tabNavigation?.removeValue(forKey: id) }
            return commitWorkspaceChange(updated, retiring: retired, replacing: replacements)
        }

        func toggleFolder(_ id: UUID, in spaceID: UUID) {
            if !isPrivate, workspace.toggleFolder(id, inSpace: spaceID) { save() }
        }

        func editFolder(_ id: UUID, name: String, icon: String, in spaceID: UUID) -> Bool {
            guard !isPrivate, let index = workspace.spaceIndex(spaceID),
                let folder = workspace.spaces[index].folders.first(where: { $0.id == id }),
                folder.name != BrowserEditorInput.name(name) || folder.icon != icon
            else { return true }
            var updated = workspace
            guard updated.renameFolder(id, name: name, inSpace: spaceID),
                updated.setFolderIcon(id, icon: icon, inSpace: spaceID)
            else { return true }
            return commitWorkspaceChange(updated, retiring: [])
        }

        func removeFolder(_ id: UUID, in spaceID: UUID) {
            guard !isPrivate, let index = workspace.spaceIndex(spaceID),
                workspace.spaces[index].folders.contains(where: { $0.id == id })
            else { return }
            var updated = workspace
            guard updated.removeFolder(id, inSpace: spaceID) else { return }
            _ = commitWorkspaceChange(updated, retiring: [])
        }

        func unsplitSelectedPane() {
            guard let selected = space.selectedTabID,
                let remaining = workspace.spaces[spaceIndex].removeSplitTab(selected)
            else { return }
            selectTab(remaining)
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
                captureArchivedInteraction(of: tab.id, in: updated)
                retire(tab.id)
            }
            guard updated != workspace else { return }
            workspace = updated
            prepareVisiblePages()
            save()
        }

        static func pinnedAddress(_ input: String) -> URL? {
            guard let url = BrowserEditorInput.pinnedURL(input), WebKitPage.supports(url) else { return nil }
            return url
        }

        func editPinnedURL(_ id: UUID, address: String) -> Bool {
            guard !isPrivate, let tab = tab(id), tab.pinned, let url = Self.pinnedAddress(address) else { return false }
            if url == tab.pinnedURL { return true }
            var updated = workspace
            guard updated.editPinnedURL(id, address: url.absoluteString) else { return false }
            return commitWorkspaceChange(updated, retiring: [])
        }

        func replacePinnedURL(_ id: UUID) {
            guard let tab = tab(id), tab.canReplacePinnedURL else { return }
            _ = editPinnedURL(id, address: tab.url.absoluteString)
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
            guard allowsUnscopedPagePresentation else { return }
            if let attempt = pendingHistoryStep { endHistoryStep(attempt.stagingID) }
            stopWebInspection()
            if isPrivate { retireAuxiliaryPages() } else { dismissAuxiliaryPresentation() }
            privateIncomingLink = nil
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
                auxiliaryPages = regularAuxiliaryPages
                regularAuxiliaryPages = [:]
                isPrivate = false
                for session in auxiliaryPages.values { session.page.didChange?() }
            } else {
                regularWorkspace = workspace
                regularDriver = driver
                regularPages = pages
                pages = [:]
                regularAuxiliaryPages = auxiliaryPages
                auxiliaryPages = [:]
                driver = WebKitDriver(isPrivate: true)
                driver.applyContentRules(activeContentRules)
                driver.setAllowsNetworkNavigation(allowsNetworkNavigation)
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
            cancelObsoleteHistoryStep()
            guard allowsNetworkNavigation else { return }
            let visibleSpaces = regularWindowIDs.compactMap { space(in: $0) }
            let focused = Set(visibleSpaces.compactMap(\.selectedTabID))
            for (id, page) in pages where !focused.contains(id) {
                page.answerMediaPermission(allowed: false)
            }
            for id in visibleSpaces.flatMap(\.visibleTabIDs) where pages[id] == nil {
                guard let wanted = workspace.createdPage(for: id, isPrivate: isPrivate) else { continue }
                driver.createPage(id, profile: wanted.profile) { [self] page, failure in
                    guard let page else { error = failure; return }
                    workspace.acceptPageBinding(wanted)
                    // The replacement starts with a URL-only load, so WebKit no longer reports the original form type.
                    if pendingRoutedForms.removeValue(forKey: id) == wanted.tab.url {
                        page.withholdArchivedInteraction()
                    }
                    installTabPage(page, id: id)
                    let restoring = !isPrivate && tabsRestoringAfterBlocking.remove(id) != nil
                    let restored = driver.restoreArchivedInteraction(id, at: wanted.tab.url) { url in
                        workspace.redirectProfile(for: url, originatingProfile: wanted.profile, isPrivate: isPrivate)
                            == nil
                    } retry: { [weak self, weak page] in
                        guard let self, let page else { return }
                        if pages[id] === page {
                            retire(id)
                            prepareVisiblePages()
                        } else if regularPages[id] === page {
                            regularPages[id] = nil
                            regularDriver?.closePage(id)
                        }
                    }
                    if !restored {
                        if !isPrivate {
                            page.restoredNavigationTrail = usableWebKitTrail(
                                for: wanted.tab, profile: wanted.profile)
                        }
                        page.load(wanted.tab.url, restoringWorkspace: restoring)
                    }
                }
            }
        }

        private func installTabPage(_ page: WebKitPage, id: UUID) {
            pages[id] = page
            page.collectsNavigationTrail = !isPrivate && preferences.restoreSession
            page.webInspectionInvalidated = { [weak self, weak page] in
                guard let page else { return }
                self?.stopWebInspection(for: page)
            }
            if !isPrivate {
                page.didFinishVisit = { [weak self, weak page] url, title, date in
                    guard let self, let page, self.acceptsHistory(from: page, tab: id) else { return }
                    let history = self.history
                    let profile = page.profile
                    Task { try? await history.record(url, title: title, profile: profile, visitedAt: date) }
                }
            }
            page.requestedClose = { [weak self, weak page] in
                guard let self, let page, pages[id] === page, allowsUnscopedPagePresentation else { return }
                close(id, requestedByPage: true)
            }
            page.didChange = { [weak self, weak page] in
                guard let self, let page, pages[id] === page else { return }
                objectWillChange.send()
                cancelObsoleteHistoryStep()
                var updated = workspace
                let changed = updated.updateNavigation(
                    tab: id, from: page.snapshot(), isPrivate: isPrivate, restoreSession: false)
                var changedTrail = false
                if !isPrivate, !page.view.isLoading,
                    page.committedURL == page.view.url, page.committedURL != nil
                {
                    let trail = page.navigationTrail.flatMap {
                        updated.allowsWebKitTrail($0, for: id, profile: page.profile) ? $0 : nil
                    }
                    if trail != nil || !page.isAwaitingRestoredNavigationAnchor || page.failure != nil {
                        changedTrail = updated.setWebKitTrail(trail, for: id)
                    }
                }
                if changed || changedTrail {
                    workspace = updated
                    save()
                }
            }
            page.openTab = { [weak self, weak page] url in
                guard let self, let page, pages[id] === page, allowsUnscopedPagePresentation,
                    space.visibleTabIDs.contains(id)
                else { return }
                openTab(url, inheriting: page.profile)
            }
            page.route = { [weak self, weak page] url, navigation in
                guard let self, let page, let target = profileToRoute(url, from: page.profile, tab: id) else {
                    return false
                }
                guard allowsUnscopedPagePresentation else { return true }
                if navigation != .unsupported, pages[id] === page {
                    Task { @MainActor in
                        guard self.pages[id] === page,
                            self.allowsNetworkNavigation,
                            self.allowsUnscopedPagePresentation,
                            self.profileToRoute(url, from: page.profile, tab: id) == target
                        else {
                            return
                        }
                        self.replacePage(id, url: url, profile: target, routedForm: navigation == .formGET)
                    }
                } else if pages[id] === page {
                    error = "This navigation was stopped because the website belongs to another profile."
                }
                return true
            }
            page.dialog = { [weak self, weak page] request in
                guard let self, let page, pages[id] === page, allowsUnscopedPagePresentation,
                    space.selectedTabID == id, dialog == nil
                else {
                    request.finish(nil)
                    return
                }
                dialog = request
            }
            page.canPresentMediaPermission = { [weak self, weak page] in
                guard let self, let page else { return false }
                return allowsUnscopedPagePresentation && selectedPage === page
            }

            page.linkPresentation = { [weak self, weak page] url, glance, shift, noModifiers in
                guard let self, let page, pages[id] === page, allowsUnscopedPagePresentation,
                    space.visibleTabIDs.contains(id)
                else { return nil }
                let policy = (isPrivate ? regularWorkspace?.preferences : workspace.preferences) ?? BrowserPreferences()
                return policy.linkPresentation(
                    url, openerPinned: tab(id)?.pinned == true, glanceChord: glance && !isPrivate,
                    shiftOnly: shift, noModifiers: noModifiers, fromContextMenu: false, opensNewPage: noModifiers)
            }
            page.linkPreview = { [weak self, weak page] url, mode in
                guard let self, let page, pages[id] === page, allowsUnscopedPagePresentation,
                    space.visibleTabIDs.contains(id)
                else { return }
                openAuxiliary(url, mode: mode, profile: page.profile, source: id, webLink: true)
            }
            page.allowsGlance = { [weak self] in
                self?.allowsUnscopedPagePresentation == true && self?.isPrivate == false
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
            if let attempt = pendingHistoryStep, attempt.tab == id { endHistoryStep(attempt.stagingID) }
            pendingRoutedForms[id] = nil
            tabsRestoringAfterBlocking.remove(id)
            pages[id]?.requestedClose = nil
            pages[id]?.didChange = nil
            pages[id]?.didFinishVisit = nil
            pages[id]?.openTab = nil
            pages[id]?.route = nil
            pages[id]?.dialog = nil
            if pages[id] != nil { dismissDialog() }
            pages[id] = nil
            driver.closePage(id)
        }

        var recoveryWorkspaceFiles: [URL] {
            isPrivate ? [] : WorkspaceFileMigration.recoveryFiles(for: stateURL)
        }

        func applyWorkspaceMigration(_ change: WorkspaceFileMigration.Change) throws -> WorkspaceFileMigration.Outcome {
            guard !isPrivate else { throw WorkspaceMigrationError.unavailableWorkspace }
            let pending: Set<UUID>
            if case .restore = change {
                pending = try pendingCookieProfileIDs()
            } else {
                pending = []
            }
            let update = try WorkspaceFileMigration.apply(
                change, current: workspace, file: stateURL, canSave: canSave,
                reservedProfiles: reservedCookieProfiles, pendingCookieProfiles: pending)
            if case .restored = update.outcome {
                retireAuxiliaryPages()
                discardRetainedGlances(Array(retainedGlances.keys))
                driver.discardAllArchivedInteractions()
                pendingRoutedForms.removeAll()
                for id in Array(pages.keys) { retire(id) }
                pendingWorkspaceChange = nil
                canSave = true
                secondarySelections = secondarySelections.mapValues { _ in
                    RegularWindowSelection(workspace: update.workspace, keepSelection: false)
                }
            }
            let previousProfiles = Set(workspace.profiles.map(\.id))
            workspace = update.workspace
            if case .restored = update.outcome {
                if #available(iOS 18.4, *) {
                    extensions?.discardProfiles(previousProfiles.subtracting(workspace.profiles.map(\.id)))
                }
                refreshBlocking(restoringWorkspace: true)
            }
            return update.outcome
        }

        private func save() {
            guard !isPrivate, canSave else { return }
            do {
                try workspace.saveMobile(
                    to: stateURL, includeSessionHistory: false, includeWebKitHistory: true,
                    includeMobileExtensions: true)
            } catch {
                self.error = "Could not save the workspace. \(error.localizedDescription)"
            }
        }
    }
#endif
