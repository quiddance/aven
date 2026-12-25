#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    public struct UIKitBrowserScene: View {
        @ObservedObject private var store: WebKitWorkspace
        @StateObject private var toolbarFocus = MobileToolbarFocus()
        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.layoutDirection) private var layoutDirection
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var sidebarVisible = true
        @State private var compactSidebar = false
        @State private var compactSidebarKeyboard: CompactSidebarKeyboard?
        @State private var bottomChromeExpanded = true
        @AccessibilityFocusState private var drawerFocus: DrawerFocus?
        @State private var command: Command?
        @State private var recentTabs = RecentTabs()
        @State private var library: Library?
        @State private var mediaOpeningDocument: MobileMediaLibrary.OpeningDocument?
        @State private var downloadKeyboardDismissalBlocked = false
        @State private var glancesPresented = false
        @State private var attachedOnboarding = false
        @State private var migrationPresented = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var systemScheme
        @State private var windowSceneScheme: ColorScheme?
        @State private var workspacePanel: WorkspacePanel?
        @State private var folderFocusReturn: FolderFocusReturn?
        @State private var spaceDraft = SpaceEditorDraft()
        @State private var drag = TouchTabDrag()
        @State private var footerSelection: UUID?
        @State private var article: ReaderArticle?
        @State private var readerTask: Task<Void, Never>?
        @Environment(\.scenePhase) private var scenePhase
        @State private var connectionDetails: ConnectionInspection?
        @State private var pageExport: MobilePageExport?
        @State private var exportingPage = false
        @State private var pageExportTask: Task<Void, Never>?

        public init(workspace: WebKitWorkspace) {
            store = workspace
        }

        private enum DrawerFocus: Hashable { case open, close }

        private enum Command: String, Identifiable {
            case edit, new, split
            var id: Self { self }
        }

        private enum Library: String, Identifiable {
            case downloads, media, archive, history, settings, searchSettings, keyboardShortcuts

            var title: String {
                switch self {
                case .downloads: "Downloads"
                case .media: "Media"
                case .archive: "Archived Tabs"
                case .history: "History"
                case .settings, .searchSettings: "Settings"
                case .keyboardShortcuts: "Keyboard Shortcuts"
                }
            }
            var id: Self { self }
        }

        private struct WorkspacePanel: Identifiable {
            enum Content {
                case manager, editSpace(UUID), form(TouchWorkspaceForm.Request), folderSearch(AvenFolder, UUID)
            }

            let id = UUID()
            let content: Content
            let returnToManager: Bool

            init(_ content: Content, returnToManager: Bool = false) {
                self.content = content
                self.returnToManager = returnToManager
            }

            var isManager: Bool {
                if case .manager = content { return true }
                return false
            }
        }

        @MainActor
        private final class CompactSidebarKeyboard {
            weak var page: WebKitPage?
            weak var window: UIWindow?
            let revision: UUID
            let space: UUID
            var finish: WebKitBrowserView.FinishPageEditor?

            init(page: WebKitPage, window: UIWindow, space: UUID) {
                self.page = page
                self.window = window
                revision = page.pageActionRevision
                self.space = space
            }
        }

        private struct FolderFocusReturn {
            let id = UUID()
            var finish: WebKitBrowserView.FinishPageEditor?
        }

        private struct ConnectionInspection: Identifiable {
            let id = UUID()
            let connection: WebKitConnection
            private let pageID: ObjectIdentifier
            private let document: UUID

            @MainActor init(page: WebKitPage) {
                connection = page.connection
                pageID = ObjectIdentifier(page)
                document = page.documentRevision
            }

            @MainActor func isCurrent(_ page: WebKitPage?) -> Bool {
                guard let page, ObjectIdentifier(page) == pageID, page.documentRevision == document else {
                    return false
                }
                return connection.matchesOriginAndTrust(of: page.connection)
            }
        }

        private var activeDraft: SpaceEditorDraft? {
            guard case .editSpace(let id) = workspacePanel?.content, id == store.space.id else { return nil }
            return spaceDraft
        }
        private var activeTheme: SpaceTheme { activeDraft?.theme ?? store.space.theme ?? .init() }
        private var activeTint: String? {
            if let activeDraft { return activeDraft.tint }
            return store.space.themeColor
        }

        private func displayedSpaceIdentity(_ space: AvenSpace) -> AvenSpace {
            guard space.id == store.space.id, let activeDraft else { return space }
            var displayed = space
            displayed.name = activeDraft.nameForCommit(fallback: space.name)
            displayed.symbol = activeDraft.symbol
            return displayed
        }

        private var isCompact: Bool { UIDevice.current.userInterfaceIdiom == .phone || sizeClass == .compact }
        private var showDock: Bool { !isCompact && sidebarVisible }
        private var dockPosition: SidebarPosition {
            let side = store.sidebarPosition
            if layoutDirection == .rightToLeft { return side == .left ? .right : .left }
            return side
        }
        private var showsPresentation: Bool { compactSidebar || showsBrowserPanel }
        private var showsBrowserPanel: Bool {
            store.webInspectionRequest != nil || showsOtherBrowserPanel
        }
        private var showsOtherBrowserPanel: Bool {
            store.onboardingInProgress || command != nil || !recentTabs.ids.isEmpty || library != nil
                || workspacePanel != nil || article != nil || migrationPresented || store.dialog != nil
                || store.pendingWorkspaceChange != nil
                || store.workspaceChangeNotice != nil
                || store.error != nil || connectionDetails != nil || exportingPage
                || store.selectedPage?.mediaPermission != nil || store.auxiliary != nil || glancesPresented
        }
        private var canDismissTransferLibrary: Bool {
            (library == .downloads || library == .media) && scenePhase == .active
                && !downloadKeyboardDismissalBlocked && !compactSidebar && command == nil && recentTabs.ids.isEmpty
                && workspacePanel == nil && article == nil && !migrationPresented && connectionDetails == nil
                && !exportingPage
                && store.error == nil && store.pendingWorkspaceChange == nil && store.workspaceChangeNotice == nil
                && store.auxiliary == nil && !glancesPresented
        }

        private var privateIncomingPrompt: WebKitWorkspace.PrivateIncomingLink? {
            scenePhase == .active && !showsPresentation ? store.privateIncomingLink : nil
        }

        private var pageHost: String? { ScrollChromePolicy.displayHost(for: store.selectedTab?.url) }
        private var pageInsecure: Bool {
            store.selectedPage?.connection.insecure ?? (store.selectedTab?.url.scheme?.lowercased() == "http")
        }
        private var webInspectionActive: Bool { store.selectedPage?.view.isInspectable == true }

        private var pageEdges: Edge.Set {
            guard showDock else { return .all }
            return dockPosition == .right ? [.top, .leading, .bottom] : [.top, .trailing, .bottom]
        }

        private var sidebarEdges: Edge.Set {
            showDock && dockPosition == .right ? [.top, .trailing, .bottom] : [.top, .leading, .bottom]
        }

        private var pageBackdrop: Color {
            guard let page = store.selectedPage, page.committedURL != nil, page.failure == nil else {
                return Color(uiColor: .systemBackground)
            }
            return Color(uiColor: page.view.underPageBackgroundColor)
        }

        public var body: some View {
            browserSheets
                .fullScreenCover(
                    isPresented: Binding(get: { store.onboardingPresented }, set: { _ in }),
                    onDismiss: finishOnboarding
                ) {
                    MobileOnboarding(store: store)
                }
                .onAppear(perform: attachOnboarding)
                .task(id: scenePhase) { await archiveInactiveTabs() }
                .onDisappear {
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    finishFolderFocus(restore: false)
                    store.stopWebInspection()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIWindow.didResignKeyNotification)) { change in
                    if let window = compactSidebarKeyboard?.window, change.object as? UIWindow === window {
                        cancelCompactSidebarKeyboard()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) {
                    _ in
                    store.stopWebInspection()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { openDeferredLinks() }
                    if phase != .active, let request = store.webInspectionRequest {
                        store.resolveWebInspection(request, allow: false)
                    }
                    if phase != .active {
                        cancelCompactSidebarKeyboard()
                        toolbarFocus.finish()
                        finishFolderFocus(restore: false)
                    }
                    if phase == .background {
                        store.stopWebInspection()
                        recentTabs = RecentTabs()
                        store.selectedPage?.answerMediaPermission(allowed: false)
                    }
                }
                .onChange(of: store.isPrivate) { _, _ in
                    recentTabs = RecentTabs()
                    openDeferredLinks()
                }
                .onChange(of: store.allowsNetworkNavigation) { _, _ in openDeferredLinks() }
                .onChange(of: hasPagePrompt) { _, showing in
                    if showing { recentTabs = RecentTabs() }
                }
                .onChange(of: connectionDetails?.isCurrent(store.selectedPage)) { _, current in
                    if current == false { connectionDetails = nil }
                }
                .sheet(item: $workspacePanel, onDismiss: restoreFolderFocus) { panel in
                    workspacePanelView(panel)
                        .modifier(WorkspaceChangeAlert(store: store, enabled: workspacePanel != nil))
                }
                .modifier(WorkspaceChangeAlert(store: store, enabled: workspacePanel == nil && recentTabs.ids.isEmpty))
                .background {
                    if let request = store.webInspectionRequest {
                        Color.clear.alert(
                            "Allow Web Inspection?",
                            isPresented: Binding(
                                get: { store.webInspectionRequest?.id == request.id },
                                set: { if !$0 { store.resolveWebInspection(request, allow: false) } })
                        ) {
                            Button("Cancel", role: .cancel) { store.resolveWebInspection(request, allow: false) }
                            Button("Allow Inspection") {
                                store.resolveWebInspection(
                                    request, allow: scenePhase == .active && !compactSidebar && !showsOtherBrowserPanel)
                            }
                        } message: {
                            Text(
                                "A connected Mac can use Safari’s Develop menu to view and control the page on \(request.host), including its embedded content, network requests and signed-in content. Aven stops inspection when you leave the tab or the page changes."
                            )
                        }
                    }
                }
                .background {
                    if let request = privateIncomingPrompt {
                        Color.clear.alert(
                            "Open Link in Private Browsing?",
                            isPresented: Binding(
                                get: { store.privateIncomingLink?.id == request.id },
                                set: { if !$0 { store.resolvePrivateIncomingLink(request, open: false) } })
                        ) {
                            Button("Cancel", role: .cancel) { store.resolvePrivateIncomingLink(request, open: false) }
                            Button("Open in Private Browsing") { store.resolvePrivateIncomingLink(request, open: true) }
                        } message: {
                            let host = request.url.host() ?? "this link"
                            Text("Open \(host) in a new private tab. Your current tabs will stay open.")
                        }
                    }
                }
                .alert(
                    "Aven",
                    isPresented: Binding(
                        get: { !store.onboardingInProgress && store.error != nil && command == nil },
                        set: { if !$0 { store.error = nil } }
                    )
                ) {
                    Button("OK") { store.error = nil }
                } message: {
                    Text(store.error ?? "")
                }
                .background {
                    if !store.onboardingInProgress, !compactSidebar, recentTabs.ids.isEmpty, command == nil,
                        library == nil,
                        workspacePanel == nil, article == nil, !migrationPresented, connectionDetails == nil,
                        !exportingPage, store.auxiliary == nil,
                        !glancesPresented, store.webInspectionRequest == nil,
                        store.error == nil, store.pendingWorkspaceChange == nil, scenePhase == .active
                    {
                        if let page = store.selectedPage, let permission = page.mediaPermission {
                            MobilePagePermission(request: permission) {
                                page.answerMediaPermission(permission.id, allowed: $0 && scenePhase == .active)
                            }.id(permission.id)
                        } else if let request = store.dialog {
                            MobilePageDialog(request: request, finish: store.dismissDialog).id(request.id)
                        }
                    }
                }
        }

        private var hasPagePrompt: Bool { store.dialog != nil || store.selectedPage?.mediaPermission != nil }

        private func openIncomingURL(_ url: URL) {
            guard WebsiteProfile.host(of: url) != nil else { return }
            if store.isPrivate {
                store.openExternal(url)
                return
            }
            guard !store.deferExternalOpen(url) else { return }
            setCompactSidebar(false)
            command = nil
            recentTabs = RecentTabs()
            library = nil
            workspacePanel = nil
            glancesPresented = false
            store.openExternal(url)
        }

        private func attachOnboarding() {
            guard !attachedOnboarding else { return }
            attachedOnboarding = true
            finishOnboarding()
        }

        private func finishOnboarding() {
            store.onboardingDidDismiss()
            openDeferredLinks()
        }

        private func openDeferredLinks() {
            for open in store.takeDeferredExternalOpens() { openIncomingURL(open.url) }
        }

        #if DEBUG
            private func openTestIncomingURL() {
                let environment = ProcessInfo.processInfo.environment
                guard !store.sentTestIncomingURL,
                    environment["AVEN_UI_TEST_WORKSPACE"].flatMap(UUID.init(uuidString:)) != nil,
                    let incoming = environment["AVEN_UI_TEST_INCOMING_URL"]
                else { return }
                store.sentTestIncomingURL = true
                for value in incoming.components(separatedBy: "\n") {
                    if let url = URL(string: value) { openIncomingURL(url) }
                }
            }

            private func openTestPrivateIncomingURL() {
                let environment = ProcessInfo.processInfo.environment
                guard store.isPrivate,
                    environment["AVEN_UI_TEST_WORKSPACE"].flatMap(UUID.init(uuidString:)) != nil,
                    let incoming = environment["AVEN_UI_TEST_PRIVATE_INCOMING_URLS"]
                else { return }
                let links = incoming.components(separatedBy: "\n").compactMap(URL.init(string:))
                guard links.indices.contains(store.sentTestPrivateIncomingLinks) else { return }
                let link = links[store.sentTestPrivateIncomingLinks]
                store.sentTestPrivateIncomingLinks += 1
                openIncomingURL(link)
            }
        #endif

        private var browserSheets: some View {
            browserChrome
                .disabled(store.onboardingInProgress)
                .accessibilityHidden(store.onboardingInProgress)
                .onOpenURL(perform: openIncomingURL)
                #if DEBUG
                    .task { openTestIncomingURL() }
                    .onChange(of: scenePhase) { _, phase in
                        if phase == .active { openTestPrivateIncomingURL() }
                    }
                #endif
                .modifier(AuxiliaryBrowserSheets(store: store, showsGlances: $glancesPresented))
                .sheet(item: $command) { item in
                    CommandBar(
                        context: .init(
                            space: store.space, profile: store.commandProfileID(editingCurrent: item == .edit),
                            selectedTab: store.selectedTab, visibleTabIDs: store.space.visibleTabIDs,
                            isPrivate: store.isPrivate,
                            editingCurrent: item == .edit, addingSplit: item == .split,
                            providers: store.commandProviders(editingCurrent: item == .edit),
                            archive: store.isPrivate ? [] : store.workspace.archivedTabs ?? [],
                            liveGlanceArchiveIDs: store.retainedGlanceArchiveIDs),
                        resolve: { store.resolve($0, editingCurrent: item == .edit) },
                        suggestionURL: { store.suggestionURL($0, profile: $1) },
                        history: { try await store.historyMatches($0, profile: $1, limit: 20) },
                        consume: { submission in
                            switch submission {
                            case .none: return nil
                            case .navigate(let text, let split):
                                guard store.submit(text, newTab: item != .edit, split: split) else {
                                    return store.error
                                }
                            case .search(let text, let provider, let split):
                                guard store.search(text, provider: provider, newTab: item != .edit, split: split)
                                else { return store.error }
                            case .selectTab(let id, let split):
                                if split { store.addTabToSplit(id) } else { store.selectTab(id) }
                            }
                            command = nil
                            return nil
                        },
                        dismiss: {
                            command = nil; store.error = nil
                        },
                        restoreGlance: { id, split in
                            do {
                                guard try store.restoreArchivedTab(id, addingSplit: split) else {
                                    return "Aven couldn’t reopen this tab."
                                }
                                command = nil
                                return nil
                            } catch {
                                return error.localizedDescription
                            }
                        })
                }
                .sheet(
                    isPresented: Binding(
                        get: { !recentTabs.ids.isEmpty }, set: { if !$0 { recentTabs = RecentTabs() } })
                ) {
                    MobileRecentTabs(store: store, snapshot: $recentTabs) { selectRecentTab($0) }
                        .focusedSceneValue(\.mobileBrowserMenu, browserMenuContext)
                }
                .sheet(item: $library) { item in
                    libraryView(item)
                        .overlay(alignment: .topLeading) {
                            if library == item && canDismissTransferLibrary {
                                Button("Done") {
                                    if library == item { performBrowserCommand(.dismissFeature) }
                                }
                                .keyboardShortcut(.cancelAction)
                                .frame(width: 0, height: 0)
                                .clipped()
                                .accessibilityHidden(true)
                            }
                        }
                }
                .sheet(isPresented: $migrationPresented) {
                    UIKitWorkspaceMigration(
                        workspace: store.workspace, recoveryFiles: store.recoveryWorkspaceFiles,
                        commit: store.applyWorkspaceMigration, importHistory: store.importHistory,
                        importCookies: store.importCookies)
                }
                .sheet(isPresented: Binding(get: { article != nil }, set: { if !$0 { article = nil } })) {
                    if let article { MobileReader(article: article) { self.article = nil } }
                }
                .sheet(item: $connectionDetails) { inspection in
                    MobileConnectionDetails(connection: inspection.connection) {
                        if connectionDetails?.id == inspection.id { connectionDetails = nil }
                    }
                }
                .fileExporter(
                    isPresented: $exportingPage, document: pageExport,
                    contentTypes: [pageExport?.contentType ?? .data], defaultFilename: pageExport?.defaultName,
                    onCompletion: finishPageExport,
                    onCancellation: { pageExport = nil }
                )
        }

        private var browserChrome: some View {
            let browserScheme: ColorScheme? = store.isPrivate ? .dark : activeTheme.appearance.colorScheme
            return
                browserViewport
                .background { if recentTabs.ids.isEmpty { browserKeyboardActions } }
                .background {
                    BrowserWindowAppearance(systemScheme: $windowSceneScheme, browserScheme: browserScheme)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .focusedSceneValue(\.mobileBrowserMenu, browserMenuContext)
                .tint(
                    .spaceAccent(
                        gradient: activeTheme.gradient, tint: activeTint,
                        scheme: browserScheme ?? windowSceneScheme ?? systemScheme)
                )
                .onChange(of: isCompact) { _, compact in
                    if !compact {
                        cancelCompactSidebarKeyboard()
                        compactSidebar = false
                    }
                    setBottomChrome(true)
                }
                .onChange(of: store.space.id) { _, _ in
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    setBottomChrome(true)
                }
                .onChange(of: store.space.selectedTabID) { _, _ in
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    setBottomChrome(true)
                }
                .onChange(of: store.selectedTab?.url) { _, _ in setBottomChrome(true) }
                .onChange(of: showsBrowserPanel || privateIncomingPrompt != nil) { _, showing in
                    if showing {
                        cancelCompactSidebarKeyboard()
                        toolbarFocus.finish()
                        (store.selectedPage?.view as? WebKitBrowserView)?.cancelFindEditor()
                    }
                }
                .onChange(of: store.selectedPage?.pageActionRevision) { _, _ in
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    (store.selectedPage?.view as? WebKitBrowserView)?.cancelFindEditor()
                }
                .onChange(of: showDock) { _, visible in
                    if !visible, toolbarFocus.sidebarItem != nil { toolbarFocus.finish() }
                }
                .onChange(of: toolbarFocusCommands) { _, commands in toolbarFocus.update(commands) }
                .onChange(of: sidebarKeyboardItems) { _, items in
                    if let item = toolbarFocus.sidebarItem, !items.contains(item) {
                        cancelCompactSidebarKeyboard()
                        toolbarFocus.sidebarItem = nil
                    }
                }
                .onChange(of: toolbarFocus.activation) { _, activation in
                    toolbarFocus.activation = nil
                    guard let activation, let page = store.selectedPage, activation.page == ObjectIdentifier(page),
                        activation.revision == page.pageActionRevision
                    else { return }
                    performBrowserCommand(activation.command)
                }
                .onChange(of: showsPresentation) { _, showing in
                    if showing { setBottomChrome(true) }
                }
        }

        private func finishPageExport(_ result: Result<URL, any Error>) {
            pageExport = nil
            if case .failure = result { store.error = "Aven couldn’t save the page file." }
        }

        @ViewBuilder private var pageHeaderMaterial: some View {
            Group {
                if reduceTransparency {
                    Color(uiColor: .systemBackground)
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .ignoresSafeArea(.container, edges: pageEdges.intersection([.top, .horizontal]))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }

        private func reloadPage() {
            guard store.pageState.exists else { return }
            if store.pageState.loading {
                store.stopPageLoading()
            } else {
                store.reloadSelectedPage()
            }
        }

        @ViewBuilder private var blockingStatus: some View {
            if let failure = store.blockingFailure {
                VStack(spacing: 3) {
                    Label(failure, systemImage: "exclamationmark.triangle")
                    Button("Retry Content Blocking", action: store.retryContentBlocking)
                        .frame(minHeight: 44)
                }.font(.footnote)
            } else if store.blockingPending && store.selectedPage != nil {
                ProgressView("Preparing content blocking…").font(.footnote)
            }
        }

        private var browserViewport: some View {
            BrowserSurface(sidebarPosition: showDock ? dockPosition : nil, spacing: 6) {
                TouchSpaceBackdrop(
                    theme: activeTheme, tint: activeTint, isPrivate: store.isPrivate, preview: activeDraft != nil
                )
                .ignoresSafeArea(.container)
            } sidebar: {
                sidebar.frame(width: 300)
            } pages: {
                VStack(spacing: 0) {
                    if !isCompact && !showDock {
                        toolbar
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .modifier(MobileWindowControlClearance())
                            .background { pageHeaderMaterial }
                    }
                    if store.isPrivate && store.selectedTab != nil {
                        Label("Private Browsing", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity)
                            .modifier(MobileWindowControlClearance(enabled: isCompact || showDock))
                            .background { pageHeaderMaterial }
                    }
                    if store.blockingFailure != nil || (store.blockingPending && store.selectedPage != nil) {
                        blockingStatus
                            .frame(maxWidth: .infinity)
                            .padding(6)
                            .modifier(
                                MobileWindowControlClearance(
                                    enabled: (isCompact || showDock) && (!store.isPrivate || store.selectedTab == nil))
                            )
                            .background { pageHeaderMaterial }
                    }
                    content
                        .overlay(alignment: .top) {
                            if let page = store.selectedPage, page.view.isLoading {
                                PageProgress(progress: page.view.estimatedProgress)
                            }
                        }
                }
                .modifier(
                    MobileWindowControlClearance(
                        enabled: (isCompact || showDock) && (!store.isPrivate || store.selectedTab == nil))
                )
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if isCompact {
                        CompactBottomChrome(
                            expanded: bottomChromeExpanded, host: pageHost, insecure: pageInsecure,
                            webInspectionActive: webInspectionActive,
                            expand: { setBottomChrome(true) }
                        ) {
                            toolbar
                        }
                    }
                }
                .background {
                    MobilePageEdgePaint(color: pageBackdrop, edges: pageEdges)
                }
            } columns: { columns in
                CompactBrowserDrawer(
                    available: isCompact, open: compactSidebar, style: .current,
                    close: { setCompactSidebar(false) }
                ) {
                    columns
                } sidebar: {
                    sidebar
                }
            } panels: {
            }
        }

        private func archiveInactiveTabs() async {
            guard scenePhase == ScenePhase.active else { return }
            while !Task.isCancelled {
                if !showsPresentation && drag.session == nil {
                    store.archiveInactiveTabs()
                    await store.archiveInactiveGlances {
                        !Task.isCancelled && scenePhase == .active && !showsPresentation && drag.session == nil
                    }
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }

        @ViewBuilder private func libraryView(_ item: Library) -> some View {
            switch item {
            case .settings, .searchSettings, .keyboardShortcuts:
                let section: SettingsSection? =
                    switch item {
                    case .searchSettings: .profiles
                    case .keyboardShortcuts: .shortcuts
                    default: nil
                    }
                MobileSettings(
                    store: store, dockAvailable: !isCompact, section: section,
                    profile: item == .searchSettings ? store.commandProfileID(editingCurrent: true) : nil
                ) { library = nil }
            default:
                NavigationStack {
                    Group {
                        switch item {
                        case .downloads:
                            MobileDownloads(
                                downloads: store.downloads, profiles: store.workspace.profiles,
                                keyboardDismissalBlocked: $downloadKeyboardDismissalBlocked)
                        case .media:
                            let openingDocument = mediaOpeningDocument
                            MobileMediaLibrary(
                                store: store, keyboardDismissalBlocked: $downloadKeyboardDismissalBlocked,
                                openingDocument: openingDocument,
                                isPresented: {
                                    library == .media
                                        && mediaOpeningDocument?.presentationID == openingDocument?.presentationID
                                }, dismiss: { library = nil })
                        case .archive: MobileArchivedTabs(store: store) { library = nil }
                        case .history: MobileBrowsingHistory(store: store) { library = nil }
                        case .settings, .searchSettings, .keyboardShortcuts: EmptyView()
                        }
                    }
                    .navigationTitle(item.title)
                    .toolbar { Button("Done") { library = nil } }
                }
            }
        }

        private var toolbar: some View {
            let wrapAddress = showDock || typeSize.isAccessibilitySize
            return VStack(spacing: 3) {
                HStack(spacing: 0) {
                    control("Sidebar", !isCompact && dockPosition == .right ? "sidebar.right" : "sidebar.left") {
                        if isCompact { setCompactSidebar(true) } else { sidebarVisible.toggle() }
                    }
                    .accessibilityFocused($drawerFocus, equals: .open)
                    .browserKeyboardOutline(toolbarFocus.selection == .sidebar && toolbarFocus.sidebarItem == nil)
                    BrowserNavigation(
                        state: store.pageState,
                        engineHasPage: store.pageState.exists
                            && (store.allowsNetworkNavigation || store.pageState.loading),
                        keyboardFocus: toolbarFocus.selection,
                        back: { store.travelHistory(forward: false) },
                        forward: { store.travelHistory(forward: true) },
                        reload: reloadPage)
                    if wrapAddress { Spacer(minLength: 0) } else { address }
                    pageActions
                }
                if wrapAddress { address }
                if toolbarFocus.selection != nil {
                    toolbarKeyboardHelp
                }
            }
        }

        private var toolbarKeyboardHelp: some View {
            HStack {
                Text(toolbarKeyboardInstructions)
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("browser-toolbar-keyboard-focus")
                Button("Return to Page") {
                    if compactSidebar { setCompactSidebar(false) } else { toolbarFocus.finish() }
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .browserKeyboardOutline(toolbarFocus.selection == .focusBrowserToolbar)
            }
            .padding(.horizontal, 6)
        }

        private var toolbarKeyboardInstructions: String {
            if case .folder = toolbarFocus.sidebarItem {
                return "Up and Down move. Space or Return toggles the folder."
            }
            if toolbarFocus.sidebarItem != nil { return "Up and Down move. Space or Return opens." }
            if canFocusSidebarRows { return "Down focuses the sidebar. Space or Return activates." }
            return "Left and Right move. Space or Return activates."
        }

        private var canFocusSidebarRows: Bool {
            UIDevice.current.userInterfaceIdiom == .pad && toolbarFocus.selection == .sidebar
                && !sidebarKeyboardItems.isEmpty
        }

        private var sidebarKeyboardItems: [TabStackItem] {
            let space = store.space
            let rows = SidebarRows(space: space, manager: false)
            if store.isPrivate { return rows.regular }
            let essentials = space.standaloneTabs.filter(\.isEssential).map { TabStackItem.tab($0.id) }
            return essentials + rows.pins.filter { $0 != .pinsEnd } + rows.regular
        }

        private var address: some View {
            BrowserAddress(
                address: store.selectedTab.map { tab in
                    let url = NavigationInput.withoutCredentials(tab.url)
                    return store.preferences.showFullURL ? url.absoluteString : url.host ?? url.absoluteString
                },
                insecure: pageInsecure,
                edit: { present(.edit) }
            ) { EmptyView() }
            .browserKeyboardOutline(toolbarFocus.selection == .openLocation)
        }

        private var pinActionTitle: String {
            store.selectedTab?.pinned == true ? "Unpin Tab" : "Pin Tab"
        }

        private var pageActions: some View {
            Menu {
                Button("New Tab", systemImage: "plus") { present(.new) }
                    .accessibilityIdentifier("page-actions-new-tab")
                Button("Recent Tabs", systemImage: "clock") { performBrowserCommand(.recentTab) }
                    .disabled(!canPerformBrowserCommand(.recentTab))
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Button("Focus Browser Toolbar", systemImage: "keyboard") {
                        performBrowserCommand(.focusBrowserToolbar)
                    }
                    .accessibilityIdentifier("page-actions-toolbar-focus")
                    .disabled(!canPerformBrowserCommand(.focusBrowserToolbar))
                }
                if let page = store.selectedPage {
                    Button("Find in Page", systemImage: "magnifyingglass", action: findInSelectedPage)
                    Button("Reader", systemImage: "doc.plaintext", action: read)
                        .disabled(page.committedURL == nil || page.view.isLoading)
                    documentActions(page)
                    Menu("Page Zoom", systemImage: "textformat.size") {
                        Button(BrowserCommand.zoomIn.title) { performBrowserCommand(.zoomIn) }
                        Button(BrowserCommand.zoomOut.title) { performBrowserCommand(.zoomOut) }
                        Button(BrowserCommand.resetZoom.title) { performBrowserCommand(.resetZoom) }
                    }
                }
                if store.canSplit { Button("Add Split", systemImage: "rectangle.split.2x1") { present(.split) } }
                if let selected = store.selectedTab {
                    if store.space.activeSplit != nil, !store.isPrivate {
                        Button(pinActionTitle, systemImage: selected.pinned ? "pin.slash" : "pin") {
                            performBrowserCommand(.pinTab)
                        }
                        .accessibilityIdentifier("page-actions-pin-tab")
                        .disabled(!canPerformBrowserCommand(.pinTab))
                    }
                    Button(selected.pinned ? "Reset Pin" : "Close Tab", systemImage: "xmark") {
                        store.close(selected.id)
                    }
                }
                Button("Reopen Last Closed Tab", systemImage: "arrow.uturn.backward", action: reopenLastClosedTab)
                    .disabled(lastClosedTab == nil)
                if !store.isPrivate {
                    Button("History", systemImage: "clock") { showLibrary(.history) }
                    Button("New Document", systemImage: "doc.badge.plus", action: store.openNewDocument)
                    Button("Settings", systemImage: "gearshape") { showLibrary(.settings) }
                        .accessibilityIdentifier("browser-settings")
                    Button("Search Settings", systemImage: "magnifyingglass") { showLibrary(.searchSettings) }
                    Button("Keyboard Shortcuts", systemImage: "keyboard", action: showKeyboardShortcuts)
                        .accessibilityIdentifier("page-actions-keyboard-shortcuts")
                    Button("Getting Started with Aven", systemImage: "questionmark.circle") {
                        afterClosingSidebar { store.presentOnboarding() }
                    }
                    .disabled(!store.canPresentOnboarding)
                    glanceActions
                    Button("Workspace Data", systemImage: "externaldrive") {
                        afterClosingSidebar { migrationPresented = true }
                    }
                }
                Button(store.isPrivate ? "Exit Private Browsing" : "Private Browsing", systemImage: "eye.slash") {
                    store.togglePrivate()
                }
            } label: {
                Image(systemName: "ellipsis.circle").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if webInspectionActive {
                            WebInspectionIndicator().padding(.top, 4).padding(.trailing, 3)
                        }
                    }
            }
            .accessibilityLabel("Page Actions")
            .accessibilityValue(webInspectionActive ? "Web Inspection On" : "")
        }

        @ViewBuilder private var glanceActions: some View {
            Button("New Glance", systemImage: "rectangle.on.rectangle") {
                afterClosingSidebar { store.openAuxiliary(mode: .glance) }
            }
            Button("Glances", systemImage: "rectangle.stack") {
                afterClosingSidebar { glancesPresented = true }
            }
        }

        @ViewBuilder private func documentActions(_ page: WebKitPage) -> some View {
            if let url = page.pageActionURL {
                ShareLink(item: NavigationInput.withoutCredentials(url))
            }
            Button("Connection", systemImage: "lock.shield") {
                let inspection = ConnectionInspection(page: page)
                afterClosingSidebar {
                    guard inspection.isCurrent(store.selectedPage) else { return }
                    connectionDetails = inspection
                }
            }
            if page.view.isInspectable {
                Button("Stop Web Inspection", systemImage: "stop.circle") { store.stopWebInspection(for: page) }
            } else if store.canInspectOnMac(page) {
                Button("Inspect with Safari", systemImage: "chevron.left.forwardslash.chevron.right") {
                    guard scenePhase == .active, !showsPresentation else { return }
                    store.requestWebInspection(for: page)
                }
            }
            if !store.isPrivate,
                let host = page.committedURL.flatMap({
                    SiteBlockingException.normalizedHost($0.absoluteString)
                })
            {
                Menu("Content Blocking", systemImage: "hand.raised") {
                    MobileSiteBlockingControls(store: store, host: host)
                    Button("Reload to Apply", systemImage: "arrow.clockwise", action: reloadPage)
                        .disabled(!store.allowsNetworkNavigation)
                }
            }
            Menu("Save Page", systemImage: "square.and.arrow.down") {
                Button("PDF") { exportPage(.pdf, page: page) }
                Button("Web Archive") { exportPage(.archive, page: page) }
            }
            .disabled(!page.canExportPage || pageExportTask != nil)
            Button("Capture Visible Page", systemImage: "camera") { exportPage(.screenshot, page: page) }
                .disabled(!page.canExportPage || pageExportTask != nil)
            Button("Print", systemImage: "printer") {
                guard let url = page.pageActionURL else { return }
                let revision = page.pageActionRevision
                afterClosingSidebar {
                    guard pageActionStillCurrent(page, url: url, revision: revision) else { return }
                    printMobilePage(page.view, animated: !reduceMotion) { error in
                        if error != nil { store.error = "Aven couldn’t open the print options." }
                    }
                }
            }
            .disabled(!page.canExportPage || !UIPrintInteractionController.isPrintingAvailable)
        }

        private func exportPage(_ kind: MobilePageExport.Kind, page: WebKitPage) {
            guard pageExportTask == nil, store.selectedPage === page, let url = page.pageActionURL else { return }
            let revision = page.pageActionRevision
            pageExportTask = Task { @MainActor in
                defer { pageExportTask = nil }
                do {
                    let document = try await MobilePageExport(kind: kind, view: page.view)
                    guard pageActionStillCurrent(page, url: url, revision: revision) else { return }
                    afterClosingSidebar {
                        guard pageActionStillCurrent(page, url: url, revision: revision) else { return }
                        pageExport = document
                        exportingPage = true
                    }
                } catch {
                    guard pageActionStillCurrent(page, url: url, revision: revision) else { return }
                    store.error = "Aven couldn’t prepare the page file."
                }
            }
        }

        private func pageActionStillCurrent(_ page: WebKitPage, url: URL, revision: UUID) -> Bool {
            store.selectedPage === page && page.pageActionRevision == revision && page.pageActionURL == url
        }

        private var lastClosedTab: ArchivedTab? {
            store.workspace.archivedTabs?.last(where: { WebKitPage.supports($0.tab.url) })
        }

        private func reopenLastClosedTab() {
            guard let lastClosedTab else { return }
            do {
                if try !store.restoreArchivedTab(lastClosedTab.id) { store.error = "Aven couldn’t reopen this tab." }
            } catch {
                store.error = error.localizedDescription
            }
        }

        private var canUseRecentTabShortcuts: Bool {
            !recentTabs.ids.isEmpty && scenePhase == .active && library == nil && !hasPagePrompt
                && store.pendingWorkspaceChange == nil && store.workspaceChangeNotice == nil
        }

        private func selectRecentTab(_ requested: UUID? = nil) {
            guard canUseRecentTabShortcuts, let id = recentTabs.choice(requested, in: store.workspace) else { return }
            recentTabs = RecentTabs()
            if id != store.space.selectedTabID { store.selectTab(id) }
        }

        private func canPerformBrowserCommand(_ command: BrowserCommand) -> Bool {
            if command == .dismissFeature { return canDismissTransferLibrary || canUseRecentTabShortcuts }
            guard scenePhase == .active else { return false }
            if !recentTabs.ids.isEmpty {
                guard canUseRecentTabShortcuts else { return false }
                return switch command {
                case .recentTab, .previousRecentTab: recentTabs.ids.count > 1
                case .openRecentTab: recentTabs.choice(nil, in: store.workspace) != nil
                default: false
                }
            }
            guard !showsBrowserPanel, privateIncomingPrompt == nil,
                !compactSidebar || command == .sidebar, !store.isPrivate || !command.requiresRegularWorkspace
            else {
                return false
            }
            switch store.workspace.navigationShortcut(command, selectedTab: store.space.selectedTabID) {
            case .tab(let id): return id != nil && id != store.space.selectedTabID
            case .space(let id, _): return id != store.space.id
            case .unavailable: return false
            case .unhandled: break
            }
            return switch command {
            case .newTab, .openLocation, .sidebar, .downloads: true
            case .newFolder:
                folderFocusReturn == nil && store.selectedPage?.view.findInteraction?.isFindNavigatorVisible != true
            case .focusBrowserToolbar:
                UIDevice.current.userInterfaceIdiom == .pad && store.selectedPage != nil
                    && store.selectedPage?.view.findInteraction?.isFindNavigatorVisible != true
            case .closeTab: store.selectedTab != nil
            case .pinTab: store.selectedTab != nil
            case .moveTabUp: store.canMoveSelectedTab(by: -1)
            case .moveTabDown: store.canMoveSelectedTab(by: 1)
            case .addSplit: store.canSplit
            case .closeSplit: store.space.activeSplit != nil
            case .recentTab, .previousRecentTab: store.workspace.spaces.contains { !$0.tabs.isEmpty }
            case .reopenTab: lastClosedTab != nil
            case .back: store.pageState.canGoBack
            case .forward: store.pageState.canGoForward
            case .reload: store.pageState.exists && store.allowsNetworkNavigation
            case .stop: store.pageState.exists && store.pageState.loading
            case .find, .findNext, .findPrevious: store.selectedPage?.view.findInteraction != nil
            case .zoomIn, .zoomOut, .resetZoom: store.selectedPage != nil
            case .settings, .history, .glance: !store.isPrivate
            default: false
            }
        }

        private func performBrowserCommand(_ command: BrowserCommand) {
            guard canPerformBrowserCommand(command) else { return }
            if !compactSidebar, compactSidebarKeyboard != nil {
                let wasFocusingToolbar = toolbarFocus.selection != nil
                cancelCompactSidebarKeyboard()
                if command == .focusBrowserToolbar, wasFocusingToolbar { return }
            }
            if command != .focusBrowserToolbar, toolbarFocus.selection != nil { toolbarFocus.finish() }
            switch store.workspace.navigationShortcut(command, selectedTab: store.space.selectedTabID) {
            case .tab(let id):
                if let id { store.selectTab(id) }
                return
            case .space(let id, _):
                store.selectSpace(id)
                return
            case .unavailable: return
            case .unhandled: break
            }
            switch command {
            case .dismissFeature:
                if canUseRecentTabShortcuts { recentTabs = RecentTabs() } else { library = nil }
            case .openRecentTab: selectRecentTab()
            case .newTab: present(.new)
            case .newFolder: showNewFolder()
            case .openLocation: present(.edit)
            case .closeTab: if let id = store.selectedTab?.id { store.close(id) }
            case .pinTab: if let id = store.selectedTab?.id { store.togglePin(id) }
            case .moveTabUp: store.moveSelectedTab(by: -1)
            case .moveTabDown: store.moveSelectedTab(by: 1)
            case .addSplit: present(.split)
            case .closeSplit: store.unsplitSelectedPane()
            case .recentTab, .previousRecentTab:
                recentTabs.advance(
                    in: store.workspace, selected: store.space.selectedTabID, backward: command == .previousRecentTab)
            case .reopenTab: reopenLastClosedTab()
            case .back: store.travelHistory(forward: false)
            case .forward: store.travelHistory(forward: true)
            case .reload: store.reloadSelectedPage()
            case .stop: store.stopPageLoading()
            case .find: findInSelectedPage()
            case .findNext, .findPrevious:
                guard let find = store.selectedPage?.view.findInteraction else { return }
                if !find.isFindNavigatorVisible {
                    findInSelectedPage()
                } else if let search = find.activeFindSession, search.resultCount > 0 {
                    if command == .findNext { find.findNext() } else { find.findPrevious() }
                }
            case .focusBrowserToolbar: focusBrowserToolbar()
            case .sidebar:
                if isCompact { setCompactSidebar(!compactSidebar) } else { sidebarVisible.toggle() }
            case .settings: showLibrary(.settings)
            case .history: showLibrary(.history)
            case .glance: store.openAuxiliary(mode: .glance)
            case .downloads: showLibrary(.downloads)
            case .zoomIn, .zoomOut, .resetZoom:
                guard let view = store.selectedPage?.view else { return }
                switch command {
                case .zoomIn: view.pageZoom = min(3, view.pageZoom + 0.1)
                case .zoomOut: view.pageZoom = max(0.5, view.pageZoom - 0.1)
                default: view.pageZoom = 1
                }
            default: break
            }
        }

        private var toolbarFocusCommands: [BrowserCommand] {
            [.sidebar, .back, .forward, store.pageState.reloadCommand, .openLocation, .focusBrowserToolbar]
                .filter(canPerformBrowserCommand)
        }

        private func focusBrowserToolbar() {
            if toolbarFocus.selection != nil {
                toolbarFocus.finish()
                return
            }
            guard let page = store.selectedPage, let view = page.view as? WebKitBrowserView,
                view.findInteraction?.isFindNavigatorVisible != true,
                view.prepareToolbarKeyboard()
            else { return }
            setBottomChrome(true)
            toolbarFocus.begin(page: page, commands: toolbarFocusCommands) { [weak store, weak page] in
                guard let store, let page else { return false }
                return store.selectedPage === page
            }
        }

        private var browserMenuContext: MobileBrowserMenuContext? {
            guard MobileBrowserMenu.isAvailable else { return nil }
            let shortcuts = store.browserShortcuts.filter(\.appearsInBrowserMenu)
            return MobileBrowserMenuContext(
                shortcuts: shortcuts, available: Set(shortcuts.map(\.command).filter(canPerformBrowserCommand)),
                pinTitle: pinActionTitle,
                keyboardShortcutsAvailable: canPerformBrowserCommand(.settings),
                openKeyboardShortcuts: showKeyboardShortcuts,
                perform: performBrowserCommand)
        }

        private var activeBrowserShortcuts: [MobileBrowserShortcut] {
            store.browserShortcuts.filter { !$0.bindings.isEmpty && canPerformBrowserCommand($0.command) }
        }

        private var browserKeyboardActions: some View {
            ForEach(activeBrowserShortcuts) { shortcut in
                ForEach(shortcut.bindings, id: \.self) { binding in
                    Button(shortcut.menuTitle) { performBrowserCommand(shortcut.command) }
                        .keyboardShortcut(binding.keyboardShortcut)
                }
            }
            .frame(width: 0, height: 0)
            .clipped()
            .accessibilityHidden(true)
        }

        private func findInSelectedPage() {
            guard folderFocusReturn == nil, workspacePanel == nil, let page = store.selectedPage,
                let view = page.view as? WebKitBrowserView
            else { return }
            if toolbarFocus.selection != nil { toolbarFocus.finish() }
            let revision = page.pageActionRevision
            view.presentFindNavigator(whileCurrent: { [weak store, weak page] in
                guard let store, let page else { return false }
                return store.selectedPage === page && page.pageActionRevision == revision
            })
        }

        private var sidebar: some View {
            BrowserSidebar(spacing: 6) {
                if showDock {
                    toolbar
                } else {
                    HStack {
                        Text(store.isPrivate ? "Private Browsing" : "Spaces").font(.headline)
                        Spacer()
                        Button {
                            setCompactSidebar(false)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(compactSidebar ? KeyboardShortcut(.escape, modifiers: []) : nil)
                        .accessibilityLabel("Close Sidebar")
                        .accessibilityFocused($drawerFocus, equals: .close)
                    }.padding(.horizontal, 8)
                    if compactSidebarKeyboard != nil, toolbarFocus.sidebarItem != nil {
                        toolbarKeyboardHelp
                    }
                }
            } space: {
                SidebarSpaces(workspace: { store.workspace }, pane: sidebarSpace)
            } status: {
                EmptyView()
            } preview: {
                EmptyView()
            } footer: {
                HStack(spacing: 4) {
                    control("Downloads", "arrow.down.circle") { showLibrary(.downloads) }
                    control("Archived Tabs", "archivebox") { showLibrary(.archive) }
                    if !store.isPrivate {
                        ScrollView(.horizontal) {
                            HStack(spacing: 4) {
                                ForEach(store.workspace.spaces) { space in
                                    SidebarSpaceButton(
                                        space: displayedSpaceIdentity(space), selected: space.id == store.space.id
                                    ) {
                                        store.selectSpace(space.id)
                                    }
                                    .contextMenu { spaceActions(space) }
                                    .modifier(spaceDropTarget(space))
                                    .id(space.id)
                                }
                            }.scrollTargetLayout()
                        }
                        .scrollIndicators(.hidden)
                        .frame(maxWidth: .infinity)
                        .onChange(of: store.space.id) { _, id in
                            footerSelection = id
                        }
                        .scrollPosition(id: $footerSelection, anchor: .center)
                        Menu {
                            Button("New Tab", systemImage: "plus") { present(.new) }
                            Button("New Space", systemImage: "square.stack.badge.plus") {
                                showWorkspacePanel(.form(.space))
                            }
                            Button("New Folder", systemImage: "folder.badge.plus") {
                                showWorkspacePanel(.form(.folder(store.space.id, nil)))
                            }
                            Button("New Profile", systemImage: "person.crop.circle.badge.plus") {
                                showWorkspacePanel(.form(.profile(nil)))
                            }
                            Button("Manage Spaces", systemImage: "square.stack") { showWorkspacePanel(.manager) }
                            Button("Media", systemImage: "photo.on.rectangle") { showLibrary(.media) }
                        } label: {
                            Image(systemName: "plus").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Spaces")
                    }
                }
            }
            .padding(8)
            .modifier(MobileWindowControlClearance())
            .background {
                Group {
                    if reduceTransparency {
                        Color(uiColor: .secondarySystemBackground)
                    } else {
                        Rectangle().fill(.regularMaterial)
                    }
                }
                .ignoresSafeArea(.container, edges: sidebarEdges)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .background {
                if compactSidebar, let keyboard = compactSidebarKeyboard, toolbarFocus.sidebarItem != nil {
                    CompactSidebarKeyReceiver { window in
                        compactSidebar && compactSidebarKeyboard === keyboard && keyboard.window === window
                            && isCurrentCompactSidebarKeyboard(keyboard) && toolbarFocus.sidebarItem != nil
                    } handle: { key in
                        handleToolbarKey(key)
                    } acquisitionFailed: {
                        if compactSidebarKeyboard === keyboard { cancelCompactSidebarKeyboard() }
                    }
                    .accessibilityHidden(true)
                }
            }
            .accessibilityAction(.escape) {
                if compactSidebar { setCompactSidebar(false) }
            }
        }

        private func sidebarSpace(_ space: AvenSpace) -> some View {
            VStack(spacing: 3) {
                if !store.isPrivate {
                    HStack(spacing: 4) {
                        SpaceHeader(space: displayedSpaceIdentity(space)) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                store.togglePinnedSection(space.id)
                            }
                        }
                        spaceMenu(space)
                    }
                }
                TouchWorkspaceRows(
                    store: store, space: space, manager: false, drag: $drag, actions: workspaceActions(),
                    keyboardItem: toolbarFocus.sidebarItem,
                    finishKeyboardFocus: {
                        cancelCompactSidebarKeyboard()
                        toolbarFocus.finish()
                    })
            }
        }

        private func spaceMenu(_ space: AvenSpace) -> some View {
            Menu {
                spaceActions(space)
            } label: {
                Image(systemName: "ellipsis").dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .accessibilityLabel("Space Settings")
        }

        @ViewBuilder private func spaceActions(_ space: AvenSpace) -> some View {
            Button("Edit Space", systemImage: "pencil") { editSpace(space.id) }
            Menu("Set Profile", systemImage: "person.crop.circle") {
                ForEach(store.workspace.profileMenuRows(inSpace: space.id)) { profile in
                    Button {
                        store.assignProfile(profile.id, to: space.id)
                    } label: {
                        Label(
                            profile.title,
                            systemImage: profile.selected ? "checkmark.circle.fill" : "person.crop.circle")
                    }
                }
                Button("New Profile", systemImage: "person.crop.circle.badge.plus") {
                    showWorkspacePanel(.form(.profile(space.id)))
                }
            }
            Button("New Folder", systemImage: "folder.badge.plus") {
                showWorkspacePanel(.form(.folder(space.id, nil)))
            }
            Menu("Export into Folder", systemImage: "tray.and.arrow.up") {
                ForEach(store.workspace.spaces.filter { $0.id != space.id }) { target in
                    Button(target.name) { store.exportSpace(space.id, to: target.id) }
                }
            }
            .disabled(!store.workspace.canExportSpace(space))
            if workspacePanel?.isManager != true {
                Button("Manage Spaces", systemImage: "square.stack") { showWorkspacePanel(.manager) }
            }
            Button("Delete Space", systemImage: "trash", role: .destructive) { store.deleteSpace(space.id) }
                .disabled(!store.workspace.canDeleteSpace)
        }

        private func spaceDropTarget(_ space: AvenSpace) -> TouchTabTarget {
            TouchTabTarget(
                drag: $drag,
                resolve: { id, _ in
                    let target = WorkspacePlacement(space: space.id)
                    return store.canPlace(id, at: target) ? (target, nil) : nil
                },
                commit: { id, target in store.placeTab(id, at: target, activate: true) },
                haptics: store.preferences.tabDragHaptics)
        }

        private func workspaceActions(fromManager: Bool = false) -> WorkspaceSidebarActions {
            WorkspaceSidebarActions(
                selectTab: { id in
                    store.selectTab(id)
                    setCompactSidebar(false)
                    workspacePanel = nil
                }, newTab: { present(.new) },
                renameTab: { showWorkspacePanel(.form(.tab($0)), returnToManager: fromManager) },
                editPinnedURL: { showWorkspacePanel(.form(.pinnedURL($0)), returnToManager: fromManager) },
                searchFolder: { showWorkspacePanel(.folderSearch($0, $1), returnToManager: fromManager) },
                editFolder: { showWorkspacePanel(.form(.folder($1, $0)), returnToManager: fromManager) },
                groupTabs: { showWorkspacePanel(.form(.group($0, $1)), returnToManager: fromManager) },
                clearTabs: { id in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { store.clearTabs(in: id) }
                })
        }

        @ViewBuilder private func workspacePanelView(_ panel: WorkspacePanel) -> some View {
            switch panel.content {
            case .manager:
                TouchSpaceManager(
                    store: store, drag: $drag, actions: workspaceActions(fromManager: true),
                    options: spaceMenu, edit: editSpace,
                    create: { showWorkspacePanel(.form(.space), returnToManager: true) },
                    close: { workspacePanel = nil })
            case .editSpace(let id):
                TouchSpaceEditor(
                    draft: $spaceDraft, automaticScheme: windowSceneScheme,
                    defaultOpacity: store.workspace.backgroundOpacity ?? Workspace.defaultBackgroundOpacity,
                    defaultGrain: store.workspace.preferences?.grain ?? 0,
                    save: {
                        store.editSpace(id, draft: spaceDraft)
                        closeWorkspacePanel(panel)
                    }, cancel: { closeWorkspacePanel(panel) })
            case .form(let request):
                TouchWorkspaceForm(store: store, request: request) { closeWorkspacePanel(panel) }
            case .folderSearch(let folder, let id):
                TouchFolderSearch(
                    folder: folder,
                    tabs: store.workspace.spaces.first { $0.id == id }.flatMap {
                        SidebarRows(space: $0, manager: true).folderTabs[folder.id]
                    } ?? [],
                    select: { id in
                        store.selectTab(id)
                        workspacePanel = nil
                    }, dismiss: { closeWorkspacePanel(panel) })
            }
        }

        private func editSpace(_ id: UUID) {
            guard let space = store.workspace.spaces.first(where: { $0.id == id }) else { return }
            let fromManager = workspacePanel?.isManager == true
            afterClosingSidebar {
                spaceDraft = SpaceEditorDraft(
                    name: space.name, symbol: space.symbol, tint: space.themeColor, theme: space.theme ?? .init())
                workspacePanel = WorkspacePanel(.editSpace(id), returnToManager: fromManager)
            }
        }

        private func showWorkspacePanel(_ content: WorkspacePanel.Content, returnToManager: Bool = false) {
            let shouldReturn = returnToManager || workspacePanel?.isManager == true
            afterClosingSidebar { workspacePanel = WorkspacePanel(content, returnToManager: shouldReturn) }
        }

        private func showNewFolder() {
            guard folderFocusReturn == nil else { return }
            let space = store.space.id
            guard let page = store.selectedPage, let view = page.view as? WebKitBrowserView else {
                showWorkspacePanel(.form(.folder(space, nil)))
                return
            }
            view.cancelFindEditor()
            let revision = page.pageActionRevision
            let pending = FolderFocusReturn()
            folderFocusReturn = pending
            view.preparePageEditorForSheet { [weak store, weak page, weak view] finish in
                guard folderFocusReturn?.id == pending.id else {
                    finish?(false)
                    return
                }
                guard let store, store.space.id == space, scenePhase == .active, !showsPresentation,
                    view?.findInteraction?.isFindNavigatorVisible != true
                else {
                    folderFocusReturn = nil
                    finish?(false)
                    return
                }
                if let finish, let page, store.selectedPage === page, page.pageActionRevision == revision {
                    folderFocusReturn?.finish = { [weak store, weak page] restore in
                        guard restore, let page, store?.selectedPage === page, page.pageActionRevision == revision
                        else {
                            finish(false)
                            return
                        }
                        finish(true)
                    }
                } else {
                    folderFocusReturn = nil
                    finish?(false)
                }
                showWorkspacePanel(.form(.folder(space, nil)))
            }
        }

        private func closeWorkspacePanel(_ panel: WorkspacePanel) {
            workspacePanel = panel.returnToManager ? WorkspacePanel(.manager) : nil
        }

        private func restoreFolderFocus() {
            guard workspacePanel == nil, folderFocusReturn?.finish != nil else { return }
            finishFolderFocus(restore: scenePhase == .active && !showsPresentation && privateIncomingPrompt == nil)
        }

        private func finishFolderFocus(restore: Bool) {
            let finish = folderFocusReturn?.finish
            folderFocusReturn = nil
            finish?(restore)
        }

        private var content: some View {
            GeometryReader { geometry in
                let bounds = CGRect(origin: .zero, size: geometry.size)
                let ids = store.space.visibleTabIDs
                let layout =
                    isCompact
                    ? SplitLayout.automatic(tileCount: ids.count, viewport: bounds.size) : store.space.splitLayout
                ZStack(alignment: .topLeading) {
                    if store.blockingPending && store.selectedPage == nil && !ids.isEmpty {
                        ProgressView("Preparing content blocking…")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if ids.isEmpty {
                        BrowserEmptyPage(isPrivate: store.isPrivate) { present(.new) }
                    } else {
                        BrowserPageGrid(order: ids, layout: ids.count > 1 ? layout : nil, bounds: bounds) { id, _ in
                            pane(id)
                        }
                    }
                }
            }
        }

        private func pane(_ id: UUID) -> some View {
            VStack(spacing: 0) {
                if store.space.visibleTabIDs.count > 1, let tab = store.tab(id) {
                    Button {
                        store.selectTab(id)
                    } label: {
                        Label(
                            tab.displayTitle,
                            systemImage: id == store.space.selectedTabID ? "circle.inset.filled" : "circle"
                        )
                        .font(.caption).lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(id == store.space.selectedTabID ? .isSelected : [])
                }
                if let page = store.page(id) {
                    let observesScroll = isCompact && store.space.selectedTabID == id && pageHost != nil
                    MobilePageView(
                        view: page.view,
                        hidesAccessibility: store.onboardingInProgress || (isCompact && compactSidebar),
                        chromeVisibility: observesScroll
                            ? { expanded in
                                if expanded || (!showsPresentation && toolbarFocus.selection == nil) {
                                    setBottomChrome(expanded)
                                }
                            } : nil,
                        browserShortcuts: webShortcuts(for: page),
                        toolbarKeyboard: toolbarKeyboard(for: page),
                        savedHistorySwipe: savedHistorySwipe(for: page),
                        browserCommand: { command in
                            guard store.selectedPage === page else { return }
                            performBrowserCommand(command)
                        },
                        select: {
                            if toolbarFocus.selection != nil { toolbarFocus.finish() }
                            if store.space.selectedTabID != id { store.selectTab(id) }
                        }
                    )
                    .id(ObjectIdentifier(page.view))
                    if let failure = page.failure {
                        HStack {
                            Text(failure).font(.footnote)
                            Button("Try Again") {
                                if let url = page.requestedURL ?? store.tab(id)?.url { page.load(url) }
                            }
                            .disabled(!store.allowsNetworkNavigation)
                        }.padding(8).background(.regularMaterial)
                    }
                }
            }
            .background(Color(uiColor: .systemBackground))
            .clipShape(.rect(cornerRadius: store.space.visibleTabIDs.count > 1 ? 10 : 0))
        }

        private func savedHistorySwipe(for page: WebKitPage) -> ((Bool) -> (() -> Void)?)? {
            guard store.selectedPage === page, page.canUseRestoredNavigationTrail, !store.isPrivate,
                scenePhase == .active, !showsPresentation,
                privateIncomingPrompt == nil, toolbarFocus.selection == nil
            else { return nil }
            return { [weak store, weak page] forward in
                guard let store, let page else { return nil }
                return store.savedHistoryStep(from: page, forward: forward, byGesture: true)
            }
        }

        private func toolbarKeyboard(for page: WebKitPage) -> WebKitBrowserView.ToolbarKeyboard? {
            guard store.selectedPage === page else { return nil }
            return WebKitBrowserView.ToolbarKeyboard { [weak store, weak page] in
                guard let store, let page, store.selectedPage === page else { return false }
                return toolbarFocus.isCurrentPage && scenePhase == .active && !showsPresentation
                    && privateIncomingPrompt == nil
            } usesVerticalArrows: {
                canFocusSidebarRows
            } handle: { key in
                handleToolbarKey(key)
            }
        }

        private func handleToolbarKey(_ key: WebKitBrowserView.ToolbarKey) {
            let items = sidebarKeyboardItems
            if let item = toolbarFocus.sidebarItem {
                guard let index = items.firstIndex(of: item),
                    showDock || (compactSidebar && compactSidebarKeyboard.map(isCurrentCompactSidebarKeyboard) == true)
                else {
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    return
                }
                switch key {
                case .up: toolbarFocus.sidebarItem = items[(index - 1 + items.count) % items.count]
                case .down: toolbarFocus.sidebarItem = items[(index + 1) % items.count]
                case .left, .right:
                    if compactSidebar { setCompactSidebar(false) } else { toolbarFocus.sidebarItem = nil }
                case .activate:
                    switch item {
                    case .folder(let id):
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                            store.toggleFolder(id, in: store.space.id)
                        }
                    case .tab(let id):
                        if compactSidebar {
                            setCompactSidebar(false, selectAfterClosing: id)
                        } else {
                            toolbarFocus.finish()
                            workspaceActions().selectTab(id)
                        }
                    default: break
                    }
                case .cancel:
                    if compactSidebar { setCompactSidebar(false) } else { toolbarFocus.finish() }
                }
                return
            }
            if key == .down, canFocusSidebarRows {
                let selected = store.space.activeSplit?.anchor ?? store.space.selectedTabID
                let tab = selected.map(TabStackItem.tab)
                let folder = selected.flatMap { store.tab($0)?.folderID }.map(TabStackItem.folder)
                guard let target = [tab, folder].compactMap({ $0 }).first(where: items.contains) ?? items.first
                else { return }
                if isCompact {
                    openKeyboardSidebar(on: target)
                } else {
                    sidebarVisible = true
                    toolbarFocus.sidebarItem = target
                }
                return
            }
            toolbarFocus.handle(key, rightToLeft: layoutDirection == .rightToLeft)
        }

        private func webShortcuts(for page: WebKitPage) -> [MobileBrowserShortcut] {
            guard store.selectedPage === page else { return [] }
            if canDismissTransferLibrary { return [.dismissPresentation] }
            if canUseRecentTabShortcuts {
                return [.dismissPresentation, .openRecentTab]
                    + activeBrowserShortcuts.filter { $0.defersToNativeKeyboard }
            }
            return showsPresentation ? [] : activeBrowserShortcuts
        }

        private func control(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
            BrowserIconButton(symbol: symbol, title: title, action: action)
        }

        private func present(_ item: Command) {
            afterClosingSidebar {
                store.error = nil
                command = item
            }
        }

        private func showKeyboardShortcuts() {
            guard canPerformBrowserCommand(.settings) else { return }
            showLibrary(.keyboardShortcuts)
        }

        private func showLibrary(_ item: Library) {
            afterClosingSidebar {
                downloadKeyboardDismissalBlocked = false
                mediaOpeningDocument =
                    item == .media
                    ? MobileMediaLibrary.OpeningDocument(tab: store.selectedTab, page: store.selectedPage) : nil
                library = item
            }
        }

        private func afterClosingSidebar(_ action: @escaping () -> Void) {
            setCompactSidebar(false, then: action)
        }

        private func setBottomChrome(_ expanded: Bool) {
            guard bottomChromeExpanded != expanded else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { bottomChromeExpanded = expanded }
        }

        private func openKeyboardSidebar(on target: TabStackItem) {
            guard compactSidebarKeyboard == nil, !showsPresentation, let page = store.selectedPage,
                let view = page.view as? WebKitBrowserView, let window = view.window
            else { return }
            let keyboard = CompactSidebarKeyboard(page: page, window: window, space: store.space.id)
            guard isCurrentCompactSidebarKeyboard(keyboard) else { return }
            compactSidebarKeyboard = keyboard
            view.preparePageEditorForSheet { [weak view] finish in
                guard compactSidebarKeyboard === keyboard else {
                    finish?(false)
                    return
                }
                guard !compactSidebar, toolbarFocus.selection == .sidebar, toolbarFocus.isCurrentPage,
                    isCurrentCompactSidebarKeyboard(keyboard), view?.window === keyboard.window,
                    view?.canMoveToolbarKeyboard == true, sidebarKeyboardItems.contains(target)
                else {
                    cancelCompactSidebarKeyboard()
                    finish?(false)
                    return
                }
                keyboard.finish = finish
                toolbarFocus.sidebarItem = target
                setCompactSidebar(true)
            }
        }

        private func isCurrentCompactSidebarKeyboard(_ keyboard: CompactSidebarKeyboard) -> Bool {
            guard isCompact, scenePhase == .active, !showsBrowserPanel, store.privateIncomingLink == nil,
                let window = keyboard.window, window.isKeyWindow,
                window.windowScene?.activationState == .foregroundActive,
                window.rootViewController?.presentedViewController == nil,
                let page = keyboard.page, store.selectedPage === page, page.pageActionRevision == keyboard.revision,
                store.space.id == keyboard.space, page.view.findInteraction?.isFindNavigatorVisible != true
            else { return false }
            return true
        }

        private func cancelCompactSidebarKeyboard() {
            guard let keyboard = compactSidebarKeyboard else { return }
            compactSidebarKeyboard = nil
            toolbarFocus.finish()
            keyboard.finish?(false)
        }

        private func setCompactSidebar(_ open: Bool, selectAfterClosing: UUID? = nil, then finish: (() -> Void)? = nil)
        {
            guard isCompact, open != compactSidebar else {
                if finish != nil { cancelCompactSidebarKeyboard() }
                finish?()
                return
            }
            let keyboard = compactSidebarKeyboard
            if open {
                (store.selectedPage?.view as? WebKitBrowserView)?.cancelFindEditor()
                if toolbarFocus.sidebarItem == nil || keyboard == nil {
                    cancelCompactSidebarKeyboard()
                    toolbarFocus.finish()
                    for id in store.space.visibleTabIDs { store.page(id)?.view.endEditing(true) }
                }
            } else if keyboard != nil {
                toolbarFocus.finish()
            }
            let motion: Animation? = reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.24)
            withAnimation(motion, completionCriteria: !open && keyboard != nil ? .removed : .logicallyComplete) {
                compactSidebar = open
            } completion: {
                guard compactSidebar == open else { return }
                if !open, let keyboard, compactSidebarKeyboard === keyboard {
                    compactSidebarKeyboard = nil
                    let current =
                        isCurrentCompactSidebarKeyboard(keyboard)
                        && keyboard.page?.view.window === keyboard.window
                    let target = selectAfterClosing
                    let eligible = current && (target.map { store.space.sidebarTabIDs.contains($0) } ?? true)
                    let switchingTabs = target != nil && target != store.space.selectedTabID
                    keyboard.finish?(eligible && !switchingTabs && finish == nil)
                    if eligible, switchingTabs, let target { store.selectTab(target) }
                }
                if let finish {
                    finish()
                } else {
                    drawerFocus = open ? .close : .open
                }
            }
        }

        private func read() {
            guard let id = store.space.selectedTabID, let page = store.selectedPage else { return }
            readerTask?.cancel()
            readerTask = Task {
                let result = await page.readerArticle(tabID: id)
                guard !Task.isCancelled, store.selectedPage === page else { return }
                if let result { article = result } else { store.error = "Reader isn’t available for this page." }
            }
        }
    }

    struct MobilePageView: UIViewRepresentable {
        let view: WKWebView
        let hidesAccessibility: Bool
        let chromeVisibility: ((Bool) -> Void)?
        var browserShortcuts: [MobileBrowserShortcut] = []
        var toolbarKeyboard: WebKitBrowserView.ToolbarKeyboard? = nil
        var savedHistorySwipe: ((Bool) -> (() -> Void)?)? = nil
        var browserCommand: ((BrowserCommand) -> Void)? = nil
        let select: () -> Void

        func makeCoordinator() -> TapObserver { TapObserver() }

        func makeUIView(context: Context) -> PageHost {
            PageHost(page: view, observer: context.coordinator)
        }

        func updateUIView(_ host: PageHost, context: Context) {
            host.update(self)
        }

        static func dismantleUIView(_ host: PageHost, coordinator: TapObserver) {
            host.tearDown()
        }

        final class PageHost: UIView, UIGestureRecognizerDelegate {
            // A snapshot can detach the view without ending its presentation.
            private final class Attachment {
                weak var host: PageHost?
                var sessionID: String?
                var requested = 0
                var granted = 0
            }

            private static let attachments = NSMapTable<WKWebView, Attachment>(
                keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory)

            let page: WKWebView
            private let observer: TapObserver
            private let attachment: Attachment
            private let request: Int
            private let preview = UIImageView()
            private var presentation: MobilePageView?
            private var retired = false
            private var hidesPage = false
            private var revision = 0
            private var savedHistoryStep: (direction: CGFloat, finish: () -> Void)?
            private lazy var historyPan: UIPanGestureRecognizer = {
                let recognizer = UIPanGestureRecognizer(target: self, action: #selector(travelSavedHistory(_:)))
                recognizer.delegate = self
                recognizer.maximumNumberOfTouches = 1
                recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
                recognizer.cancelsTouchesInView = false
                return recognizer
            }()

            init(page: WKWebView, observer: TapObserver) {
                self.page = page
                self.observer = observer
                attachment = Self.attachments.object(forKey: page) ?? Attachment()
                Self.attachments.setObject(attachment, forKey: page)
                attachment.requested += 1
                request = attachment.requested
                super.init(frame: .zero)
                clipsToBounds = true
                preview.contentMode = .topLeft
                preview.clipsToBounds = true
                preview.isAccessibilityElement = false
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError() }

            private var ownsPage: Bool {
                attachment.host === self && attachment.granted == request
            }

            private var ownsPageInWindow: Bool {
                guard let session = window?.windowScene?.session else { return false }
                return !retired && ownsPage && attachment.sessionID == session.persistentIdentifier
            }

            private var routesPageInput: Bool {
                ownsPageInWindow && !hidesPage && page.superview === self
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                guard !retired else { return }
                guard let sessionID = window?.windowScene?.session.persistentIdentifier else {
                    if ownsPage {
                        revision += 1
                        detachInput()
                    }
                    return
                }
                if ownsPage {
                    guard attachment.sessionID == sessionID else {
                        tearDown()
                        return
                    }
                } else {
                    guard request > attachment.granted,
                        attachment.host == nil || attachment.sessionID == sessionID
                    else { return }
                    attachment.host?.tearDown()
                    guard attachment.host == nil, request > attachment.granted else { return }
                    attachment.host = self
                    attachment.sessionID = sessionID
                    attachment.granted = request
                }
                if hidesPage {
                    snapshotPage()
                } else {
                    installPage()
                }
                applyPresentation()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                if ownsPageInWindow, page.superview === self { page.frame = bounds }
                preview.frame = bounds
            }

            func update(_ presentation: MobilePageView) {
                guard !retired else { return }
                self.presentation = presentation
                applyPresentation()
            }

            private func applyPresentation() {
                guard ownsPageInWindow, let presentation else { return }
                hideAccessibility(presentation.hidesAccessibility)
                guard routesPageInput else {
                    detachInput()
                    return
                }
                if observer.recognizer.view !== page { page.addGestureRecognizer(observer.recognizer) }
                if presentation.savedHistorySwipe != nil {
                    if historyPan.view == nil { addGestureRecognizer(historyPan) }
                } else {
                    detachHistorySwipe()
                }
                if let browser = page as? WebKitBrowserView {
                    if !presentation.browserShortcuts.isEmpty, presentation.browserCommand != nil {
                        browser.bindBrowserCommands(
                            to: observer, shortcuts: presentation.browserShortcuts,
                            toolbarKeyboard: presentation.toolbarKeyboard.map { _ in
                                WebKitBrowserView.ToolbarKeyboard { [weak self] in
                                    guard let self, routesPageInput else { return false }
                                    return self.presentation?.toolbarKeyboard?.isEnabled == true
                                } usesVerticalArrows: { [weak self] in
                                    self?.presentation?.toolbarKeyboard?.usesVerticalArrows() == true
                                } handle: { [weak self] key in
                                    guard let self, routesPageInput else { return }
                                    self.presentation?.toolbarKeyboard?.handle(key)
                                }
                            }
                        ) { [weak self] command in
                            guard let self, routesPageInput else { return }
                            self.presentation?.browserCommand?(command)
                        }
                    } else {
                        browser.unbindBrowserCommands(from: observer)
                    }
                }
                if presentation.chromeVisibility != nil {
                    observer.chrome.attach(to: page) { [weak self] expanded in
                        guard let self, routesPageInput else { return }
                        self.presentation?.chromeVisibility?(expanded)
                    }
                } else {
                    observer.chrome.detach()
                }
                observer.select = { [weak self] in
                    guard let self, routesPageInput else { return }
                    self.presentation?.select()
                }
            }

            private func hideAccessibility(_ hide: Bool) {
                guard hidesPage != hide else { return }
                hidesPage = hide
                revision += 1
                accessibilityElementsHidden = hide
                page.accessibilityElementsHidden = hide
                isUserInteractionEnabled = !hide
                if hide {
                    snapshotPage()
                } else {
                    installPage()
                    preview.removeFromSuperview()
                    preview.image = nil
                }
            }

            private func snapshotPage() {
                guard page.superview === self else { return }
                // Keep the same live view outside the remote accessibility hierarchy while covered.
                let captured = revision
                page.takeSnapshot(with: nil) { [weak self] image, _ in
                    guard let self, ownsPageInWindow, captured == revision, page.superview === self else { return }
                    preview.image = image
                    preview.backgroundColor = page.underPageBackgroundColor
                    preview.frame = bounds
                    addSubview(preview)
                    page.removeFromSuperview()
                }
            }

            private var routesSavedHistorySwipe: Bool {
                guard routesPageInput, window?.isKeyWindow == true,
                    window?.windowScene?.activationState == .foregroundActive, presentation?.savedHistorySwipe != nil,
                    page.findInteraction?.isFindNavigatorVisible != true
                else { return false }
                let scroll = page.scrollView
                let inset = scroll.adjustedContentInset
                return !scroll.isScrollEnabled
                    || scroll.contentSize.width + inset.left + inset.right <= scroll.bounds.width + 1
            }

            func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
                guard routesSavedHistorySwipe else { return false }
                let x = touch.location(in: self).x
                let edge: CGFloat = 24
                guard bounds.width > edge * 2, x <= bounds.minX + edge || x >= bounds.maxX - edge else { return false }
                let fromLeft = x <= bounds.minX + edge
                let forward = fromLeft == (effectiveUserInterfaceLayoutDirection == .rightToLeft)
                guard let finish = presentation?.savedHistorySwipe?(forward) else { return false }
                savedHistoryStep = (fromLeft ? 1 : -1, finish)
                return true
            }

            override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
                guard gestureRecognizer === historyPan else {
                    return super.gestureRecognizerShouldBegin(gestureRecognizer)
                }
                guard routesSavedHistorySwipe, let step = savedHistoryStep else { return false }
                let velocity = historyPan.velocity(in: self)
                return velocity.x * step.direction > abs(velocity.y) * 1.5
            }

            func gestureRecognizer(
                _ gestureRecognizer: UIGestureRecognizer,
                shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
            ) -> Bool {
                otherGestureRecognizer === page.scrollView.panGestureRecognizer
            }

            @objc private func travelSavedHistory(_ gesture: UIPanGestureRecognizer) {
                switch gesture.state {
                case .ended:
                    defer { savedHistoryStep = nil }
                    guard routesSavedHistorySwipe, let step = savedHistoryStep else { return }
                    let translation = gesture.translation(in: self)
                    let distance = translation.x * step.direction
                    if distance >= 64, distance > abs(translation.y) * 1.5 { step.finish() }
                case .cancelled, .failed:
                    savedHistoryStep = nil
                default:
                    break
                }
            }

            private func detachHistorySwipe() {
                if historyPan.view === self { removeGestureRecognizer(historyPan) }
                savedHistoryStep = nil
            }

            private func detachInput() {
                detachHistorySwipe()
                (page as? WebKitBrowserView)?.unbindBrowserCommands(from: observer)
                if observer.recognizer.view === page { page.removeGestureRecognizer(observer.recognizer) }
                observer.chrome.detach()
                observer.select = nil
            }

            func tearDown() {
                guard !retired else { return }
                retired = true
                presentation = nil
                guard ownsPage else { return }
                revision += 1
                detachInput()
                if page.superview === self { page.removeFromSuperview() }
                page.accessibilityElementsHidden = false
                preview.removeFromSuperview()
                preview.image = nil
                attachment.host = nil
                attachment.sessionID = nil
            }

            private func installPage() {
                guard ownsPageInWindow else { return }
                if page.superview !== self { addSubview(page) }
                page.frame = bounds
            }
        }

        final class TapObserver: NSObject, UIGestureRecognizerDelegate {
            let chrome = WebKitScrollChromeObserver()
            var select: (() -> Void)?
            lazy var recognizer: UITapGestureRecognizer = {
                let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped))
                recognizer.cancelsTouchesInView = false
                recognizer.delegate = self
                return recognizer
            }()

            @objc private func tapped() { select?() }

            func gestureRecognizer(
                _ gestureRecognizer: UIGestureRecognizer,
                shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
            ) -> Bool { true }
        }
    }
    extension ShortcutBinding {
        var keyboardShortcut: KeyboardShortcut? {
            guard let key = key.first else { return nil }
            let flags = UIKeyModifierFlags(rawValue: Int(modifiers))
            var modifiers: EventModifiers = []
            if flags.contains(.command) { modifiers.insert(.command) }
            if flags.contains(.shift) { modifiers.insert(.shift) }
            if flags.contains(.alternate) { modifiers.insert(.option) }
            if flags.contains(.control) { modifiers.insert(.control) }
            return KeyboardShortcut(KeyEquivalent(key), modifiers: modifiers)
        }
    }

    private struct BrowserWindowAppearance: UIViewRepresentable {
        @Binding var systemScheme: ColorScheme?
        let browserScheme: ColorScheme?

        func makeUIView(context: Context) -> Observer { Observer() }

        func updateUIView(_ view: Observer, context: Context) {
            view.systemScheme = $systemScheme
            view.setBrowserStyle(UIUserInterfaceStyle(browserScheme))
        }

        final class Observer: UIView {
            var systemScheme: Binding<ColorScheme?>?
            private var browserStyle: UIUserInterfaceStyle = .unspecified
            private weak var scene: UIWindowScene?
            private var observation: (any UITraitChangeRegistration)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                applyBrowserStyle()
                let nextScene = window?.windowScene
                guard scene !== nextScene else { return }
                if let observation { scene?.unregisterForTraitChanges(observation) }
                scene = nextScene
                // The browser window can override its appearance while the scene follows the device.
                observation = nextScene?.registerForTraitChanges([UITraitUserInterfaceStyle.self]) {
                    [weak self] (_: UIWindowScene, _) in
                    self?.updateScheme()
                }
                updateScheme()
            }

            func setBrowserStyle(_ style: UIUserInterfaceStyle) {
                guard browserStyle != style else { return }
                browserStyle = style
                applyBrowserStyle()
            }

            private func applyBrowserStyle() {
                Task { @MainActor [weak self] in
                    guard let self, let window, window.overrideUserInterfaceStyle != browserStyle else { return }
                    window.overrideUserInterfaceStyle = browserStyle
                }
            }

            private func updateScheme() {
                Task { @MainActor [weak self] in
                    guard let self, let systemScheme, let scene,
                        let current = ColorScheme(scene.traitCollection.userInterfaceStyle),
                        systemScheme.wrappedValue != current
                    else { return }
                    systemScheme.wrappedValue = current
                }
            }
        }
    }
#endif
