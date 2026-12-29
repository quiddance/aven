import AppKit
import AvenBridge
import AvenKit
import SwiftUI

struct SpaceEditorPresentation {
    let spaceID: UUID
    let kind: SpaceSheet
    let holdsSidebar: Bool

    init(spaceID: UUID, kind: SpaceSheet, pinned: Bool, revealed: Bool) {
        self.spaceID = spaceID
        self.kind = kind
        // The sidebar menu can finish tracking before its theme action arrives.
        holdsSidebar = !pinned && (revealed || kind == .theme)
    }
}

struct PageNavigationControls<Content: View>: View {
    @ObservedObject var store: AvenStore
    let content: (MenuPageState) -> Content

    var body: some View {
        let load = store.selectedPageLoad
        let _ = load?.loading
        let _ = load?.canGoBack
        let _ = load?.canGoForward
        content(MenuPageState(page: store.selectedPage))
    }
}

private struct DeveloperNavigationObserver: View {
    @ObservedObject var store: AvenStore
    let cancelStaleCapture: () -> Void

    var body: some View {
        let _ = store.selectedPageLoad?.committedURL
        Color.clear.onChange(of: store.selectedPage?.committedURL) { cancelStaleCapture() }
    }
}

struct AvenView: View {
    static let minimumWindowSize = NSSize(width: 560, height: 520)
    static let privateWindowColor = NSColor(srgbRed: 0.018, green: 0.024, blue: 0.033, alpha: 1)

    @ObservedObject var store: AvenStore
    @ObservedObject private var mediaLibrary: MediaLibrary
    var glances: GlanceCoordinator? = nil
    private let updates: BrowserUpdates?
    private let restartToUpdate: () -> Void
    private let promptWindow: () -> NSWindow?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var tabDrag: TabDragSession
    @StateObject private var linkHoverPreview: LinkHoverPreview
    @StateObject private var developerCapture = DeveloperCapture()
    @StateObject private var spaceSwipe = SidebarSwipeSession()
    @State private var sidebarScrollPositions = SidebarScrollPositions()
    @State private var sidebarWidth: CGFloat = 320
    @State private var libraryWidth: CGFloat = 420
    @State private var quickViewPresented = false
    @State private var availableWidth: CGFloat = 1240
    @State private var dragBounds = CGRect.zero
    @State private var fullScreen = false
    @State private var developerHeaderInset: CGFloat = 0
    @State private var resizeStart: CGFloat?
    @State private var resizeHovered = false
    @State private var creation: SpaceEditRequest?
    @State private var activeSpaceEditor: SpaceEditorPresentation?
    private var editingSpace: UUID? { activeSpaceEditor?.spaceID }
    @State private var spaceDraft = SpaceEditorDraft()
    @State private var tabEdit: TabEditRequest?
    @State private var downloadHover = DownloadHover()
    @State private var sidebarHovered = false
    @State private var sidebarSlide = SidebarSlide.idle
    @State private var sidebarControlsHovered = false
    @State private var sidebarControlsHeld = false
    @State private var sidebarHoverTask: Task<Void, Never>?
    @State private var sidebarDropID = UUID()
    @State private var sidebarRevealedForDrag = false
    @State private var popoverPresented = false
    @State private var playbackPrompt: PlaybackOption?
    @State private var revealingPlayback = false
    @State private var sidebarPresentations = Set<ObjectIdentifier>()
    @State private var privateSpacePresentation: UUID?

    init(
        store: AvenStore, glances: GlanceCoordinator? = nil, drag: TabDragSession? = nil,
        updates: BrowserUpdates? = nil, restartToUpdate: @escaping () -> Void = {},
        hoverPreview: LinkHoverPreview? = nil,
        promptWindow: @escaping () -> NSWindow? = { NSApp.keyWindow }
    ) {
        self.store = store
        mediaLibrary = store.mediaLibrary
        self.glances = glances
        self.updates = updates
        self.restartToUpdate = restartToUpdate
        self.promptWindow = promptWindow
        _tabDrag = StateObject(wrappedValue: drag ?? TabDragSession())
        _linkHoverPreview = StateObject(
            wrappedValue: hoverPreview ?? LinkHoverPreview(store: store))
    }

    private var panelPosition: SidebarPosition { store.librarySection == nil ? store.sidebarPosition : .left }
    private var sidebarEdge: Edge { panelPosition == .left ? .leading : .trailing }
    private var sidebarAlignment: Alignment { panelPosition == .left ? .leading : .trailing }
    private var sidebarSymbol: String { store.sidebarPosition == .left ? "sidebar.left" : "sidebar.right" }
    private var leadingPaneDeveloperMode: Bool {
        store.visibleTabIDs.first.map { store.developerMode(for: $0) } ?? false
    }
    private var sidebarTransition: AnyTransition { reduceMotion ? .opacity : .move(edge: sidebarEdge) }
    private var previewingTheme: Bool { editingSpace == store.space.id }
    private var activeTheme: SpaceTheme? { previewingTheme ? spaceDraft.theme : store.space.theme }
    private var activeTint: String? { previewingTheme ? spaceDraft.tint : store.space.themeColor }
    private var browserScheme: ColorScheme {
        store.isPrivate ? .dark : activeTheme?.appearance.colorScheme ?? colorScheme
    }
    private var browserAccent: Color {
        .spaceAccent(gradient: activeTheme?.gradient, tint: activeTint, scheme: browserScheme)
    }
    private var sidebarAnimation: Animation? {
        reduceMotion ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.26)
    }
    private var permissionRequest: AVPermissionRequest? {
        guard store.librarySection == nil, !store.commandBarPresented, !quickViewPresented,
            store.recentTabIDs.isEmpty
        else { return nil }
        return store.selectedPage?.permissionRequest
    }
    private var sidebarRevealed: Bool {
        store.sidebarRevealed || activeSpaceEditor?.holdsSidebar == true
            || permissionRequest?.quiet == false || privateSpacePresentation == store.space.id
    }
    private var panelPinned: Bool { store.sidebarVisible || store.librarySection != nil }
    private var linkHoverEnabled: Bool {
        store.librarySection == nil && !store.commandBarPresented && glances?.quickView == nil
            && !store.onboardingPresented && store.recentTabIDs.isEmpty && tabDrag.tabID == nil
            && !store.selectingPageContent
            && editingSpace == nil && creation == nil && tabEdit == nil && !popoverPresented && mediaLibrary.preview == nil
    }
    static func toastInset(windowWidth: CGFloat, panelWidth: CGFloat) -> CGFloat {
        // Keep 320 points for two lines of text and controls, plus the two outer margins.
        min(panelWidth + 6, max(0, windowWidth - 360))
    }

    private var panelWidth: CGFloat {
        guard let section = store.librarySection else { return sidebarWidth }
        return libraryPanelWidth(section)
    }
    private func libraryPanelWidth(_ section: LibrarySection) -> CGFloat {
        if section == .folios { return min(340, max(240, availableWidth * 0.32)) }
        if section.sharesPage { return min(libraryWidth, max(240, availableWidth - 286)) }
        if section == .spaces { return max(0, availableWidth - 6) }
        let limit = max(360, availableWidth - 280)
        return min(limit, 540)
    }
    private var sidebarSwipeEnabled: Bool {
        store.librarySection != .folios && (store.hasSpaceSidebar || store.librarySection != nil)
            && !store.commandBarPresented && !quickViewPresented
            && !store.onboardingPresented && store.recentTabIDs.isEmpty && tabDrag.tabID == nil
            && !store.selectingPageContent && editingSpace == nil && creation == nil && tabEdit == nil
            && !popoverPresented && mediaLibrary.preview == nil && !downloadHover.isPresented && resizeStart == nil
            && sidebarPresentations.isEmpty && (store.librarySection != nil || store.sidebarVisible || sidebarRevealed)
    }
    private var sidebarBackground: some View {
        (browserScheme == .dark ? Color.black : Color.white).opacity(quickViewPresented ? 0 : 0.35)
            .animation(reduceMotion ? nil : .timingCurve(0.22, 1, 0.36, 1, duration: 0.24), value: quickViewPresented)
            .animation(
                reduceMotion || previewingTheme ? nil : .timingCurve(0.32, 0.72, 0, 1, duration: 0.24),
                value: browserScheme)
    }

    @ViewBuilder private var windowBackground: some View {
        if store.isPrivate {
            Color(nsColor: Self.privateWindowColor).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            BrowserBackground(
                opacity: activeTheme?.opacity ?? store.backgroundOpacity,
                themeColor: activeTint,
                grain: activeTheme?.grain ?? store.preferences.grain, gradient: activeTheme?.gradient,
                previewingTheme: previewingTheme)
        }
    }

    private var commandBarOverlay: some View {
        let presented = store.commandBarPresented
        let entrance: AnyTransition = reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6))
        return ZStack {
            if presented {
                Color.black.opacity(0.12)
                    .contentShape(Rectangle())
                    .onTapGesture { store.commandBarPresented = false }
                    .transition(.opacity)
                CommandBar(
                    store: store, controller: { promptWindow()?.windowController as? AvenWindowController },
                    edit: { beginTab($0, inSpace: store.space.id) }
                )
                .id([store.space.id, store.commandProfileID, store.selectedTab?.id])
                .transition(.asymmetric(insertion: entrance, removal: .opacity))
            }
        }
        .animation(.timingCurve(0.22, 1, 0.36, 1, duration: presented ? 0.15 : 0.09), value: presented)
        .allowsHitTesting(presented)
        .accessibilityHidden(!presented)
    }

    var body: some View {
        ZStack(alignment: .top) {
            windowBackground
                // A Space can be deleted or protected while the sidebar is absent.
                .onReceive(store.$workspace) { spaceSwipe.paneCache.prune($0.spaces) }
            HStack(spacing: 0) {
                if !store.sidebarVisible {
                    // Reserve page space for Downloads and Media even when the sidebar is hidden.
                    Color.clear.modifier(drawerTransition(.reservation)).allowsHitTesting(false)
                } else if panelPosition == .left {
                    sidebarPanel.transition(sidebarTransition)
                }
                libraryContent
                    .modifier(QuickViewSource(presented: mediaLibrary.preview != nil))
                    .animation(
                        reduceMotion || (mediaLibrary.preview == nil && !mediaLibrary.previewDismissalAnimated)
                            ? nil : QuickViewLayout.animation, value: mediaLibrary.preview != nil)
                if store.sidebarVisible && panelPosition == .right { sidebarPanel.transition(sidebarTransition) }
            }
            // Spaces collapses the page and reserves no sidebar width in overlay mode.
            // Keep the overlay anchored to the window even when both children are zero-width.
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(sidebarAnimation, value: panelPinned)
            .overlay(alignment: sidebarAlignment) {
                if !store.sidebarVisible && (store.librarySection != nil || !store.commandBarPresented) {
                    ZStack(alignment: sidebarAlignment) {
                        if store.librarySection == nil {
                            WindowHoverRegion(
                                region: .sidebar(store.sidebarPosition), holdUntilMovement: store.sidebarRevealed
                            ) {
                                sidebarHovered = $0
                                scheduleSidebarReveal()
                            }
                            .frame(width: sidebarRevealed ? panelWidth + 6 : 8)
                            .frame(maxHeight: .infinity)
                            .transaction { $0.animation = nil }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                        let shown = store.librarySection != nil || sidebarRevealed
                        if shown || (sidebarSlide != .idle && !store.isSpaceLocked(store.space.id)) {
                            sidebarPanel.background(windowBackground)
                                .shadow(
                                    color: .black.opacity(0.24), radius: 16, x: store.sidebarPosition == .left ? 6 : -6
                                )
                                .modifier(
                                    SidebarSlideSurface(
                                        shown: shown, edge: sidebarEdge, width: panelWidth + 6, phase: $sidebarSlide)
                                )
                                .transition(sidebarTransition)
                        }
                    }
                }
            }
            .animation(sidebarAnimation, value: store.librarySection)
            .overlay(alignment: .topLeading) {
                if store.sidebarPosition == .right && store.librarySection == nil {
                    WindowControlsPanel(
                        background: windowBackground.overlay(sidebarBackground),
                        compact: store.findPresented || leadingPaneDeveloperMode
                            || (store.space.activeSplit == nil && store.readerArticle?.tabID == store.selectedTab?.id
                                && store.readerArticle != nil)
                    )
                    .padding(.trailing, store.sidebarShown || sidebarRevealed ? panelWidth + 6 : 0)
                    .animation(sidebarAnimation, value: store.sidebarShown || sidebarRevealed)
                }
            }
            commandBarOverlay
            TabSwitcherLayer(store: store)
        }
        .allowsHitTesting(editingSpace == nil && mediaLibrary.preview == nil)
        .accessibilityHidden(editingSpace != nil || mediaLibrary.preview != nil)
        .overlay { MediaPreview(store: store).id(mediaLibrary.previewResetID) }
        .overlay { TabDragOverlay(store: store) }
        .onAppear {
            fullScreen = promptWindow()?.styleMask.contains(.fullScreen) == true
            tabDrag.detachSplit = { [weak store] in store?.unsplitTab($0) }
            tabDrag.joinSplit = { [weak store] tab, plan in
                guard let store, store.space.split(containing: tab) == nil else { return }
                let existing = store.space.split(containing: plan.anchor)?.tabIDs ?? [plan.anchor]
                guard existing == plan.ids.filter({ $0 != tab }) else { return }
                store.applySplit(plan.ids, layout: plan.layout, focus: tab, beside: plan.anchor)
            }
            tabDrag.placeSplit = { [weak store] tab, preview in
                store?.applySplit(preview.ids, layout: preview.layout, focus: tab)
            }
            tabDrag.hapticFeedback = { [weak store] in
                guard store?.preferences.tabDragHaptics == true else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if note.object as? NSWindow === promptWindow() { fullScreen = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if note.object as? NSWindow === promptWindow() { fullScreen = false }
        }
        .environment(\.quickViewCoordinator, glances)
        .onPreferenceChange(QuickViewPresentedKey.self) { quickViewPresented = $0 }
        .onPreferenceChange(PrivateSpacePresentationKey.self) { privateSpacePresentation = $0 }
        .ignoresSafeArea()
        .frame(minWidth: Self.minimumWindowSize.width, minHeight: Self.minimumWindowSize.height)
        .background(
            GeometryReader { geometry in
                let frame = geometry.frame(in: .global)
                Color.clear.onAppear {
                    availableWidth = frame.width; dragBounds = frame
                    registerSidebarDrop(frame)
                }
                .onChange(of: frame) { _, frame in
                    availableWidth = frame.width; dragBounds = frame
                    registerSidebarDrop(frame)
                }
            }
        )
        .overlay(alignment: .bottom) {
            let inset = panelPinned ? Self.toastInset(windowWidth: availableWidth, panelWidth: panelWidth) : 0
            ToastView(store: store).padding(.horizontal, 20).padding(.bottom, 22)
                .padding(.leading, panelPosition == .left ? inset : 0)
                .padding(.trailing, panelPosition == .right ? inset : 0)
                .animation(sidebarAnimation, value: panelPinned)
                .allowsHitTesting(store.toast != nil)
        }
        .background { playbackSuggestions }
        .avenPopoverHost(
            enabled: editingSpace == nil && !store.commandBarPresented && store.recentTabIDs.isEmpty
        ) { presented in
            popoverPresented = presented
            if presented {
                cancelSidebarHover()
                if sidebarControlsHovered { sidebarControlsHeld = true }
            } else {
                if sidebarPresentations.isEmpty { sidebarControlsHeld = false }
                scheduleSidebarReveal()
            }
        }
        .overlay { spaceEditor }
        .environmentObject(tabDrag)
        .environment(\.colorScheme, browserScheme)
        .tint(browserAccent)
        .alert(
            "Aven",
            isPresented: Binding(
                get: { store.error != nil && !store.settingsWindowVisible && !store.onboardingPresented },
                set: { if !$0 { store.error = nil } })
        ) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
        .sheet(item: $store.historyProfile) { profile in
            ProfileHistorySheet(store: store, profiles: store.localProfiles, profile: profile)
        }
        .sheet(item: $tabEdit) { TabEditor(edit: $0.edit, store: store, spaceID: $0.spaceID) }
        .onChange(of: store.privateSpaces.revision) {
            if store.isSpaceLocked(store.space.id) { sidebarSlide = .idle }
            tabDrag.cancel()
            linkHoverPreview.reset()
            cancelStaleDeveloperCapture()
            if let request = tabEdit, store.isSpaceLocked(request.spaceID) { tabEdit = nil }
            if let request = creation, request.kind != .protection, request.kind != .space,
                store.isSpaceLocked(request.spaceID)
            {
                creation = nil
            }
            if let id = editingSpace, store.isSpaceLocked(id) { closeSpaceEditor() }
        }
        .modifier(SpaceCreationPresentation(request: $creation, store: store))
        .onChange(of: tabDrag.splitPreview) {
            if tabDrag.splitPreview != nil { store.previewSplitTab(tabDrag.tabID) }
        }
        .onChange(of: tabDrag.tabID) {
            if tabDrag.tabID == nil {
                store.previewSplitTab(nil)
                sidebarRevealedForDrag = false
                scheduleSidebarReveal()
            } else {
                cancelSidebarHover()
            }
        }
        .onReceive(tabDrag.pointer.$location) { point in
            guard tabDrag.tabID != nil, tabDrag.isSplitSource, !store.sidebarVisible,
                store.librarySection == nil, !store.commandBarPresented
            else { return }
            let frame = WindowHoverRegion.sidebarDragFrame(
                in: dragBounds, position: store.sidebarPosition, width: panelWidth + 6,
                revealed: store.sidebarRevealed)
            let reveal = frame.contains(point)
            if reveal { sidebarRevealedForDrag = true }
            if sidebarRevealedForDrag && store.sidebarRevealed != reveal {
                cancelSidebarHover()
                withAnimation(sidebarAnimation) { store.setSidebarRevealed(reveal) }
                if reveal {
                    registerSidebarDrop(
                        WindowHoverRegion.sidebarDragFrame(
                            in: dragBounds, position: store.sidebarPosition, width: panelWidth + 6, revealed: true))
                } else {
                    tabDrag.remove(sidebarDropID)
                }
            }
        }
        .onChange(of: store.sidebarVisible) {
            resetSidebarHover(); tabDrag.cancel()
        }
        .onChange(of: store.sidebarPosition) {
            resetSidebarHover(); tabDrag.cancel()
        }
        .onChange(of: store.sidebarShown) {
            if !store.sidebarShown {
                playbackPrompt = nil
                downloadHover = DownloadHover()
            }
        }
        .onChange(of: store.librarySection) {
            if store.librarySection != nil { downloadHover = DownloadHover() }
            if spaceSwipe.swipe?.finished == false { spaceSwipe.cancel() }
            // A swipe back explicitly reveals the browser sidebar after leaving Library.
            if store.librarySection == nil && store.sidebarRevealed {
                cancelSidebarHover()
                sidebarHovered = true
            } else {
                resetSidebarHover()
            }
            tabDrag.cancel()
        }
        .onChange(of: store.presentationWorkspace.selectedSpaceID) {
            if store.isSpaceLocked(store.space.id) { sidebarSlide = .idle }
            tabDrag.cancel()
            closeSpaceEditor()
        }
        .onChange(of: editingSpace) { if editingSpace == nil { scheduleSidebarReveal() } }
        .onChange(of: store.commandBarPresented) { _, presented in
            if presented {
                resetSidebarHover()
            } else {
                store.selectedPage?.focus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            resetSidebarHover(); tabDrag.cancel(); store.finishRecentTabs(commit: false)
            closeSpaceEditor()
        }
        .onChange(of: store.requestedEditor) {
            if let request = store.requestedEditor {
                let kinds: [BrowserCommand: SpaceSheet] = [
                    .newFolder: .folder, .newSpace: .space, .newProfile: .profile, .editSpace: .edit,
                ]
                if let kind = kinds[request] { begin(kind) }; store.requestedEditor = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) {
            holdSidebar($0, presented: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) {
            holdSidebar($0, presented: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSControl.textDidEndEditingNotification)) { _ in
            scheduleSidebarReveal()
        }
        .onDisappear {
            cancelSidebarHover(); tabDrag.cancel(); tabDrag.hapticFeedback = nil
            tabDrag.detachSplit = nil
            tabDrag.joinSplit = nil
            tabDrag.placeSplit = nil
            store.previewSplitTab(nil)
        }
    }

    private var spaceEditor: some View {
        let spaceID = editingSpace.flatMap { id in store.presentationWorkspace.spaces.contains { $0.id == id } ? id : nil }
        return AvenPopoverPresentation(item: spaceID, identity: \.self) { editingSpace in
            GeometryReader { geometry in
                let width: CGFloat = 354
                let besideSidebar = store.librarySection == nil && (store.sidebarVisible || sidebarRevealed)
                let preferredInset = besideSidebar ? sidebarWidth + 14 : 12
                let inset = min(preferredInset, max(12, geometry.size.width - width - 12))
                let scheme = spaceDraft.theme.appearance.colorScheme ?? colorScheme
                SpaceEditor(
                    draft: $spaceDraft, defaultOpacity: store.backgroundOpacity, defaultGrain: store.preferences.grain,
                    initialSection: activeSpaceEditor?.kind == .theme ? .theme : .identity,
                    focusName: activeSpaceEditor?.kind == .rename,
                    dismiss: closeSpaceEditor
                )
                .frame(width: width)
                .environment(\.colorScheme, scheme)
                .tint(Color.spaceAccent(gradient: spaceDraft.theme.gradient, tint: spaceDraft.tint, scheme: scheme))
                .padding(panelPosition == .left ? .leading : .trailing, inset)
                .padding(.bottom, 14)
                .frame(
                    maxWidth: .infinity, maxHeight: .infinity,
                    alignment: panelPosition == .left ? .bottomLeading : .bottomTrailing)
            }
            .task(id: spaceDraft) {
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled, self.editingSpace == editingSpace else { return }
                persistSpaceEdits(editingSpace)
            }
        }
    }

    private func persistSpaceEdits(_ id: UUID) {
        guard let space = store.presentationWorkspace.spaces.first(where: { $0.id == id }) else { return }
        store.editSpace(
            id, name: spaceDraft.nameForCommit(fallback: space.name), symbol: spaceDraft.symbol,
            themeColor: spaceDraft.tint, theme: spaceDraft.theme)
    }

    private func closeSpaceEditor() {
        guard let editingSpace else { return }
        persistSpaceEdits(editingSpace)
        activeSpaceEditor = nil
    }

    private func drawerTransition(_ layer: DrawerTransition.Layer) -> DrawerTransition {
        DrawerTransition(
            progress: spaceSwipe.progress, swipe: spaceSwipe.swipe, section: store.librarySection, layer: layer,
            sidebarWidth: sidebarWidth + 6, drawerWidth: libraryPanelWidth(store.librarySection ?? .downloads) + 6)
    }

    private var sidebarPanel: some View {
        let swipe = spaceSwipe.swipe
        let drawer = store.librarySection ?? (swipe?.previewingDownloads == true ? .downloads : nil)
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .leading) {
                // Keep the sidebar ready behind Downloads so the first back
                // sample does not have to reconstruct every tab and pin.
                if store.librarySection == nil || store.librarySection == .downloads || swipe?.librarySection != nil {
                    sidebar.frame(width: sidebarWidth + 6)
                        .modifier(drawerTransition(.sidebar))
                        .disabled(store.librarySection != nil)
                        .allowsHitTesting(store.librarySection == nil)
                        .accessibilityHidden(store.librarySection != nil)
                        .transition(.opacity)
                }
                if let section = drawer {
                    LibraryView(
                        store: store, section: section, editSpace: begin, editTab: beginTab,
                        removeSpace: confirmSpaceDeletion
                    )
                    .frame(width: libraryPanelWidth(section) + 6)
                    .modifier(drawerTransition(.drawer))
                    .allowsHitTesting(store.librarySection != nil)
                    .accessibilityHidden(store.librarySection == nil)
                    .transition(.opacity)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .clipped()
            if panelPosition == .left && (panelPinned || sidebarRevealed) {
                WindowControls().frame(width: 71, height: 28).padding(.leading, 6).padding(.top, 12)
            }
        }.modifier(drawerTransition(.panel)).background(sidebarBackground)
            .background(alignment: .topLeading) {
                SidebarSwipeRegion(store: store, session: spaceSwipe, enabled: sidebarSwipeEnabled)
                    .padding(.bottom, store.librarySection == nil ? 52 : 0)
                    .accessibilityHidden(true)
            }
            .background {
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear.onAppear { registerSidebarDrop(frame) }
                        .onChange(of: frame) { registerSidebarDrop(frame) }
                        .onChange(of: sidebarRevealed) { registerSidebarDrop(frame) }
                }
            }
            .overlay(alignment: panelPosition == .left ? .trailing : .leading) { sidebarResizeHandle }
            .contentShape(Rectangle())
            .onHover { sidebarControlsHovered = $0 }
            .onDisappear {
                sidebarControlsHovered = false; sidebarControlsHeld = false
                tabDrag.remove(sidebarDropID)
            }
            .environment(\.sidebarControlsVisible, sidebarControlsHovered || sidebarControlsHeld)
            .accessibilityElement(children: .contain).accessibilityLabel("Sidebar")
    }

    private func confirmSpaceDeletion(_ space: AvenSpace) {
        AvenPrompt(
            title: "Delete “\(space.name)”?",
            message:
                "This removes its folders, tabs, pins, and Traffic Control rules. Your profiles and browsing data will stay.",
            accept: "Delete Space", destructive: true
        ).confirm(in: promptWindow()) { store.deleteSpace(space.id) }
    }

    private func registerSidebarDrop(_ frame: CGRect) {
        guard panelPinned || sidebarRevealed else { tabDrag.remove(sidebarDropID); return }
        // The slide transition must not expose the content target beneath the sidebar.
        let bounds =
            dragBounds.isEmpty
            ? frame
            : WindowHoverRegion.sidebarDragFrame(
                in: dragBounds, position: panelPosition, width: panelWidth + 6, revealed: true)
        tabDrag.register(
            sidebarDropID, frame: bounds, priority: -1, isSidebar: true,
            accepts: { [weak tabDrag, weak store] id, _ in
                guard tabDrag?.isSplitSource == true, let store else { return false }
                return store.canPlaceSidebarTabs([id], in: .tabs, inSpace: store.space.id)
            }
        ) { [weak store] id, _ in store?.placeTab(id, in: .tabs) }
    }

    private var resizeLabel: String {
        switch store.librarySection {
        case .downloads: "Downloads Panel Width"
        case .media: "Media Panel Width"
        default: "Sidebar Width"
        }
    }

    private var sidebarResizeHandle: some View {
        let highlighted = (resizeHovered || resizeStart != nil) && store.browsingContentVisible
        return Rectangle().fill(.primary.opacity(highlighted ? 0.14 : 0)).frame(width: 6).contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: highlighted)
            .onHover(perform: hoverResizeHandle)
            .gesture(
                DragGesture(coordinateSpace: .global).onChanged { value in
                    cancelSidebarHover()
                    let resizingLibrary = store.librarySection?.sharesPage == true
                    let start = resizeStart ?? (resizingLibrary ? libraryWidth : sidebarWidth)
                    if resizeStart == nil { resizeStart = start }
                    let delta = panelPosition == .left ? value.translation.width : -value.translation.width
                    if resizingLibrary {
                        libraryWidth = min(560, max(280, start + delta))
                    } else {
                        sidebarWidth = min(480, max(256, start + delta))
                    }
                }.onEnded { _ in
                    resizeStart = nil; scheduleSidebarReveal()
                }
            )
            .onDisappear {
                hoverResizeHandle(false); resizeStart = nil
            }
            .allowsHitTesting(store.browsingContentVisible)
            .accessibilityLabel(resizeLabel)
            .accessibilityAdjustableAction { direction in
                let delta: CGFloat = direction == .increment ? 20 : -20
                if store.librarySection?.sharesPage == true {
                    libraryWidth = min(560, max(280, libraryWidth + delta))
                } else {
                    sidebarWidth = min(480, max(256, sidebarWidth + delta))
                }
            }
    }

    private func hoverResizeHandle(_ inside: Bool) {
        guard resizeHovered != inside else { return }
        resizeHovered = inside
        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }

    @ViewBuilder private var playbackSuggestions: some View {
        if !store.isPrivate {
            PlaybackSuggestionObserver(
                store: store, profiles: store.localProfiles, vpn: store.spaceVPN, prompt: $playbackPrompt,
                available: store.librarySection == nil && !store.commandBarPresented && !quickViewPresented
                    && !store.onboardingPresented && store.recentTabIDs.isEmpty && tabDrag.tabID == nil
                    && !store.selectingPageContent && store.readerArticle == nil && editingSpace == nil
                    && creation == nil && tabEdit == nil && mediaLibrary.preview == nil && permissionRequest == nil
                    && !downloadHover.isPresented && resizeStart == nil && sidebarPresentations.isEmpty
                    && spaceSwipe.swipe == nil && store.error == nil && store.historyProfile == nil,
                popoverPresented: popoverPresented, present: presentPlayback
            )
            .onChange(of: playbackPrompt) { _, request in
                if request == nil { scheduleSidebarReveal() }
            }
        }
    }

    private func presentPlayback(_ option: PlaybackOption) {
        guard !popoverPresented, promptWindow()?.isKeyWindow == true, store.canSwitch(option) else { return }
        cancelSidebarHover()
        store.acknowledgePlayback(option)
        var request = option
        request.automaticPrompt = true
        playbackPrompt = request
        guard !panelPinned, !sidebarRevealed else { return }
        revealingPlayback = true
        withAnimation(SidebarSlideSurface.animation(reduceMotion: reduceMotion), completionCriteria: .removed) {
            store.setSidebarRevealed(true)
        } completion: {
            revealingPlayback = false
        }
    }

    private func cancelSidebarHover() {
        sidebarHoverTask?.cancel()
        sidebarSlide.cancelPreparation()
    }

    private func scheduleSidebarReveal() {
        cancelSidebarHover()
        guard !store.sidebarVisible, resizeStart == nil, tabDrag.tabID == nil, editingSpace == nil,
            spaceSwipe.swipe == nil
        else { return }
        let inside = sidebarHovered
        guard inside || (!popoverPresented && playbackPrompt == nil && sidebarPresentations.isEmpty) else { return }
        sidebarHoverTask = Task { @MainActor in
            let deadline = ContinuousClock.now + .milliseconds(inside ? 100 : 220)
            if inside && !sidebarRevealed && !store.isSpaceLocked(store.space.id) {
                // Ignore brief crossings. Layout and restore the list before starting the spring.
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                if !store.isSpaceLocked(store.space.id) { sidebarSlide.prepare() }
            }
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, editingSpace == nil else { return }
            if !inside, let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.isFieldEditor { return }
            if store.isSpaceLocked(store.space.id) || (inside && sidebarSlide == .idle) {
                // Keep locked Spaces on direct transitions. Never pre-mount their authentication UI.
                sidebarSlide = .idle
                withAnimation(SidebarSlideSurface.animation(reduceMotion: reduceMotion)) {
                    store.setSidebarRevealed(inside)
                }
            } else if inside {
                store.setSidebarRevealed(true)
                sidebarSlide = .idle
            } else if store.sidebarRevealed {
                sidebarSlide = .departing(UUID())
                store.setSidebarRevealed(false)
            }
        }
    }

    private func resetSidebarHover() {
        playbackPrompt = nil
        cancelSidebarHover()
        sidebarHovered = false
        sidebarSlide = .idle
        store.setSidebarRevealed(false)
    }

    private func holdSidebar(_ notification: Notification, presented: Bool) {
        guard let object = notification.object as AnyObject? else { return }
        let id = ObjectIdentifier(object)
        if presented {
            if sidebarControlsHovered { sidebarControlsHeld = true }
            sidebarPresentations.insert(id); cancelSidebarHover()
        } else {
            sidebarPresentations.remove(id); scheduleSidebarReveal()
            if !popoverPresented, sidebarPresentations.isEmpty { sidebarControlsHeld = false }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if store.sidebarPosition == .left { Color.clear.frame(width: 71, height: 28) }
                    sidebarToggle
                    if store.isSpaceLocked(store.space.id) {
                        Spacer(minLength: 0)
                    } else {
                        ExtensionToolbar(store: store, permissionPending: permissionRequest != nil)
                            .id(store.selectedPage?.identifier)
                            .id(store.selectedProfileID)
                            .id(store.space.id)
                    }
                    PageNavigationControls(store: store) { state in
                        HStack(spacing: 4) {
                            icon(
                                "arrow.left", help: store.shortcutHelp("Back", .back),
                                disabled: !store.canGoBack, header: true
                            ) { store.performCommand(.back) }
                            icon(
                                "arrow.right", help: store.shortcutHelp("Forward", .forward),
                                disabled: !state.canGoForward, header: true
                            ) { store.performCommand(.forward) }
                            icon(
                                state.loading ? "xmark" : "arrow.clockwise",
                                help: store.shortcutHelp(
                                    state.loading ? "Stop Loading" : "Reload", state.reloadCommand),
                                header: true
                            ) {
                                store.performCommand(MenuPageState(page: store.selectedPage).reloadCommand)
                            }
                        }
                    }
                }.frame(height: 44).padding(.top, 4).padding(.horizontal, 6)

                if !store.isSpaceLocked(store.space.id) {
                    AddressBar(
                        store: store, permissionRequest: permissionRequest,
                        playback: revealingPlayback ? .constant(nil) : $playbackPrompt
                    ).padding(.horizontal, 6)
                }
            }

            SpacePaneHost(
                session: spaceSwipe, store: store, positions: sidebarScrollPositions, appearance: colorScheme,
                content: SidebarSpaces(store: store, swipeSession: spaceSwipe, pane: sidebarSpace)
                    .environmentObject(tabDrag).tint(browserAccent)
                    .padding(.top, 8)
            )
            .padding(.top, -8)
            sidebarBottomRows()
        }
        .padding(.bottom, 52)  // Reserve the footer and its spacing beneath the preview.
        .background {
            Color.clear.contentShape(Rectangle())
                .onTapGesture(perform: store.clearTabSelection)
                .accessibilityHidden(true)
        }
        .contextMenu {
            if store.hasSpaceSidebar {
                SpaceActions(store: store, space: store.space, edit: begin, remove: confirmSpaceDeletion)
            }
        }
        .overlay(alignment: .bottom) {
            if downloadHover.isPresented {
                VStack(spacing: 0) {
                    RecentDownloads(store: store, downloads: store.downloads)
                        .onHover { downloadHover.overList = $0 }
                    Color.clear.frame(height: 48).allowsHitTesting(false)
                }.background(alignment: .bottom) {
                    let surface: Color = browserScheme == .dark ? .black : .white
                    LinearGradient(
                        stops: [
                            .init(color: surface.opacity(0), location: 0),
                            .init(color: surface.opacity(0.90), location: 0.16),
                            .init(color: surface.opacity(0.96), location: 1),
                        ], startPoint: .top, endPoint: .bottom
                    ).allowsHitTesting(false)
                }.transition(.opacity.combined(with: .offset(y: 10)))
            }
        }
        .overlay(alignment: .bottom) { sidebarFooter }
        .task(id: downloadHover.pending) {
            guard let change = downloadHover.pending else { return }
            try? await Task.sleep(for: .milliseconds(change == .show ? 240 : 180))
            guard !Task.isCancelled, downloadHover.pending == change else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                downloadHover.isPresented = change == .show
            }
        }
        .onDisappear { downloadHover = DownloadHover() }
        .onChange(of: spaceSwipe.swipe != nil) { scheduleSidebarReveal() }
    }

    private func displayedSpace(_ saved: AvenSpace) -> AvenSpace {
        if store.isSpaceLocked(saved.id), let current = store.presentationWorkspace.spaces.first(where: { $0.id == saved.id }) {
            return current
        }
        var space = saved
        if store.showingReleaseNotes && space.id == store.space.id { space.selectedTabID = nil }
        if saved.id == editingSpace {
            if !spaceDraft.trimmedName.isEmpty { space.name = spaceDraft.trimmedName }
            space.symbol = spaceDraft.symbol
        }
        return space
    }

    @ViewBuilder private func sidebarSpace(_ saved: AvenSpace) -> some View {
        let space = displayedSpace(saved)
        if store.isSpaceLocked(space.id) {
            if panelPinned || sidebarRevealed {
                PrivateSpaceLockView(store: store, spaceID: space.id).id(space.id)
            }
        } else {
            sidebarSpaceContents(space)
        }
    }

    private func sidebarSpaceContents(_ space: AvenSpace) -> some View {
        VStack(spacing: 8) {
            #if AVEN_FOLIO_SHARING
                if space.id == store.space.id && CollectionSharing.source(store) != nil {
                    Button("Add to Aven…") { CollectionSharing.add(store) }
                }
            #endif
            if store.hasSpaceSidebar {
                EssentialsGrid(store: store, space: space, edit: { beginTab($0, inSpace: space.id) })
                    .padding(.horizontal, 8)
            }
            VStack(spacing: 3) {
                Group {
                    if !store.hasSpaceSidebar {
                        Label(store.isPrivate ? "Private Browsing" : "Tabs", avenSymbol: store.isPrivate ? "eye.slash.fill" : "square.on.square")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 28)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        HStack(spacing: 4) {
                            SpaceHeader(space: space) {
                                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                                    store.togglePinnedSection(inSpace: space.id)
                                }
                            }
                            SpaceVPNMark(vpn: store.spaceVPN, space: space.id) { begin(.vpn, inSpace: space.id) }
                            SpaceMenu(store: store, space: space, edit: begin, remove: confirmSpaceDeletion)
                        }
                    }
                }.padding(.horizontal, 8).padding(.top, 14)

                TabList(
                    store: store, space: space, scrollPositions: sidebarScrollPositions,
                    edit: { beginTab($0, inSpace: space.id) })
            }
        }
    }

    private func selectSidebarSpace(_ id: UUID) {
        spaceSwipe.select(id, store: store, reduceMotion: reduceMotion)
    }

    @ViewBuilder func sidebarBottomRows(defaults: UserDefaults = .standard) -> some View {
        let captures = store.deviceCaptures
        if !captures.isEmpty || !store.mediaTabs.isEmpty {
            SidebarMediaControls(store: store, captures: captures).padding(.horizontal, 8)
        }
        if let updates {
            SidebarUpdateBadge(updates: updates, restart: restartToUpdate).padding(.horizontal, 8)
        }
        SidebarFeedback(store: store, defaults: defaults) {
            FeedbackSheet.present(in: promptWindow(), store: store)
        }
    }

    var sidebarFooter: some View {
        SidebarFooter(spaces: store.hasSpaceSidebar ? store.presentationWorkspace.spaces : [], selection: store.space.id) {
            if store.sidebarPosition == .left { downloadsButton } else { addMenu }
        } spaceButton: { saved in
            let space = displayedSpace(saved)
            Button {
                selectSidebarSpace(space.id)
            } label: {
                SpaceIcon(symbol: space.symbol).font(.system(size: 13))
                    .foregroundStyle(space.id == store.space.id ? .primary : .secondary)
                    .frame(width: 28, height: 28)
                    .background(
                        Color.primary.opacity(space.id == store.space.id ? 0.10 : 0),
                        in: RoundedRectangle(cornerRadius: 7)
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if space.protection != nil {
                            Image(
                                avenSymbol:
                                    store.isSpaceLocked(space.id) ? "lock.fill" : "lock.open.fill", size: 7,
                                weight: .semibold
                            ).accessibilityHidden(true)
                        }
                    }
            }.buttonStyle(AvenButtonStyle(layout: .icon(28))).help(space.name).accessibilityLabel(
                "Space \(space.name)"
                    + (space.protection == nil
                        ? "" : store.isSpaceLocked(space.id) ? ", private, locked" : ", private, unlocked")
            )
            .overlay {
                SpaceButtonPress { selectSidebarSpace(space.id) }
                    .accessibilityHidden(true)
            }
            .contextMenu { SpaceActions(store: store, space: space, edit: begin, remove: confirmSpaceDeletion) }
        } trailing: {
            if store.sidebarPosition == .left { addMenu } else { downloadsButton }
        }
    }

    private var downloadsButton: some View {
        DownloadButton(store: store, downloads: store.downloads, previewVisible: downloadHover.isPresented) {
            downloadHover = DownloadHover()
            LibraryView.openDownloads(store, reduceMotion: reduceMotion)
        }.onHover { downloadHover.overButton = $0 }
    }

    @ViewBuilder private var addMenu: some View {
        if !store.hasSpaceSidebar {
            icon("plus", help: store.shortcutHelp("New Tab", .newTab)) { store.showCommandBar() }
        } else {
            Menu {
                Button("New Tab") { store.showCommandBar() }
                Button("New Folder…") { begin(.folder) }
                Button("Live Folders…") { begin(.liveFolders) }
                Button("New Space…") { begin(.space) }
                Button("New Profile…") { begin(.profile) }
            } label: {
                Image(avenSymbol: "plus", size: 15)
            }
            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(AvenButtonStyle(layout: .icon(28)))
            .help("Create New")
            .accessibilityLabel("Create New")
        }
    }

    private var sidebarToggle: some View {
        icon(
            sidebarSymbol,
            help: store.shortcutHelp(store.sidebarVisible ? "Hide Sidebar" : "Keep Sidebar Open", .sidebar),
            header: true
        ) { store.toggleSidebar() }
    }

    private var content: some View {
        ExtensionPanelLayout(store: store) { webContent }
            .onChange(of: store.selectedTab?.id) { cancelStaleDeveloperCapture() }
            #if AVEN_FOLIO_SHARING
                .onChange(of: store.selectedTab?.url) { old, url in
                    if url?.fragment == "add", old == CollectionSharing.source(store) { CollectionSharing.add(store) }
                }
            #endif
            .background {
                DeveloperNavigationObserver(store: store, cancelStaleCapture: cancelStaleDeveloperCapture)
            }
            .onChange(of: store.developerMode) { if !store.developerMode { cancelDeveloperCapture() } }
            .onChange(of: store.librarySection) { cancelDeveloperCapture() }
            .onChange(of: store.readerArticle?.tabID) { cancelStaleDeveloperCapture() }
            .onChange(of: store.commandBarPresented) { if store.commandBarPresented { cancelDeveloperCapture() } }
            .onChange(of: quickViewPresented) { if quickViewPresented { cancelDeveloperCapture() } }
    }

    private func cancelDeveloperCapture() {
        if store.selectingScreenshotRegion { store.selectingScreenshotRegion = false }
        store.sitePicker = nil
        developerCapture.cancel()
    }

    private func cancelStaleDeveloperCapture() {
        if !developerCapture.matches(store: store) { cancelDeveloperCapture() }
    }

    private var webContent: some View {
        ZStack(alignment: store.sidebarPosition == .left ? .topLeading : .topTrailing) {
            if store.isSpaceLocked(store.space.id), store.browsingContentVisible {
                PrivateSpaceLockedContent(store: store)
            } else if store.showingReleaseNotes, let release = store.releaseNotes {
                WhatsNewView(release: release, accent: browserAccent) { url in
                    store.navigate(url.absoluteString)
                }
            } else if store.selectedTab != nil {
                SplitBoard(
                    store: store, acceptsDrop: !quickViewPresented && !store.selectingPageContent,
                    developerCapture: developerCapture, cornerRadius: fullScreen ? 0 : BrowserShape.cornerRadius)
            } else {
                BrowserEmptyState(
                    preview: store.engine == nil, isPrivate: store.isPrivate,
                    newTabTitle: store.shortcutHelp("Search or enter a URL", .newTab)
                ) {
                    store.showCommandBar()
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if store.selectedTab == nil, store.spaceVPN.available, !store.commandBarPresented {
                VPNButton(store: store, vpn: store.spaceVPN).padding(16)
            }
            if store.findPresented {
                PageFindBar(store: store).padding(.top, developerHeaderInset)
            }
        }
        .onPreferenceChange(DeveloperHeaderHeightKey.self) { developerHeaderInset = $0.values.max() ?? 0 }
    }

    private var libraryContent: some View {
        ZStack {
            Group {
                if let glances {
                    QuickViewHost(
                        coordinator: glances, sourceID: store.selectedTab?.id, covered: mediaLibrary.preview != nil
                    ) { content }
                } else {
                    content
                }
            }.modifier(drawerTransition(.page))
                .animation(nil, value: store.selectedTab?.id)
                .animation(nil, value: store.space.id)
                .allowsHitTesting(store.browsingContentVisible)
                .accessibilityHidden(!store.browsingContentVisible)
            if let section = store.librarySection {
                if section == .folios, let library = store.folios {
                    FolioPane(store: store, library: library, id: store.selectedFolioID, tabID: nil)
                        .padding(.leading, store.sidebarVisible ? 0 : libraryPanelWidth(section) + 6)
                        .modifier(drawerTransition(.drawer))
                        .transition(.identity)
                } else if section == .archived {
                    AvenUnavailableView(
                        "Archived Tabs", avenSymbol: "archivebox",
                        description: Text("Select a tab to return to browsing.")
                    )
                    .padding(.leading, store.sidebarVisible ? 0 : libraryPanelWidth(section) + 6)
                    .modifier(drawerTransition(.drawer))
                }
            }
        }
        .overlay {
            GeometryReader { geometry in
                AvenPopoverPresentation(item: linkHoverEnabled ? linkHoverPreview.preview : nil, identity: \.id) {
                    LinkHoverPreviewCard(preview: $0, area: geometry.size)
                }
            }.allowsHitTesting(false)
        }
        .frame(width: store.librarySection == .spaces ? 0 : nil)
        .clipped()
        .onAppear { linkHoverPreview.attach(to: promptWindow()) }
        .onDisappear { linkHoverPreview.detach() }
        .onChange(of: linkHoverEnabled, initial: true) { linkHoverPreview.setEnabled(linkHoverEnabled) }
        .onChange(of: store.visibleTabIDs) { linkHoverPreview.reset() }
        .onChange(of: store.readerArticle?.tabID) { linkHoverPreview.reset() }
        .onChange(of: store.sidebarPosition) { linkHoverPreview.reset() }
        .onChange(of: store.preferences.quickViewHoverModifier) { linkHoverPreview.reset() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            if note.object as? NSWindow === promptWindow() { linkHoverPreview.reset() }
        }
    }

    private func icon(
        _ name: String, help: String, disabled: Bool = false, header: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(avenSymbol: name, size: header ? 16 : 12, weight: .medium)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(28), hoverOpacity: header ? 0.12 : 0.08))
        .foregroundStyle(.secondary)
        .opacity(disabled ? 0.42 : 1)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private func begin(_ kind: SpaceSheet, inSpace id: UUID) {
        if [.edit, .icon, .rename, .theme].contains(kind) {
            guard !store.isSpaceLocked(id),
                let space = store.presentationWorkspace.spaces.first(where: { $0.id == id })
            else { return }
            cancelSidebarHover()
            spaceDraft = SpaceEditorDraft(
                name: space.name, symbol: space.symbol, tint: space.themeColor, theme: space.theme ?? SpaceTheme())
            activeSpaceEditor = SpaceEditorPresentation(
                spaceID: id, kind: kind, pinned: panelPinned, revealed: sidebarRevealed)
        } else {
            creation = SpaceEditRequest(kind: kind, spaceID: id)
        }
    }
    private func begin(_ kind: SpaceSheet) { begin(kind, inSpace: store.space.id) }
    private func beginTab(_ edit: TabEdit, inSpace id: UUID) { tabEdit = TabEditRequest(edit: edit, spaceID: id) }
}

struct BrowserEmptyState: View {
    let preview: Bool
    let isPrivate: Bool
    let newTabTitle: String
    let openNewTab: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            if preview || isPrivate {
                Image(avenSymbol: "globe", size: 30, weight: .ultraLight).foregroundStyle(.tertiary)
            } else {
                PaperPlaneIllustration().padding(.horizontal, 12)
            }
            if preview {
                Text("Interface preview").font(.system(size: 16, weight: .medium))
                Text("Chromium is not connected in this preview.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Text(isPrivate ? "Private Browsing" : "A little room to explore.")
                    .font(.system(size: 17, weight: .medium))
                if isPrivate {
                    Text("Cookies and browsing activity are cleared when this window closes.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 12)
                }
                Button(newTabTitle, action: openNewTab)
                    .buttonStyle(AvenButtonStyle()).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
