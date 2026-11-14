#if os(iOS)
    import AvenCore
    import AvenWebKit
    import SwiftUI
    import WebKit

    @MainActor
    public struct MobileBrowser: View {
        @StateObject private var store = MobileWorkspace()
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
            HStack(spacing: 6) {
                if showDock { sidebar.frame(width: 300) }
                VStack(spacing: 6) {
                    if !showDock { toolbar }
                    if let page = store.selectedPage, page.view.isLoading {
                        ProgressView(value: page.view.estimatedProgress).accessibilityLabel("Loading page")
                    }
                    if store.isPrivate {
                        Label("Private Browsing", systemImage: "eye.slash.fill")
                            .font(.caption.weight(.semibold))
                    }
                    content
                }
            }
            .padding(6)
            .background {
                let hue = store.space.theme?.gradient?.hue ?? 0.61
                Color(hue: hue, saturation: 0.38, brightness: 0.53).opacity(store.isPrivate ? 0 : 0.12)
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
                MobileCommandBar(
                    space: store.space, initialText: item == .edit ? store.selectedTab?.url.absoluteString ?? "" : "",
                    submit: { text in store.submit(text, newTab: item != .edit, split: item == .split) },
                    select: { store.selectTab($0) }, error: { store.error }, dismiss: { command = nil })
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
                if let request = store.dialog {
                    MobilePageDialog(request: request, finish: store.dismissDialog).id(request.id)
                }
            }
        }

        private var toolbar: some View {
            HStack(spacing: 0) {
                control("Sidebar", "sidebar.left") {
                    if isCompact { compactSidebar.toggle() } else { sidebarVisible.toggle() }
                }
                control("Back", "chevron.left") { store.selectedPage?.view.goBack() }
                    .disabled(store.selectedPage?.view.canGoBack != true)
                control("Forward", "chevron.right") { store.selectedPage?.view.goForward() }
                    .disabled(store.selectedPage?.view.canGoForward != true)
                control(
                    store.selectedPage?.view.isLoading == true ? "Stop" : "Reload",
                    store.selectedPage?.view.isLoading == true ? "xmark" : "arrow.clockwise"
                ) {
                    guard let view = store.selectedPage?.view else { return }
                    if view.isLoading { view.stopLoading() } else { view.reload() }
                }.disabled(store.selectedPage == nil)
                Button {
                    present(.edit)
                } label: {
                    Text(store.selectedTab.map { CommandBarResult.displayAddress($0.url) } ?? "Search or enter a URL")
                        .font(.subheadline).lineLimit(1).frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 6)
                        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain)
                    .accessibilityLabel("Address")
                    .accessibilityValue(store.selectedTab.map { CommandBarResult.displayAddress($0.url) } ?? "")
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
                }.accessibilityLabel("Page Actions")
            }
            .buttonStyle(.plain)
            .background {
                Button("Edit Address") { present(.edit) }.keyboardShortcut("l")
                    .opacity(0).accessibilityHidden(true)
            }
        }

        private var sidebar: some View {
            VStack(spacing: 6) {
                if showDock {
                    toolbar
                } else {
                    HStack {
                        Text(store.isPrivate ? "Private Browsing" : "Spaces").font(.headline)
                        Spacer()
                        Button("Done") { compactSidebar = false }
                    }.padding(.horizontal, 8)
                }
                HStack {
                    Label(store.space.name, systemImage: store.space.symbol)
                        .font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer()
                    control("New Tab", "plus") { present(.new) }
                }.padding(.leading, 8)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(sidebarRows, id: \.self) { item in
                            switch item {
                            case .tab(let id):
                                if let tab = store.tab(id) { tabRow(tab) }
                            case .folder(let id):
                                if let folder = store.space.folders.first(where: { $0.id == id }) {
                                    Button {
                                        store.toggleFolder(id)
                                    } label: {
                                        Label(folder.name, systemImage: folder.collapsed ? "folder" : "folder.fill")
                                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    }.buttonStyle(.plain).padding(.horizontal, 8)
                                }
                            case .divider, .pinsEnd: Divider()
                            case .newTab: EmptyView()
                            }
                        }
                    }
                }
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

        private var sidebarRows: [TabStackItem] {
            store.space.standaloneTabs.filter(\.isEssential).map { .tab($0.id) }
                + SidebarRows(space: store.space, manager: false).items.flatMap { item -> [TabStackItem] in
                    guard case .tab(let id) = item, let split = store.space.split(containing: id) else { return [item] }
                    return split.tabIDs.map(TabStackItem.tab)
                }
        }

        private func tabRow(_ tab: AvenTab) -> some View {
            let selected = store.space.selectedTabID == tab.id
            return Button {
                store.selectTab(tab.id)
                compactSidebar = false
            } label: {
                Label(tab.displayTitle, systemImage: tab.pinned ? "pin" : "globe")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 8)
                    .background(.primary.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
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
                let frames = ids.count > 1 ? layout?.frames(in: bounds) ?? [] : [bounds]
                if ids.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "globe").font(.system(size: 30, weight: .ultraLight)).accessibilityHidden(
                            true)
                        Text("A little room to explore.")
                        Button("Search or enter a URL") { present(.new) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                ForEach(Array(zip(ids, frames)), id: \.0) { id, frame in
                    pane(id)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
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
                    MobilePageView(view: page.view).id(id)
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
            Button(action: action) { Image(systemName: symbol).frame(width: 44, height: 44) }
                .accessibilityLabel(title)
                .help(title)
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

        func makeUIView(context: Context) -> WKWebView { view }
        func updateUIView(_ uiView: WKWebView, context: Context) {}
    }
#endif
