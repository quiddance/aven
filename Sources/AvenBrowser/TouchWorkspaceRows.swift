#if os(iOS)
    import AvenCore
    import SwiftUI

    struct TouchWorkspaceRows: View {
        @ObservedObject var store: WebKitWorkspace
        let space: AvenSpace
        let manager: Bool
        @Binding var drag: TouchTabDrag
        let actions: WorkspaceSidebarActions
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var rowHeight: [UUID: CGFloat] = [:]

        private var rowMotion: Animation? { reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82) }
        private var essentials: [UUID] { space.standaloneTabs.filter(\.isEssential).map(\.id) }
        private var rows: SidebarRows { SidebarRows(space: space, manager: manager) }

        var body: some View {
            ScrollView {
                VStack(spacing: 5) {
                    if !store.isPrivate { essentialsGrid }
                    if !space.pinsCollapsed || manager { pinnedRows.transition(.opacity) }
                    if !manager {
                        divider
                        Button {
                            actions.newTab()
                        } label: {
                            SidebarNewTabLabel().contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    BrowserSidebarRows(rows.regular) { item in
                        if case .tab(let id) = item, let tab = tab(id) {
                            if let split = space.split(containing: id) {
                                splitRow(split)
                            } else {
                                tabRow(tab)
                            }
                        }
                    }
                    if !manager || !rows.regular.isEmpty {
                        landingArea("Drop here to move to Tabs", target: .init(space: space.id, placement: .tabs))
                    }
                }
                .padding(.horizontal, 8)
                .animation(rowMotion, value: rows.items)
            }
            .scrollBounceBehavior(.basedOnSize)
        }

        private var essentialsGrid: some View {
            let cue = drag.cue?.placement
            let target = cue?.space == space.id && cue?.placement == .essentials ? cue : nil
            let dragged = drag.session?.tab
            var ids = essentials
            if let target, let dragged {
                ids.removeAll { $0 == dragged }
                let index = target.before.flatMap { ids.firstIndex(of: $0) } ?? ids.count
                ids.insert(dragged, at: index)
            }
            let visible = ids
            return GeometryReader { geometry in
                let layout = EssentialsLayout(ids: visible, width: geometry.size.width)
                EssentialsSurface(layout: layout, realIDs: visible) { id in
                    if let tab = store.tab(id) {
                        essentialTile(tab, placeholder: target != nil && id == dragged)
                    }
                }
                .modifier(
                    targetModifier { id, point in
                        let layout = EssentialsLayout(ids: essentials, width: geometry.size.width)
                        guard let next = layout.preview(id, at: point) else { return nil }
                        return (.init(space: space.id, placement: .essentials, before: next.next(after: id)), nil)
                    })
            }
            .frame(height: EssentialsLayout(ids: visible, width: 0).height)
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: visible)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Essentials")
        }

        private func essentialTile(_ tab: AvenTab, placeholder: Bool) -> some View {
            HStack(spacing: 0) {
                Button {
                    actions.selectTab(tab.id)
                } label: {
                    tabIcon(tab).font(.title3).frame(maxWidth: .infinity).frame(height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Essential \(tab.displayTitle)")
                .accessibilityAddTraits(space.selectedTabID == tab.id ? .isSelected : [])
                .contextMenu { tabMenu(tab) }
                .accessibilityActions { reorderActions(tab) }
                dragGrip(tab.id, title: tab.displayTitle, dense: true)
            }
            .modifier(EssentialTileSurface(selected: space.selectedTabID == tab.id, placeholder: placeholder))
        }

        @ViewBuilder private var pinnedRows: some View {
            BrowserSidebarRows(rows.pins.filter { $0 != .pinsEnd }) { item in
                switch item {
                case .folder(let id):
                    if let folder = space.folders.first(where: { $0.id == id }) { folderRow(folder) }
                case .tab(let id):
                    if let tab = tab(id) { tabRow(tab).padding(.leading, tab.folderID == nil ? 0 : 16) }
                default: EmptyView()
                }
            }
            if rows.pins.count == 1 {
                landingArea("Drag tabs here to pin", target: .init(space: space.id, placement: .pins), always: true)
            } else {
                landingArea("Drop here to pin", target: .init(space: space.id, placement: .pins))
            }
        }

        private var divider: some View {
            HStack {
                Divider().frame(height: 1)
                if !store.isPrivate && space.tabs.contains(where: { !$0.pinned }) {
                    Button("Clear", systemImage: "archivebox") { actions.clearTabs(space.id) }
                        .font(.caption).frame(minHeight: 44)
                        .accessibilityLabel("Clear Tabs in \(space.name)")
                }
            }
        }

        private func landingArea(_ title: String, target: WorkspacePlacement, always: Bool = false) -> some View {
            Text(title).font(.caption).foregroundStyle(.secondary)
                .opacity(always || drag.cue?.placement == target ? 1 : 0)
                .frame(maxWidth: .infinity).frame(height: always ? 36 : 22)
                .background(
                    always ? Color.primary.opacity(0.035) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .accessibilityHidden(!always)
                .modifier(targetModifier { _, _ in (target, nil) })
        }

        private func folderRow(_ folder: AvenFolder) -> some View {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    store.toggleFolder(folder.id, in: space.id)
                }
            } label: {
                HStack(spacing: 10) {
                    FolderIcon(icon: folder.icon, expanded: !folder.collapsed)
                    Text(folder.name).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(folder.collapsed ? 0 : 90))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
                .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Folder \(folder.name)")
            .accessibilityValue(folder.collapsed ? "Collapsed" : "Expanded")
            .contextMenu {
                Button("Search Folder", systemImage: "magnifyingglass") { actions.searchFolder(folder, space.id) }
                Button("Edit Folder", systemImage: "pencil") { actions.editFolder(folder, space.id) }
                Button("Remove Folder, Keep Pins", systemImage: "trash", role: .destructive) {
                    store.removeFolder(folder.id, in: space.id)
                }
            }
            .modifier(
                targetModifier { _, _ in
                    (.init(space: space.id, placement: .folder(folder.id)), nil)
                })
        }

        private func tabRow(_ tab: AvenTab) -> some View {
            let selected = space.selectedTabID == tab.id
            return HStack(spacing: 0) {
                Button {
                    actions.selectTab(tab.id)
                } label: {
                    HStack(spacing: 10) {
                        tabIcon(tab).frame(width: 24)
                        if tab.isAwayFromPinnedURL {
                            Text("/").foregroundStyle(.tertiary).accessibilityHidden(true)
                        }
                        Text(tab.displayTitle).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .contextMenu { tabMenu(tab) }
                .accessibilityActions { reorderActions(tab) }
                dragGrip(tab.id, title: tab.displayTitle)
            }
            .modifier(SidebarTabSurface(selected: selected))
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                rowHeight[tab.id] = $0
            }
            .modifier(rowTarget(tab))
        }

        private func splitRow(_ split: AvenSplit) -> some View {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(split.tabIDs, id: \.self) { id in
                        if let tab = tab(id) {
                            Button {
                                actions.selectTab(id)
                            } label: {
                                tabIcon(tab).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .modifier(SidebarTabSurface(selected: space.selectedTabID == id))
                            .accessibilityLabel(tab.displayTitle)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Split View")
                .contextMenu {
                    if let tab = tab(split.anchor) { reorderActions(tab) }
                    Button("Unsplit Tabs") { store.dissolveSplit(split.id, in: space.id) }
                    Button("Close Split View", role: .destructive) { store.closeSplit(split) }
                }
                dragGrip(split.anchor, title: "Split View")
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                rowHeight[split.anchor] = $0
            }
            .modifier(rowTarget(tab(split.anchor)))
        }

        private func dragGrip(_ id: UUID, title: String, dense: Bool = false) -> some View {
            TouchDragGrip(title: "Drag \(title)") { drag.start(id) }
                .frame(width: dense ? 28 : 44, height: 44)
        }

        private func rowTarget(_ tab: AvenTab?) -> TouchTabTarget {
            targetModifier { id, point in
                guard let tab, tab.id != id else { return nil }
                let section = WorkspacePlacement.section(for: tab, in: space)
                let members = space.dropMembers(in: section, excluding: id)
                guard let index = members.firstIndex(where: { $0.id == tab.id }) else { return nil }
                let after = point.y > (rowHeight[tab.id] ?? 44) / 2
                let before = after ? members.dropFirst(index + 1).first?.id : tab.id
                return (.init(space: space.id, placement: section, before: before), after ? .bottom : .top)
            }
        }

        private func targetModifier(
            _ resolve: @escaping (UUID, CGPoint) -> (WorkspacePlacement, VerticalEdge?)?
        ) -> TouchTabTarget {
            TouchTabTarget(
                drag: $drag,
                resolve: { id, point in
                    guard let result = resolve(id, point), store.canPlace(id, at: result.0) else { return nil }
                    return result
                },
                commit: { id, target in store.placeTab(id, at: target) },
                haptics: store.workspace.preferences?.tabDragHaptics ?? true)
        }

        @ViewBuilder private func tabMenu(_ tab: AvenTab) -> some View {
            Button("Rename Tab", systemImage: "pencil") { actions.renameTab(tab) }
            Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = tab.url }
            ShareLink(item: tab.url)
            if !store.isPrivate {
                Button(tab.isEssential ? "Remove from Essentials" : "Add to Essentials", systemImage: "square.grid.2x2")
                {
                    store.placeTab(tab.id, at: .init(space: space.id, placement: tab.isEssential ? .pins : .essentials))
                }
                .disabled(!tab.isEssential && essentials.count >= AvenSpace.essentialsLimit)
                Button(tab.pinned ? "Unpin Tab" : "Pin Tab", systemImage: "pin") {
                    store.placeTab(tab.id, at: .init(space: space.id, placement: tab.pinned ? .tabs : .pins))
                }
                if tab.isAwayFromPinnedURL {
                    Button("Back to Pinned URL", systemImage: "arrow.uturn.backward") {
                        store.returnToPin(tab.id)
                        actions.selectTab(tab.id)
                    }
                }
                if !space.folders.isEmpty {
                    Menu("Move to Folder", systemImage: "folder") {
                        ForEach(space.folders) { folder in
                            Button(folder.name) {
                                store.placeTab(tab.id, at: .init(space: space.id, placement: .folder(folder.id)))
                            }
                        }
                        if tab.folderID != nil {
                            Button("Remove from Folder") {
                                store.placeTab(tab.id, at: .init(space: space.id, placement: .pins))
                            }
                        }
                    }
                }
                let loosePins = space.standaloneTabs.filter {
                    $0.id != tab.id && $0.pinned && !$0.isEssential && $0.folderID == nil
                }
                if !loosePins.isEmpty {
                    Menu("Group with Pin in New Folder", systemImage: "folder.badge.plus") {
                        ForEach(loosePins) { pin in
                            Button(pin.displayTitle) { actions.groupTabs(tab.id, pin.id) }
                        }
                    }
                }
                if store.workspace.spaces.count > 1 {
                    Menu("Move to Space", systemImage: "square.stack") {
                        ForEach(store.workspace.spaces.filter { $0.id != space.id }) { target in
                            Button(target.name) { store.placeTab(tab.id, at: .init(space: target.id), activate: true) }
                        }
                    }
                }
                if tab.assignableWebsiteHost != nil {
                    Menu("Website Profile", systemImage: "person.crop.circle") {
                        ForEach(store.workspace.profiles) { profile in
                            Button(profile.name) { store.assignWebsite(tab.id, to: profile.id) }
                        }
                    }
                }
            }
            reorderActions(tab)
            Button("Close Tab", systemImage: "xmark", role: .destructive) { store.close(tab.id) }
        }

        @ViewBuilder private func reorderActions(_ tab: AvenTab) -> some View {
            if let earlier = WorkspacePlacement.reorder(tab, by: -1, in: space) {
                Button("Move Up", systemImage: "arrow.up") { store.placeTab(tab.id, at: earlier) }
            }
            if let later = WorkspacePlacement.reorder(tab, by: 1, in: space) {
                Button("Move Down", systemImage: "arrow.down") { store.placeTab(tab.id, at: later) }
            }
        }

        @ViewBuilder private func tabIcon(_ tab: AvenTab) -> some View {
            if let icon = tab.icon {
                Text(icon)
            } else if let data = tab.faviconData, let icon = UIImage(data: data) {
                Image(uiImage: icon).resizable().scaledToFit().frame(width: 24, height: 24).accessibilityHidden(true)
            } else {
                Image(systemName: tab.pinned && !tab.isEssential ? "pin" : "globe")
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }

        private func tab(_ id: UUID) -> AvenTab? { space.tabs.first { $0.id == id } }
    }

    struct WorkspaceSidebarActions {
        let selectTab: (UUID) -> Void
        let newTab: () -> Void
        let renameTab: (AvenTab) -> Void
        let searchFolder: (AvenFolder, UUID) -> Void
        let editFolder: (AvenFolder, UUID) -> Void
        let groupTabs: (UUID, UUID) -> Void
        let clearTabs: (UUID) -> Void
    }
#endif
