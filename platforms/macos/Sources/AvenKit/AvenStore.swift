import AppKit
import AvenBridge
import AvenCore
import Combine
import QuartzCore

@MainActor
public final class AvenStore: NSObject, ObservableObject, AVEngineEvents {
    @WorkspacePublication public var workspace: Workspace {
        willSet { objectWillChange.send() }
        didSet {
            snapshotSessions.reconcile(space: workspace.selectedSpaceID, profile: selectedProfileID)
            // Workspace visit dates are shared by windows. Keep this window's
            // actual departure for Ctrl-Tab, even across a Space change.
            if let previous = oldValue.spaces.first(where: { $0.id == oldValue.selectedSpaceID })?.selectedTabID,
                previous != workspace.spaces.first(where: { $0.id == workspace.selectedSpaceID })?.selectedTabID
            {
                previousTabID = previous
            }
            if !publishingWorkspace, var owned = windowTabIDs {
                let previous = Set(oldValue.spaces.flatMap { $0.tabs.map(\.id) })
                owned.append(contentsOf: workspace.spaces.flatMap { $0.tabs.map(\.id) }.filter { !previous.contains($0) })
                windowTabIDs = owned
            }
            if vpnStarted {
                reconcileNetworkPageOwners()
                spaceVPN.reconcile()
            }
            reconcileExtensionPanel()
            dynamicEssentials.reconcile()
            liveFolders.cancelUnavailable()
            smartPages.reconcile()
            reconcileTabSelection(previous: oldValue)
            if let previous = oldValue.spaces.first(where: { $0.id == oldValue.selectedSpaceID }),
                let current = workspace.spaces.first(where: { $0.id == workspace.selectedSpaceID }),
                previous.id != current.id || previous.profileID != current.profileID || previous.protection != current.protection {
                clipboard.captureBeforeTransition(in: self, from: previous)
            }
            if oldValue.selectedSpaceID != workspace.selectedSpaceID {
                pendingProtectedNavigation.removeAll()
                if oldValue.spaces.first(where: { $0.id == oldValue.selectedSpaceID })?.protection?.storageVersion
                    == nil
                {
                    privateSpaces.lock(oldValue.selectedSpaceID)
                }
            }
            guard !publishingWorkspace, oldValue != workspace else { return }
            session.updateWorkspace(workspace, in: sessionWindowID)
        }
    }
    let session: BrowserSession<ObjectIdentifier>
    let sessionWindowID: UUID
    package let auxiliarySessions: AuxiliarySessions<ObjectIdentifier>
    private var publishingWorkspace = false
    @Published public private(set) var workspaceRestoreScheduled = false
    @Published public var onboardingPresented = false
    @Published public var onboardingIntroPresented = false
    private var updatingPageContent: UUID?
    var pageLoads: [UUID: PageLoadPresentation] = [:]

    package func pageLoad(for id: UUID) -> PageLoadPresentation? {
        engineOwner.pageLoads[id]
    }

    package var selectedPageLoad: PageLoadPresentation? {
        selectedTab.flatMap { pageLoad(for: $0.id) }
    }

    // Sidebar projections are value snapshots. Observe just this page and
    // resolve its current tab through the usual protected-Space check.
    package func tabForDisplay(_ id: UUID) -> AvenTab? {
        _ = pageLoad(for: id)?.url
        _ = pageLoad(for: id)?.title
        _ = pageLoad(for: id)?.favicon
        return tab(id)
    }

    package func tabForDisplay(_ snapshot: AvenTab) -> AvenTab {
        guard pageLoad(for: snapshot.id) != nil else { return snapshot }
        return tabForDisplay(snapshot.id) ?? snapshot
    }

    @Published public var pages: [UUID: AVPage] = [:] {
        didSet {
            reconcileExtensionPanel()
            pageLoads = pageLoads.filter { pages[$0.key] != nil && oldValue[$0.key] === pages[$0.key] }
            engineOwner.dismissedMedia = engineOwner.dismissedMedia.filter { id, dismissal in
                pages[id].map(ObjectIdentifier.init) == dismissal.page
            }
            if shared == nil {
                for (id, page) in oldValue where page !== pages[id] {
                    (page as? StreamingPage)?.retire()
                }
                for id in session.tabsAwaitingUnload where oldValue[id] !== pages[id] {
                    session.invalidatePage(forTab: id)
                }
            }
            if vpnStarted { reconcileNetworkPageOwners() }
            regularWindows?.publishPages(from: self)
        }
    }
    var dismissedMedia: [UUID: (page: ObjectIdentifier, state: MediaDismissal)] = [:]
    @Published package internal(set) var extensionPanel: ExtensionPanel?
    @Published public var error: String?
    @Published public var tabSelection = TabSelection()
    @Published public private(set) var toast: AvenToast?
    @Published public private(set) var releaseNotes: BrowserReleaseNotes?
    @Published public private(set) var releaseNotesSpaceID: UUID?
    @Published private var releaseNotesSelected = false
    @Published public private(set) var sidebarRevealed = false
    @Published private var developerModeOverrides: [UUID: Bool] = [:]
    @Published public var selectingScreenshotRegion = false
    @Published package var sitePicker: SiteStyleSession? {
        didSet { if oldValue !== sitePicker { oldValue?.stop() } }
    }
    package var selectingPageContent: Bool { selectingScreenshotRegion || sitePicker != nil }
    @Published public var commandBarPresented = false {
        didSet { if !commandBarPresented { splitCommandSpace = nil } }
    }
    private var splitCommandSpace: UUID?
    @Published public private(set) var splitDragTabID: UUID?
    private var splitDragCreatedPage = false
    @Published public var commandBarEditsCurrentTab = false
    package var privacySettingsRequested = false
    @Published public var settingsPresented = false
    @Published public var settingsWindowVisible = false
    @Published public var shortcutRecording = false
    @Published public private(set) var focusBrowserRequest = 0
    @Published public private(set) var engineProfileSettings: [UUID: [String: Any]] = [:]
    public var auxiliaryPageChanged: ((String) -> Void)?
    public var auxiliaryPageClosed: ((String) -> Void)?
    package var auxiliaryPagesForTab: ((UUID) -> [AVPage])?
    package var auxiliarySourceClosed: ((UUID) -> Void)?
    public var auxiliaryPageActivated: ((String) -> Void)?
    public var auxiliaryPageCreated: ((AVPage, String, String) -> Bool)?
    package var reuseQuickViewLink: ((AVPage, URL, Bool) -> Bool)?
    public var ownsAuxiliaryPage: ((String) -> Bool)?
    public var hoveredLinkChanged: ((UUID, URL?) -> Void)?
    public var hoverPreviewPageID: UUID?
    public var hoverPreviewChanged: (() -> Void)?
    public var hoverPreviewClosed: (() -> Void)?
    public var hoverPreviewRedirect: ((URL, UUID, Bool) -> Void)?
    public var showTabInNewWindow: ((UUID) -> Void)?
    public var linkHandler: ((URL, String, UInt, NSPoint) -> Bool)?
    public var auxiliaryWebsiteNavigation: ((UUID, URL, UUID, Bool) -> Void)?
    public var auxiliaryEscapePressed: ((String) -> Bool)?
    public var auxiliaryEscapeUnhandled: ((String) -> Bool)?
    private var archiveTimer: Timer?
    private var vpnStarted = false
    private lazy var ownedSpaceVPN = SpaceVPN(store: self)
    public var spaceVPN: SpaceVPN { engineOwner.ownedSpaceVPN }
    private lazy var ownedLiveFolders = LiveFolders(store: self)
    public var liveFolders: LiveFolders { engineOwner.ownedLiveFolders }
    private lazy var ownedDynamicEssentials = DynamicEssentials(store: self)
    public var dynamicEssentials: DynamicEssentials { engineOwner.ownedDynamicEssentials }
    private lazy var ownedSmartPages = SmartPageReader(store: self)
    var smartPages: SmartPageReader { engineOwner.ownedSmartPages }
    @Published public var findPresented = false
    @Published public private(set) var findFocusRequest = 0
    @Published public private(set) var readerArticle: ReaderArticle?
    private let readerAvailability = ReaderAvailability()
    private var readerRequest: ReaderRequest<ObjectIdentifier>?
    private var readerDetection: ReaderRequest<ObjectIdentifier>?
    @Published public var findQuery = "" { didSet { if findPresented { findInPage() } } }
    @Published public var requestedEditor: BrowserCommand?
    private var previousTabID: UUID?
    package weak var tabSwitcherOwner: AvenStore?
    public var tabSwitcherPreferences: TabSwitcherPreferences {
        (tabSwitcherOwner ?? self).preferences.tabSwitcher
    }
    @Published public private(set) var recentTabIDs = [UUID]()
    @Published public private(set) var recentTabIndex = 0
    @Published public var librarySection: LibrarySection? {
        didSet {
            if isPrivate && (librarySection == .spaces || librarySection == .folios) {
                librarySection = oldValue
                return
            }
            guard librarySection != oldValue else { return }
            reconcileExtensionPanel()
            mediaLibrary.closePreview()
            setSidebarRevealed(false)
            downloads.select(nil)
            ensureSelectedPage()
            if librarySection == nil {
                DispatchQueue.main.async { [weak self] in
                    if self?.librarySection == nil { self?.selectedPage?.focus() }
                }
            }
        }
    }
    public var spacesManagerPresented: Bool {
        get { librarySection == .spaces }
        set { librarySection = newValue ? .spaces : nil }
    }
    package let siteScripts: SiteScripts
    public let styleUpdates: SiteStyleUpdates
    public let downloads: DownloadStore
    // An outgoing Quick View can outlive dismissal, even when reopening the same file.
    private weak var previewPDFController: AVPDFController?
    private var previewPDFID: String?
    public var downloadPDFController: AVPDFController? {
        guard let previewPDFID, mediaLibrary.preview?.id == previewPDFID else { return nil }
        return previewPDFController
    }

    package func setDownloadPDFController(_ controller: AVPDFController?, previewID: String) {
        guard mediaLibrary.preview?.id == previewID, mediaLibrary.preview?.download?.isPDF == true else { return }
        previewPDFID = previewID
        previewPDFController = controller
    }

    public let clipboard: ClipboardHistory
    @Published package var selectedFolioID: UUID?
    package let folios: FolioLibrary?
    package let snapshotSessions = SnapshotSessions()
    #if canImport(CAvenFolio)
        package enum FolioFileActivity { case importing, exporting }
        @Published package var folioFileActivity: FolioFileActivity?
        package var folioFileTask: Task<Void, Never>?
        package var pendingFolioFiles = [URL]()
    #endif
    public let mediaLibrary: MediaLibrary
    public let privateSpaces: PrivateSpaces
    var privateStorage: SpaceStorage?
    var storageSealingTasks = [UUID: Task<Void, Never>]()
    var protectedSleep: ProtectedSleepObserver?
    var observedDownloadProfiles = Set<UUID>()
    var deferredProfileSettings = Set<UUID>()
    var protectionChanges = Set<UUID>()
    @Published package var privateWindowProfileID: UUID?
    var pendingProtectedNavigation = [(space: UUID, protection: SpaceProtectionSettings, input: String, addingSplit: Bool)]()
    private var protectionObservers = Set<AnyCancellable>()
    public var protectedAccessChanged: (() -> Void)?
    public let engine: AVEngine?
    package let browserSubscription: BrowserSubscription

    public var subscriptionStatus: SubscriptionStatus {
        guard !isPrivate, !isShutDown, isProfileAccessible(selectedProfileID) else { return .excluded }
        return browserSubscription.status
    }

    public var isSubscribed: Bool { subscriptionStatus.isSubscribed }

    @discardableResult
    public func refreshSubscription() async -> SubscriptionStatus {
        guard subscriptionStatus != .excluded else { return .excluded }
        await browserSubscription.refresh()
        return subscriptionStatus
    }

    public let isPrivate: Bool
    @Published public internal(set) var windowTabIDs: [UUID]? {
        didSet { reconcileExtensionPanel() }
    }
    public var isTabWindow: Bool { windowTabIDs != nil }
    public var hasSpaceSidebar: Bool { !isPrivate && !isTabWindow }
    public var tabWindowDidEmpty: (() -> Void)?
    let retiringChromiumPages = NSHashTable<AnyObject>.weakObjects()
    var playbackSuggestions = PlaybackSuggestions()
    var authorizedProfileItem: ProfileFillChoice?
    lazy var ownedProfiles = LocalProfiles(workspace: workspaceURL)
    private let stateURL: URL
    package let diagnostics: BrowserDiagnostics?
    public var workspaceURL: URL { stateURL }
    package let pasteboard: NSPasteboard
    @Published private var pageCreation = PageCreationRequests()
    private var closeRequests = [UUID: PendingClose]()
    package private(set) var isShutDown = false
    weak var regularWindows: RegularWindows?
    private let shared: AvenStore?
    var engineOwner: AvenStore { shared ?? self }
    @Published package var historyProfile: AvenProfile?
    var profileStorageAvailable: Bool { engineOwner.canPersist }
    private var canPersist = true
    var canProtectWorkspace: Bool {
        canPersist && shared == nil && !isPrivate && privateStorage != nil
    }
    var profilesImporting = ProfileImportActivity()

    public init(
        engine: AVEngine?, stateURL: URL? = nil, pasteboard: NSPasteboard = .general,
        privateProfile: AvenProfile? = nil, mirror: Workspace? = nil, shared: AvenStore? = nil,
        privateSpaces: PrivateSpaces? = nil, mediaLibrary: MediaLibrary? = nil,
        subscription: BrowserSubscription? = nil, monitorDownloadFiles: Bool = true
    ) {
        self.engine = engine
        self.shared = shared
        self.isPrivate = privateProfile != nil
        if let shared {
            diagnostics = shared.diagnostics
        } else if privateProfile == nil, engine != nil, stateURL == nil,
            !CommandLine.arguments.contains(where: { $0.hasPrefix("--aven-smoke") })
        {
            diagnostics = BrowserDiagnostics.installed()
        } else {
            diagnostics = nil
        }
        browserSubscription =
            privateProfile == nil
            ? (shared?.browserSubscription ?? subscription ?? BrowserSubscription()) : BrowserSubscription()
        self.pasteboard = pasteboard
        self.privateSpaces = shared?.privateSpaces ?? privateSpaces ?? PrivateSpaces()
        self.stateURL =
            stateURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(BrowserDistribution.name() + "/workspace.json")
        let directory = self.stateURL.deletingLastPathComponent()
        siteScripts =
            privateProfile == nil
            ? (shared?.siteScripts ?? SiteScripts(workspace: self.stateURL)) : SiteScripts(workspace: nil)
        folios = privateProfile == nil ? (shared?.folios ?? FolioLibrary(workspace: self.stateURL)) : nil
        styleUpdates = shared?.styleUpdates ?? SiteStyleUpdates(cacheURL: privateProfile == nil ? directory.appendingPathComponent("site-styles-cache.json") : nil)
        downloads =
            shared?.downloads
            ?? DownloadStore(
                databaseURL: privateProfile == nil ? directory.appendingPathComponent("downloads.sqlite") : nil,
                monitorFiles: monitorDownloadFiles)
        clipboard = shared?.clipboard ?? ClipboardHistory(pasteboard: pasteboard, polling: engine != nil)
        self.mediaLibrary = mediaLibrary ?? MediaLibrary(roots: engine == nil ? [] : nil)
        let initialWorkspace: Workspace
        var startupError: String?
        if var profile = privateProfile {
            let space = AvenSpace(name: "Private Browsing", symbol: "eye.slash.fill", profileID: profile.id)
            var session = Workspace()
            profile.name = "Private"
            var preferences = profile.preferences ?? ProfilePreferences()
            preferences.suggestions = false
            profile.preferences = preferences
            session.profiles = [profile]
            session.spaces = [space]
            session.selectedSpaceID = space.id
            initialWorkspace = session
            canPersist = false
        } else if let mirror {
            initialWorkspace = mirror
        } else {
            do { try WorkspaceRestore.apply(to: self.stateURL) } catch {
                startupError =
                    "Could not restore the backup. The current workspace was preserved. \(error.localizedDescription)"
            }
            let workspaceExists = FileManager.default.fileExists(atPath: self.stateURL.path)
            do {
                var loaded = try Workspace.load(from: self.stateURL, migrateURLCredentials: true)
                if !workspaceExists && startupError == nil {
                    loaded.onboardingPending = true
                }
                initialWorkspace = loaded
            } catch {
                diagnostics?.record(.loadFailure(error))
                initialWorkspace = Workspace()
                canPersist = false
                startupError = "Could not read the saved workspace. It has been preserved: \(error.localizedDescription)"
            }
        }
        let session = shared?.session ?? BrowserSession(workspace: initialWorkspace, isPrivate: isPrivate)
        let window = shared == nil ? session.primaryWindowID : session.openWindow(selection: initialWorkspace)
        self.session = session
        sessionWindowID = window
        auxiliarySessions = session.auxiliarySessions(in: window) ?? AuxiliarySessions()
        workspace = session.snapshot(in: window) ?? initialWorkspace
        super.init()
        if shared == nil {
            session.hasEssentialPage = { [weak self] id in
                self?.pages[id] != nil || self?.pageCreation.contains(id) == true
            }
        }
        error = startupError
        downloads.excludeProfiles(Set(workspace.spaces.filter { !self.privateSpaces.isUnlocked($0) }.map(\.profileID)))
        session.observeWorkspace(in: window) { [weak self] snapshot in self?.publishWorkspace(snapshot) }
        workspaceRestoreScheduled = !isPrivate && FileManager.default.fileExists(
            atPath: WorkspaceRestore.pendingURL(for: self.stateURL).path)
        if let shared {
            engineProfileSettings = shared.engineProfileSettings
            workspaceRestoreScheduled = shared.workspaceRestoreScheduled
            return
        }
        self.privateSpaces.onChange = { [weak self] in self?.privateSpaceAccessDidChange() }
        protectionObservers = installProtectionObservers()
        if let engine, engine.bridgeVersion != AVBridgeVersion {
            diagnostics?.record(.bridgeMismatch)
            self.error = "The browser framework and Chromium engine versions do not match."
            return
        }
        if let engine, !isPrivate {
            privateStorage = SpaceStorage(engine: engine, workspace: self.stateURL)
            privateStorage?.register(workspace.spaces)
            downloads.protectProfiles(Set(workspace.spaces.filter { $0.protection != nil }.map(\.profileID)))
            recoverPrivateStorage()
        }
        styleUpdates.onUpdate = { [weak self] in
            self?.refreshTransparency()
            self?.objectWillChange.send()
        }
        engine?.eventSink = self
        vpnStarted = true
        spaceVPN.reconcile()
        guard !isPrivate else { return }
        refreshContentBlocking()
        refreshTransparency()
        // Downloads are actionable across profiles immediately. Delay only
        // the optional settings snapshots of profiles outside the selection.
        observeAccessibleProfiles(deferInactiveSettings: true)
        resumeCookieSessions()
        if !deferredProfileSettings.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !self.isShutDown else { return }
                for id in self.deferredProfileSettings { self.observeProfileIfNeeded(id) }
                self.deferredProfileSettings.removeAll()
            }
        }
        for si in workspace.spaces.indices {
            for ti in workspace.spaces[si].tabs.indices where workspace.spaces[si].tabs[ti].lastVisitedAt == nil {
                workspace.spaces[si].tabs[ti].lastVisitedAt = Date()
            }
        }
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.archiveInactiveTabs() }
        }
        archiveTimer?.tolerance = 3
        ensureSelectedPage()
        if engine != nil {
            // Give the selected page first access to the engine. Background
            // previews recheck current permissions when the main queue yields.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isShutDown else { return }
                self.liveFolders.start()
                self.dynamicEssentials.start()
            }
        }
    }

    public var spaceIndex: Int { workspace.spaces.firstIndex { $0.id == workspace.selectedSpaceID }! }
    public var space: AvenSpace { presentationWorkspace.spaces[spaceIndex] }
    public var showingReleaseNotes: Bool { releaseNotesSelected && releaseNotesSpaceID == workspace.selectedSpaceID }
    public var selectedTab: AvenTab? {
        let current = workspace.spaces[spaceIndex]
        guard !showingReleaseNotes, !isSpaceLocked(current.id), let id = current.selectedTabID,
            windowTabIDs?.contains(id) != false,
            regularWindows?.canDisplayTab(id, in: self) != false
        else { return nil }
        return current.tabs.first { $0.id == id }
    }
    public var selectedPage: AVPage? { selectedTab.flatMap { pages[$0.id] } }
    public var developerMode: Bool {
        guard let tab = selectedTab else { return false }
        return developerMode(for: tab.id)
    }
    public func developerMode(for id: UUID) -> Bool {
        guard let tab = tab(id) else { return false }
        return DeveloperMode.enabled(for: tab.url, override: developerModeOverrides[id])
    }

    static func isLocalDevelopmentURL(_ url: URL) -> Bool {
        DeveloperMode.isLocalDevelopmentURL(url)
    }
    public func pageForDisplay(_ id: UUID) -> AVPage? {
        guard let profile = workspace.profile(forTab: id), isProfileAccessible(profile) else { return nil }
        guard regularWindows == nil || regularWindows?.displayStore(for: id) === self else { return nil }
        return pages[id]
    }

    public var pagesForTabSwitching: [AVPage] {
        guard !isSpaceLocked(workspace.selectedSpaceID) else { return [] }
        return workspace.spaces.filter { !isSpaceLocked($0.id) }.flatMap(\.tabs).compactMap { tab in
            guard windowTabIDs?.contains(tab.id) != false,
                regularWindows?.canDisplayTab(tab.id, in: self) != false,
                let page = pages[tab.id], !page.accessLocked,
                let profile = workspace.profile(forTab: tab.id), isProfileAccessible(profile)
            else { return nil }
            return page
        }
    }

    func displaysPage(_ id: UUID) -> Bool {
        WindowPageVisibility(
            tabs: visibleTabIDs, preview: splitDragTabID, reader: readerArticle?.tabID,
            browsing: !showingReleaseNotes && browsingContentVisible
        ).displays(id)
    }

    func refreshWindowPages() {
        reconcileExtensionPanel()
        ensureSelectedPage()
    }
    public func debuggingDidChange() { objectWillChange.send() }
    public var visibleTabIDs: [UUID] {
        guard !showingReleaseNotes, !isSpaceLocked(workspace.selectedSpaceID) else { return [] }
        return workspace.spaces[spaceIndex].visibleTabIDs.filter {
            (windowTabIDs?.contains($0) ?? true) && (regularWindows?.canDisplayTab($0, in: self) ?? true)
        }
    }
    public var browsingContentVisible: Bool { librarySection?.sharesPage ?? true }
    public var canAddSplit: Bool { selectedTab != nil && visibleTabIDs.count < SplitLayout.limit }
    public var canControlSplit: Bool {
        !showingReleaseNotes && space.activeSplit != nil && browsingContentVisible
            && !commandBarPresented && recentTabIDs.isEmpty
    }
    public var commandBarAddsSplit: Bool { commandBarPresented && splitCommandSpace == space.id }
    public var sidebarVisible: Bool { workspace.sidebarVisible ?? true }
    public var sidebarPosition: SidebarPosition { workspace.sidebarPosition ?? .left }
    public var sidebarShown: Bool { sidebarVisible || sidebarRevealed || librarySection != nil }
    public var backgroundOpacity: Double {
        isPrivate ? 1 : workspace.backgroundOpacity ?? Workspace.defaultBackgroundOpacity
    }

    public func showToast(_ message: String, symbol: String = "checkmark", tabID: UUID? = nil) {
        toast = AvenToast(message: message, symbol: symbol, tabID: tabID)
    }

    public func dismissToast(_ id: UUID) {
        if toast?.matches(id) == true { toast = nil }
    }

    public func activateToast(_ id: UUID) {
        guard let notification = toast, notification.matches(id), let tab = notification.tabID else { return }
        toast = nil
        guard !isShutDown, profile(forTab: tab) != nil, windowTabIDs?.contains(tab) != false else { return }
        librarySection = nil
        selectTab(tab)
    }

    public func copyLink(_ id: UUID, format: BrowserCommand = .copyURL) {
        guard !isShutDown, windowTabIDs?.contains(id) != false, regularWindows?.canDisplayTab(id, in: self) != false,
            let tab = tab(id), tab.canCopyPageLink, pages[id]?.accessLocked != true
        else { return }
        copyLink(tab.url, title: tab.displayTitle, format: format)
    }

    public func copyLink(
        _ address: URL, title originalTitle: String, format: BrowserCommand = .copyURL,
        feedback: ((AvenToast) -> Void)? = nil
    ) {
        guard let link = format.pageLink(address, title: originalTitle) else { return }
        writeLink(link.text, confirmation: link.confirmation, feedback: feedback)
    }

    public func copyLink(_ text: String, confirmation: String = "Link copied") {
        writeLink(text, confirmation: confirmation, feedback: nil)
    }

    private func writeLink(_ text: String, confirmation: String, feedback: ((AvenToast) -> Void)?) {
        pasteboard.clearContents()
        let copied = pasteboard.setString(text, forType: .string)
        let message = copied ? confirmation : "Could not copy the link."
        if let feedback {
            feedback(AvenToast(message: message, symbol: copied ? "link" : "exclamationmark.triangle"))
        } else if copied {
            showToast(message, symbol: "link")
        } else {
            error = message
        }
    }

    public func setBackgroundOpacity(_ opacity: Double?) throws {
        guard opacity.map({ $0.isFinite && (0...1).contains($0) }) ?? true else { throw WorkspaceError.invalid }
        workspace.backgroundOpacity = opacity
        persist()
    }

    public func shortcutController(scope: ShortcutScope = .regular) -> ShortcutController {
        ShortcutController(
            platform: .macOS, scope: scope,
            overrides: ShortcutKeyboard.shared.layout.overrides(workspace.shortcutOverrides(for: .macOS)),
            available: \.isAvailableOnMac)
    }

    public func shortcuts(for command: BrowserCommand) -> [ShortcutBinding] {
        shortcutController(scope: command == .closeRecentTab ? .recentTabs : .regular).bindings[command] ?? []
    }

    public func shortcutHelp(_ title: String, _ command: BrowserCommand) -> String {
        shortcuts(for: command).first.map { title + " (" + $0.display + ")" } ?? title
    }

    public func setShortcut(_ command: BrowserCommand, binding: ShortcutBinding?) throws {
        guard command.isAvailableOnMac else { throw ShortcutError.invalidBinding }
        var overrides = workspace.shortcutOverrides(for: .macOS) ?? [:]
        overrides[command.rawValue] = ShortcutOverride(binding: binding)
        try ShortcutController.validate(
            ShortcutKeyboard.shared.layout.overrides(overrides), platform: .macOS,
            changing: command, available: \.isAvailableOnMac)
        workspace.setShortcutOverrides(overrides, for: .macOS)
        persist()
    }

    public func resetShortcut(_ command: BrowserCommand) throws {
        var overrides = workspace.shortcutOverrides(for: .macOS) ?? [:]
        overrides.removeValue(forKey: command.rawValue)
        try ShortcutController.validate(
            ShortcutKeyboard.shared.layout.overrides(overrides), platform: .macOS,
            changing: command, available: \.isAvailableOnMac)
        workspace.setShortcutOverrides(overrides, for: .macOS)
        persist()
    }

    public func resetAllShortcuts() {
        workspace.setShortcutOverrides(nil, for: .macOS)
        persist()
    }

    public var sidebarTabIDs: [UUID] { space.sidebarTabIDs(openTabIDs: openSidebarTabIDs(in: space)) }

    public func openSidebarTabIDs(in space: AvenSpace) -> Set<UUID> {
        guard !isSpaceLocked(space.id) else { return [] }
        let creation = engineOwner.pageCreation
        return Set(
            space.tabs.filter {
                $0.folioID != nil || pages[$0.id] != nil || (creation.contains($0.id) && !creation.isDiscarded($0.id))
            }.map(\.id))
    }

    private func selectFromShortcut(_ id: UUID) {
        commandBarPresented = false
        selectTab(id)
        if librarySection != .media { librarySection = nil }
        selectedPage?.focus()
    }

    private var recentTabs: RecentTabs {
        get { RecentTabs(ids: recentTabIDs, index: recentTabIndex) }
        set { recentTabIDs = newValue.ids; recentTabIndex = newValue.index }
    }

    private var switcherWorkspace: Workspace {
        var visible = presentationWorkspace
        if tabSwitcherPreferences.scope == .currentSpace {
            let current = visible.selectedSpaceID
            visible.spaces.removeAll { $0.id != current }
        }
        return visible
    }

    public func cycleRecentTabs(backward: Bool = false) {
        let visible = switcherWorkspace
        var snapshot = recentTabs
        if snapshot.ids.isEmpty {
            let selected = selectedTab?.id
            snapshot = RecentTabs.switcher(
                in: visible, selected: selected, previous: previousTabID, preferences: tabSwitcherPreferences,
                openTabIDs: Set(visible.spaces.flatMap { openSidebarTabIDs(in: $0) }))
            if backward || selected != nil { snapshot.step(backward: backward) }
        } else {
            snapshot.discardMissing(in: visible)
            snapshot.step(backward: backward)
        }
        recentTabs = snapshot
    }

    public func finishRecentTabs(commit: Bool = true, selecting selected: UUID? = nil) {
        let id = commit ? recentTabs.choice(selected, in: switcherWorkspace) : nil
        recentTabs = RecentTabs(ids: [], index: 0)
        if let id, tab(id) != nil { selectFromShortcut(id) }
    }

    public func dismissFind(focusPage: Bool = true) {
        selectedPage?.stopFinding(); findPresented = false
        if focusPage { selectedPage?.focus() }
    }

    public func dismissActiveFeature() -> Bool {
        if sitePicker != nil {
            sitePicker = nil
            selectedPage?.focus()
            return true
        }
        if mediaLibrary.preview != nil { mediaLibrary.closePreview(); return true }
        let action = FeatureDismissal.resolve(
            screenshot: selectingScreenshotRegion, recentTabs: !recentTabIDs.isEmpty, commandBar: commandBarPresented,
            library: librarySection != nil, find: findPresented,
            reader: readerArticle != nil && readerArticle?.tabID == selectedTab?.id)
        switch action {
        case .screenshot:
            selectingScreenshotRegion = false
            selectedPage?.focus()
        case .recentTabs: finishRecentTabs(commit: false)
        case .commandBar:
            commandBarPresented = false
            selectedPage?.focus()
        case .library: librarySection = nil
        case .find: dismissFind()
        case .reader: closeReader()
        case .none: return false
        }
        return true
    }

    public var canToggleReader: Bool { readerSource != nil }

    public var readerAvailable: Bool {
        (readerArticle != nil && readerArticle?.tabID == selectedTab?.id) || preparedReaderArticle != nil
    }

    private var readerSource: ReaderSource<ObjectIdentifier>? {
        guard let page = selectedPage else { return nil }
        _ = selectedPageLoad?.loading
        _ = selectedPageLoad?.url
        return ReaderSource(
            page: ObjectIdentifier(page), url: page.url, loading: page.loading, browsing: librarySection == nil)
    }

    private var preparedReaderArticle: ReaderArticle? {
        guard let source = readerSource, readerDetection?.source == source else { return nil }
        return readerAvailability.article
    }

    private func refreshReaderAvailability() {
        let source = readerSource
        guard readerDetection?.source != source else { return }
        readerDetection = nil
        if readerAvailability.article != nil { readerAvailability.article = nil }
        guard let source, let page = selectedPage, let tab = selectedTab else { return }
        let request = ReaderRequest(source: source)
        readerDetection = request
        page.extractReaderArticle { [weak self] snapshot in
            MainActor.assumeIsolated {
                guard let self, request.matches(self.readerDetection, source: self.readerSource) else { return }
                self.readerAvailability.article = snapshot.flatMap {
                    ReaderArticle(tabID: tab.id, sourceURL: source.url, fallbackTitle: tab.displayTitle, snapshot: $0)
                }
            }
        }
    }

    func readerPageDidChange(_ id: UUID, page: AVPage) {
        if readerArticle?.tabID == id, page.loading || page.url != readerArticle?.sourceURL {
            closeReader()
        }
        if selectedTab?.id == id { refreshReaderAvailability() }
    }

    public func toggleReader() {
        guard let tab = selectedTab else { return }
        if readerArticle?.tabID == tab.id { closeReader(); return }
        if let article = preparedReaderArticle {
            showReader(article)
            return
        }
        guard let source = readerSource, let page = selectedPage else { return }
        let request = ReaderRequest(source: source)
        readerRequest = request
        page.extractReaderArticle { [weak self, weak page] snapshot in
            MainActor.assumeIsolated {
                guard let self, self.readerRequest == request else { return }
                self.readerRequest = nil
                guard let page, self.selectedPage === page,
                    source
                        == ReaderSource(
                            page: ObjectIdentifier(page), url: page.url, loading: page.loading, browsing: true)
                else { return }
                guard let snapshot,
                    let article = ReaderArticle(
                        tabID: tab.id, sourceURL: source.url, fallbackTitle: tab.displayTitle, snapshot: snapshot)
                else {
                    self.showToast("Reader Mode isn’t available for this page", symbol: "text.page")
                    return
                }
                self.showReader(article)
            }
        }
    }

    private func showReader(_ article: ReaderArticle) {
        dismissFind(focusPage: false)
        readerArticle = article
        ensureSelectedPage()
    }

    public func closeReader() {
        readerRequest = nil
        readerArticle = nil
        ensureSelectedPage()
    }

    public func findInPage(forward: Bool = true, next: Bool = false) {
        switch FindAction(query: findQuery, forward: forward, next: next) {
        case .stop: selectedPage?.stopFinding()
        case .search(let text, let forward, let next): selectedPage?.findText(text, forward: forward, next: next)
        }
    }

    public func performCommand(_ command: BrowserCommand) {
        guard command.isAvailableOnMac else { return }
        guard hasSpaceSidebar || ![.newSpace, .newFolder, .pinTab, .nextSpace, .previousSpace].contains(command) else { return }
        switch presentationWorkspace.navigationShortcut(
            command, selectedTab: selectedTab?.id, openTabIDs: openSidebarTabIDs(in: space)
        ) {
        case .tab(let id):
            if let id { selectFromShortcut(id) }
            return
        case .space(let id, let focus):
            guard hasSpaceSidebar else { return }
            if focus { commandBarPresented = false }
            selectSpace(id)
            if librarySection != .media { librarySection = nil }
            return
        case .unavailable: return
        case .unhandled: break
        }
        let context = BrowserCommandContext(
            selectedTab: selectedTab?.id, commandBarOpen: commandBarPresented, library: librarySection,
            findOpen: findPresented, canAddSplit: canAddSplit, canControlSplit: canControlSplit,
            hasLivePage: selectedPage != nil)
        let archiveProfiles =
            command == .clearArchive ? Set(workspace.profiles.map(\.id).filter(isProfileAccessible)) : nil
        switch session.command(
            command, in: sessionWindowID, context: context, accessibleArchiveProfiles: archiveProfiles
        ) {
        case .none: break
        case .persist: persist()
        case .selectTab(let id): selectFromShortcut(id)
        case .selectSpace(let id, let focus):
            if focus { commandBarPresented = false }
            selectSpace(id)
            if librarySection != .media { librarySection = nil }
            if focus { selectedPage?.focus() }
        case .openCommandBar(let edit, let split): showCommandBar(editCurrent: edit, addingSplit: split)
        case .dismissCommandBar:
            commandBarPresented = false
            selectedPage?.focus()
        case .closeSelectedTab: closeSelectedTab()
        case .restoreArchive(let id):
            commandBarPresented = false
            restoreArchivedTab(id)
        case .editor(let command):
            commandBarPresented = false
            requestedEditor = command
        case .tabAction(let command, let id):
            switch command {
            case .pinTab: togglePin(id)
            case .duplicateTab: _ = duplicateTab(id)
            case .muteTab: toggleMute(id)
            case .resetPin: closeTab(id)
            case .replacePin: replacePinnedURL(id)
            case .copyURL, .copyExactURL, .copyMarkdown, .copyQuote: copyLink(id, format: command)
            default: break
            }
        case .clearTabs(let space): clearTabs(inSpace: space)
        case .resetPins(let pins):
            confirmClose(tabs: pins) { [weak self] allowed in
                guard let self, allowed else { return }
                for id in pins {
                    if let tab = self.tab(id), tab.pinned { self.finishClosing(tab) }
                }
            }
        case .recentTabs(let backward):
            commandBarPresented = false
            if librarySection != .media { librarySection = nil }
            cycleRecentTabs(backward: backward)
        case .toggleSidebar: toggleSidebar()
        case .library(let section):
            commandBarPresented = false
            librarySection = section
        case .settings:
            commandBarPresented = false
            settingsPresented = true
        case .openProfileURL(let url, let profile): openProfileURL(url, profileID: profile)
        case .navigate(let address):
            commandBarEditsCurrentTab = false
            if command == .history, usesProfileData(selectedProfileID) {
                commandBarPresented = false
                historyProfile = workspace.profiles.first { $0.id == selectedProfileID }
            } else {
                navigate(address)
            }
        case .reader: toggleReader()
        case .pasteAsTab:
            if let text = pasteboard.string(forType: .string) {
                commandBarEditsCurrentTab = false
                navigate(text)
            }
        case .moveSplit(let row, let column): moveSplitPane(row: row, column: column)
        case .rotateSplit(let ids, let layout, let focus): applySplit(ids, layout: layout, focus: focus)
        case .closeSplit: closeSplit()
        case .find(let forward, let next, let focus):
            commandBarPresented = false
            if librarySection != .media { librarySection = nil }
            setSidebarRevealed(false)
            findPresented = true
            findInPage(forward: forward, next: next)
            if focus { findFocusRequest += 1 }
        case .toggleDeveloperMode(let id):
            let enabled = !developerMode(for: id)
            developerModeOverrides[id] = enabled
            if enabled { librarySection = nil }
        case .pageAction(let command):
            if performPDFCommand(command) { return }
            guard let page = selectedPage else { return }
            switch command {
            case .back: navigateBack()
            case .forward: page.goForward()
            case .reload: page.reload()
            case .stop: page.stop()
            case .forceReload: page.perform(.reloadBypassingCache)
            case .viewSource: page.perform(.viewSource)
            case .zoomIn: page.perform(.zoomIn)
            case .zoomOut: page.perform(.zoomOut)
            case .resetZoom: page.perform(.resetZoom)
            case .printPage: page.perform(.print)
            case .savePage: page.perform(.savePage)
            case .developerTools: page.perform(.developerTools)
            case .console: page.perform(.javaScriptConsole)
            case .inspectElements: page.perform(.inspectElements)
            default: break
            }
        }
    }

    public var canGoBack: Bool {
        guard let page = selectedPage, !page.accessLocked else { return false }
        return page.canGoBack || backTabOpener != nil
    }

    private var backTabOpener: UUID? {
        guard let id = selectedTab?.id, let opener = session.opener(forTab: id, in: sessionWindowID),
            profile(forTab: opener) != nil, windowTabIDs?.contains(opener) != false,
            regularWindows?.canDisplayTab(opener, in: self) != false
        else { return nil }
        return opener
    }

    private func navigateBack() {
        guard let page = selectedPage, !page.accessLocked else { return }
        if page.canGoBack { page.goBack(); return }
        guard let id = selectedTab?.id, let opener = backTabOpener else { return }
        confirmTabUnload(id, page: page) { [weak self, weak page] in
            guard let self, let page, self.selectedTab?.id == id, self.pages[id] === page,
                !page.accessLocked, !page.canGoBack, self.backTabOpener == opener, let tab = self.tab(id)
            else { return }
            self.finishClosing(tab, selectNext: false, refresh: false)
            self.selectTab(opener)
        }
    }

    public func toggleSidebar() {
        sidebarRevealed = false
        workspace.sidebarVisible = !sidebarVisible
        persist()
    }

    public func setSidebarPosition(_ position: SidebarPosition) {
        sidebarRevealed = false
        workspace.sidebarPosition = position
        persist()
    }

    public func setSidebarRevealed(_ revealed: Bool) {
        let revealed = revealed && !sidebarVisible && librarySection == nil && !commandBarPresented
        if sidebarRevealed != revealed { sidebarRevealed = revealed }
    }

    private func location(of id: UUID) -> (space: Int, tab: Int)? { workspace.tabLocation(id) }
    public func tab(_ id: UUID) -> AvenTab? {
        guard let position = location(of: id), !isSpaceLocked(workspace.spaces[position.space].id) else { return nil }
        return workspace.spaces[position.space].tabs[position.tab]
    }
    public func space(containingTab id: UUID) -> AvenSpace? {
        location(of: id).map { presentationWorkspace.spaces[$0.space] }
    }

    public func showCommandBar(editCurrent: Bool = false, addingSplit: Bool = false) {
        guard !isSpaceLocked(space.id) else { return }
        if mediaLibrary.preview != nil { mediaLibrary.closePreview(animated: false) }
        dismissFind(focusPage: false)
        setSidebarRevealed(false)
        if !browsingContentVisible { librarySection = nil }
        commandBarEditsCurrentTab = editCurrent && selectedTab != nil && selectedTab?.folioID == nil
        splitCommandSpace = addingSplit && canAddSplit ? space.id : nil
        #if canImport(CAvenFolio)
            folios?.load()
        #endif
        commandBarPresented = true
    }

    public func navigate(_ input: String, addingSplit: Bool = false) {
        guard !queueProtectedNavigation(input, addingSplit: addingSplit) else { return }
        guard !addingSplit || canAddSplit else { return }
        guard
            let destination = NavigationInput.resolve(
                input, searchEngine: profilePreferences(commandProfileID).searchEngine)
        else {
            error = "This address is invalid or has no application available to open it on this Mac."
            return
        }
        let url: URL
        switch destination {
        case .page(let address): url = address
        case .search(let address):
            url =
                engine?.searchURL(
                    for: input.trimmingCharacters(in: .whitespacesAndNewlines), profile: commandProfileID.uuidString)
                ?? address
        case .application(let address, let handler):
            NSWorkspace.shared.open(
                [address], withApplicationAt: handler, configuration: NSWorkspace.OpenConfiguration()
            ) { [weak self] _, failure in
                if let failure {
                    Task { @MainActor in self?.error = "Could not open the application: \(failure.localizedDescription)"
                    }
                }
            }
            commandBarPresented = false
            return
        }
        if let id = CommandBarSession.navigationTab(
            editingCurrent: commandBarEditsCurrentTab && !addingSplit, selectedTab: selectedTab)
        {
            navigateTab(id, to: url)
        } else {
            openTab(url, profileID: websiteProfile(for: url), addingSplit: addingSplit)
        }
        commandBarPresented = false
        persist()
    }

    func openTab(_ url: URL, profileID: UUID?, addingSplit: Bool = false) {
        guard !queueProtectedNavigation(url.absoluteString, addingSplit: addingSplit) else { return }
        guard !addingSplit || canAddSplit else { return }
        guard !isSpaceLocked(workspace.selectedSpaceID),
            profileID.map({ isProfileAccessible($0) && workspace.canUseProfile($0, inSpace: workspace.selectedSpaceID) }) ?? true
        else { return }
        let index = spaceIndex
        let tab = workspace.appendNavigationTab(url, profileID: profileID, inSpace: index)
        if addingSplit { addTabToSplit(tab) } else { selectTab(tab) }
    }

    public func assignWebsiteProfile(_ profile: UUID, toTab id: UUID) {
        guard let tab = tab(id), tab.liveItem == nil, !tab.isSharedEssential,
            let host = WebsiteProfile.host(of: tab.url),
            setWebsiteProfile(profile, for: host)
        else { return }
        if profile != self.profile(forTab: id) {
            navigateTab(id, to: tab.url)
        } else if let position = location(of: id) {
            workspace.spaces[position.space].tabs[position.tab].profileID = profile
            persist()
        }
    }

    private func navigateTab(_ id: UUID, to url: URL, fromProfile: UUID? = nil, updateURL: Bool = true) {
        if let position = location(of: id), workspace.spaces[position.space].tabs[position.tab].keepsSourceProfile == true {
            workspace.spaces[position.space].tabs[position.tab].keepsSourceProfile = nil
        }
        guard
            let action = workspace.navigationAction(
                tab: id, to: url, originatingProfile: fromProfile, isPrivate: isPrivate)
        else { return }
        let page = pages[id]
        switch action {
        case .replace(let binding):
            let replace: () -> Void = { [weak self] in
                guard let self, self.websiteProfile(for: url) == binding,
                    self.workspace.navigationAction(
                        tab: id, to: url, originatingProfile: fromProfile, isPrivate: self.isPrivate)
                        == .replace(binding: binding)
                else { return }
                self.replaceTabPage(id, url: url, profile: binding, webLink: fromProfile != nil)
            }
            if let page { confirmTabUnload(id, page: page, completion: replace) } else { replace() }
        case .load(let binding):
            if fromProfile == nil, let page, let profile = profile(forTab: id),
                beginAutomaticPlayback(id, from: page, profile: profile, url: url)
            {
                return
            }
            workspace.prepareNavigation(
                tab: id, url: url, binding: binding, updatesURL: updateURL || page == nil, visitedAt: Date())
            persist()
            if let page { page.load(url) } else { ensureSelectedPage() }
        }
    }

    private func replaceTabPage(
        _ id: UUID, url: URL, profile: UUID?, webLink: Bool = false, chromium: Bool = false
    ) {
        guard location(of: id) != nil else { return }
        if selectedTab?.id == id { dismissFind(focusPage: false) }
        finishRecentTabs(commit: false)
        if readerArticle?.tabID == id { readerArticle = nil }
        guard
            let tab = applyWorkspace({
                $0.replaceNavigationTab(id, url: url, profile: profile, webLink: webLink, visitedAt: Date())
            })
        else { return }
        regularWindows?.replaceSelection(id, with: tab.id, outside: self)
        if let old = engineOwner.pages.removeValue(forKey: id) {
            old.setVisible(false)
            engine?.closePage(id.uuidString)
        }
        persist()
        ensurePage(tab, chromium: chromium)
    }

    public func selectTab(_ id: UUID) {
        guard windowTabIDs?.contains(id) != false else { return }
        if isTabWindow, space(containingTab: id)?.id != workspace.selectedSpaceID { return }
        if regularWindows?.focusOwnedTab(id, outside: self) == true { return }
        guard workspace.tabLocation(id) != nil else { return }
        clearTabSelection()
        if selectedTab?.id != id { dismissFind(focusPage: false) }
        finishRecentTabs(commit: false)
        releaseNotesSelected = false
        guard session.selectTab(id, in: sessionWindowID, visitedAt: Date()) else { return }
        ensureSelectedPage()
        if librarySection == nil { selectedPage?.focus() }
        persist()
    }

    public func selectSpace(_ id: UUID) {
        selectSpace(id, deferWrite: false)
    }

    package func selectSidebarSpace(_ id: UUID) {
        selectSpace(id, deferWrite: true)
    }

    private func selectSpace(_ id: UUID, deferWrite: Bool) {
        guard !isTabWindow || id == workspace.selectedSpaceID else { return }
        guard workspace.spaces.contains(where: { $0.id == id }) else { return }
        if space.id != id {
            dismissFind(focusPage: false)
            releaseNotesSelected = false
        }
        finishRecentTabs(commit: false)
        session.selectSpace(id, in: sessionWindowID)
        ensureSelectedPage()
        persist(deferWrite: deferWrite)
    }

    public func openReleaseNotes(_ notes: BrowserReleaseNotes) {
        guard !isPrivate else { return }
        releaseNotes = notes
        releaseNotesSpaceID = space.id
        selectReleaseNotes()
    }

    public func selectReleaseNotes() {
        guard releaseNotes != nil, releaseNotesSpaceID == space.id else { return }
        dismissFind(focusPage: false)
        finishRecentTabs(commit: false)
        commandBarPresented = false
        releaseNotesSelected = true
        librarySection = nil
        ensureSelectedPage()
    }

    public func closeReleaseNotes() {
        let wasSelected = showingReleaseNotes
        releaseNotesSelected = false
        releaseNotes = nil
        releaseNotesSpaceID = nil
        if wasSelected {
            ensureSelectedPage()
            selectedPage?.focus()
        }
    }

    public func addSpace(name: String, profileID: UUID) {
        guard let id = applyWorkspace({ $0.addSpace(name: name, profileID: profileID, isPrivate: isPrivate) })
        else { return }
        selectSpace(id)
    }

    public func addProfile(name: String, icon: String? = nil, assigningTo spaceID: UUID? = nil) {
        if let spaceID, workspace.spaces.first(where: { $0.id == spaceID })?.protection != nil { return }
        guard
            let profile = applyWorkspace({
                $0.addProfile(name: name, icon: icon, isPrivate: isPrivate, spaceID: spaceID)
            })
        else { return }
        engineOwner.observeProfileIfNeeded(profile.id)
        if let spaceID {
            assignProfile(profile.id, toSpace: spaceID)
            persist()
        } else {
            addSpace(name: profile.name, profileID: profile.id)
        }
    }

    public func editSpace(_ id: UUID, name: String, symbol: String, themeColor: String?, theme: SpaceTheme? = nil) {
        guard !isSpaceLocked(id) else { return }
        if applyWorkspace({ $0.editSpace(id, name: name, symbol: symbol, themeColor: themeColor, theme: theme) }) {
            persist()
        }
    }

    public func setSpaceTheme(_ id: UUID, color: String?) {
        guard !isSpaceLocked(id) else { return }
        if applyWorkspace({ $0.setSpaceTheme(id, color: color) }) { persist() }
    }

    public func moveSpace(_ id: UUID, by offset: Int) {
        if applyWorkspace({ $0.moveSpace(id, by: offset) }) { persist() }
    }

    public func assignProfile(_ profileID: UUID, toSpace id: UUID) {
        guard let original = workspace.profileChangeSource(id, to: profileID) else { return }
        let inherited = original.tabs.filter { $0.profileID == nil }
        confirmClose(tabs: inherited.map(\.id)) { [weak self] allowed in
            guard let self, allowed, let index = self.workspace.spaceIndex(id),
                self.workspace.spaces[index].profileID == original.profileID,
                self.workspace.spaces[index].protection == nil,
                self.workspace.protectedSpace(forProfile: profileID) == nil,
                self.workspace.profiles.contains(where: { $0.id == profileID })
            else { return }
            let current = self.workspace.spaces[index]
            guard current.protection == nil else { return }
            guard current.hasSameTabs(as: original),
                Set(current.tabs.filter { $0.profileID == nil }.map(\.id)) == Set(inherited.map(\.id))
            else {
                self.error = "The space changed while switching profiles. Please try again."
                return
            }
            self.releasePages(current.tabs.filter { $0.profileID == nil })
            let replacements = self.workspace.changeSpaceProfile(at: index, to: profileID)
            for (previous, replacement) in replacements {
                self.regularWindows?.replaceSelection(previous, with: replacement, outside: self)
            }
            self.ensureSelectedPage()
            self.persist()
        }
    }

    public func deleteSpace(_ id: UUID) {
        guard workspace.spaces.count > 1, let index = workspace.spaceIndex(id),
            workspace.spaces[index].protection == nil
        else { return }
        let original = workspace.spaces[index]
        confirmClose(tabs: original.tabs.map(\.id)) { [weak self] allowed in
            guard let self, allowed, self.workspace.spaces.count > 1, let index = self.workspace.spaceIndex(id)
            else { return }
            let current = self.workspace.spaces[index]
            guard current.protection == nil else { return }
            guard current.hasSameTabs(as: original) else {
                self.error = "The space changed while deleting it. Please try again."
                return
            }
            self.releasePages(current.tabs)
            self.workspace.deleteSpace(at: index)
            self.ensureSelectedPage()
            self.persist()
        }
    }

    func releasePages(_ tabs: [AvenTab]) {
        for tab in tabs {
            pages[tab.id]?.setVisible(false)
            if engineOwner.pages.removeValue(forKey: tab.id) != nil { engine?.closePage(tab.id.uuidString) }
        }
    }

    public func exportSpace(_ id: UUID, toSpace target: UUID) {
        guard !isSpaceLocked(id), !isSpaceLocked(target) else { return }
        if applyWorkspace({ $0.exportSpace(id, toSpace: target) }) { selectSpace(target) }
    }

    public func togglePin(_ id: UUID) {
        guard let owner = space(containingTab: id), let tab = tab(id) else { return }
        placeTab(id, in: tab.pinned ? .tabs : .pins, inSpace: owner.id)
    }

    @discardableResult
    public func placeTab(
        _ id: UUID, in placement: TabPlacement, before: UUID? = nil, beforeFolder: UUID? = nil,
        inSpace targetID: UUID? = nil
    )
        -> Bool
    {
        guard !isTabWindow || placement == .tabs else { return false }
        return transferTab(
            id, toSpace: targetID ?? workspace.selectedSpaceID, placement: placement, before: before, activate: false,
            beforeFolder: beforeFolder)
    }

    public func renameTab(_ id: UUID, name: String) {
        if let folio = tab(id)?.folioID {
            renameFolio(folio, title: name)
            return
        }
        guard tab(id) != nil else { return }
        if applyWorkspace({ $0.renameTab(id, name: name) }) { persist() }
    }

    public func setTabIcon(_ id: UUID, icon: String?) {
        guard tab(id) != nil else { return }
        if applyWorkspace({ $0.setTabIcon(id, icon: icon) }) { persist() }
    }

    public func editPinnedURL(_ id: UUID, address: String) {
        guard tab(id) != nil else { return }
        guard applyWorkspace({ $0.editPinnedURL(id, address: address) }) else {
            error = "Enter a valid browser address for the pinned page."
            return
        }
        persist()
    }

    public func replacePinnedURL(_ id: UUID) {
        guard let tab = tab(id) else { return }
        editPinnedURL(id, address: tab.url.absoluteString)
    }

    public func toggleMute(_ id: UUID) {
        guard tab(id) != nil else { return }
        guard let muted = applyWorkspace({ $0.toggleMute(id) }) else { return }
        pages[id]?.audioMuted = muted
        persist()
    }

    @discardableResult
    public func duplicateTab(_ id: UUID) -> UUID? {
        guard let original = tab(id), original.folioID == nil else { return nil }
        let profile = tab(id).flatMap { websiteProfile(for: $0.url) }
        guard let copy = applyWorkspace({ $0.duplicateTab(id, websiteProfile: profile) }) else { return nil }
        selectTab(copy)
        showToast("Tab duplicated", symbol: "doc.on.doc")
        return copy
    }

    public func openInSplit(_ id: UUID) {
        guard let owner = space(containingTab: id) else { return }
        if selectedTab?.id == id && selectedTab?.folioID != nil {
            showCommandBar(addingSplit: true)
            return
        }
        if owner.id != space.id { selectSpace(owner.id) }
        if selectedTab == nil { selectTab(id) }
        guard let selectedTab else { return }
        if selectedTab.id == id && space.splitTabIDs == nil {
            var copy = AvenTab(url: selectedTab.url, title: selectedTab.title)
            copy.profileID = websiteProfile(for: selectedTab.url) ?? selectedTab.profileID
            workspace.spaces[spaceIndex].tabs.append(copy)
            applySplit([id, copy.id], layout: .sideBySide, focus: id)
        } else {
            addTabToSplit(id)
        }
    }

    public func addTabToSplit(_ id: UUID, beside anchor: UUID? = nil, viewport: CGSize? = nil) {
        let members = anchor.map { space.split(containing: $0)?.tabIDs ?? [$0] } ?? visibleTabIDs
        guard !members.isEmpty else { return }
        if members.contains(id) {
            if visibleTabIDs.contains(id) { selectTab(id) }
            return
        }
        guard members.count < SplitLayout.limit else { return }
        let ids = members + [id]
        applySplit(ids, layout: .automatic(tileCount: ids.count, viewport: viewport), focus: id, beside: anchor)
    }

    public func applySplit(_ ids: [UUID], layout: SplitLayout, focus: UUID, beside anchor: UUID? = nil) {
        guard !isSpaceLocked(space.id) else { return }
        let index = spaceIndex
        if applyWorkspace({ $0.spaces[index].applySplit(ids, layout: layout, focus: focus, beside: anchor) }) {
            selectTab(focus)
        }
    }

    public func closeSplit() {
        if let id = selectedTab?.id { unsplitTab(id) }
    }

    private func moveSplitPane(row: Int, column: Int) {
        guard canControlSplit, let move = space.paneMove(row: row, column: column) else { return }
        applySplit(move.ids, layout: move.layout, focus: move.focus)
    }

    public func unsplitTab(_ id: UUID) {
        guard tab(id) != nil, let owner = location(of: id) else { return }
        guard let remaining = workspace.spaces[owner.space].removeSplitTab(id) else { return }
        if selectedTab?.id == id { selectTab(remaining) }
        else { ensureSelectedPage(); persist() }
    }

    public func reorderSplit(_ anchor: UUID, before: UUID?, inSpace spaceID: UUID) {
        guard !isSpaceLocked(spaceID) else { return }
        if applyWorkspace({ $0.reorderSplit(anchor, before: before, inSpace: spaceID) }) { persist() }
    }

    public func dissolveSplit(_ id: UUID, inSpace spaceID: UUID) {
        guard !isSpaceLocked(spaceID) else { return }
        guard applyWorkspace({ $0.dissolveSplit(id, inSpace: spaceID) }) else { return }
        ensureSelectedPage()
        persist()
    }

    public func closeSplitGroup(_ split: AvenSplit, inSpace spaceID: UUID) {
        guard !isSpaceLocked(spaceID) else { return }
        confirmClose(tabs: split.tabIDs) { [weak self] allowed in
            guard let self, allowed,
                self.workspace.spaces.first(where: { $0.id == spaceID })?.splits.contains(split) == true
            else { return }
            for id in split.tabIDs {
                if let tab = self.tab(id) { self.finishClosing(tab.liveItem == nil ? tab : tab.removedPin()) }
            }
        }
    }

    public func previewSplitTab(_ id: UUID?) {
        guard splitDragTabID != id else { return }
        if let previous = splitDragTabID, splitDragCreatedPage, !visibleTabIDs.contains(previous) {
            if engineOwner.pageCreation.contains(previous) { engineOwner.pageCreation.discard(previous) }
            if let page = engineOwner.pages.removeValue(forKey: previous) {
                page.setVisible(false)
                engine?.closePage(previous.uuidString)
            }
        }
        splitDragTabID = id
        splitDragCreatedPage = false
        if let id, let tab = space.tabs.first(where: { $0.id == id }) {
            splitDragCreatedPage = pages[id] == nil && !engineOwner.pageCreation.contains(id)
            ensurePage(tab)
        }
        ensureSelectedPage()
    }

    public func pageDidFocus(_ identifier: String) {
        if shared == nil, let owner = regularWindows?.eventStore(for: identifier), owner !== self {
            owner.pageDidFocus(identifier); return
        }
        guard browsingContentVisible, let id = UUID(uuidString: identifier), visibleTabIDs.contains(id),
            space.selectedTabID != id
        else { return }
        let index = spaceIndex
        workspace.focusTab(id, inSpace: index, visitedAt: Date())
        persist()
    }

    public func pageRequestedActivation(_ identifier: String) {
        if shared == nil, let owner = regularWindows?.eventStore(for: identifier), owner !== self {
            owner.pageRequestedActivation(identifier); return
        }
        guard let id = UUID(uuidString: identifier), tab(id) != nil else { auxiliaryPageActivated?(identifier); return }
        if librarySection != .media { librarySection = nil }
        commandBarPresented = false
        selectTab(id)
        NSApp?.activate(ignoringOtherApps: true)
        focusBrowser()
        DispatchQueue.main.async { [weak self] in self?.pages[id]?.focus() }
    }

    public func moveTab(_ id: UUID, toSpace targetID: UUID, activate: Bool = true) {
        transferTab(id, toSpace: targetID, placement: nil, before: nil, activate: activate)
    }

    @discardableResult
    private func transferTab(
        _ id: UUID, toSpace targetID: UUID, placement: TabPlacement?, before: UUID?, activate: Bool,
        beforeFolder: UUID? = nil
    ) -> Bool {
        runTabTransfer(
            TabTransfer(
                tabID: id, destinationID: targetID, placement: placement, before: before, activate: activate,
                beforeFolder: beforeFolder))
    }

    @discardableResult
    private func runTabTransfer(_ request: TabTransfer, approvedSource: UUID? = nil) -> Bool {
        guard !isShutDown, !engineOwner.isShutDown else { return false }
        guard let source = workspace.tabLocation(request.tabID),
            !isSpaceLocked(workspace.spaces[source.space].id), !isSpaceLocked(request.destinationID)
        else { return false }
        let page = pages[request.tabID]
        let decision = session.transfer(
            request, in: sessionWindowID, page: page.map(ObjectIdentifier.init), approvedSource: approvedSource)
        if case .requestUnload(let id) = decision, let page {
            let tab = request.tabID
            page.requestClose { [weak self] allowed in
                MainActor.assumeIsolated {
                    guard let self, !self.isShutDown else { return }
                    guard let source = self.workspace.tabLocation(tab),
                        !self.isSpaceLocked(self.workspace.spaces[source.space].id), !self.isSpaceLocked(request.destinationID)
                    else {
                        self.session.invalidatePage(forTab: tab)
                        return
                    }
                    let result = self.session.finishTransfer(
                        id, forTab: tab, allowed: allowed, page: self.pages[tab].map(ObjectIdentifier.init))
                    _ = self.applyTransfer(result, tab: tab)
                }
            }
            return true
        }
        return applyTransfer(decision, tab: request.tabID)
    }

    private func applyTransfer(_ decision: BrowserSession<ObjectIdentifier>.Transfer, tab: UUID) -> Bool {
        switch decision {
        case .rejected(.essentialsFull):
            showToast("Essentials is full", symbol: "square.grid.3x3")
            return false
        case .rejected(.unavailable), .requestUnload:
            return false
        case .unchanged:
            return true
        case .committed(let retirePage):
            if retirePage {
                pages[tab]?.setVisible(false)
                if engineOwner.pages.removeValue(forKey: tab) != nil {
                    engine?.closePage(tab.uuidString)
                }
            }
            ensureSelectedPage()
            persist()
        }
        return true
    }

    func confirmTabUnload(_ tabID: UUID, page: AVPage, completion: @escaping () -> Void) {
        let owner = engineOwner
        guard !isShutDown, !owner.isShutDown, let request = session.beginUnload(forTab: tabID) else { return }
        confirmClose(currentPages: { store in store.pages[tabID].map { [$0] } ?? [] }) {
            [weak self, weak session, weak page] allowed in
            MainActor.assumeIsolated {
                guard let session else { return }
                let samePage = page.map { self?.isShutDown == false && self?.pages[tabID] === $0 } ?? false
                if session.finishUnload(request, forTab: tabID, allowed: allowed, samePage: samePage) {
                    completion()
                }
            }
        }
    }

    public func groupTabs(
        _ movingID: UUID, withPinned targetID: UUID, name: String, completion: ((UUID) -> Void)? = nil
    ) {
        guard !isPrivate, tab(movingID) != nil, tab(targetID) != nil else { return }
        guard let grouping = TabGrouping(moving: movingID, beside: targetID, name: name, in: workspace)
        else { return }
        let create: () -> Void = { [weak self] in
            guard let self, self.tab(movingID) != nil, self.tab(targetID) != nil,
                let current = TabGrouping(moving: movingID, beside: targetID, name: name, in: self.workspace),
                current.sourceID == grouping.sourceID, current.destinationID == grouping.destinationID
            else { return }
            let folder = current.addFolder(to: &self.workspace)
            self.placeTab(targetID, in: .folder(folder), inSpace: current.destinationID)
            let moved = self.runTabTransfer(
                TabTransfer(
                    tabID: movingID, destinationID: current.destinationID, placement: .folder(folder), before: nil,
                    activate: false), approvedSource: current.sourceID)
            if moved { completion?(folder) }
        }
        if grouping.replacesIdentity, let page = pages[movingID] {
            confirmTabUnload(movingID, page: page, completion: create)
        } else {
            create()
        }
    }

    public func moveTabToNewSpace(_ id: UUID, name: String, profileID: UUID) {
        guard let tab = tab(id), !tab.isSharedEssential, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        let before = Set(workspace.spaces.map(\.id))
        addSpace(name: name, profileID: profileID)
        if !before.contains(space.id) { moveTab(id, toSpace: space.id) }
    }

    public func addFolder(name: String, inSpace id: UUID? = nil) {
        guard !isSpaceLocked(id ?? workspace.selectedSpaceID) else { return }
        if applyWorkspace({ $0.addFolder(name: name, inSpace: id, isPrivate: isPrivate) }) { persist() }
    }

    package let folderDragOwner = UUID()

    package func addSubfolder(to parent: UUID, inSpace spaceID: UUID) -> UUID? {
        guard !isSpaceLocked(spaceID),
            let id = applyWorkspace({
                $0.createFolder(name: "New Folder", parent: parent, inSpace: spaceID, isPrivate: isPrivate)
            })
        else { return nil }
        persist()
        return id
    }

    @discardableResult
    package func moveFolder(_ id: UUID, under parent: UUID?, inSpace spaceID: UUID) -> Bool {
        guard !isSpaceLocked(spaceID),
            applyWorkspace({ $0.moveFolder(id, under: parent, inSpace: spaceID, isPrivate: isPrivate) })
        else { return false }
        persist()
        return true
    }

    public func togglePinnedSection(inSpace spaceID: UUID? = nil) {
        guard !isSpaceLocked(spaceID ?? space.id) else { return }
        if applyWorkspace({ $0.togglePinnedSection(inSpace: spaceID) }) { persist() }
    }

    public func toggleFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        guard !isSpaceLocked(spaceID ?? space.id) else { return }
        if applyWorkspace({ $0.toggleFolder(id, inSpace: spaceID) }) { persist() }
    }

    public func moveTab(_ id: UUID, toFolder folderID: UUID?) {
        placeTab(id, in: folderID.map(TabPlacement.folder) ?? .pins)
    }

    public func renameFolder(_ id: UUID, name: String, inSpace spaceID: UUID? = nil) {
        guard !isSpaceLocked(spaceID ?? space.id) else { return }
        if applyWorkspace({ $0.renameFolder(id, name: name, inSpace: spaceID) }) { persist() }
    }

    public func setFolderIcon(_ id: UUID, icon: String, inSpace spaceID: UUID? = nil) {
        guard !isSpaceLocked(spaceID ?? space.id) else { return }
        if applyWorkspace({ $0.setFolderIcon(id, icon: icon, inSpace: spaceID) }) { persist() }
    }

    public func removeFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        guard !isPrivate, !isSpaceLocked(spaceID ?? space.id) else { return }
        if applyWorkspace({ $0.removeFolder(id, inSpace: spaceID) }) { persist() }
    }

    private func clearableTabs(inSpace id: UUID) -> [AvenTab] {
        guard !isSpaceLocked(id) else { return [] }
        guard let space = presentationWorkspace.spaces.first(where: { $0.id == id }) else { return [] }
        return space.tabs.filter { tab in
            let page = pages[tab.id]
            guard !(page is StreamingPage) else { return false }
            return tab.canClear(
                audible: page?.audible == true, meeting: page?.meeting == true,
                pictureInPicture: page?.pictureInPicture == true)
        }
    }

    public func canClearTabs(inSpace id: UUID) -> Bool { !clearableTabs(inSpace: id).isEmpty }

    public func clearTabs(inSpace id: UUID) {
        for tab in clearableTabs(inSpace: id) { closeTab(tab.id) }
    }

    public func returnToPinnedURL(_ id: UUID) {
        guard let position = location(of: id), let tab = tab(id), let saved = tab.pinnedDestination else { return }
        if pages[id] != nil {
            selectTab(id)
            // Follow Chromium's navigation events rather than optimistically changing the current URL.
            navigateTab(id, to: saved, updateURL: false)
        } else {
            workspace.spaces[position.space].tabs[position.tab].url = saved
            workspace.spaces[position.space].tabs[position.tab].title = tab.pinnedTitle ?? tab.title
            selectTab(id)
        }
    }

    public func canRemoveUnloadedPin(_ id: UUID) -> Bool {
        pages[id] == nil && !engineOwner.pageCreation.contains(id) && tab(id)?.pinned == true
    }

    public func removeUnloadedPin(_ id: UUID) {
        guard canRemoveUnloadedPin(id), let tab = tab(id) else { return }
        finishClosing(tab.removedPin())
    }

    public func closeSelectedTab(closeWindowIfLast: (() -> Void)? = nil) {
        if mediaLibrary.preview != nil { mediaLibrary.closePreview(); return }
        let action = SelectedCloseAction.resolve(
            releaseNotes: showingReleaseNotes, commandBar: commandBarPresented, library: librarySection != nil,
            selectedTab: selectedTab?.id ?? selectedSidebarTabIDs.first, canCloseWindow: closeWindowIfLast != nil)
        switch action {
        case .releaseNotes: closeReleaseNotes()
        case .window: closeWindowIfLast?()
        case .commandBar: commandBarPresented = false
        case .library: librarySection = nil
        case .tab(let id):
            if !selectedSidebarTabIDs.isEmpty {
                closeSidebarTabs(selectedSidebarTabIDs)
            } else {
                closeTab(id, closeWindowIfLast: closeWindowIfLast)
            }
        case .none: break
        }
    }

    private func hasOpenTabs(excluding excludedID: UUID? = nil) -> Bool {
        let creation = engineOwner.pageCreation
        return workspace.hasOpenTabs(excluding: excludedID) { id in
            pages[id] != nil || (creation.contains(id) && !creation.isDiscarded(id))
        }
    }

    public func closeTab(_ id: UUID) {
        closeTab(id, closeWindowIfLast: nil)
    }

    private func closeTab(_ id: UUID, closeWindowIfLast: (() -> Void)?) {
        guard tab(id) != nil else { return }
        let close = { [weak self] in
            guard let self, let tab = self.tab(id) else { return }
            let closeWindow = closeWindowIfLast != nil && !self.hasOpenTabs(excluding: id)
            self.finishClosing(tab.liveItem == nil ? tab : tab.removedPin(), selectNext: !closeWindow)
            if closeWindow { closeWindowIfLast?() }
        }
        if let page = pages[id] {
            confirmTabUnload(id, page: page, completion: close)
        } else {
            confirmClose(currentPages: { $0.auxiliaryPagesForTab?(id) ?? [] }) { allowed in
                if allowed { close() }
            }
        }
    }

    func finishClosing(_ tab: AvenTab, selectNext: Bool = true, refresh: Bool = true) {
        guard location(of: tab.id) != nil else { return }
        auxiliarySourceClosed?(tab.id)
        if toast?.tabID == tab.id { toast = nil }
        session.invalidatePage(forTab: tab.id)
        let wasSelected = selectedTab?.id == tab.id
        if wasSelected { dismissFind(focusPage: false) }
        var recent = recentTabs
        if recent.remove(tab.id) { recentTabs = recent }
        let owner = engineOwner
        if owner.pageCreation.contains(tab.id) { owner.pageCreation.discard(tab.id) }
        if readerArticle?.tabID == tab.id { readerArticle = nil }
        pages[tab.id]?.setVisible(false)
        if pages[tab.id] != nil { engine?.closePage(tab.id.uuidString) }
        engineOwner.pages.removeValue(forKey: tab.id)
        if tab.pinned {
            regularWindows?.deselect(tab.id, outside: self)
        } else {
            developerModeOverrides.removeValue(forKey: tab.id)
        }
        guard let result = applyWorkspace({ $0.finishClosing(tab, selectNext: selectNext) }) else { return }
        if refresh {
            ensureSelectedPage()
            if wasSelected && result.remainingSplit != nil && librarySection == nil { selectedPage?.focus() }
            persist(deferWrite: true)
        }
    }

    public func pageDidChange(_ identifier: String) {
        guard let id = UUID(uuidString: identifier), let page = pages[id] else {
            if shared == nil, let owner = regularWindows?.eventStore(for: identifier), owner !== self {
                owner.pageDidChange(identifier); return
            }
            if let hoverPreviewPageID, hoverPreviewPageID.uuidString == identifier {
                hoverPreviewChanged?()
            } else {
                auxiliaryPageChanged?(identifier)
            }
            return
        }
        guard !page.accessLocked else {
            engineOwner.pageLoads[id] = nil
            return
        }
        if !isPrivate, page.mediaKind == .video, page.mediaPlaying {
            noteWorkingPlayback(id, page: page)
        }
        updateMediaDismissal(id, page: page)
        guard location(of: id) != nil else {
            publishPageChange(id, page: page)
            return
        }
        let restore = preferences.restoreSession
        let loading = page.loading
        let url = page.url
        let history =
            !isPrivate && restore && !loading && url != nil
            ? page.navigationHistory.flatMap(TabNavigation.init(snapshot:)) : nil
        let favicon = page.favicon?.tiffRepresentation
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: page.committedURL, title: page.title, favicon: favicon,
            muted: page.audioMuted, loading: loading, failed: page.failure != nil, history: history)
        let previous = engineOwner.pageLoads[id]
        let wasLoading = previous?.loading == true
        let navigated = previous?.url != url || previous?.committedURL != page.committedURL
        let load = previous ?? PageLoadPresentation(page)
        if previous == nil { engineOwner.pageLoads[id] = load }
        let refresh = load.updateRequiresWindowRefresh(page, favicon: favicon)
        var updated = workspace
        let changed = updated.updateNavigation(
            tab: id, from: snapshot, isPrivate: isPrivate, restoreSession: restore)
        let local = !refresh && (!changed || updated.differsOnlyInPageContent(from: workspace, id: id))
        if changed {
            if local {
                let addressChanged = tab(id)?.url != url
                publishPageContent(updated, id: id)
                if addressChanged {
                    // A new address can change an Essential's source or invalidate a live request.
                    dynamicEssentials.reconcile()
                    liveFolders.cancelUnavailable()
                    smartPages.reconcile()
                }
                engineOwner.writeWorkspace(deferWrite: true)
            } else {
                workspace = updated
                persist(deferWrite: loading || wasLoading)
            }
        }
        if !local || navigated || wasLoading != loading || !loading {
            publishPageChange(id, page: page, refreshWindow: !local)
        }
        if !loading, (navigated || wasLoading), page.failure == nil,
            let scheme = page.committedURL?.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let profile = profile(forTab: id)
        {
            maintainProfile(profile)
        }
        if !loading { liveFolders.discoverAvailable() }
    }

    private func publishPageChange(_ id: UUID, page: AVPage, refreshWindow: Bool = true) {
        if refreshWindow { objectWillChange.send() }
        regularWindows?.notifyPageChange(id, page: page, refreshWindow: refreshWindow)
        readerPageDidChange(id, page: page)
    }

    public func pageRequestedClose(_ identifier: String) {
        if shared == nil, let owner = regularWindows?.eventStore(for: identifier), owner !== self {
            owner.pageRequestedClose(identifier); return
        }
        if let id = UUID(uuidString: identifier), tab(id) != nil {
            closeTab(id)
        } else if let hoverPreviewPageID, hoverPreviewPageID.uuidString == identifier {
            hoverPreviewClosed?()
        } else {
            auxiliaryPageClosed?(identifier)
        }
    }

    public func didCreatePage(
        _ page: AVPage, profile profileID: String, opener openerIdentifier: String, foreground: Bool
    ) {
        guard let profile = UUID(uuidString: profileID), isProfileAccessible(profile) else {
            engine?.closePage(page.identifier)
            return
        }
        if shared == nil, let owner = regularWindows?.eventStore(for: openerIdentifier), owner !== self {
            owner.didCreatePage(page, profile: profileID, opener: openerIdentifier, foreground: foreground); return
        }
        // Only a tab-backed meeting can supply the Space for a standalone child.
        let openerID = UUID(uuidString: openerIdentifier)
        let presentation = RendererTabPresentation(
            foreground: foreground, fromPictureInPicture: page.openedFromPictureInPicture == true,
            hasTabOpener: openerID.flatMap { tab($0) } != nil)
        if presentation != .pictureInPicture, auxiliaryPageCreated?(page, profileID, openerIdentifier) == true {
            return
        }
        guard let id = UUID(uuidString: page.identifier) else { engine?.closePage(page.identifier); return }
        let adoption = applyWorkspace {
            $0.adoptRendererTab(
                id, opener: openerID, profile: profile,
                url: page.url, title: page.title)
        }
        switch adoption {
        case .duplicate:
            return
        case .rejected:
            engine?.closePage(page.identifier)
        case .adopted(let spaceID):
            if let opener = openerID {
                session.recordOpener(forTab: id, opener: opener, in: sessionWindowID)
            }
            engineOwner.pages[id] = page
            if presentation == .pictureInPicture {
                librarySection = nil
                pageRequestedActivation(page.identifier)
            } else if presentation.selectsTab {
                // The extension renderer can still be on the stack opening this tab.
                closeExtensionPanel(afterNavigation: true)
                selectSpace(spaceID)
                selectTab(id)
            } else {
                page.setVisible(false)
                persist()
                showToast("Opened tab in background", symbol: "plus.square.on.square", tabID: id)
            }
        }
    }

    public func shouldReuseQuickView(_ page: AVPage, for url: URL, modifiers: UInt) -> Bool {
        guard !page.accessLocked else { return false }
        let owner = regularWindows?.eventStore(for: page.identifier) ?? self
        let flags = NSEvent.ModifierFlags(rawValue: modifiers).intersection(ShortcutBinding.modifierMask)
        return owner.reuseQuickViewLink?(page, url, !flags.isEmpty) == true
    }

    public func openLink(_ url: URL, opener: String, modifiers: UInt, screenPoint: NSPoint) -> Bool {
        if shared == nil, let owner = regularWindows?.eventStore(for: opener), owner !== self {
            return owner.openLink(url, opener: opener, modifiers: modifiers, screenPoint: screenPoint)
        }
        return linkHandler?(url, opener, modifiers, screenPoint) ?? false
    }

    public func pageHoveredLink(_ identifier: String, url: URL?) {
        guard let id = UUID(uuidString: identifier) else { return }
        let owner = regularWindows?.eventStore(for: identifier) ?? self
        guard owner.pages[id] != nil else { return }
        owner.hoveredLinkChanged?(id, url)
    }

    public func routeWebsiteNavigation(_ url: URL, page identifier: String, profile: String, canReopen: Bool) -> Bool {
        guard let id = UUID(uuidString: identifier), let sourceProfile = UUID(uuidString: profile),
            tab(id)?.liveItem == nil,
            tab(id)?.keepsSourceProfile != true, tab(id)?.isSharedEssential != true,
            let target = workspace.redirectProfile(for: url, originatingProfile: sourceProfile, isPrivate: isPrivate)
        else { return false }
        let origin = pages[id]
        let regular = tab(id) != nil
        // Run after Chromium's throttle returns so it can cancel the request before the page is replaced.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.websiteProfile(for: url) == target else { return }
            let owner = self.regularWindows?.eventStore(for: identifier) ?? self
            if regular {
                guard owner.profile(forTab: id) == sourceProfile, owner.pages[id] === origin else { return }
                if canReopen {
                    owner.navigateTab(id, to: url, fromProfile: sourceProfile)
                } else {
                    owner.showToast(
                        "Open this site in its assigned profile before submitting.",
                        symbol: "person.crop.circle.badge.exclamationmark")
                }
            } else if owner.hoverPreviewPageID == id {
                owner.hoverPreviewRedirect?(url, target, canReopen)
            } else {
                owner.auxiliaryWebsiteNavigation?(id, url, target, canReopen)
            }
        }
        return true
    }
    public func pageEscapePressed(_ identifier: String) -> Bool {
        (regularWindows?.eventStore(for: identifier) ?? self).auxiliaryEscapePressed?(identifier) ?? false
    }
    public func pageEscapeUnhandled(_ identifier: String) -> Bool {
        (regularWindows?.eventStore(for: identifier) ?? self).auxiliaryEscapeUnhandled?(identifier) ?? false
    }

    public func downloadDidChange(_ snapshot: [String: Any]) {
        guard let record = DownloadRecord(snapshot: snapshot),
            workspace.profiles.contains(where: { $0.id == record.profile })
        else { return }
        downloads.receive(record)
    }
    public func downloadWasRemoved(_ identifier: String) { downloads.remove(identifier) }
    public func downloadDidStart(_ identifier: String, page: String, screenPoint: NSPoint) {
        if let id = UUID(uuidString: page), let profile = workspace.profile(forTab: id), !isProfileAccessible(profile) { return }
        let owner = regularWindows?.eventStore(for: page) ?? self
        guard owner.sidebarShown else { return }
        let flight = DownloadFlight(origin: screenPoint, owner: ObjectIdentifier(owner))
        downloads.flight = flight
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            if self?.downloads.flight?.id == flight.id { self?.downloads.flight = nil }
        }
    }
    public func downloadAction(_ action: String, item: DownloadRecord) {
        guard isProfileAccessible(item.profile) else { return }
        if action == "copy" || action == "trash" {
            guard let url = item.previewURL else {
                downloads.reconcileFiles()
                showToast("File unavailable", symbol: "exclamationmark")
                return
            }
            if action == "copy" {
                pasteboard.clearContents()
                guard pasteboard.writeObjects([url as NSURL]) else {
                    error = "Could not copy “\(item.name)”."
                    return
                }
                showToast("File copied", symbol: "doc.on.doc")
            } else {
                do {
                    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
                    downloadAction("remove", item: item)
                } catch {
                    self.error = "Could not move “\(item.name)” to Trash: \(error.localizedDescription)"
                }
            }
            return
        }
        if action == "remove" {
            guard item.canHide, !downloads.active.contains(where: { $0.id == item.id }) else {
                showToast("Finish or cancel the download before hiding it", symbol: "exclamationmark")
                return
            }
            downloads.remove(item.id)
            if !item.isScreenshot {
                engine?.performDownloadAction(action, identifier: item.id, resolvedPath: item.path)
            }
            return
        }
        if action == "open" || action == "reveal", item.previewURL == nil {
            downloads.reconcileFiles()
            return
        }
        if item.isScreenshot {
            switch action {
            case "open": if let url = item.previewURL { NSWorkspace.shared.open(url) }
            case "reveal": if let url = item.previewURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            default: break
            }
            return
        }
        engine?.performDownloadAction(action, identifier: item.id, resolvedPath: item.path)
    }
    public func restoreArchivedTab(_ id: UUID) {
        guard let archived = workspace.archivedTabs?.first(where: { $0.id == id }),
            isProfileAccessible(archived.profileID) else { return }
        let target: UUID
        if let existing = workspace.restorationSpace(for: archived) {
            target = existing
        } else {
            addSpace(name: "Restored Tabs", profileID: archived.profileID)
            target = space.id
        }
        guard !isSpaceLocked(target), let tab = applyWorkspace({ $0.restoreArchivedTab(archived, to: target) }) else { return }
        librarySection = nil
        selectTab(tab)
    }

    public func confirmQuit(_ completion: @escaping (Bool) -> Void) {
        confirmClose(currentPages: { Array($0.pages.values) }, completion: completion)
    }

    private struct PendingClose {
        weak var window: AvenStore?
        let pages: [AVPage]
        let currentPages: (AvenStore) -> [AVPage]
        let completion: (Bool) -> Void
        var preflight: ClosePreflight
        var approved = Set<ObjectIdentifier>()
    }

    private func confirmClose(tabs: [UUID], completion: @escaping (Bool) -> Void) {
        confirmClose(currentPages: { store in tabs.compactMap { store.pages[$0] } }, completion: completion)
    }

    package func confirmClose(
        currentPages: @escaping (AvenStore) -> [AVPage], completion: @escaping (Bool) -> Void
    ) {
        guard !isShutDown, !engineOwner.isShutDown else { completion(false); return }
        let withPreviews: (AvenStore) -> [AVPage] = { store in
            currentPages(store).flatMap { page in
                let previews = UUID(uuidString: page.identifier).flatMap { store.auxiliaryPagesForTab?($0) } ?? []
                return previews + [page]
            }
        }
        let pages = withPreviews(self)
        let id = UUID()
        let owner = engineOwner
        owner.closeRequests[id] = PendingClose(
            window: self, pages: pages, currentPages: withPreviews, completion: completion,
            preflight: ClosePreflight(pageCount: pages.count))
        owner.continueClose(id)
    }

    private func continueClose(_ id: UUID) {
        guard let request = closeRequests[id] else { return }
        guard let window = request.window, !isShutDown, !window.isShutDown else {
            closeRequests[id] = nil
            return
        }
        let live = request.currentPages(window)
        switch request.preflight.next {
        case .finished(let allowed):
            closeRequests[id] = nil
            request.completion(allowed && live.allSatisfy { request.approved.contains(ObjectIdentifier($0)) })
        case .confirm(let index):
            let page = request.pages[index]
            guard live.contains(where: { $0 === page }) else {
                _ = closeRequests[id]?.preflight.receive(true, at: index)
                continueClose(id)
                return
            }
            let identity = ObjectIdentifier(page)
            page.requestClose { [weak self] allowed in
                MainActor.assumeIsolated {
                    guard let self, self.closeRequests[id]?.preflight.receive(allowed, at: index) == true else {
                        return
                    }
                    if allowed { self.closeRequests[id]?.approved.insert(identity) }
                    self.continueClose(id)
                }
            }
        }
    }

    public func shutdown() {
        closeExtensionPanel()
        #if canImport(CAvenFolio)
            pendingFolioFiles.removeAll()
            folioFileTask?.cancel()
        #endif
        if shared == nil && canPersist { Workspace.finishDeferredWrites() }
        if shared == nil && !isPrivate && !workspace.unsealedSpaces.isEmpty {
            do { _ = try SpaceStorageFiles.snapshot(workspace, at: workspaceURL) } catch {
                self.error = "Could not save the latest private Space changes before closing."
            }
        }
        mediaLibrary.shutdown()
        if shared == nil && !isPrivate { clipboard.clear() }
        snapshotSessions.reset()
        isShutDown = true
        if shared == nil { browserSubscription.shutdown() }
        if let shared {
            shared.closeRequests = shared.closeRequests.filter { $0.value.window !== self }
            session.closeWindow(sessionWindowID)
            return
        }
        closeRequests.removeAll()
        if !isPrivate { localProfiles.stopSessions { _, _ in true } }
        spaceVPN.shutdown()
        privateSpaces.lockAll()
        protectedSleep?.stop()
        protectedSleep = nil
        privateStorage?.shutdown()
        protectionObservers.removeAll()
        styleUpdates.stop()
        dynamicEssentials.stop()
        liveFolders.stop()
        smartPages.stop()
        archiveTimer?.invalidate(); archiveTimer = nil
        toast = nil
        engine?.eventSink = nil
        pageCreation = PageCreationRequests()
        session.shutdown()
        pages.removeAll()
    }

    private func ensureSelectedPage() {
        engineOwner.observeProfileIfNeeded(workspace.spaces[spaceIndex].profileID)
        defer { refreshReaderAvailability() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            let visibility = pages.map { (page: $0.value, visible: pageShouldBeVisible($0.key)) }
            // Show every destination first, including splits and other windows.
            // Retire on-screen renderers before reconciling the hidden backlog
            // so outgoing WebGL attachments can be released on the first draw.
            for (page, visible) in visibility where visible { page.setVisible(true) }
            var hidden = [AVPage]()
            for (page, visible) in visibility where !visible {
                if page.nativeView.isHidden {
                    hidden.append(page)
                } else {
                    page.setVisible(false)
                }
            }
            for page in hidden { page.setVisible(false) }
            guard browsingContentVisible else { return }
            for id in visibleTabIDs {
                if let tab = space.tabs.first(where: { $0.id == id }) { ensurePage(tab) }
            }
        }
    }

    func pageShouldBeVisible(_ id: UUID) -> Bool {
        if let regularWindows { return regularWindows.displayStore(for: id) != nil }
        return displaysPage(id)
    }

    func ensurePage(_ tab: AvenTab, chromium: Bool = false) {
        if let shared { shared.ensurePage(tab, chromium: chromium); return }
        guard pages[tab.id] == nil, !spaceVPN.defersPlayback(tab.id),
            let engine, engine.bridgeVersion == AVBridgeVersion,
            let wanted = workspace.createdPage(for: tab.id, isPrivate: isPrivate), isProfileAccessible(wanted.profile),
            !pageCreation.contains(tab.id)
        else { return }
        // Web-originated links must retain Chromium’s initiator and cookie semantics.
        if !chromium, !wanted.isWebLink, !wanted.changesBinding,
            automaticPlayback(tab.id, profile: wanted.profile, url: wanted.tab.url),
            installPlayback(tab.id, profile: wanted.profile, url: wanted.tab.url)
        {
            return
        }
        guard let request = pageCreation.begin(tab: tab.id, profile: wanted.profile)
        else { return }
        observeProfileIfNeeded(request.profile)
        createNetworkPage(request.tab.uuidString, profile: request.profile, space: workspace.spaces.first(where: { $0.tabs.contains(where: { $0.id == request.tab }) })?.id) { [weak self] page, failure in
            MainActor.assumeIsolated {
                guard let self else { return }
                let visible = self.pageShouldBeVisible(request.tab)
                switch self.pageCreation.finish(request, visible: visible) {
                case .obsolete: return
                case .discard: engine.closePage(request.tab.uuidString); return
                case .install: break
                }
                guard let current = self.workspace.createdPage(for: request.tab, isPrivate: self.isPrivate),
                    self.isProfileAccessible(current.profile)
                else {
                    engine.closePage(request.tab.uuidString)
                    return
                }
                if let failure { self.error = failure; return }
                guard let page else { self.error = "Chromium did not create the page."; return }
                // ClosePage is asynchronous. An immediate switch back can return the
                // retiring object. Give this replacement a fresh native identity so
                // the delayed CloseContents cannot invalidate its successor.
                if self.retiringChromiumPages.contains(page) {
                    self.replaceTabPage(
                        request.tab, url: current.tab.url, profile: current.replacementBinding,
                        webLink: current.isWebLink, chromium: true)
                    return
                }
                guard current.profile == request.profile else {
                    engine.closePage(request.tab.uuidString)
                    self.replaceTabPage(
                        request.tab, url: current.tab.url, profile: current.replacementBinding,
                        webLink: current.isWebLink)
                    return
                }
                if current.changesBinding { self.workspace.acceptPageBinding(current) }
                self.pages[request.tab] = page
                if current.changesBinding { self.persist() }
                page.audioMuted = current.tab.muted ?? false
                if current.isWebLink {
                    page.loadWebLink(current.tab.url)
                } else if self.workspace.restorableHistory(
                    for: current.tab, isPrivate: self.isPrivate, restoreSession: self.preferences.restoreSession
                ).map({ page.restoreNavigation($0.urls, selectedIndex: $0.selectedIndex) }) != true {
                    page.load(current.tab.url)
                }
                page.setVisible(self.pageShouldBeVisible(request.tab))
            }
        }
    }

    public func refreshProfileSettings(_ id: UUID, changes: [String: Any] = [:], completion: ((Bool) -> Void)? = nil) {
        guard !isPrivate, isProfileAccessible(id), let engine, workspace.profiles.contains(where: { $0.id == id }) else {
            completion?(false)
            return
        }
        engineOwner.deferredProfileSettings.remove(id)
        requestSettings(id, engine: engine, changes: changes, background: false) { [weak self] snapshot, failure in
            guard let self, self.isProfileAccessible(id), self.workspace.profiles.contains(where: { $0.id == id })
            else {
                completion?(false)
                return
            }
            if let failure { self.error = failure; completion?(false); return }
            guard let snapshot else { completion?(false); return }
            self.engineProfileSettings[id] = snapshot
            let preferences = CanonicalProfilePreferences(snapshot)
            self.updateProfilePreferences(id, preferences.apply(to:))
            if self.profileVaultAvailable(id), !self.localProfiles.restrictions(id, snapshot: snapshot).isEmpty {
                self.maintainProfile(id)
            }
            completion?(true)
        }
    }

    func discardLockedProfileSettings() {
        engineProfileSettings = engineProfileSettings.filter { isProfileAccessible($0.key) }
    }

    public func focusBrowser() { focusBrowserRequest += 1 }

    public func completeOnboarding() throws {
        if let shared { return try shared.completeOnboarding() }
        guard !isPrivate, canPersist, workspace.onboardingPending == true else { return }
        var updated = workspace
        updated.finishOnboarding()
        try updated.save(to: stateURL)
        workspace = updated
    }

    public func prepareOnboardingIntro() {
        if let shared { shared.prepareOnboardingIntro(); return }
        guard !isPrivate, canPersist, workspace.needsOnboardingIntro else {
            return
        }
        workspace.onboardingIntroSeen = true
        persist()
        onboardingIntroPresented = true
    }

    @discardableResult
    public func importBookmarks(_ bookmarks: BookmarkImport, into spaceID: UUID) throws -> BookmarkImport.Summary {
        if let shared { return try shared.importBookmarks(bookmarks, into: spaceID) }
        guard !isPrivate, canPersist, !isSpaceLocked(spaceID),
            let index = workspace.spaces.firstIndex(where: { $0.id == spaceID }) else {
            throw WorkspaceMigrationError.unavailableWorkspace
        }
        var updated = workspace
        let summary = bookmarks.addPins(to: &updated.spaces[index])
        if summary.pins > 0 {
            try updated.save(to: stateURL)
            workspace = updated
            regularWindows?.save(from: self)
        }
        return summary
    }

    func importFavicons(
        _ source: BrowserFaviconImport?, profile: UUID, tabs: Set<UUID>, byteLimit: Int
    ) async throws -> Int {
        if let shared {
            return try await shared.importFavicons(source, profile: profile, tabs: tabs, byteLimit: byteLimit)
        }
        guard let source, !isPrivate, canPersist, isProfileAccessible(profile), !tabs.isEmpty, byteLimit > 0 else {
            return 0
        }
        let targets = workspace.spaces.flatMap { space in
            space.tabs.filter {
                tabs.contains($0.id) && ($0.profileID ?? space.profileID) == profile && $0.faviconData == nil
            }
        }
        let urls = Set(targets.map(\.url))
        // Icons are optional decoration. A missing/locked/corrupt source cache must not stop organization import.
        let icons = await Task.detached(priority: .userInitiated) {
            (try? source.read(urls: urls, byteLimit: byteLimit)) ?? [:]
        }.value
        guard !icons.isEmpty, !isPrivate, canPersist, isProfileAccessible(profile) else { return 0 }
        let original = Dictionary(uniqueKeysWithValues: targets.map { ($0.id, $0.url) })
        var updated = workspace, bytes = 0
        for si in updated.spaces.indices {
            for ti in updated.spaces[si].tabs.indices {
                let tab = updated.spaces[si].tabs[ti]
                guard original[tab.id] == tab.url, tab.faviconData == nil,
                    (tab.profileID ?? updated.spaces[si].profileID) == profile,
                    let image = icons[tab.url], bytes + image.count <= byteLimit
                else { continue }
                updated.spaces[si].tabs[ti].faviconData = image
                bytes += image.count
            }
        }
        guard bytes > 0 else { return 0 }
        try updated.save(to: stateURL)
        workspace = updated
        regularWindows?.save(from: self)
        return bytes
    }

    public func scheduleWorkspaceRestore(_ backup: Workspace) throws {
        if let shared { return try shared.scheduleWorkspaceRestore(backup) }
        guard !isPrivate, canPersist, !workspaceRestoreScheduled else {
            throw WorkspaceMigrationError.unavailableWorkspace
        }
        guard allProtectedSpacesUnlocked else { throw WorkspaceMigrationError.unavailableWorkspace }
        try WorkspaceRestore.schedule(backup, for: stateURL)
        setWorkspaceRestoreScheduled(true)
    }

    func validateArcImport(_ categories: [LocalBrowserImport.Category]) throws {
        if let shared { return try shared.validateArcImport(categories) }
        if categories.contains(.extensions),
            engine?.responds(to: #selector(AVEngine.importExtension(_:local:sync:disabled:profile:completion:))) != true
        {
            throw ProfileDataImportError.engine("This Aven build doesn’t support extension migration.")
        }
        let profileData = categories.contains {
            $0 == .history || $0 == .passwords || $0 == .cookies || $0 == .extensions
        }
        guard !isPrivate, canPersist, !profileData || engine?.bridgeVersion == AVBridgeVersion else {
            throw WorkspaceMigrationError.unavailableWorkspace
        }
    }

    func prepareArcImport(
        _ source: ArcBrowserImport, categories: [LocalBrowserImport.Category], extensionIDs: Set<String>? = nil
    ) throws -> [String: (
        profile: UUID, space: UUID
    )] {
        if let shared { return try shared.prepareArcImport(source, categories: categories, extensionIDs: extensionIDs) }
        try validateArcImport(categories)
        let includingSpaces = categories.contains(.spaces)
        let profiles = source.profiles.filter { profile in
            includingSpaces && source.layout?.profileIDs.contains(profile.id) == true
                || profile.hasData(categories, extensionIDs: extensionIDs)
        }
        guard !isPrivate, canPersist, !profiles.isEmpty else { throw WorkspaceMigrationError.unavailableWorkspace }
        return try prepareBrowserImport(
            organization: source.layout, profiles: profiles.map { (id: $0.id, name: $0.name) },
            includingSpaces: includingSpaces)
    }

    public func applyMigrationOptions(_ options: BrowserMigrationOptions, profiles: Set<UUID>) async throws {
        if let shared { return try await shared.applyMigrationOptions(options, profiles: profiles) }
        guard !isPrivate, canPersist, !profiles.isEmpty,
            profiles.allSatisfy({ id in workspace.profiles.contains { $0.id == id } && isProfileAccessible(id) })
        else { throw WorkspaceMigrationError.unavailableWorkspace }
        var updated = workspace
        updated.applyMigrationOptions(options, profiles: profiles)
        try updated.save(to: stateURL)
        workspace = updated
        regularWindows?.save(from: self)
        refreshContentBlocking()
        guard engine != nil else { return }
        var failures = [String]()
        for id in profiles.sorted(by: { $0.uuidString < $1.uuidString }) {
            let success = await withCheckedContinuation { continuation in
                refreshProfileSettings(id, changes: ["searchKeyword": options.searchEngine.keyword]) {
                    continuation.resume(returning: $0)
                }
            }
            if !success || engineProfileSettings[id]?["searchKeyword"] as? String != options.searchEngine.keyword {
                failures.append(workspace.profiles.first { $0.id == id }?.name ?? "A profile")
            }
        }
        if !failures.isEmpty {
            throw ProfileDataImportError.engine(
                "Preferences were saved, but search couldn’t be set for \(failures.joined(separator: ", ")). Check Settings → Profiles → Search."
            )
        }
    }

    func prepareBrowserImport(
        organization: BrowserOrganizationImport?, profiles: [(id: String, name: String)], includingSpaces: Bool
    ) throws -> [String: (profile: UUID, space: UUID)] {
        if let shared {
            return try shared.prepareBrowserImport(
                organization: organization, profiles: profiles, includingSpaces: includingSpaces)
        }
        guard !isPrivate, canPersist, !profiles.isEmpty, profiles.count <= 256,
            Set(profiles.map(\.id)).count == profiles.count
        else { throw WorkspaceMigrationError.unavailableWorkspace }
        let additions = BrowserOrganizationImport.additions(
            organization: organization, profiles: profiles, includingSpaces: includingSpaces)
        var updated = workspace
        updated.profiles.append(contentsOf: additions.profiles)
        updated.spaces.append(contentsOf: additions.spaces)
        try updated.save(to: stateURL)
        workspace = updated
        regularWindows?.save(from: self)
        var result = [String: (profile: UUID, space: UUID)]()
        for (source, profile) in additions.destinations {
            if let space = additions.spaces.first(where: { $0.profileID == profile }) {
                result[source] = (profile, space.id)
            }
        }
        return result
    }

    public func cancelWorkspaceRestore() throws {
        if let shared { return try shared.cancelWorkspaceRestore() }
        guard workspaceRestoreScheduled else { return }
        try FileManager.default.removeItem(at: WorkspaceRestore.pendingURL(for: stateURL))
        setWorkspaceRestoreScheduled(false)
    }

    func setWorkspaceRestoreScheduled(_ scheduled: Bool) {
        workspaceRestoreScheduled = scheduled
        if shared == nil { regularWindows?.publishRestoreStatus(scheduled) }
    }

    func persist() { persist(deferWrite: false) }

    func persist(deferWrite: Bool) {
        if let regularWindows { regularWindows.save(from: self, deferWrite: deferWrite); return }
        writeWorkspace(deferWrite: deferWrite)
    }

    func writeWorkspace(deferWrite: Bool = false) {
        guard shared == nil, canPersist else { return }
        pruneSavedNavigation()
        do {
            if deferWrite {
                try workspace.saveDeferred(to: stateURL) { [weak self] error in
                    self?.reportWorkspaceSaveFailure(error)
                }
            } else {
                try workspace.save(to: stateURL)
            }
        } catch {
            reportWorkspaceSaveFailure(error)
        }
    }

    private(set) var workspaceSaveFailures: UInt = 0

    private func reportWorkspaceSaveFailure(_ error: Error) {
        workspaceSaveFailures &+= 1
        diagnostics?.record(.saveFailure(error))
        self.error = "Could not save the workspace: \(error.localizedDescription)"
    }

    func pruneSavedNavigation() {
        applyWorkspace { $0.pruneSavedNavigation() }
    }

    // Only URL, title, favicon and saved history changed. Keep $workspace and
    // the shared session current without reconciling unrelated window state.
    private func publishPageContent(_ snapshot: Workspace, id: UUID) {
        _workspace.wrappedValue = snapshot
        let owner = engineOwner
        let prior = owner.updatingPageContent
        owner.updatingPageContent = id
        defer { owner.updatingPageContent = prior }
        session.updateWorkspace(snapshot, in: sessionWindowID)
    }

    private func publishWorkspace(_ snapshot: Workspace) {
        guard snapshot != workspace else { return }
        // Session projections are synchronous. Check each window's own
        // selection and ownership before taking the same shortcut there.
        if let id = engineOwner.updatingPageContent, snapshot.differsOnlyInPageContent(from: workspace, id: id) {
            _workspace.wrappedValue = snapshot
            return
        }
        publishingWorkspace = true
        workspace = snapshot
        publishingWorkspace = false
    }

    @discardableResult
    func applyWorkspace<Result>(_ change: (inout Workspace) -> Result) -> Result {
        var updated = workspace
        let result = change(&updated)
        if updated != workspace { workspace = updated }
        return result
    }
}
