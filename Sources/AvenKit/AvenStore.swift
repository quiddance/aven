import AppKit
import AvenBridge
import AvenCore
import Combine
import Network

@MainActor
public final class AvenStore: NSObject, ObservableObject, AVEngineEvents {
    @Published public var workspace: Workspace
    @Published public private(set) var workspaceRestoreScheduled = false
    @Published public var onboardingPresented = false
    @Published public var onboardingIntroPresented = false
    @Published public var pages: [UUID: AVPage] = [:] {
        didSet {
            if shared == nil {
                for id in tabUnloadRequests.pendingTabs where oldValue[id] !== pages[id] {
                    tabUnloadRequests.cancel(for: id)
                }
            }
            regularWindows?.publishPages(from: self)
        }
    }
    @Published public var error: String?
    @Published public private(set) var toast: AvenToast?
    @Published public private(set) var releaseNotes: BrowserReleaseNotes?
    @Published public private(set) var releaseNotesSpaceID: UUID?
    @Published private var releaseNotesSelected = false
    @Published public private(set) var sidebarRevealed = false
    @Published private var developerModeOverrides: [UUID: Bool] = [:]
    @Published public var selectingScreenshotRegion = false
    @Published public var commandBarPresented = false {
        didSet { if !commandBarPresented { splitCommandSpace = nil } }
    }
    private var splitCommandSpace: UUID?
    @Published public private(set) var splitDragTabID: UUID?
    private var splitDragCreatedPage = false
    @Published public var commandBarEditsCurrentTab = false
    @Published public var settingsPresented = false
    @Published public var settingsWindowVisible = false
    @Published public var shortcutRecording = false
    @Published public private(set) var focusBrowserRequest = 0
    @Published public private(set) var engineProfileSettings: [UUID: [String: Any]] = [:]
    public var auxiliaryPageChanged: ((String) -> Void)?
    public var auxiliaryPageClosed: ((String) -> Void)?
    public var auxiliaryPageActivated: ((String) -> Void)?
    public var auxiliaryPageCreated: ((AVPage, String, String) -> Bool)?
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
    @Published public var findPresented = false
    @Published public private(set) var findFocusRequest = 0
    @Published public private(set) var readerArticle: ReaderArticle?
    @Published private var detectedReaderArticle: ReaderArticle?
    private var readerRequest: ReaderRequest<ObjectIdentifier>?
    private var readerDetection: ReaderRequest<ObjectIdentifier>?
    @Published public var findQuery = "" { didSet { if findPresented { findInPage() } } }
    @Published public var requestedEditor: BrowserCommand?
    @Published public private(set) var recentTabIDs = [UUID]()
    @Published public private(set) var recentTabIndex = 0
    @Published public var librarySection: LibrarySection? {
        didSet {
            if isPrivate && librarySection == .spaces {
                librarySection = oldValue
                return
            }
            guard librarySection != oldValue else { return }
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
    public let styleUpdates: SiteStyleUpdates
    public let downloads: DownloadStore
    public let engine: AVEngine?
    private let driver: ChromiumDriver?
    public let isPrivate: Bool
    private let stateURL: URL
    public var workspaceURL: URL { stateURL }
    private let pasteboard: NSPasteboard
    @Published private var pageCreation = PageCreationRequests()
    private var tabUnloadRequests = TabUnloadRequests()
    weak var regularWindows: RegularWindows?
    private let shared: AvenStore?
    var engineOwner: AvenStore { shared ?? self }
    private var canPersist = true
    var profilesImporting = ProfileImportActivity()

    public init(
        engine: AVEngine?, stateURL: URL? = nil, pasteboard: NSPasteboard = .general,
        privateProfile: AvenProfile? = nil, mirror: Workspace? = nil, shared: AvenStore? = nil
    ) {
        self.engine = engine
        driver = engine.map(ChromiumDriver.init)
        self.shared = shared
        self.isPrivate = privateProfile != nil
        self.pasteboard = pasteboard
        self.stateURL =
            stateURL
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aven/workspace.json")
        let directory = self.stateURL.deletingLastPathComponent()
        styleUpdates = shared?.styleUpdates ?? SiteStyleUpdates(cacheURL: privateProfile == nil ? directory.appendingPathComponent("site-styles-cache.json") : nil)
        downloads = shared?.downloads ?? DownloadStore(
            databaseURL: privateProfile == nil ? directory.appendingPathComponent("downloads.sqlite") : nil)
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
            workspace = session
            canPersist = false
        } else if let mirror {
            workspace = mirror
        } else {
            var startupError: String?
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
                workspace = loaded
            } catch {
                workspace = Workspace()
                canPersist = false
                startupError = "Could not read the saved workspace. It has been preserved: \(error.localizedDescription)"
            }
            self.error = startupError
        }
        super.init()
        workspaceRestoreScheduled = !isPrivate && FileManager.default.fileExists(
            atPath: WorkspaceRestore.pendingURL(for: self.stateURL).path)
        if let shared {
            engineProfileSettings = shared.engineProfileSettings
            return
        }
        if let engine, engine.bridgeVersion != AVBridgeVersion {
            self.error = "The browser framework and Chromium engine versions do not match."
            return
        }
        styleUpdates.onUpdate = { [weak self] in
            self?.refreshTransparency()
            self?.objectWillChange.send()
        }
        engine?.eventSink = self
        guard !isPrivate else { return }
        refreshContentBlocking()
        refreshTransparency()
        engine?.observeDownloads(forProfiles: workspace.profiles.map { $0.id.uuidString })
        if !preferences.restoreSession { workspace.tabNavigation = nil }
        for si in workspace.spaces.indices {
            if preferences.restoreSession == false {
                workspace.spaces[si].selectedTabID = nil
            }
            for ti in workspace.spaces[si].tabs.indices where workspace.spaces[si].tabs[ti].lastVisitedAt == nil {
                workspace.spaces[si].tabs[ti].lastVisitedAt = Date()
            }
        }
        archiveTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.archiveInactiveTabs() }
        }
        ensureSelectedPage()
        for profile in workspace.profiles { refreshProfileSettings(profile.id) }
    }

    public var spaceIndex: Int { workspace.spaces.firstIndex { $0.id == workspace.selectedSpaceID }! }
    public var space: AvenSpace { workspace.spaces[spaceIndex] }
    public var showingReleaseNotes: Bool { releaseNotesSelected && releaseNotesSpaceID == space.id }
    public var selectedTab: AvenTab? {
        showingReleaseNotes ? nil : space.tabs.first { $0.id == space.selectedTabID }
    }
    public var selectedPage: AVPage? { selectedTab.flatMap { pages[$0.id] } }
    public var developerMode: Bool {
        guard let tab = selectedTab else { return false }
        return developerModeOverrides[tab.id] ?? Self.isLocalDevelopmentURL(tab.url)
    }

    static func isLocalDevelopmentURL(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
            let host = url.host(percentEncoded: false)?.lowercased().trimmingCharacters(
                in: CharacterSet(charactersIn: "[]."))
        else { return false }
        if host == "localhost" || host.hasSuffix(".localhost") { return true }
        if let address = IPv4Address(host) { return address.rawValue.first == 127 }
        return IPv6Address(host) == .loopback
    }
    public func pageForDisplay(_ id: UUID) -> AVPage? {
        guard regularWindows == nil || regularWindows?.displayStore(for: id) === self else { return nil }
        return pages[id]
    }

    func displaysPage(_ id: UUID) -> Bool {
        WindowPageVisibility(
            tabs: visibleTabIDs, preview: splitDragTabID, reader: readerArticle?.tabID,
            browsing: !showingReleaseNotes && librarySection == nil
        ).displays(id)
    }

    func refreshWindowPages() { ensureSelectedPage() }
    public func debuggingDidChange() { objectWillChange.send() }
    public var visibleTabIDs: [UUID] {
        showingReleaseNotes ? [] : space.visibleTabIDs
    }
    public var canAddSplit: Bool { selectedTab != nil && visibleTabIDs.count < SplitLayout.limit }
    public var canControlSplit: Bool {
        !showingReleaseNotes && space.activeSplit != nil && librarySection == nil
            && !commandBarPresented && recentTabIDs.isEmpty
    }
    public var commandBarAddsSplit: Bool { commandBarPresented && splitCommandSpace == space.id && canAddSplit }
    public var sidebarVisible: Bool { workspace.sidebarVisible ?? true }
    public var sidebarPosition: SidebarPosition { workspace.sidebarPosition ?? .left }
    public var sidebarShown: Bool { sidebarVisible || sidebarRevealed || librarySection != nil }
    public var backgroundOpacity: Double {
        isPrivate ? 1 : workspace.backgroundOpacity ?? Workspace.defaultBackgroundOpacity
    }

    public func showToast(_ message: String, symbol: String = "checkmark") {
        toast = AvenToast(message: message, symbol: symbol)
    }

    public func dismissToast(_ id: UUID) {
        if toast?.matches(id) == true { toast = nil }
    }

    public func copyLink(_ id: UUID, format: BrowserCommand = .copyURL) {
        guard [.copyURL, .copyMarkdown, .copyQuote].contains(format), let tab = tab(id) else { return }
        copyLink(tab.url, title: tab.displayTitle, format: format)
    }

    public func copyLink(_ address: URL, title originalTitle: String, format: BrowserCommand = .copyURL) {
        guard [.copyURL, .copyMarkdown, .copyQuote].contains(format) else { return }
        let url = address.absoluteString
        let title = originalTitle.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
            of: "[", with: "\\["
        ).replacingOccurrences(of: "]", with: "\\]")
        let markdownURL = url.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
        let text =
            format == .copyURL
            ? url : format == .copyMarkdown ? "[\(title)](\(markdownURL))" : "> \(originalTitle)\n\(url)"
        copyLink(
            text,
            confirmation: format == .copyURL
                ? "Link copied" : format == .copyMarkdown ? "Link copied as Markdown" : "Link copied as quote")
    }

    public func copyLink(_ text: String, confirmation: String = "Link copied") {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { error = "Could not copy the link."; return }
        showToast(confirmation, symbol: "link")
    }

    public func setBackgroundOpacity(_ opacity: Double?) throws {
        guard opacity.map({ $0.isFinite && (0...1).contains($0) }) ?? true else { throw WorkspaceError.invalid }
        workspace.backgroundOpacity = opacity
        persist()
    }

    public func shortcuts(for command: BrowserCommand) -> [ShortcutBinding] {
        ShortcutCatalog.resolve(workspace.shortcutOverrides)[command] ?? []
    }

    public func shortcutHelp(_ title: String, _ command: BrowserCommand) -> String {
        shortcuts(for: command).first.map { title + " (" + $0.display + ")" } ?? title
    }

    public func setShortcut(_ command: BrowserCommand, binding: ShortcutBinding?) throws {
        var overrides = workspace.shortcutOverrides ?? [:]
        overrides[command.rawValue] = ShortcutOverride(binding: binding)
        try ShortcutCatalog.validate(overrides, changing: command)
        workspace.shortcutOverrides = overrides
        persist()
    }

    public func resetShortcut(_ command: BrowserCommand) throws {
        var overrides = workspace.shortcutOverrides ?? [:]
        overrides.removeValue(forKey: command.rawValue)
        try ShortcutCatalog.validate(overrides, changing: command)
        workspace.shortcutOverrides = overrides.isEmpty ? nil : overrides
        persist()
    }

    public func resetAllShortcuts() { workspace.shortcutOverrides = nil; persist() }

    public var sidebarTabIDs: [UUID] { space.sidebarTabIDs }

    private func selectFromShortcut(_ id: UUID) {
        commandBarPresented = false
        selectTab(id)
        librarySection = nil; selectedPage?.focus()
    }

    private var recentTabs: RecentTabs {
        get { RecentTabs(ids: recentTabIDs, index: recentTabIndex) }
        set { recentTabIDs = newValue.ids; recentTabIndex = newValue.index }
    }

    public func cycleRecentTabs(backward: Bool = false) {
        recentTabs.advance(in: workspace, selected: selectedTab?.id, backward: backward)
    }

    public func finishRecentTabs(commit: Bool = true, selecting selected: UUID? = nil) {
        let id = commit ? recentTabs.choice(selected, in: workspace) : nil
        recentTabs = RecentTabs(ids: [], index: 0)
        if let id, tab(id) != nil { selectFromShortcut(id) }
    }

    public func dismissFind(focusPage: Bool = true) {
        selectedPage?.stopFinding(); findPresented = false
        if focusPage { selectedPage?.focus() }
    }

    public func dismissActiveFeature() -> Bool {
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
        return ReaderSource(
            page: ObjectIdentifier(page), url: page.url, loading: page.loading, browsing: librarySection == nil)
    }

    private var preparedReaderArticle: ReaderArticle? {
        guard let source = readerSource, readerDetection?.source == source else { return nil }
        return detectedReaderArticle
    }

    private func refreshReaderAvailability() {
        let source = readerSource
        guard readerDetection?.source != source else { return }
        readerDetection = nil
        if detectedReaderArticle != nil { detectedReaderArticle = nil }
        guard let source, let page = selectedPage, let tab = selectedTab else { return }
        let request = ReaderRequest(source: source)
        readerDetection = request
        page.extractReaderArticle { [weak self] snapshot in
            MainActor.assumeIsolated {
                guard let self, request.matches(self.readerDetection, source: self.readerSource) else { return }
                self.detectedReaderArticle = snapshot.flatMap {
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
        guard !isPrivate || !command.requiresRegularWorkspace else { return }
        switch workspace.navigationShortcut(command, selectedTab: selectedTab?.id) {
        case .tab(let id):
            if let id { selectFromShortcut(id) }
            return
        case .space(let id, let focus):
            if focus { commandBarPresented = false }
            selectSpace(id)
            librarySection = nil
            if focus { selectedPage?.focus() }
            return
        case .unavailable:
            return
        case .unhandled:
            break
        }
        switch command {
        case .newTab, .openLocation:
            if commandBarPresented {
                commandBarPresented = false; selectedPage?.focus()
            } else {
                showCommandBar(editCurrent: command == .openLocation)
            }
        case .closeTab:
            closeSelectedTab()
        case .reopenTab:
            if let id = workspace.archivedTabs?.last?.id { commandBarPresented = false; restoreArchivedTab(id) }
        case .newFolder, .newSpace, .newProfile, .editSpace:
            commandBarPresented = false; requestedEditor = command
        case .spaceTheme, .spaceIcon:
            commandBarPresented = false; requestedEditor = .editSpace
        case .pinTab: if let id = selectedTab?.id { togglePin(id) }
        case .duplicateTab: if let id = selectedTab?.id { _ = duplicateTab(id) }
        case .muteTab: if let id = selectedTab?.id { toggleMute(id) }
        case .resetPin: if let tab = selectedTab, tab.pinned { closeTab(tab.id) }
        case .replacePin: if let id = selectedTab?.id { replacePinnedURL(id) }
        case .clearTabs: clearTabs(inSpace: space.id)
        case .resetSpacePins:
            let pins = space.tabs.filter(\.pinned)
            confirmClose(pins.compactMap { pages[$0.id] }) { [weak self] allowed in
                if allowed { for pin in pins { self?.finishClosing(pin) } }
            }
        case .clearArchive: workspace.archivedTabs = []; persist()
        case .recentTab, .previousRecentTab:
            commandBarPresented = false; librarySection = nil
            cycleRecentTabs(backward: command == .previousRecentTab)
        case .sidebar: toggleSidebar()
        case .library: commandBarPresented = false; librarySection = librarySection == nil ? .downloads : nil
        case .downloads: commandBarPresented = false; librarySection = librarySection == .downloads ? nil : .downloads
        case .media: commandBarPresented = false; librarySection = .media
        case .spaces: commandBarPresented = false; librarySection = .spaces
        case .archive: commandBarPresented = false; librarySection = .archived
        case .history: commandBarEditsCurrentTab = false; navigate("chrome://history")
        case .settings: commandBarPresented = false; settingsPresented = true
        case .newDocument:
            if let url = URL(string: profilePreferences(space.profileID).newDocument) {
                openProfileURL(url, profileID: space.profileID)
            }
        case .viewSource:
            if let page = selectedPage {
                page.perform(.viewSource)
            } else if let url = selectedTab?.url, ["https", "http", "file"].contains(url.scheme ?? "") {
                commandBarEditsCurrentTab = false; navigate("view-source:" + url.absoluteString)
            }
        case .reader: toggleReader()
        case .copyURL, .copyMarkdown, .copyQuote:
            if let id = selectedTab?.id { copyLink(id, format: command) }
        case .pasteAsTab:
            if let text = pasteboard.string(forType: .string) { commandBarEditsCurrentTab = false; navigate(text) }
        case .addSplit: if canAddSplit { showCommandBar(addingSplit: true) }
        case .moveSplitLeft: moveSplitPane(row: 1, column: 0)
        case .moveSplitRight: moveSplitPane(row: 1, column: 2)
        case .moveSplitUp: moveSplitPane(row: 0, column: 1)
        case .moveSplitDown: moveSplitPane(row: 2, column: 1)
        case .rotateSplits:
            if canControlSplit, let split = space.activeSplit, let focus = space.selectedTabID {
                applySplit(split.layout.clockwiseSlots.map { split.tabIDs[$0] }, layout: split.layout, focus: focus)
            }
        case .closeSplit: if canControlSplit { closeSplit() }
        case .back: selectedPage?.goBack()
        case .forward: selectedPage?.goForward()
        case .reload: selectedPage?.reload()
        case .stop: selectedPage?.stop()
        case .forceReload: selectedPage?.perform(.reloadBypassingCache)
        case .find, .findNext, .findPrevious:
            commandBarPresented = false; librarySection = nil; setSidebarRevealed(false)
            let next = findPresented && command != .find
            findPresented = true; findInPage(forward: command != .findPrevious, next: next)
            if command == .find { findFocusRequest += 1 }
        case .zoomIn: selectedPage?.perform(.zoomIn)
        case .zoomOut: selectedPage?.perform(.zoomOut)
        case .resetZoom: selectedPage?.perform(.resetZoom)
        case .printPage: selectedPage?.perform(.print)
        case .savePage: selectedPage?.perform(.savePage)
        case .developerTools: selectedPage?.perform(.developerTools)
        case .developerMode:
            if let tab = selectedTab {
                let enabled = !developerMode
                developerModeOverrides[tab.id] = enabled
                if enabled { librarySection = nil }
            }
        case .console: selectedPage?.perform(.javaScriptConsole)
        case .inspectElements: selectedPage?.perform(.inspectElements)
        default: break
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
    public func tab(_ id: UUID) -> AvenTab? { location(of: id).map { workspace.spaces[$0.space].tabs[$0.tab] } }
    public func space(containingTab id: UUID) -> AvenSpace? { location(of: id).map { workspace.spaces[$0.space] } }

    public func showCommandBar(editCurrent: Bool = false, addingSplit: Bool = false) {
        dismissFind(focusPage: false)
        setSidebarRevealed(false)
        if librarySection != nil { librarySection = nil }
        commandBarEditsCurrentTab = editCurrent && selectedTab != nil
        splitCommandSpace = addingSplit && canAddSplit ? space.id : nil
        commandBarPresented = true
    }

    public func navigate(_ input: String, addingSplit: Bool = false) {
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
        if commandBarEditsCurrentTab, let id = selectedTab?.id {
            navigateTab(id, to: url)
        } else {
            openTab(url, profileID: websiteProfile(for: url), addingSplit: addingSplit)
        }
        commandBarPresented = false
        persist()
    }

    func openTab(_ url: URL, profileID: UUID?, addingSplit: Bool = false) {
        let index = spaceIndex
        let tab = workspace.appendNavigationTab(url, profileID: profileID, inSpace: index)
        if addingSplit && commandBarAddsSplit { addTabToSplit(tab) } else { selectTab(tab) }
    }

    public func assignWebsiteProfile(_ profile: UUID, toTab id: UUID) {
        guard let tab = tab(id), let host = WebsiteProfile.host(of: tab.url),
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
        guard
            let action = workspace.navigationAction(
                tab: id, to: url, originatingProfile: fromProfile, isPrivate: isPrivate)
        else { return }
        let page = pages[id]
        switch action {
        case .replace(let binding):
            let replace: () -> Void = { [weak self] in
                guard let self, self.websiteProfile(for: url) == binding else { return }
                self.replaceTabPage(id, url: url, profile: binding, webLink: fromProfile != nil)
            }
            if let page { confirmTabUnload(id, page: page, completion: replace) } else { replace() }
        case .load(let binding):
            workspace.prepareNavigation(
                tab: id, url: url, binding: binding, updatesURL: updateURL || page == nil, visitedAt: Date())
            persist()
            if let page { page.load(url) } else { ensureSelectedPage() }
        }
    }

    private func replaceTabPage(_ id: UUID, url: URL, profile: UUID?, webLink: Bool = false) {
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
            driver?.closePage(id)
        }
        persist()
        ensurePage(tab)
    }

    public func selectTab(_ id: UUID) {
        guard workspace.tabLocation(id) != nil else { return }
        if selectedTab?.id != id { dismissFind(focusPage: false) }
        finishRecentTabs(commit: false)
        releaseNotesSelected = false
        guard applyWorkspace({ $0.selectTab(id, visitedAt: Date()) }) else { return }
        ensureSelectedPage()
        if librarySection == nil { selectedPage?.focus() }
        persist()
    }

    public func selectSpace(_ id: UUID) {
        guard workspace.spaces.contains(where: { $0.id == id }) else { return }
        prepareSpaceSelection(id)
        workspace.selectedSpaceID = id
        ensureSelectedPage()
        persist()
    }

    private func prepareSpaceSelection(_ id: UUID) {
        if space.id != id {
            dismissFind(focusPage: false)
            releaseNotesSelected = false
        }
        finishRecentTabs(commit: false)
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
        guard
            let profile = applyWorkspace({
                $0.addProfile(name: name, icon: icon, isPrivate: isPrivate, spaceID: spaceID)
            })
        else { return }
        engine?.observeDownloads(forProfiles: [profile.id.uuidString])
        refreshProfileSettings(profile.id)
        if let spaceID {
            assignProfile(profile.id, toSpace: spaceID)
            persist()
        } else {
            addSpace(name: profile.name, profileID: profile.id)
        }
    }

    public func editSpace(_ id: UUID, name: String, symbol: String, themeColor: String?, theme: SpaceTheme? = nil) {
        if applyWorkspace({ $0.editSpace(id, name: name, symbol: symbol, themeColor: themeColor, theme: theme) }) {
            persist()
        }
    }

    public func setSpaceTheme(_ id: UUID, color: String?) {
        if applyWorkspace({ $0.setSpaceTheme(id, color: color) }) { persist() }
    }

    public func moveSpace(_ id: UUID, by offset: Int) {
        if applyWorkspace({ $0.moveSpace(id, by: offset) }) { persist() }
    }

    public func assignProfile(_ profileID: UUID, toSpace id: UUID) {
        guard let original = workspace.profileChangeSource(id, to: profileID) else { return }
        let inherited = original.tabs.filter { $0.profileID == nil }
        confirmClose(inherited.compactMap { pages[$0.id] }) { [weak self] allowed in
            guard let self, allowed, let index = self.workspace.spaceIndex(id),
                self.workspace.spaces[index].profileID == original.profileID,
                self.workspace.profiles.contains(where: { $0.id == profileID })
            else { return }
            let current = self.workspace.spaces[index]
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
        guard workspace.spaces.count > 1, let index = workspace.spaceIndex(id) else { return }
        let original = workspace.spaces[index]
        confirmClose(original.tabs.compactMap { pages[$0.id] }) { [weak self] allowed in
            guard let self, allowed, self.workspace.spaces.count > 1, let index = self.workspace.spaceIndex(id)
            else { return }
            let current = self.workspace.spaces[index]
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

    private func releasePages(_ tabs: [AvenTab]) {
        for tab in tabs {
            pages[tab.id]?.setVisible(false)
            if engineOwner.pages.removeValue(forKey: tab.id) != nil { driver?.closePage(tab.id) }
        }
    }

    public func exportSpace(_ id: UUID, toSpace target: UUID) {
        guard !isPrivate else { return }
        var updated = workspace
        guard updated.exportSpace(id, toSpace: target) else { return }
        updated.selectedSpaceID = target
        updated.pruneSavedNavigation()
        do {
            if let regularWindows {
                try regularWindows.commitWorkspace(updated, from: self) { prepareSpaceSelection(target) }
            } else {
                try saveWorkspace(updated)
                prepareSpaceSelection(target)
                workspace = updated
                ensureSelectedPage()
            }
        } catch {
            self.error =
                "Could not export the Space. Your tabs and Spaces are still in place. Check that the workspace file is writable, then try again."
        }
    }

    public func togglePin(_ id: UUID) {
        guard let owner = space(containingTab: id), let tab = tab(id) else { return }
        placeTab(id, in: tab.pinned ? .tabs : .pins, inSpace: owner.id)
    }

    @discardableResult
    public func placeTab(_ id: UUID, in placement: TabPlacement, before: UUID? = nil, inSpace targetID: UUID? = nil)
        -> Bool
    {
        transferTab(
            id, toSpace: targetID ?? workspace.selectedSpaceID, placement: placement, before: before, activate: false)
    }

    public func renameTab(_ id: UUID, name: String) {
        if applyWorkspace({ $0.renameTab(id, name: name) }) { persist() }
    }

    public func setTabIcon(_ id: UUID, icon: String?) {
        if applyWorkspace({ $0.setTabIcon(id, icon: icon) }) { persist() }
    }

    public func editPinnedURL(_ id: UUID, address: String) {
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
        guard let muted = applyWorkspace({ $0.toggleMute(id) }) else { return }
        pages[id]?.audioMuted = muted
        persist()
    }

    @discardableResult
    public func duplicateTab(_ id: UUID) -> UUID? {
        let profile = tab(id).flatMap { websiteProfile(for: $0.url) }
        guard let copy = applyWorkspace({ $0.duplicateTab(id, websiteProfile: profile) }) else { return nil }
        selectTab(copy)
        showToast("Tab duplicated", symbol: "doc.on.doc")
        return copy
    }

    public func openInSplit(_ id: UUID) {
        guard let owner = space(containingTab: id) else { return }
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
        guard let remaining = workspace.spaces[spaceIndex].removeSplitTab(id) else { return }
        if selectedTab?.id == id { selectTab(remaining) }
        else { ensureSelectedPage(); persist() }
    }

    public func reorderSplit(_ anchor: UUID, before: UUID?, inSpace spaceID: UUID) {
        if applyWorkspace({ $0.reorderSplit(anchor, before: before, inSpace: spaceID) }) { persist() }
    }

    public func dissolveSplit(_ id: UUID, inSpace spaceID: UUID) {
        guard applyWorkspace({ $0.dissolveSplit(id, inSpace: spaceID) }) else { return }
        ensureSelectedPage()
        persist()
    }

    public func closeSplitGroup(_ split: AvenSplit, inSpace spaceID: UUID) {
        confirmClose(split.tabIDs.compactMap { pages[$0] }) { [weak self] allowed in
            guard let self, allowed,
                self.workspace.spaces.first(where: { $0.id == spaceID })?.splits.contains(split) == true
            else { return }
            for id in split.tabIDs {
                if let tab = self.tab(id) { self.finishClosing(tab) }
            }
        }
    }

    public func previewSplitTab(_ id: UUID?) {
        guard splitDragTabID != id else { return }
        if let previous = splitDragTabID, splitDragCreatedPage, !visibleTabIDs.contains(previous) {
            if engineOwner.pageCreation.contains(previous) { engineOwner.pageCreation.discard(previous) }
            if let page = engineOwner.pages.removeValue(forKey: previous) {
                page.setVisible(false)
                driver?.closePage(previous)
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
        guard librarySection == nil, let id = UUID(uuidString: identifier), visibleTabIDs.contains(id),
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
        librarySection = nil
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
        _ id: UUID, toSpace targetID: UUID, placement: TabPlacement?, before: UUID?, activate: Bool
    ) -> Bool {
        runTabTransfer(
            TabTransfer(tabID: id, destinationID: targetID, placement: placement, before: before, activate: activate))
    }

    @discardableResult
    private func runTabTransfer(_ request: TabTransfer, approvedSource: UUID? = nil) -> Bool {
        let page = pages[request.tabID]
        switch request.decide(
            in: workspace, isPrivate: isPrivate, hasLivePage: page != nil, approvedSource: approvedSource)
        {
        case .rejected(.essentialsFull):
            showToast("Essentials is full", symbol: "square.grid.3x3")
            return false
        case .rejected(.unavailable):
            return false
        case .unchanged:
            return true
        case .needsUnload(let sourceID):
            guard let page else { return false }
            confirmTabUnload(request.tabID, page: page) { [weak self] in
                self?.runTabTransfer(request, approvedSource: sourceID)
            }
        case .ready(let plan):
            let replacement = plan.replacesIdentity ? UUID() : request.tabID
            guard let updated = plan.applying(to: workspace, replacementID: replacement, hasLivePage: page != nil)
            else { return false }
            if plan.movesBetweenSpaces { engineOwner.tabUnloadRequests.cancel(for: request.tabID) }
            workspace = updated
            if plan.replacesIdentity {
                pages[request.tabID]?.setVisible(false)
                if engineOwner.pages.removeValue(forKey: request.tabID) != nil {
                    driver?.closePage(request.tabID)
                }
            }
            ensureSelectedPage()
            persist()
        }
        return true
    }

    private func confirmTabUnload(_ tabID: UUID, page: AVPage, completion: @escaping () -> Void) {
        let owner = engineOwner
        guard let request = owner.tabUnloadRequests.begin(for: tabID) else { return }
        page.requestClose { [weak self, weak owner, weak page] allowed in
            MainActor.assumeIsolated {
                guard let owner else { return }
                let samePage = page.map { self?.pages[tabID] === $0 } ?? false
                if owner.tabUnloadRequests.finish(request, for: tabID, allowed: allowed, samePage: samePage) {
                    completion()
                }
            }
        }
    }

    public func groupTabs(_ movingID: UUID, withPinned targetID: UUID, name: String) {
        guard let grouping = TabGrouping(moving: movingID, beside: targetID, name: name, in: workspace)
        else { return }
        let create: () -> Void = { [weak self] in
            guard let self,
                let current = TabGrouping(moving: movingID, beside: targetID, name: name, in: self.workspace),
                current.sourceID == grouping.sourceID, current.destinationID == grouping.destinationID
            else { return }
            let folder = current.addFolder(to: &self.workspace)
            self.placeTab(targetID, in: .folder(folder), inSpace: current.destinationID)
            self.runTabTransfer(
                TabTransfer(
                    tabID: movingID, destinationID: current.destinationID, placement: .folder(folder), before: nil,
                    activate: false), approvedSource: current.sourceID)
        }
        if grouping.replacesIdentity, let page = pages[movingID] {
            confirmTabUnload(movingID, page: page, completion: create)
        } else {
            create()
        }
    }

    public func moveTabToNewSpace(_ id: UUID, name: String, profileID: UUID) {
        guard tab(id) != nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let before = Set(workspace.spaces.map(\.id))
        addSpace(name: name, profileID: profileID)
        if !before.contains(space.id) { moveTab(id, toSpace: space.id) }
    }

    public func addFolder(name: String, inSpace id: UUID? = nil) {
        if applyWorkspace({ $0.addFolder(name: name, inSpace: id, isPrivate: isPrivate) }) { persist() }
    }

    public func togglePinnedSection(inSpace spaceID: UUID? = nil) {
        if applyWorkspace({ $0.togglePinnedSection(inSpace: spaceID) }) { persist() }
    }

    public func toggleFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        if applyWorkspace({ $0.toggleFolder(id, inSpace: spaceID) }) { persist() }
    }

    public func moveTab(_ id: UUID, toFolder folderID: UUID?) {
        placeTab(id, in: folderID.map(TabPlacement.folder) ?? .pins)
    }

    public func renameFolder(_ id: UUID, name: String, inSpace spaceID: UUID? = nil) {
        if applyWorkspace({ $0.renameFolder(id, name: name, inSpace: spaceID) }) { persist() }
    }

    public func setFolderIcon(_ id: UUID, icon: String, inSpace spaceID: UUID? = nil) {
        if applyWorkspace({ $0.setFolderIcon(id, icon: icon, inSpace: spaceID) }) { persist() }
    }

    public func removeFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        if applyWorkspace({ $0.removeFolder(id, inSpace: spaceID) }) { persist() }
    }

    public func clearTabs(inSpace id: UUID) {
        guard let space = workspace.spaces.first(where: { $0.id == id }) else { return }
        for tab in space.tabs {
            let page = pages[tab.id]
            if tab.canClear(
                audible: page?.audible == true, meeting: page?.meeting == true,
                pictureInPicture: page?.pictureInPicture == true)
            {
                closeTab(tab.id)
            }
        }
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
        let action = SelectedCloseAction.resolve(
            releaseNotes: showingReleaseNotes, commandBar: commandBarPresented, library: librarySection != nil,
            selectedTab: selectedTab?.id, canCloseWindow: closeWindowIfLast != nil)
        switch action {
        case .releaseNotes: closeReleaseNotes()
        case .window: closeWindowIfLast?()
        case .commandBar: commandBarPresented = false
        case .library: librarySection = nil
        case .tab(let id): closeTab(id, closeWindowIfLast: closeWindowIfLast)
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
            self.finishClosing(tab, selectNext: !closeWindow)
            if closeWindow { closeWindowIfLast?() }
        }
        if let page = pages[id] { confirmTabUnload(id, page: page, completion: close) } else { close() }
    }

    func finishClosing(_ tab: AvenTab, selectNext: Bool = true) {
        guard location(of: tab.id) != nil else { return }
        let wasSelected = selectedTab?.id == tab.id
        if wasSelected { dismissFind(focusPage: false) }
        var recent = recentTabs
        if recent.remove(tab.id) { recentTabs = recent }
        let owner = engineOwner
        if owner.pageCreation.contains(tab.id) { owner.pageCreation.discard(tab.id) }
        if readerArticle?.tabID == tab.id { readerArticle = nil }
        pages[tab.id]?.setVisible(false)
        if pages[tab.id] != nil { driver?.closePage(tab.id) }
        engineOwner.pages.removeValue(forKey: tab.id)
        if tab.pinned {
            regularWindows?.deselect(tab.id, outside: self)
        } else {
            developerModeOverrides.removeValue(forKey: tab.id)
        }
        guard let result = applyWorkspace({ $0.finishClosing(tab, selectNext: selectNext) }) else { return }
        ensureSelectedPage()
        if wasSelected && result.remainingSplit != nil && librarySection == nil { selectedPage?.focus() }
        persist()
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
        objectWillChange.send()
        regularWindows?.notifyPageChange(id, page: page)
        readerPageDidChange(id, page: page)
        guard location(of: id) != nil else { return }
        let restore = preferences.restoreSession
        let loading = page.loading
        let url = page.url
        let history =
            !isPrivate && restore && !loading && url != nil
            ? page.navigationHistory.flatMap(TabNavigation.init(snapshot:)) : nil
        let snapshot = PageNavigationSnapshot(
            url: url, committedURL: page.committedURL, title: page.title, favicon: page.favicon?.tiffRepresentation,
            muted: page.audioMuted, loading: loading, failed: page.failure != nil, history: history)
        if applyWorkspace({
            $0.updateNavigation(tab: id, from: snapshot, isPrivate: isPrivate, restoreSession: restore)
        }) {
            persist()
        }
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
        if shared == nil, let owner = regularWindows?.eventStore(for: openerIdentifier), owner !== self {
            owner.didCreatePage(page, profile: profileID, opener: openerIdentifier, foreground: foreground); return
        }
        if auxiliaryPageCreated?(page, profileID, openerIdentifier) == true { return }
        guard let id = UUID(uuidString: page.identifier) else { engine?.closePage(page.identifier); return }
        let adoption = applyWorkspace {
            $0.adoptRendererTab(
                id, opener: UUID(uuidString: openerIdentifier), profile: UUID(uuidString: profileID),
                url: page.url, title: page.title)
        }
        switch adoption {
        case .duplicate:
            return
        case .rejected:
            engine?.closePage(page.identifier)
        case .adopted(let spaceID):
            engineOwner.pages[id] = page
            if foreground {
                selectSpace(spaceID)
                selectTab(id)
            } else {
                page.setVisible(false)
                persist()
                showToast("Opened tab in background", symbol: "plus.square.on.square")
            }
        }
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
    public func downloadDidStart(_ identifier: String, screenPoint: NSPoint) {
        guard sidebarShown else { return }
        let flight = DownloadFlight(origin: screenPoint)
        downloads.flight = flight
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            if self?.downloads.flight?.id == flight.id { self?.downloads.flight = nil }
        }
    }
    public func downloadAction(_ action: String, item: DownloadRecord) {
        if action == "open" || action == "reveal", item.previewURL == nil {
            downloads.reconcileFiles()
            return
        }
        if item.isScreenshot {
            switch action {
            case "open": if let url = item.previewURL { NSWorkspace.shared.open(url) }
            case "reveal": if let url = item.previewURL { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            case "remove": downloads.remove(item.id)
            default: break
            }
            return
        }
        engine?.performDownloadAction(action, identifier: item.id, resolvedPath: item.path)
    }
    public func restoreArchivedTab(_ id: UUID) {
        guard let archived = workspace.archivedTabs?.first(where: { $0.id == id }) else { return }
        let target: UUID
        if let existing = workspace.restorationSpace(for: archived) {
            target = existing
        } else {
            addSpace(name: "Restored Tabs", profileID: archived.profileID)
            target = space.id
        }
        guard let tab = applyWorkspace({ $0.restoreArchivedTab(archived, to: target) }) else { return }
        librarySection = nil
        selectTab(tab)
    }

    public func confirmQuit(_ completion: @escaping (Bool) -> Void) {
        confirmClose(Array(pages.values), completion: completion)
    }

    package func confirmClose(_ pages: [AVPage], completion: @escaping (Bool) -> Void) {
        var preflight = ClosePreflight(pageCount: pages.count)
        func continuePreflight() {
            switch preflight.next {
            case .finished(let allowed):
                completion(allowed)
            case .confirm(let index):
                pages[index].requestClose { [weak self] allowed in
                    MainActor.assumeIsolated {
                        guard preflight.receive(allowed, at: index), self != nil || !allowed else { return }
                        continuePreflight()
                    }
                }
            }
        }
        continuePreflight()
    }

    public func shutdown() {
        if shared != nil { return }
        styleUpdates.stop()
        archiveTimer?.invalidate(); archiveTimer = nil
        toast = nil
        engine?.eventSink = nil
        pageCreation = PageCreationRequests()
        tabUnloadRequests.cancelAll()
        pages.removeAll()
    }

    private func ensureSelectedPage() {
        defer { refreshReaderAvailability() }
        for (id, page) in pages { page.setVisible(pageShouldBeVisible(id)) }
        guard librarySection == nil else { return }
        for id in visibleTabIDs {
            if let tab = space.tabs.first(where: { $0.id == id }) { ensurePage(tab) }
        }
    }

    private func pageShouldBeVisible(_ id: UUID) -> Bool {
        if let regularWindows { return regularWindows.displayStore(for: id) != nil }
        return displaysPage(id)
    }

    private func ensurePage(_ tab: AvenTab) {
        if let shared { shared.ensurePage(tab); return }
        guard pages[tab.id] == nil, let driver,
            let wanted = workspace.createdPage(for: tab.id, isPrivate: isPrivate),
            let request = pageCreation.begin(tab: tab.id, profile: wanted.profile)
        else { return }
        driver.createPage(request.tab, profile: request.profile) { [weak self] page, failure in
            MainActor.assumeIsolated {
                guard let self else { return }
                let visible = self.pageShouldBeVisible(request.tab)
                switch self.pageCreation.finish(request, visible: visible) {
                case .obsolete: return
                case .discard:
                    driver.closePage(request.tab)
                    return
                case .install: break
                }
                guard let current = self.workspace.createdPage(for: request.tab, isPrivate: self.isPrivate) else {
                    driver.closePage(request.tab)
                    return
                }
                if let failure { self.error = failure; return }
                guard let page else { self.error = "Chromium did not create the page."; return }
                guard current.profile == request.profile else {
                    driver.closePage(request.tab)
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
        guard !isPrivate, let engine, workspace.profiles.contains(where: { $0.id == id }) else {
            completion?(false)
            return
        }
        engine.profileSettings(id.uuidString, changes: changes) { [weak self] snapshot, failure in
            MainActor.assumeIsolated {
                guard let self, self.workspace.profiles.contains(where: { $0.id == id }) else { return }
                if let failure { self.error = failure; completion?(false); return }
                guard let snapshot else { completion?(false); return }
                self.engineProfileSettings[id] = snapshot
                let preferences = CanonicalProfilePreferences(snapshot)
                self.updateProfilePreferences(id, preferences.apply(to:))
                completion?(true)
            }
        }
    }

    public func focusBrowser() { focusBrowserRequest += 1 }

    public func completeOnboarding() throws {
        guard !isPrivate, canPersist, workspace.onboardingPending == true else { return }
        var updated = workspace
        updated.onboardingPending = nil
        updated.onboardingIntroSeen = nil
        try updated.save(to: stateURL)
        workspace = updated
    }

    public func prepareOnboardingIntro() {
        guard !isPrivate, canPersist, workspace.onboardingPending == true, workspace.onboardingIntroSeen != true else {
            return
        }
        workspace.onboardingIntroSeen = true
        persist()
        onboardingIntroPresented = true
    }

    @discardableResult
    public func importBookmarks(_ bookmarks: BookmarkImport, into spaceID: UUID) throws -> BookmarkImport.Summary {
        guard !isPrivate, canPersist, let index = workspace.spaces.firstIndex(where: { $0.id == spaceID }) else {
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

    public func scheduleWorkspaceRestore(_ backup: Workspace) throws {
        guard !isPrivate, !workspaceRestoreScheduled else { throw WorkspaceMigrationError.unavailableWorkspace }
        try WorkspaceRestore.schedule(backup, for: stateURL)
        workspaceRestoreScheduled = true
    }

    public func cancelWorkspaceRestore() throws {
        guard workspaceRestoreScheduled else { return }
        try FileManager.default.removeItem(at: WorkspaceRestore.pendingURL(for: stateURL))
        workspaceRestoreScheduled = false
    }

    func persist() {
        if let regularWindows { regularWindows.save(from: self); return }
        writeWorkspace()
    }

    func saveWorkspace(_ snapshot: Workspace) throws {
        guard canPersist else { throw WorkspaceMigrationError.unavailableWorkspace }
        try snapshot.save(to: stateURL)
    }

    func writeWorkspace() {
        guard canPersist else { return }
        pruneSavedNavigation()
        do { try saveWorkspace(workspace) } catch {
            self.error = "Could not save the workspace: \(error.localizedDescription)"
        }
    }

    func pruneSavedNavigation() {
        applyWorkspace { $0.pruneSavedNavigation() }
    }

    @discardableResult
    func applyWorkspace<Result>(_ change: (inout Workspace) -> Result) -> Result {
        var updated = workspace
        let result = change(&updated)
        if updated != workspace { workspace = updated }
        return result
    }
}
