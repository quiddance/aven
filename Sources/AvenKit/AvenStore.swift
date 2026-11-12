import AppKit
import AvenBridge
import Combine
import Network

public enum TabPlacement: Equatable { case essentials, pins, folder(UUID), tabs }

@MainActor
public final class AvenStore: NSObject, ObservableObject, AVEngineEvents {
    @Published public var workspace: Workspace
    @Published public private(set) var workspaceRestoreScheduled = false
    @Published public var onboardingPresented = false
    @Published public var onboardingIntroPresented = false
    @Published public var pages: [UUID: AVPage] = [:] {
        didSet { regularWindows?.publishPages(from: self) }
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
    private var readerRequest: UUID?
    private struct ReaderSource: Equatable {
        let page: ObjectIdentifier
        let url: URL
    }
    private var readerDetection: (source: ReaderSource, request: UUID)?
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
    public let isPrivate: Bool
    private let stateURL: URL
    public var workspaceURL: URL { stateURL }
    private let pasteboard: NSPasteboard
    @Published private var pendingPages = Set<UUID>()
    private var discardedPages = Set<UUID>()
    weak var regularWindows: RegularWindows?
    private let shared: AvenStore?
    private var pending: Set<UUID> {
        get { (shared ?? self).pendingPages }
        set { (shared ?? self).pendingPages = newValue }
    }
    private var discardedWhileCreating: Set<UUID> {
        get { (shared ?? self).discardedPages }
        set { (shared ?? self).discardedPages = newValue }
    }
    private var canPersist = true
    var profilesImporting = Set<UUID>()

    public init(
        engine: AVEngine?, stateURL: URL? = nil, pasteboard: NSPasteboard = .general,
        privateProfile: AvenProfile? = nil, mirror: Workspace? = nil, shared: AvenStore? = nil
    ) {
        self.engine = engine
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
        !showingReleaseNotes && librarySection == nil && readerArticle?.tabID != id
            && (visibleTabIDs.contains(id) || splitDragTabID == id)
    }

    func refreshWindowPages() { ensureSelectedPage() }
    public func debuggingDidChange() { objectWillChange.send() }
    public var visibleTabIDs: [UUID] {
        showingReleaseNotes ? [] : space.splitTabIDs ?? space.selectedTabID.map { [$0] } ?? []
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
        if toast?.id == id { toast = nil }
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

    public var sidebarTabIDs: [UUID] {
        let standalone = space.standaloneTabs
        let essentials = standalone.filter(\.isEssential)
        let pins = standalone.filter { $0.pinned && !$0.isEssential && $0.folderID == nil }
        let folders = space.folders.filter { !$0.collapsed }.flatMap { folder in
            standalone.filter { $0.folderID == folder.id }
        }
        return (essentials + (space.pinsCollapsed ? [] : pins + folders) + space.sidebarTabRows).map(\.id)
    }

    private func selectFromShortcut(_ id: UUID) {
        commandBarPresented = false
        selectTab(id)
        librarySection = nil; selectedPage?.focus()
    }

    public func cycleRecentTabs(backward: Bool = false) {
        if recentTabIDs.isEmpty {
            let tabs = workspace.spaces.flatMap(\.tabs).enumerated().sorted {
                let a = $0.element.lastVisitedAt ?? .distantPast, b = $1.element.lastVisitedAt ?? .distantPast
                return a == b ? $0.offset < $1.offset : a > b
            }.map(\.element.id)
            if let selected = selectedTab?.id {
                recentTabIDs = [selected] + tabs.filter { $0 != selected }
            } else {
                recentTabIDs = tabs
            }
            recentTabIndex = selectedTab == nil && !backward ? -1 : 0
        }
        recentTabIDs = recentTabIDs.filter { tab($0) != nil }
        guard !recentTabIDs.isEmpty else { recentTabIndex = 0; return }
        recentTabIndex = (recentTabIndex + (backward ? -1 : 1) + recentTabIDs.count) % recentTabIDs.count
    }

    public func finishRecentTabs(commit: Bool = true, selecting selected: UUID? = nil) {
        let id = selected ?? (recentTabIDs.indices.contains(recentTabIndex) ? recentTabIDs[recentTabIndex] : nil)
        recentTabIDs = []; recentTabIndex = 0
        if commit, let id, tab(id) != nil { selectFromShortcut(id) }
    }

    public func dismissFind(focusPage: Bool = true) {
        selectedPage?.stopFinding(); findPresented = false
        if focusPage { selectedPage?.focus() }
    }

    public func dismissActiveFeature() -> Bool {
        if selectingScreenshotRegion {
            selectingScreenshotRegion = false
            selectedPage?.focus()
        } else if !recentTabIDs.isEmpty {
            finishRecentTabs(commit: false)
        } else if commandBarPresented {
            commandBarPresented = false
            selectedPage?.focus()
        } else if librarySection != nil {
            librarySection = nil
        } else if findPresented {
            dismissFind()
        } else if readerArticle?.tabID == selectedTab?.id, readerArticle != nil {
            closeReader()
        } else {
            return false
        }
        return true
    }

    public var canToggleReader: Bool {
        guard let page = selectedPage, let url = page.url, let scheme = url.scheme,
            ["http", "https"].contains(scheme), librarySection == nil
        else { return false }
        return !page.loading
    }

    public var readerAvailable: Bool {
        (readerArticle != nil && readerArticle?.tabID == selectedTab?.id) || preparedReaderArticle != nil
    }

    private var readerSource: ReaderSource? {
        guard canToggleReader, let page = selectedPage, let url = page.url else { return nil }
        return ReaderSource(page: ObjectIdentifier(page), url: url)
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
        let request = UUID()
        readerDetection = (source, request)
        page.extractReaderArticle { [weak self] snapshot in
            MainActor.assumeIsolated {
                guard let self, self.readerDetection?.request == request, self.readerSource == source else { return }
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
        guard canToggleReader, let page = selectedPage, let url = page.url else { return }
        let request = UUID()
        readerRequest = request
        page.extractReaderArticle { [weak self, weak page] snapshot in
            MainActor.assumeIsolated {
                guard let self, self.readerRequest == request else { return }
                self.readerRequest = nil
                guard let page, self.selectedPage === page, page.url == url, !page.loading else { return }
                guard let snapshot, let article = ReaderArticle(
                    tabID: tab.id, sourceURL: url, fallbackTitle: tab.displayTitle, snapshot: snapshot)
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
        guard !findQuery.isEmpty else { selectedPage?.stopFinding(); return }
        selectedPage?.findText(findQuery, forward: forward, next: next)
    }

    public func performCommand(_ command: BrowserCommand) {
        guard !isPrivate || !command.requiresRegularWorkspace else { return }
        if let index = BrowserCommand.numberedSpaces.firstIndex(of: command) {
            if workspace.spaces.indices.contains(index) {
                selectSpace(workspace.spaces[index].id); librarySection = nil
            }; return
        }
        if let index = BrowserCommand.numberedTabs.firstIndex(of: command) {
            if sidebarTabIDs.indices.contains(index) { selectFromShortcut(sidebarTabIDs[index]) }; return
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
        case .nextTab, .previousTab:
            let ids = sidebarTabIDs
            guard !ids.isEmpty else { return }
            let current = (space.activeSplit?.anchor ?? selectedTab?.id).flatMap { ids.firstIndex(of: $0) }
                ?? (command == .nextTab ? -1 : 0)
            selectFromShortcut(ids[(current + (command == .nextTab ? 1 : -1) + ids.count) % ids.count])
        case .recentTab, .previousRecentTab:
            commandBarPresented = false; librarySection = nil
            cycleRecentTabs(backward: command == .previousRecentTab)
        case .nextSpace, .previousSpace:
            let index =
                (spaceIndex + (command == .nextSpace ? 1 : -1) + workspace.spaces.count) % workspace.spaces.count
            commandBarPresented = false
            selectSpace(workspace.spaces[index].id); librarySection = nil; selectedPage?.focus()
        case .lastTab: if let id = sidebarTabIDs.last { selectFromShortcut(id) }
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

    private func location(of id: UUID) -> (space: Int, tab: Int)? {
        for si in workspace.spaces.indices {
            if let ti = workspace.spaces[si].tabs.firstIndex(where: { $0.id == id }) { return (si, ti) }
        }
        return nil
    }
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
        var tab = AvenTab(url: url, title: url.host ?? "New Tab")
        tab.profileID = profileID
        workspace.spaces[spaceIndex].tabs.append(tab)
        if addingSplit && commandBarAddsSplit { addTabToSplit(tab.id) } else { selectTab(tab.id) }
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
        guard let position = location(of: id), let current = fromProfile ?? profile(forTab: id) else { return }
        let bound = websiteProfile(for: url)
        let page = pages[id]
        if let bound, bound != current {
            let replace: (Bool) -> Void = { [weak self] allowed in
                guard let self, allowed, self.websiteProfile(for: url) == bound else { return }
                self.replaceTabPage(id, url: url, profile: bound, webLink: fromProfile != nil)
            }
            if let page {
                page.requestClose { allowed in MainActor.assumeIsolated { replace(allowed) } }
            } else {
                replace(true)
            }
            return
        }
        if let bound { workspace.spaces[position.space].tabs[position.tab].profileID = bound }
        if updateURL || page == nil { workspace.spaces[position.space].tabs[position.tab].url = url }
        workspace.spaces[position.space].tabs[position.tab].pendingWebNavigation = nil
        workspace.spaces[position.space].tabs[position.tab].lastVisitedAt = Date()
        persist()
        if let page { page.load(url) } else { ensureSelectedPage() }
    }

    private func replaceTabPage(_ id: UUID, url: URL, profile: UUID?, webLink: Bool = false) {
        guard let position = location(of: id) else { return }
        if selectedTab?.id == id { dismissFind(focusPage: false) }
        finishRecentTabs(commit: false)
        if readerArticle?.tabID == id { readerArticle = nil }
        var tab = workspace.spaces[position.space].tabs[position.tab]
        tab.id = UUID()
        tab.pendingWebNavigation = webLink ? true : nil
        tab.profileID = profile
        tab.url = url
        tab.title = url.host ?? "New Tab"
        tab.faviconData = nil
        tab.lastVisitedAt = Date()
        workspace.spaces[position.space].tabs[position.tab] = tab
        workspace.spaces[position.space].replaceSplitTab(id, with: tab.id)
        if workspace.spaces[position.space].selectedTabID == id {
            workspace.spaces[position.space].selectedTabID = tab.id
        }
        workspace.tabNavigation?.removeValue(forKey: id)
        regularWindows?.replaceSelection(id, with: tab.id, outside: self)
        if let old = pages.removeValue(forKey: id) {
            old.setVisible(false)
            engine?.closePage(id.uuidString)
        }
        persist()
        ensurePage(tab)
    }

    public func selectTab(_ id: UUID) {
        guard let owner = space(containingTab: id) else { return }
        if selectedTab?.id != id { dismissFind(focusPage: false) }
        finishRecentTabs(commit: false)
        releaseNotesSelected = false
        workspace.selectedSpaceID = owner.id
        workspace.spaces[spaceIndex].selectedTabID = id
        if let position = location(of: id) {
            workspace.spaces[position.space].tabs[position.tab].lastVisitedAt = Date()
        }
        ensureSelectedPage()
        if librarySection == nil { selectedPage?.focus() }
        persist()
    }

    public func selectSpace(_ id: UUID) {
        guard workspace.spaces.contains(where: { $0.id == id }) else { return }
        if space.id != id {
            dismissFind(focusPage: false)
            releaseNotesSelected = false
        }
        finishRecentTabs(commit: false)
        workspace.selectedSpaceID = id
        ensureSelectedPage()
        persist()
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
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !name.isEmpty, workspace.profiles.contains(where: { $0.id == profileID }) else { return }
        let space = AvenSpace(name: name, profileID: profileID)
        workspace.spaces.append(space)
        selectSpace(space.id)
    }

    public func addProfile(name: String, icon: String? = nil, assigningTo spaceID: UUID? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !name.isEmpty, icon == nil || icon?.count == 1,
            spaceID == nil || workspace.spaces.contains(where: { $0.id == spaceID })
        else { return }
        let profile = AvenProfile(name: name, icon: icon)
        workspace.profiles.append(profile)
        engine?.observeDownloads(forProfiles: [profile.id.uuidString])
        refreshProfileSettings(profile.id)
        if let spaceID {
            assignProfile(profile.id, toSpace: spaceID); persist()
        } else {
            addSpace(name: name, profileID: profile.id)
        }
    }

    public func editSpace(_ id: UUID, name: String, symbol: String, themeColor: String?, theme: SpaceTheme? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !symbol.isEmpty, Self.isValidSpaceTheme(themeColor), theme?.isValid != false,
            let index = workspace.spaces.firstIndex(where: { $0.id == id })
        else { return }
        var space = workspace.spaces[index]
        space.name = name
        space.symbol = symbol
        space.themeColor = themeColor
        if let theme { space.theme = theme == SpaceTheme() ? nil : theme }
        guard space != workspace.spaces[index] else { return }
        workspace.spaces[index] = space
        persist()
    }

    public func setSpaceTheme(_ id: UUID, color: String?) {
        guard Self.isValidSpaceTheme(color),
            let index = workspace.spaces.firstIndex(where: { $0.id == id })
        else { return }
        var space = workspace.spaces[index]
        space.themeColor = color
        space.theme?.gradient = nil
        workspace.spaces[index] = space
        persist()
    }

    private static func isValidSpaceTheme(_ color: String?) -> Bool {
        color == nil || color?.range(of: "^#[0-9a-fA-F]{6}$", options: .regularExpression) != nil
    }

    public func moveSpace(_ id: UUID, by offset: Int) {
        guard let index = workspace.spaces.firstIndex(where: { $0.id == id }),
            workspace.spaces.indices.contains(index + offset)
        else { return }
        workspace.spaces.swapAt(index, index + offset)
        persist()
    }

    public func assignProfile(_ profileID: UUID, toSpace id: UUID) {
        guard workspace.profiles.contains(where: { $0.id == profileID }),
            let original = workspace.spaces.first(where: { $0.id == id }), original.profileID != profileID
        else { return }
        confirmClose(original.tabs.filter { $0.profileID == nil }.compactMap { pages[$0.id] }) { [weak self] allowed in
            guard let self, allowed,
                let index = self.workspace.spaces.firstIndex(where: { $0.id == id }),
                self.workspace.spaces[index].profileID == original.profileID
            else { return }
            guard Set(self.workspace.spaces[index].tabs.map(\.id)) == Set(original.tabs.map(\.id)) else {
                self.error = "The space changed while switching profiles. Please try again."
                return
            }
            self.releasePages(self.workspace.spaces[index].tabs.filter { $0.profileID == nil })
            self.workspace.spaces[index].profileID = profileID
            // Fresh page identities prevent delayed creation and close callbacks from reusing the old profile.
            for ti in self.workspace.spaces[index].tabs.indices where self.workspace.spaces[index].tabs[ti].profileID == nil {
                let previous = self.workspace.spaces[index].tabs[ti].id
                let replacement = UUID()
                self.workspace.spaces[index].tabs[ti].id = replacement
                self.workspace.spaces[index].replaceSplitTab(previous, with: replacement)
                if self.workspace.spaces[index].selectedTabID == previous {
                    self.workspace.spaces[index].selectedTabID = replacement
                }
            }
            self.ensureSelectedPage()
            self.persist()
        }
    }

    public func deleteSpace(_ id: UUID) {
        guard workspace.spaces.count > 1, let original = workspace.spaces.first(where: { $0.id == id }) else { return }
        confirmClose(original.tabs.compactMap { pages[$0.id] }) { [weak self] allowed in
            guard let self, allowed, self.workspace.spaces.count > 1,
                let index = self.workspace.spaces.firstIndex(where: { $0.id == id })
            else { return }
            guard Set(self.workspace.spaces[index].tabs.map(\.id)) == Set(original.tabs.map(\.id)) else {
                self.error = "The space changed while deleting it. Please try again."
                return
            }
            self.releasePages(self.workspace.spaces[index].tabs)
            self.workspace.spaces.remove(at: index)
            if var preferences = self.workspace.preferences {
                preferences.trafficRules.removeAll { $0.spaceID == id }
                if preferences.defaultLinkSpaceID == id { preferences.defaultLinkSpaceID = nil }
                self.workspace.preferences = preferences
            }
            if self.workspace.selectedSpaceID == id {
                self.workspace.selectedSpaceID = self.workspace.spaces[min(index, self.workspace.spaces.count - 1)].id
            }
            self.ensureSelectedPage()
            self.persist()
        }
    }

    private func releasePages(_ tabs: [AvenTab]) {
        for tab in tabs {
            pages[tab.id]?.setVisible(false)
            if pages.removeValue(forKey: tab.id) != nil { engine?.closePage(tab.id.uuidString) }
        }
    }

    public func exportSpace(_ id: UUID, toSpace target: UUID) {
        guard id != target, let source = workspace.spaces.first(where: { $0.id == id }), !source.tabs.isEmpty,
            let index = workspace.spaces.firstIndex(where: { $0.id == target })
        else { return }
        let folder = AvenFolder(name: source.name)
        workspace.spaces[index].folders.append(folder)
        // shortcut: export flattens pin folders; preserve their hierarchy when nested folders are supported.
        workspace.spaces[index].tabs += source.tabs.map { tab in
            var copy = AvenTab(url: tab.pinnedURL ?? tab.url, title: tab.displayTitle, pinned: true)
            copy.customTitle = tab.activeCustomTitle
            copy.icon = tab.icon
            copy.faviconData = tab.faviconData
            copy.folderID = folder.id
            return copy
        }
        selectSpace(target)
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
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let position = location(of: id), var tab = tab(id), name != tab.displayTitle else {
            return
        }
        tab.customTitle = name
        tab.customTitleURL = tab.pinned ? nil : tab.url
        workspace.spaces[position.space].tabs[position.tab] = tab
        persist()
    }

    public func setTabIcon(_ id: UUID, icon: String?) {
        guard icon == nil || icon?.count == 1, let position = location(of: id) else { return }
        workspace.spaces[position.space].tabs[position.tab].icon = icon
        persist()
    }

    public func editPinnedURL(_ id: UUID, address: String) {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
            NavigationInput.isAllowed(url),
            let position = location(of: id), workspace.spaces[position.space].tabs[position.tab].pinned
        else {
            error = "Enter a valid browser address for the pinned page."; return
        }
        workspace.spaces[position.space].tabs[position.tab].pinnedURL = url
        persist()
    }

    public func replacePinnedURL(_ id: UUID) {
        guard let tab = tab(id) else { return }
        editPinnedURL(id, address: tab.url.absoluteString)
    }

    public func toggleMute(_ id: UUID) {
        guard let position = location(of: id) else { return }
        let muted = !(workspace.spaces[position.space].tabs[position.tab].muted ?? false)
        workspace.spaces[position.space].tabs[position.tab].muted = muted
        pages[id]?.audioMuted = muted
        persist()
    }

    @discardableResult
    public func duplicateTab(_ id: UUID) -> UUID? {
        guard let position = location(of: id), let original = tab(id) else { return nil }
        var copy = AvenTab(url: original.url, title: original.title)
        copy.profileID = websiteProfile(for: original.url) ?? original.profileID
        copy.customTitle = original.activeCustomTitle
        workspace.spaces[position.space].tabs.append(copy)
        selectTab(copy.id)
        showToast("Tab duplicated", symbol: "doc.on.doc")
        return copy.id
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
        let members = Set(ids)
        guard ids.count == layout.tileCount, members.count == ids.count, members.contains(focus),
            anchor.map(members.contains) ?? true, members.isSubset(of: Set(space.tabs.map(\.id)))
        else { return }
        workspace.spaces[spaceIndex].setSplit(ids, layout: layout, beside: anchor)
        selectTab(focus)
    }

    public func closeSplit() {
        if let id = selectedTab?.id { unsplitTab(id) }
    }

    private func moveSplitPane(row: Int, column: Int) {
        guard canControlSplit, let split = space.activeSplit, let focus = space.selectedTabID,
            let source = split.tabIDs.firstIndex(of: focus)
        else { return }
        let destination: (layout: SplitLayout, slot: Int)
        if split.layout == .grid {
            let targetRow = row == 1 ? source / 2 : row / 2
            let targetColumn = column == 1 ? source % 2 : column / 2
            destination = (.grid, targetRow * 2 + targetColumn)
        } else if let placement = SplitLayout.dropPlacement(tileCount: split.tabIDs.count, row: row, column: column) {
            destination = placement
        } else {
            return
        }
        guard destination.layout != split.layout || destination.slot != source else { return }
        let order = destination.layout.orderByMovingPane(
            in: split.tabIDs, from: source, to: destination.slot, fromLayout: split.layout)
        applySplit(order, layout: destination.layout, focus: focus)
    }

    public func unsplitTab(_ id: UUID) {
        guard let remaining = workspace.spaces[spaceIndex].removeSplitTab(id) else { return }
        if selectedTab?.id == id { selectTab(remaining) }
        else { ensureSelectedPage(); persist() }
    }

    public func reorderSplit(_ anchor: UUID, before: UUID?, inSpace spaceID: UUID) {
        guard before != anchor, let position = location(of: anchor),
            workspace.spaces[position.space].id == spaceID,
            workspace.spaces[position.space].split(containing: anchor)?.anchor == anchor
        else { return }
        var tabs = workspace.spaces[position.space].tabs
        let row = tabs.remove(at: position.tab)
        let index = before.flatMap { id in tabs.firstIndex { $0.id == id } } ?? tabs.endIndex
        tabs.insert(row, at: index)
        workspace.spaces[position.space].tabs = tabs
        persist()
    }

    public func dissolveSplit(_ id: UUID, inSpace spaceID: UUID) {
        guard let index = workspace.spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        workspace.spaces[index].splits.removeAll { $0.id == id }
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
            if pending.contains(previous) { discardedWhileCreating.insert(previous) }
            if let page = pages.removeValue(forKey: previous) {
                page.setVisible(false)
                engine?.closePage(previous.uuidString)
            }
        }
        splitDragTabID = id
        splitDragCreatedPage = false
        if let id, let tab = space.tabs.first(where: { $0.id == id }) {
            splitDragCreatedPage = pages[id] == nil && !pending.contains(id)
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
        workspace.spaces[spaceIndex].selectedTabID = id
        if let position = location(of: id) {
            workspace.spaces[position.space].tabs[position.tab].lastVisitedAt = Date()
        }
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
        _ id: UUID, toSpace targetID: UUID, placement: TabPlacement?, before: UUID?, activate: Bool,
        confirmed: Bool = false
    ) -> Bool {
        guard !isPrivate || placement == .tabs else { return false }
        guard let source = space(containingTab: id), let target = workspace.spaces.first(where: { $0.id == targetID })
        else { return false }
        if case .folder(let folderID) = placement, !target.folders.contains(where: { $0.id == folderID }) {
            return false
        }
        let essential = placement.map { $0 == .essentials } ?? (tab(id)?.isEssential == true)
        let fits: (AvenSpace) -> Bool = { destination in
            !essential || destination.tabs.contains { $0.id == id && $0.isEssential }
                || destination.tabs.filter(\.isEssential).count < AvenSpace.essentialsLimit
        }
        guard fits(target) else { showToast("Essentials is full", symbol: "square.grid.3x3"); return false }
        if before == id { return source.id == targetID }
        if source.id == targetID && placement == nil { return true }
        let complete: (Bool) -> Void = { [weak self] allowed in
            guard let self, allowed,
                let si = self.workspace.spaces.firstIndex(where: { $0.id == source.id }),
                let ti = self.workspace.spaces[si].tabs.firstIndex(where: { $0.id == id }),
                let destination = self.workspace.spaces.firstIndex(where: { $0.id == targetID })
            else { return }
            if case .folder(let folderID) = placement,
                !self.workspace.spaces[destination].folders.contains(where: { $0.id == folderID })
            {
                return
            }
            guard fits(self.workspace.spaces[destination]) else {
                self.showToast("Essentials is full", symbol: "square.grid.3x3"); return
            }
            var moving = self.workspace.spaces[si].tabs.remove(at: ti)
            if moving.profileID == nil && self.workspace.spaces[si].profileID != self.workspace.spaces[destination].profileID {
                self.pages[id]?.setVisible(false)
                if self.pages.removeValue(forKey: id) != nil { self.engine?.closePage(id.uuidString) }
                moving.id = UUID()
            }
            if si != destination {
                moving.folderID = nil
                let remainingSplit = self.workspace.spaces[si].removeSplitTab(id)
                if self.workspace.spaces[si].selectedTabID == id {
                    self.workspace.spaces[si].selectedTabID = remainingSplit ?? self.workspace.spaces[si].tabs.last?.id
                }
            }
            if let placement {
                if !moving.pinned && placement != .tabs {
                    moving.pinnedURL = moving.url; moving.pinnedTitle = moving.title
                    moving.customTitle = moving.activeCustomTitle
                    moving.customTitleURL = nil
                }
                moving.pinned = placement != .tabs
                moving.essential = placement == .essentials ? true : nil
                if case .folder(let folderID) = placement { moving.folderID = folderID } else { moving.folderID = nil }
                if !moving.pinned { moving.pinnedURL = nil; moving.pinnedTitle = nil }
            }
            let insertion =
                before.flatMap { target in self.workspace.spaces[destination].tabs.firstIndex { $0.id == target } }
                ?? self.workspace.spaces[destination].tabs.count
            self.workspace.spaces[destination].tabs.insert(moving, at: insertion)
            if activate {
                self.workspace.selectedSpaceID = targetID
                self.workspace.spaces[destination].selectedTabID = moving.id
            }
            self.ensureSelectedPage()
            self.persist()
        }
        if !confirmed, tab(id)?.profileID == nil, source.profileID != target.profileID, let page = pages[id] {
            page.requestClose { allowed in MainActor.assumeIsolated { complete(allowed) } }
        } else {
            complete(true)
        }
        return true
    }

    public func groupTabs(_ movingID: UUID, withPinned targetID: UUID, name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard movingID != targetID, !name.isEmpty, let source = space(containingTab: movingID),
            let targetSpace = space(containingTab: targetID), let target = tab(targetID),
            target.pinned, !target.isEssential, target.folderID == nil
        else { return }
        let create: (Bool) -> Void = { [weak self] allowed in
            guard let self, allowed, self.space(containingTab: movingID)?.id == source.id,
                let ti = self.workspace.spaces.firstIndex(where: { $0.id == targetSpace.id }),
                let current = self.workspace.spaces[ti].tabs.first(where: { $0.id == targetID }),
                current.pinned, !current.isEssential, current.folderID == nil
            else { return }
            let folder = AvenFolder(name: name)
            self.workspace.spaces[ti].folders.append(folder)
            self.placeTab(targetID, in: .folder(folder.id), inSpace: targetSpace.id)
            self.transferTab(
                movingID, toSpace: targetSpace.id, placement: .folder(folder.id), before: nil, activate: false,
                confirmed: true)
        }
        if tab(movingID)?.profileID == nil, source.profileID != targetSpace.profileID, let page = pages[movingID] {
            page.requestClose { allowed in MainActor.assumeIsolated { create(allowed) } }
        } else {
            create(true)
        }
    }

    public func moveTabToNewSpace(_ id: UUID, name: String, profileID: UUID) {
        guard tab(id) != nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let before = Set(workspace.spaces.map(\.id))
        addSpace(name: name, profileID: profileID)
        if !before.contains(space.id) { moveTab(id, toSpace: space.id) }
    }

    public func addFolder(name: String, inSpace id: UUID? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPrivate, !name.isEmpty,
            let index = workspace.spaces.firstIndex(where: { $0.id == (id ?? workspace.selectedSpaceID) })
        else { return }
        workspace.spaces[index].folders.append(AvenFolder(name: name))
        persist()
    }

    public func togglePinnedSection(inSpace spaceID: UUID? = nil) {
        guard let index = workspace.spaces.firstIndex(where: { $0.id == (spaceID ?? workspace.selectedSpaceID) }) else {
            return
        }
        workspace.spaces[index].pinsCollapsed.toggle()
        persist()
    }

    public func toggleFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        guard let si = workspace.spaces.firstIndex(where: { $0.id == (spaceID ?? workspace.selectedSpaceID) }),
            let index = workspace.spaces[si].folders.firstIndex(where: { $0.id == id })
        else { return }
        workspace.spaces[si].folders[index].collapsed.toggle()
        persist()
    }

    public func moveTab(_ id: UUID, toFolder folderID: UUID?) {
        placeTab(id, in: folderID.map(TabPlacement.folder) ?? .pins)
    }

    public func renameFolder(_ id: UUID, name: String, inSpace spaceID: UUID? = nil) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
            let si = workspace.spaces.firstIndex(where: { $0.id == (spaceID ?? workspace.selectedSpaceID) }),
            let index = workspace.spaces[si].folders.firstIndex(where: { $0.id == id })
        else { return }
        workspace.spaces[si].folders[index].name = name
        persist()
    }

    public func setFolderIcon(_ id: UUID, icon: String, inSpace spaceID: UUID? = nil) {
        guard icon.count == 1,
            let si = workspace.spaces.firstIndex(where: { $0.id == (spaceID ?? workspace.selectedSpaceID) }),
            let index = workspace.spaces[si].folders.firstIndex(where: { $0.id == id })
        else { return }
        workspace.spaces[si].folders[index].icon = icon
        persist()
    }

    public func removeFolder(_ id: UUID, inSpace spaceID: UUID? = nil) {
        guard let si = workspace.spaces.firstIndex(where: { $0.id == (spaceID ?? workspace.selectedSpaceID) }) else {
            return
        }
        workspace.spaces[si].folders.removeAll { $0.id == id }
        for index in workspace.spaces[si].tabs.indices where workspace.spaces[si].tabs[index].folderID == id {
            workspace.spaces[si].tabs[index].folderID = nil
        }
        persist()
    }

    public func clearTabs(inSpace id: UUID) {
        guard let space = workspace.spaces.first(where: { $0.id == id }) else { return }
        for tab in space.tabs
        where !tab.pinned && pages[tab.id]?.audible != true
            && pages[tab.id]?.meeting != true && pages[tab.id]?.pictureInPicture != true
        { closeTab(tab.id) }
    }

    public func returnToPinnedURL(_ id: UUID) {
        guard let position = location(of: id), let tab = tab(id), tab.pinned,
            let saved = tab.pinnedURL, NavigationInput.isAllowed(saved)
        else { return }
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
        pages[id] == nil && !pending.contains(id) && tab(id)?.pinned == true
    }

    public func removeUnloadedPin(_ id: UUID) {
        guard canRemoveUnloadedPin(id), var tab = tab(id) else { return }
        tab.url = tab.pinnedURL ?? tab.url
        tab.title = tab.pinnedTitle ?? tab.title
        tab.pinned = false
        tab.pinnedURL = nil
        tab.pinnedTitle = nil
        tab.folderID = nil
        tab.essential = nil
        finishClosing(tab)
    }

    public func closeSelectedTab(closeWindowIfLast: (() -> Void)? = nil) {
        if showingReleaseNotes && librarySection == nil && !commandBarPresented {
            closeReleaseNotes()
        } else if selectedTab == nil, !showingReleaseNotes, let closeWindowIfLast {
            closeWindowIfLast()
        } else if commandBarPresented {
            commandBarPresented = false
        } else if librarySection != nil {
            librarySection = nil
        } else if let id = selectedTab?.id {
            closeTab(id, closeWindowIfLast: closeWindowIfLast)
        }
    }

    private func hasOpenTabs(excluding excludedID: UUID? = nil) -> Bool {
        workspace.spaces.contains { space in
            space.tabs.contains { tab in
                tab.id != excludedID
                    && (!tab.pinned || pages[tab.id] != nil
                        || (pending.contains(tab.id) && !discardedWhileCreating.contains(tab.id)))
            }
        }
    }

    public func closeTab(_ id: UUID) {
        closeTab(id, closeWindowIfLast: nil)
    }

    private func closeTab(_ id: UUID, closeWindowIfLast: (() -> Void)?) {
        guard let tab = tab(id) else { return }
        let close = { [weak self] in
            guard let self, self.tab(id) != nil else { return }
            let closeWindow = closeWindowIfLast != nil && !self.hasOpenTabs(excluding: id)
            self.finishClosing(tab, selectNext: !closeWindow)
            if closeWindow { closeWindowIfLast?() }
        }
        if let page = pages[id] {
            page.requestClose { allowed in
                MainActor.assumeIsolated {
                    if allowed { close() }
                }
            }
        } else {
            close()
        }
    }

    func finishClosing(_ tab: AvenTab, selectNext: Bool = true) {
        guard let si = workspace.spaces.firstIndex(where: { $0.tabs.contains(where: { $0.id == tab.id }) }),
            let ti = workspace.spaces[si].tabs.firstIndex(where: { $0.id == tab.id })
        else { return }
        let wasSelected = selectedTab?.id == tab.id
        if wasSelected { dismissFind(focusPage: false) }
        if let index = recentTabIDs.firstIndex(of: tab.id) {
            recentTabIDs.remove(at: index)
            recentTabIndex = max(0, min(recentTabIndex - (index < recentTabIndex ? 1 : 0), recentTabIDs.count - 1))
        }
        if pending.contains(tab.id) { discardedWhileCreating.insert(tab.id) }
        if readerArticle?.tabID == tab.id { readerArticle = nil }
        pages[tab.id]?.setVisible(false)
        if pages[tab.id] != nil { engine?.closePage(tab.id.uuidString) }
        pages.removeValue(forKey: tab.id)
        let remainingSplit = workspace.spaces[si].removeSplitTab(tab.id)
        if tab.pinned {
            regularWindows?.deselect(tab.id, outside: self)
            workspace.tabNavigation?.removeValue(forKey: tab.id)
            workspace.spaces[si].tabs[ti].url = tab.pinnedURL ?? tab.url
            workspace.spaces[si].tabs[ti].title = tab.pinnedTitle ?? tab.title
        } else {
            developerModeOverrides.removeValue(forKey: tab.id)
            if workspace.archivedTabs == nil { workspace.archivedTabs = [] }
            workspace.archivedTabs?.append(
                ArchivedTab(tab: tab, spaceID: workspace.spaces[si].id, profileID: tab.profileID ?? workspace.spaces[si].profileID))
            workspace.spaces[si].tabs.remove(at: ti)
        }
        if workspace.spaces[si].selectedTabID == tab.id {
            workspace.spaces[si].selectedTabID =
                remainingSplit ?? (selectNext && !tab.pinned ? workspace.spaces[si].tabs.last?.id : nil)
        }
        ensureSelectedPage()
        if wasSelected && remainingSplit != nil && librarySection == nil { selectedPage?.focus() }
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
        for si in workspace.spaces.indices {
            guard let ti = workspace.spaces[si].tabs.firstIndex(where: { $0.id == id }) else { continue }
            var changed = false
            if (workspace.spaces[si].tabs[ti].muted ?? false) != page.audioMuted {
                workspace.spaces[si].tabs[ti].muted = page.audioMuted; changed = true
            }
            if let data = page.favicon?.tiffRepresentation, workspace.spaces[si].tabs[ti].faviconData != data {
                workspace.spaces[si].tabs[ti].faviconData = data; changed = true
            }
            if !page.title.isEmpty, workspace.spaces[si].tabs[ti].title != page.title {
                workspace.spaces[si].tabs[ti].title = page.title; changed = true
            }
            let pendingWebNavigation = workspace.spaces[si].tabs[ti].pendingWebNavigation == true
            let committedWebNavigation = !page.loading && page.failure == nil && page.url == page.committedURL
                && page.committedURL.flatMap(WebsiteProfile.host(of:)) != nil
            if pendingWebNavigation && committedWebNavigation {
                workspace.spaces[si].tabs[ti].pendingWebNavigation = nil
                changed = true
            }
            if let url = page.url, NavigationInput.isAllowed(url), workspace.spaces[si].tabs[ti].url != url,
                !pendingWebNavigation || committedWebNavigation
            {
                workspace.spaces[si].tabs[ti].url = url; changed = true
            }
            if !page.loading, let url = page.url, let bound = websiteProfile(for: url),
                workspace.spaces[si].tabs[ti].profileID == nil, workspace.spaces[si].profileID == bound
            {
                workspace.spaces[si].tabs[ti].profileID = bound
                changed = true
            }
            if !isPrivate, preferences.restoreSession, !page.loading, let url = page.url {
                let history = page.navigationHistory.flatMap(TabNavigation.init(snapshot:))
                let matching = history.flatMap { $0.matches(url) ? $0 : nil }
                if workspace.tabNavigation?[id] != matching {
                    if let matching {
                        if workspace.tabNavigation == nil { workspace.tabNavigation = [:] }
                        workspace.tabNavigation?[id] = matching
                    } else {
                        workspace.tabNavigation?.removeValue(forKey: id)
                    }
                    changed = true
                }
            }
            if changed { persist() }
            break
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
        if workspace.spaces.contains(where: { $0.tabs.contains(where: { $0.id == id }) }) { return }
        guard let profile = UUID(uuidString: profileID),
            let opener = UUID(uuidString: openerIdentifier),
            self.profile(forTab: opener) == profile, let si = location(of: opener)?.space
        else { engine?.closePage(page.identifier); return }
        let url = page.url.flatMap { NavigationInput.isAllowed($0) ? $0 : nil } ?? URL(string: "about:blank")!
        var tab = AvenTab(id: id, url: url, title: page.title.isEmpty ? "New Tab" : page.title)
        tab.profileID = self.tab(opener)?.profileID
        workspace.spaces[si].tabs.append(tab)
        pages[id] = page
        if foreground {
            selectSpace(workspace.spaces[si].id)
            selectTab(id)
        } else {
            page.setVisible(false); persist()
            showToast("Opened tab in background", symbol: "plus.square.on.square")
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
            let target = websiteProfile(for: url), target != sourceProfile
        else { return false }
        // Run after Chromium's throttle returns so it can cancel the request before the page is replaced.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.websiteProfile(for: url) == target else { return }
            let owner = self.regularWindows?.eventStore(for: identifier) ?? self
            if owner.tab(id) != nil {
                if canReopen { owner.navigateTab(id, to: url, fromProfile: sourceProfile) }
                else { owner.showToast("Open this site in its assigned profile before submitting.", symbol: "person.crop.circle.badge.exclamationmark") }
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
        if workspace.spaces.contains(where: {
            $0.id == archived.spaceID && (archived.tab.profileID != nil || $0.profileID == archived.profileID)
        }) {
            target = archived.spaceID
        } else if let matching = workspace.spaces.first(where: { $0.profileID == archived.profileID }) {
            target = matching.id
        } else {
            addSpace(name: "Restored Tabs", profileID: archived.profileID)
            target = space.id
        }
        guard let si = workspace.spaces.firstIndex(where: { $0.id == target }) else { return }
        var tab = archived.tab; tab.id = UUID()
        if let history = workspace.tabNavigation?.removeValue(forKey: archived.tab.id) {
            workspace.tabNavigation?[tab.id] = history
        }
        workspace.spaces[si].tabs.append(tab)
        workspace.archivedTabs?.removeAll { $0.id == id }
        librarySection = nil; selectTab(tab.id)
    }

    public func confirmQuit(_ completion: @escaping (Bool) -> Void) {
        confirmClose(Array(pages.values), completion: completion)
    }

    func confirmClose(_ pages: [AVPage], completion: @escaping (Bool) -> Void) {
        guard let page = pages.first else { completion(true); return }
        page.requestClose { [weak self] allowed in
            MainActor.assumeIsolated {
                if !allowed {
                    completion(false)
                } else {
                    self?.confirmClose(Array(pages.dropFirst()), completion: completion)
                }
            }
        }
    }

    public func shutdown() {
        if shared != nil { return }
        styleUpdates.stop()
        archiveTimer?.invalidate(); archiveTimer = nil
        toast = nil
        engine?.eventSink = nil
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
        if pages[tab.id] != nil { return }
        guard let engine, engine.bridgeVersion == AVBridgeVersion, !pending.contains(tab.id),
            let fallback = profile(forTab: tab.id) else { return }
        let profile = websiteProfile(for: tab.url) ?? fallback
        pending.insert(tab.id)
        engine.createPage(tab.id.uuidString, profile: profile.uuidString) { [weak self] page, failure in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pending.remove(tab.id)
                if self.discardedWhileCreating.remove(tab.id) != nil && !self.pageShouldBeVisible(tab.id) {
                    engine.closePage(tab.id.uuidString)
                    return
                }
                guard let position = self.location(of: tab.id),
                    let currentProfile = self.profile(forTab: tab.id)
                else {
                    engine.closePage(tab.id.uuidString)
                    return
                }
                if let failure { self.error = failure; return }
                guard let page else { self.error = "Chromium did not create the page."; return }
                let current = self.workspace.spaces[position.space].tabs[position.tab]
                let webLink = current.pendingWebNavigation == true
                let bound = self.websiteProfile(for: current.url)
                guard (bound ?? currentProfile) == profile else {
                    engine.closePage(tab.id.uuidString)
                    self.replaceTabPage(
                        tab.id, url: current.url, profile: bound ?? current.profileID, webLink: webLink)
                    return
                }
                let updateBinding = bound != nil && self.workspace.spaces[position.space].tabs[position.tab].profileID != bound
                if updateBinding {
                    self.workspace.spaces[position.space].tabs[position.tab].profileID = bound
                    if profile != currentProfile {
                        self.workspace.spaces[position.space].tabs[position.tab].faviconData = nil
                        self.workspace.spaces[position.space].tabs[position.tab].title = current.url.host ?? "New Tab"
                        self.workspace.tabNavigation?.removeValue(forKey: tab.id)
                    }
                }
                self.pages[tab.id] = page
                if updateBinding { self.persist() }
                page.audioMuted = current.muted ?? false
                if webLink {
                    page.loadWebLink(current.url)
                } else if self.isPrivate || !self.preferences.restoreSession
                    || self.workspace.tabNavigation?[tab.id].map({ history in
                        history.matches(current.url) && page.restoreNavigation(history.urls, selectedIndex: history.selectedIndex)
                    }) != true
                {
                    page.load(current.url)
                }
                page.setVisible(self.pageShouldBeVisible(tab.id))
            }
        }
    }

    public func refreshProfileSettings(_ id: UUID, changes: [String: Any] = [:], completion: ((Bool) -> Void)? = nil) {
        guard !isPrivate, let engine else { completion?(false); return }
        engine.profileSettings(id.uuidString, changes: changes) { [weak self] snapshot, failure in
            MainActor.assumeIsolated {
                guard let self, self.workspace.profiles.contains(where: { $0.id == id }) else { return }
                if let failure { self.error = failure; completion?(false); return }
                guard let snapshot else { completion?(false); return }
                self.engineProfileSettings[id] = snapshot
                self.updateProfilePreferences(id) { preferences in
                    if let keyword = snapshot["searchKeyword"] as? String,
                        let provider = SearchEngine.allCases.first(where: {
                            $0.keyword == keyword || keyword.hasSuffix("." + $0.keyword)
                        })
                    {
                        preferences.searchEngine = provider
                    }
                    if let suggestions = snapshot["searchSuggestions"] as? Bool {
                        preferences.suggestions = suggestions
                    }
                }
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

    func writeWorkspace() {
        guard canPersist else { return }
        pruneSavedNavigation()
        do { try workspace.save(to: stateURL) } catch {
            self.error = "Could not save the workspace: \(error.localizedDescription)"
        }
    }

    func pruneSavedNavigation() {
        if let history = workspace.tabNavigation {
            let tabIDs = Set(workspace.spaces.flatMap(\.tabs).map(\.id) + (workspace.archivedTabs ?? []).map(\.tab.id))
            let retained = history.filter { tabIDs.contains($0.key) }
            if retained != history { workspace.tabNavigation = retained.isEmpty ? nil : retained }
        }
    }
}
