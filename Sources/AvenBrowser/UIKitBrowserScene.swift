#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    public struct UIKitBrowserScene: View {
        @StateObject private var store = WebKitWorkspace()
        @Environment(\.dynamicTypeSize) private var typeSize
        @Environment(\.horizontalSizeClass) private var sizeClass
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        @State private var sidebarVisible = true
        @State private var compactSidebar = false
        @State private var afterSidebar: (() -> Void)?
        @State private var command: Command?
        @State private var library: Library?
        @State private var editor: Editor?
        @State private var name = ""
        @State private var article: ReaderArticle?
        @State private var readerTask: Task<Void, Never>?

        public init() {}

        private enum Command: String, Identifiable {
            case edit, new, split
            var id: Self { self }
        }

        private enum Library: String, Identifiable {
            case downloads, archive
            var id: Self { self }
        }

        private enum Editor: String {
            case space = "New Space"
            case profile = "New Profile"
        }

        private var isCompact: Bool { sizeClass == .compact }
        private var showDock: Bool { !isCompact && sidebarVisible }

        public var body: some View {
            BrowserSurface(sidebarPosition: showDock ? .left : nil, spacing: 6) {
                let hue = store.space.theme?.gradient?.hue ?? 0.61
                Color(hue: hue, saturation: 0.38, brightness: 0.53).opacity(store.isPrivate ? 0 : 0.12)
                    .ignoresSafeArea()
            } sidebar: {
                sidebar.frame(width: 300)
            } pages: {
                VStack(spacing: 6) {
                    if !showDock { toolbar }
                    if store.isPrivate && store.selectedTab != nil {
                        Label("Private Browsing", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                    }
                    content
                        .overlay(alignment: .top) {
                            if let page = store.selectedPage, page.view.isLoading {
                                PageProgress(progress: page.view.estimatedProgress)
                            }
                        }
                }
            } columns: { columns in
                columns.padding(6)
            } panels: {
            }
            .preferredColorScheme(store.isPrivate ? .dark : nil)
            .sheet(
                isPresented: $compactSidebar,
                onDismiss: {
                    let action = afterSidebar
                    afterSidebar = nil
                    action?()
                }
            ) {
                sidebar.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
            }
            .sheet(item: $command) { item in
                CommandBar(
                    context: .init(
                        space: store.space, profile: store.commandProfileID(editingCurrent: item == .edit),
                        selectedTab: store.selectedTab, visibleTabIDs: store.space.visibleTabIDs,
                        isPrivate: store.isPrivate,
                        editingCurrent: item == .edit, addingSplit: item == .split,
                        providers: store.commandProviders(editingCurrent: item == .edit),
                        archive: store.isPrivate ? [] : store.workspace.archivedTabs ?? []),
                    resolve: { store.resolve($0, editingCurrent: item == .edit) },
                    consume: { submission in
                        switch submission {
                        case .none: return nil
                        case .navigate(let text, let split):
                            guard store.submit(text, newTab: item != .edit, split: split) else { return store.error }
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
                    })
            }
            .sheet(item: $library) { item in
                NavigationStack {
                    Group {
                        switch item {
                        case .downloads: MobileDownloads(downloads: store.downloads)
                        case .archive: archive
                        }
                    }
                    .navigationTitle(item == .downloads ? "Downloads" : "Archived Tabs")
                    .toolbar { Button("Done") { library = nil } }
                }
            }
            .sheet(isPresented: Binding(get: { article != nil }, set: { if !$0 { article = nil } })) {
                if let article { MobileReader(article: article) { self.article = nil } }
            }
            .alert(
                editor?.rawValue ?? "", isPresented: Binding(get: { editor != nil }, set: { if !$0 { editor = nil } })
            ) {
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Create") {
                    if editor == .space { store.addSpace(name) } else { store.addProfile(name) }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .alert(
                "Aven",
                isPresented: Binding(
                    get: { store.error != nil && command == nil },
                    set: { if !$0 { store.error = nil } }
                )
            ) {
                Button("OK") { store.error = nil }
            } message: {
                Text(store.error ?? "")
            }
            .background {
                if !compactSidebar, command == nil, library == nil, editor == nil, article == nil,
                    store.error == nil, let request = store.dialog
                {
                    MobilePageDialog(request: request, finish: store.dismissDialog).id(request.id)
                }
            }
        }

        private var toolbar: some View {
            let wrapAddress = showDock || typeSize.isAccessibilitySize
            return VStack(spacing: 3) {
                HStack(spacing: 0) {
                    control("Sidebar", "sidebar.left") {
                        if isCompact { compactSidebar.toggle() } else { sidebarVisible.toggle() }
                    }
                    BrowserNavigation(
                        state: store.pageState, engineHasPage: store.selectedPage != nil,
                        back: { store.selectedPage?.view.goBack() },
                        forward: { store.selectedPage?.view.goForward() },
                        reload: {
                            guard let view = store.selectedPage?.view else { return }
                            if view.isLoading { view.stopLoading() } else { view.reload() }
                        })
                    if wrapAddress { Spacer(minLength: 0) } else { address }
                    pageActions
                }
                if wrapAddress { address }
            }
        }

        private var address: some View {
            BrowserAddress(
                address: store.selectedTab.map { CommandBarResult.displayAddress($0.url) },
                insecure: store.selectedTab?.url.scheme?.lowercased() == "http",
                edit: { present(.edit) }
            ) { EmptyView() }
        }

        private var pageActions: some View {
            Menu {
                Button("New Tab", systemImage: "plus") { present(.new) }.keyboardShortcut("t")
                if let page = store.selectedPage {
                    Button("Find in Page", systemImage: "magnifyingglass") {
                        page.view.findInteraction?.presentFindNavigator(showingReplace: false)
                    }.keyboardShortcut("f")
                    Button("Reader", systemImage: "doc.plaintext", action: read)
                        .disabled(page.committedURL == nil || page.view.isLoading)
                    if let url = store.selectedTab?.url { ShareLink(item: url) }
                    Menu("Page Zoom", systemImage: "textformat.size") {
                        Button("Zoom In") { page.view.pageZoom = min(3, page.view.pageZoom + 0.1) }
                        Button("Zoom Out") { page.view.pageZoom = max(0.5, page.view.pageZoom - 0.1) }
                        Button("Actual Size") { page.view.pageZoom = 1 }
                    }
                }
                if store.canSplit { Button("Add Split", systemImage: "rectangle.split.2x1") { present(.split) } }
                if let selected = store.selectedTab {
                    Button("Close Tab", systemImage: "xmark") { store.close(selected.id) }.keyboardShortcut("w")
                }
                Button(store.isPrivate ? "Exit Private Browsing" : "Private Browsing", systemImage: "eye.slash") {
                    store.togglePrivate()
                }
            } label: {
                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Page Actions")
        }

        private var sidebar: some View {
            BrowserSidebar(spacing: 6) {
                if showDock {
                    toolbar
                } else {
                    HStack {
                        Text(store.isPrivate ? "Private Browsing" : "Spaces").font(.headline)
                        Spacer()
                        Button("Done") { compactSidebar = false }.frame(minWidth: 44, minHeight: 44)
                    }.padding(.horizontal, 8)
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
                    if !store.isPrivate {
                        control("Archived Tabs", "archivebox") { showLibrary(.archive) }
                        Spacer()
                        Menu {
                            ForEach(store.workspace.spaces) { space in
                                Button {
                                    store.selectSpace(space.id)
                                } label: {
                                    Label(
                                        space.name, systemImage: space.id == store.space.id ? "checkmark" : space.symbol
                                    )
                                }
                            }
                            Button("New Space", systemImage: "plus") { showEditor(.space) }
                            Button("New Profile", systemImage: "person.crop.circle.badge.plus") { showEditor(.profile) }
                        } label: {
                            Image(systemName: "square.stack").frame(width: 44, height: 44)
                        }.accessibilityLabel("Spaces")
                    }
                }.buttonStyle(.plain)
            }
            .padding(8)
            .background {
                if reduceTransparency {
                    Color(uiColor: .secondarySystemBackground)
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            .clipShape(.rect(cornerRadius: 12))
        }

        private func sidebarSpace(_ space: AvenSpace) -> some View {
            VStack(spacing: 3) {
                if !store.isPrivate {
                    SpaceHeader(space: space) { store.togglePinnedSection(space.id) }
                }
                ScrollView {
                    let essentials = space.standaloneTabs.filter(\.isEssential)
                    let rows = SidebarRows(space: space, manager: false)
                    if !essentials.isEmpty {
                        BrowserSidebarRows(essentials.map { .tab($0.id) }) { item in
                            if case .tab(let id) = item, let tab = store.tab(id) { tabRow(tab, in: space) }
                        }
                    }
                    BrowserSidebarRows(rows.items) { item in
                        switch item {
                        case .tab(let id):
                            if let split = space.split(containing: id) {
                                ForEach(split.tabIDs, id: \.self) { member in
                                    if let tab = store.tab(member) { tabRow(tab, in: space) }
                                }
                            } else if let tab = store.tab(id) {
                                tabRow(tab, in: space)
                            }
                        case .folder(let id):
                            if let folder = space.folders.first(where: { $0.id == id }) {
                                Button {
                                    store.toggleFolder(id)
                                } label: {
                                    Label(folder.name, systemImage: folder.collapsed ? "folder" : "folder.fill")
                                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                }.buttonStyle(AvenButtonStyle(layout: .row)).padding(.horizontal, 8)
                            }
                        case .divider: Divider().padding(.horizontal, 10)
                        case .newTab:
                            Button {
                                present(.new)
                            } label: {
                                SidebarNewTabLabel()
                            }
                            .buttonStyle(AvenButtonStyle(layout: .row))
                        case .pinsEnd: EmptyView()
                        }
                    }
                }
            }
        }

        private func tabRow(_ tab: AvenTab, in space: AvenSpace) -> some View {
            let selected = space.selectedTabID == tab.id
            return Button {
                store.selectTab(tab.id)
                compactSidebar = false
            } label: {
                Label(tab.displayTitle, systemImage: tab.pinned ? "pin" : "globe")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(AvenButtonStyle(layout: .row))
            .modifier(SidebarTabSurface(selected: selected))
            .contextMenu {
                if !store.isPrivate && store.space.split(containing: tab.id) == nil {
                    Button(tab.pinned ? "Unpin Tab" : "Pin Tab", systemImage: "pin") { store.togglePin(tab.id) }
                }
                if !store.isPrivate && tab.url.host != nil {
                    Menu("Website Profile", systemImage: "person.crop.circle") {
                        ForEach(store.workspace.profiles) { profile in
                            Button(profile.name) { store.assignWebsite(tab.id, to: profile.id) }
                        }
                    }
                }
                Button("Close Tab", systemImage: "xmark", role: .destructive) { store.close(tab.id) }
            }
        }

        private var archive: some View {
            List {
                ForEach(store.workspace.archiveMatches("")) { record in
                    Button(record.tab.displayTitle) {
                        store.restore(record)
                        library = nil
                    }
                }
            }
            .overlay {
                if store.workspace.archivedTabs?.isEmpty != false {
                    ContentUnavailableView("No Archived Tabs", systemImage: "archivebox")
                }
            }
        }

        private var content: some View {
            GeometryReader { geometry in
                let bounds = CGRect(origin: .zero, size: geometry.size)
                let ids = store.space.visibleTabIDs
                let layout =
                    isCompact
                    ? SplitLayout.automatic(tileCount: ids.count, viewport: bounds.size) : store.space.splitLayout
                ZStack(alignment: .topLeading) {
                    if ids.isEmpty {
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
                    MobilePageView(view: page.view) {
                        if store.space.selectedTabID != id { store.selectTab(id) }
                    }
                    .id(id)
                    if let failure = page.failure {
                        HStack {
                            Text(failure).font(.footnote)
                            Button("Try Again") {
                                if let url = page.requestedURL ?? store.tab(id)?.url { page.load(url) }
                            }
                        }.padding(8).background(.regularMaterial)
                    }
                }
            }
            .background(Color(uiColor: .systemBackground))
            .clipShape(.rect(cornerRadius: 10))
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

        private func showLibrary(_ item: Library) {
            afterClosingSidebar { library = item }
        }

        private func showEditor(_ item: Editor) {
            afterClosingSidebar {
                name = ""
                editor = item
            }
        }

        private func afterClosingSidebar(_ action: @escaping () -> Void) {
            if compactSidebar {
                afterSidebar = action
                compactSidebar = false
            } else {
                action()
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

    private struct MobilePageView: UIViewRepresentable {
        let view: WKWebView
        let select: () -> Void

        func makeCoordinator() -> TapObserver { TapObserver() }

        func makeUIView(context: Context) -> WKWebView {
            view.addGestureRecognizer(context.coordinator.recognizer)
            return view
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {
            context.coordinator.select = select
        }

        static func dismantleUIView(_ uiView: WKWebView, coordinator: TapObserver) {
            uiView.removeGestureRecognizer(coordinator.recognizer)
        }

        final class TapObserver: NSObject, UIGestureRecognizerDelegate {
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
#endif
