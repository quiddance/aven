#if os(iOS)
    import AvenCore
    import SwiftUI

    struct TouchWorkspaceRows: View {
        @ObservedObject var store: WebKitWorkspace
        let space: AvenSpace
        let manager: Bool
        @Binding var drag: TouchTabDrag
        let actions: WorkspaceSidebarActions
        var keyboardItem: TabStackItem? = nil
        var finishKeyboardFocus: () -> Void = {}
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var typeSize
        @State private var rowHeight: [UUID: CGFloat] = [:]

        private static let touchTargetSize: CGFloat = 44
        private static let essentialsTileHeight = touchTargetSize * 2

        private var rowMotion: Animation? { reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82) }
        private var essentials: [UUID] { space.standaloneTabs.filter(\.isEssential).map(\.id) }
        private var rows: SidebarRows { SidebarRows(space: space, manager: manager) }

        private var selected: UUID? {
            guard !manager, let id = space.selectedTabID else { return nil }
            let anchor = space.split(containing: id)?.anchor ?? id
            return space.sidebarTabIDs.contains(anchor) ? anchor : nil
        }

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 5) {
                        if !store.isPrivate {
                            essentialsGrid
                            if !space.pinsCollapsed || manager { pinnedRows.transition(.opacity) }
                        }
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
                                // Keep the scroll anchor outside the changing row content.
                                Group {
                                    if let split = space.split(containing: id) {
                                        splitRow(split)
                                    } else {
                                        tabRow(tab)
                                    }
                                }
                                .modifier(TouchSelectedTabBounds(id: id, target: selected))
                            }
                        }
                        if !manager || !rows.regular.isEmpty {
                            landingArea("Drop here to move to Tabs", target: .init(space: space.id, placement: .tabs))
                        }
                    }
                    .padding(.horizontal, 8)
                    .background { TouchDragScrollRegistration(axis: .vertical, tracking: drag.tracking) }
                    .animation(rowMotion, value: rows.items)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onChange(of: keyboardItem, initial: true) { _, item in
                    if let item { scrollToItem(item, with: proxy, anchor: .top) }
                }
                .overlayPreferenceValue(TouchSelectedTabBounds.Preference.self) { anchors in
                    if drag.session == nil, let selected {
                        GeometryReader { viewport in
                            let order = essentials.map(TabStackItem.tab) + rows.items
                            let direction = selectedTabEdge(
                                .tab(selected), order: order, viewportHeight: viewport.size.height,
                                frame: { item in anchors[item].map { viewport[$0] } })
                            if let direction {
                                revealButton(direction) {
                                    if keyboardItem != nil { finishKeyboardFocus() }
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                        scrollToItem(
                                            .tab(selected), with: proxy, anchor: direction == .top ? .top : .bottom)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        private func scrollToItem(_ item: TabStackItem, with proxy: ScrollViewProxy, anchor: UnitPoint) {
            if case .tab(let id) = item, essentials.contains(id) {
                proxy.scrollTo(id, anchor: anchor)
            } else {
                proxy.scrollTo(item, anchor: anchor)
            }
        }

        private func selectedTabEdge(
            _ item: TabStackItem, order: [TabStackItem], viewportHeight: CGFloat,
            frame: (TabStackItem) -> CGRect?
        ) -> VerticalEdge? {
            guard viewportHeight > 0, let index = order.firstIndex(of: item) else { return nil }
            if let row = frame(item) {
                if row.maxY <= 0 { return .top }
                if row.minY >= viewportHeight { return .bottom }
                return nil
            }
            // A lazy target has no frame yet. Any visible row can establish which edge leads to it.
            func visible(_ item: TabStackItem) -> Bool {
                frame(item).map { $0.maxY > 0 && $0.minY < viewportHeight } ?? false
            }
            let precedingVisible = order.prefix(index).contains(where: visible)
            let followingVisible = order.dropFirst(index + 1).contains(where: visible)
            if precedingVisible == followingVisible { return nil }
            return precedingVisible ? .bottom : .top
        }

        private func revealButton(_ direction: VerticalEdge, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Image(systemName: direction == .top ? "arrow.up" : "arrow.down")
                    .font(.caption.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .background(.regularMaterial, in: .rect(cornerRadius: 10))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Scroll to Selected Tab")
            .padding(.trailing, 10)
            .frame(
                maxWidth: .infinity, maxHeight: .infinity, alignment: direction == .top ? .topTrailing : .bottomTrailing
            )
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
            let height = essentialsLayout(visible, width: 0).height
            let placeholder = target == nil ? nil : dragged
            return Group {
                if essentials.isEmpty, typeSize.isAccessibilitySize {
                    // Keep the expanded drop target in place while previewing its first tile.
                    EssentialsEmptyDropHint(minimumHeight: Self.essentialsTileHeight)
                        .opacity(visible.isEmpty ? 1 : 0)
                        .accessibilityHidden(!visible.isEmpty)
                        .overlay(alignment: .top) {
                            if !visible.isEmpty {
                                GeometryReader { geometry in
                                    essentialsTiles(visible, width: geometry.size.width, placeholder: placeholder)
                                }
                                .frame(height: height)
                            }
                        }
                        .modifier(targetModifier { _, _ in (.init(space: space.id, placement: .essentials), nil) })
                } else {
                    GeometryReader { geometry in
                        essentialsTiles(visible, width: geometry.size.width, placeholder: placeholder)
                            .modifier(
                                targetModifier { id, point in
                                    let layout = essentialsLayout(essentials, width: geometry.size.width)
                                    guard let next = layout.preview(id, at: point) else { return nil }
                                    return (
                                        .init(space: space.id, placement: .essentials, before: next.next(after: id)),
                                        nil
                                    )
                                })
                    }
                    .frame(height: height)
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: visible)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Essentials")
        }

        private func essentialsLayout(_ ids: [UUID], width: CGFloat) -> EssentialsLayout {
            EssentialsLayout(ids: ids, width: width, tileHeight: Self.essentialsTileHeight)
        }

        private func essentialsTiles(_ ids: [UUID], width: CGFloat, placeholder: UUID?) -> some View {
            EssentialsSurface(layout: essentialsLayout(ids, width: width), realIDs: ids) { id in
                if let tab = store.tab(id) {
                    essentialTile(tab, placeholder: placeholder == id)
                        .modifier(TouchSelectedTabBounds(id: id, target: selected))
                }
            }
        }

        private func essentialTile(_ tab: AvenTab, placeholder: Bool) -> some View {
            VStack(spacing: 0) {
                Button {
                    actions.selectTab(tab.id)
                } label: {
                    MobileTabIcon(tab: tab).font(.title3)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(maxWidth: .infinity).frame(height: Self.touchTargetSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Essential \(tab.displayTitle)")
                .browserKeyboardOutline(keyboardItem == .tab(tab.id))
                .accessibilityHint(keyboardItem == .tab(tab.id) ? "Keyboard focus" : "")
                .accessibilityAddTraits(space.selectedTabID == tab.id ? .isSelected : [])
                .contextMenu { tabMenu(tab) }
                .accessibilityActions { reorderActions(tab.id) }
                dragGrip(tab.id, title: tab.displayTitle)
            }
            .modifier(EssentialTileSurface(selected: space.selectedTabID == tab.id, placeholder: placeholder))
        }

        @ViewBuilder private var pinnedRows: some View {
            let rows = self.rows
            BrowserSidebarRows(rows.pins.filter { $0 != .pinsEnd }) { item in
                switch item {
                case .folder(let id):
                    if let folder = space.folders.first(where: { $0.id == id }) {
                        folderRow(folder)
                            .padding(.leading, CGFloat(min(6, rows.depths[item] ?? 0)) * 16)
                            .anchorPreference(key: TouchSelectedTabBounds.Preference.self, value: .bounds) {
                                selected == nil ? [:] : [item: $0]
                            }
                    }
                case .tab(let id):
                    if let tab = tab(id) {
                        let depth = rows.depths[item] ?? (tab.folderID == nil ? 0 : 1)
                        tabRow(tab).padding(.leading, CGFloat(min(6, depth)) * 16)
                            .modifier(TouchSelectedTabBounds(id: id, target: selected))
                    }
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
                        .tint(.primary)
                        .accessibilityLabel("Clear Tabs in \(space.name)")
                }
            }
        }

        private func landingArea(_ title: String, target: WorkspacePlacement, always: Bool = false) -> some View {
            Text(title).font(.caption).foregroundStyle(.primary.opacity(0.72))
                .opacity(always || drag.cue?.placement == target ? 1 : 0)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, typeSize.isAccessibilitySize ? 4 : 0)
                .frame(maxWidth: .infinity, minHeight: always ? 36 : 22)
                .background(
                    always ? Color.primary.opacity(0.035) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .accessibilityHidden(!always)
                .modifier(targetModifier { _, _ in (target, nil) })
        }

        private func folderRow(_ folder: AvenFolder) -> some View {
            let title = "Folder \(space.folderLabel(folder.id))"
            let state = folder.collapsed ? "Collapsed" : "Expanded"
            let toggle = {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                    store.toggleFolder(folder.id, in: space.id)
                }
            }
            return Group {
                if #available(iOS 18, *) {
                    Button(action: toggle) { folderLabel(folder) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title)
                        .accessibilityValue(state)
                } else {
                    ZStack {
                        folderLabel(folder)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                        LegacySidebarButton(title: title, value: state, action: toggle)
                    }
                }
            }
            .browserKeyboardOutline(keyboardItem == .folder(folder.id))
            .accessibilityHint(keyboardItem == .folder(folder.id) ? "Keyboard focus" : "")
            .contextMenu {
                Button("Search Folder", systemImage: "magnifyingglass") { actions.searchFolder(folder, space.id) }
                Button("Edit Folder", systemImage: "pencil") { actions.editFolder(folder, space.id) }
                Button("Remove Folder, Move Contents Up", systemImage: "trash", role: .destructive) {
                    store.removeFolder(folder.id, in: space.id)
                }
            }
            .modifier(
                targetModifier { _, _ in
                    (.init(space: space.id, placement: .folder(folder.id)), nil)
                })
        }

        private func folderLabel(_ folder: AvenFolder) -> some View {
            HStack(spacing: 10) {
                FolderIcon(icon: folder.icon, expanded: !folder.collapsed)
                sidebarRowTitle(folder.name)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .rotationEffect(.degrees(folder.collapsed ? 0 : 90))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle())
        }

        private func tabRow(_ tab: AvenTab) -> some View {
            let selected = space.selectedTabID == tab.id
            return HStack(spacing: 0) {
                if #available(iOS 18, *) {
                    Button {
                        actions.selectTab(tab.id)
                    } label: {
                        tabSelectionLabel(tab)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.displayTitle)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu { tabMenu(tab) }
                    .accessibilityActions { reorderActions(tab.id) }
                } else {
                    ZStack {
                        tabSelectionLabel(tab)
                            .accessibilityHidden(true)
                            .allowsHitTesting(false)
                        LegacySidebarButton(
                            title: tab.displayTitle, selected: selected, action: { actions.selectTab(tab.id) },
                            moveUp: tabMove(tab.id, by: -1), moveDown: tabMove(tab.id, by: 1)
                        )
                    }
                    .contextMenu { tabMenu(tab) }
                }
                dragGrip(tab.id, title: tab.displayTitle)
            }
            .modifier(SidebarTabSurface(selected: selected))
            .browserKeyboardOutline(keyboardItem == .tab(tab.id))
            .accessibilityHint(keyboardItem == .tab(tab.id) ? "Keyboard focus" : "")
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                rowHeight[tab.id] = $0
            }
            .modifier(rowTarget(tab))
        }

        private func tabSelectionLabel(_ tab: AvenTab) -> some View {
            HStack(spacing: 10) {
                MobileTabIcon(tab: tab)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 24)
                if tab.isAwayFromPinnedURL {
                    Text("/").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                sidebarRowTitle(tab.displayTitle)
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .padding(.vertical, typeSize.isAccessibilitySize ? 6 : 0)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }

        private func sidebarRowTitle(_ title: String) -> some View {
            Text(title)
                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                .truncationMode(typeSize.isAccessibilitySize ? .head : .tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
        }

        private func splitRow(_ split: AvenSplit) -> some View {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(split.tabIDs, id: \.self) { id in
                        if let tab = tab(id) {
                            if #available(iOS 18, *) {
                                splitPane(tab, in: split)
                            } else {
                                LegacySidebarButton(
                                    title: tab.displayTitle, selected: space.selectedTabID == id, iconTab: tab,
                                    action: { actions.selectTab(id) },
                                    moveUp: tabMove(id, by: -1, in: split),
                                    moveDown: tabMove(id, by: 1, in: split)
                                )
                                .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Split View")
                .contextMenu {
                    reorderActions(split.anchor, in: split)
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
            .browserKeyboardOutline(keyboardItem == .tab(split.anchor))
            .accessibilityHint(keyboardItem == .tab(split.anchor) ? "Keyboard focus" : "")
        }

        private func splitPane(_ tab: AvenTab, in split: AvenSplit) -> some View {
            Button {
                actions.selectTab(tab.id)
            } label: {
                MobileTabIcon(tab: tab).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(SidebarTabSurface(selected: space.selectedTabID == tab.id))
            .accessibilityLabel(tab.displayTitle)
            .accessibilityIdentifier("sidebar-split-pane-\(tab.id.uuidString)")
            .accessibilityAddTraits(space.selectedTabID == tab.id ? .isSelected : [])
            .accessibilityActions { reorderActions(tab.id, in: split) }
        }

        private func tabMove(_ id: UUID, by direction: Int, in split: AvenSplit? = nil) -> (() -> Bool)? {
            guard let row = tab(split?.anchor ?? id),
                let target = WorkspacePlacement.reorder(row, by: direction, in: space)
            else { return nil }
            let origin = WorkspacePlacement(space: target.space, placement: target.placement)
            return { [store] in store.moveTab(id, by: direction, within: origin, split: split) }
        }

        private func dragGrip(_ id: UUID, title: String) -> some View {
            TouchDragGrip(title: "Drag \(title)", item: { drag.start(id) }, tracking: drag.tracking) {
                if drag.acceptedDropToken == nil, drag.session?.tab == id {
                    drag.session = nil
                    drag.cue = nil
                }
            }
            .frame(width: Self.touchTargetSize, height: Self.touchTargetSize)
        }

        private func rowTarget(_ tab: AvenTab?) -> TouchTabTarget {
            targetModifier { id, point in
                guard let tab, tab.id != id else { return nil }
                let height = rowHeight[tab.id] ?? 44
                if point.y > height * 0.32, point.y < height * 0.68,
                    store.canGroupTabs(id, with: tab.id, in: space.id)
                {
                    return (.init(space: space.id, groupWith: tab.id), nil)
                }
                let section = WorkspacePlacement.section(for: tab, in: space)
                let members = space.dropMembers(in: section, excluding: id)
                guard let index = members.firstIndex(where: { $0.id == tab.id }) else { return nil }
                let after = point.y > height / 2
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
                    guard let result = resolve(id, point),
                        result.0.groupWith != nil || store.canPlace(id, at: result.0)
                    else { return nil }
                    return result
                },
                commit: { id, target in
                    if let pin = target.groupWith {
                        guard store.canGroupTabs(id, with: pin, in: target.space) else { return }
                        actions.groupTabs(id, pin)
                    } else {
                        store.placeTab(id, at: target)
                    }
                },
                haptics: store.preferences.tabDragHaptics)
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
                if !tab.isEssential && essentials.count >= AvenSpace.essentialsLimit {
                    Text("Essentials is full (\(AvenSpace.essentialsLimit) tabs)")
                }
                Button(tab.pinned ? "Unpin Tab" : "Pin Tab", systemImage: "pin") {
                    store.togglePin(tab.id)
                }
                if tab.pinned {
                    Menu("Edit Pinned Page", systemImage: "pin") {
                        Button("Replace Pinned URL with Current") { store.replacePinnedURL(tab.id) }
                            .disabled(!tab.canReplacePinnedURL)
                        Button("Edit Pinned URL") { actions.editPinnedURL(tab) }
                    }
                }
                if tab.isAwayFromPinnedURL {
                    Button("Back to Pinned URL", systemImage: "arrow.uturn.backward") {
                        store.returnToPin(tab.id)
                        actions.selectTab(tab.id)
                    }
                }
                if !space.folders.isEmpty {
                    Menu("Move to Folder", systemImage: "folder") {
                        let tree = FolderTree(pathsIn: space)
                        ForEach(space.folders) { folder in
                            Button(tree.label(folder.id)) {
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
                if let host = tab.assignableWebsiteHost {
                    Menu("Website Profile", systemImage: "person.crop.circle") {
                        Section(host) {
                            ForEach(store.workspace.profiles) { profile in
                                Button(profile.name) { store.assignWebsite(tab.id, host: host, to: profile.id) }
                            }
                        }
                    }.id(host)
                }
            }
            reorderActions(tab.id)
            if store.canRemoveUnloadedPin(tab.id) {
                Button("Close Pinned Tab", systemImage: "minus", role: .destructive) {
                    store.removeUnloadedPin(tab.id)
                }
            } else {
                Button(tab.pinned ? "Reset Pin" : "Close Tab", systemImage: "xmark", role: .destructive) {
                    store.close(tab.id)
                }
            }
        }

        @ViewBuilder private func reorderActions(_ id: UUID, in split: AvenSplit? = nil) -> some View {
            if let earlier = tabMove(id, by: -1, in: split) {
                Button("Move Up", systemImage: "arrow.up") { _ = earlier() }
            }
            if let later = tabMove(id, by: 1, in: split) {
                Button("Move Down", systemImage: "arrow.down") { _ = later() }
            }
        }

        private func tab(_ id: UUID) -> AvenTab? { space.tabs.first { $0.id == id } }
    }

    struct MobileTabIcon: View {
        let tab: AvenTab
        var size: CGFloat = 24

        var body: some View {
            if let icon = tab.icon {
                Text(icon)
            } else if let data = tab.faviconData, let icon = UIImage(data: data) {
                Image(uiImage: icon).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(
                    true)
            } else {
                Image(systemName: tab.pinned && !tab.isEssential ? "pin" : "globe")
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
    }

    private struct LegacySidebarButton: UIViewRepresentable {
        let title: String
        var value: String?
        var selected = false
        var iconTab: AvenTab?
        let action: () -> Void
        var moveUp: (() -> Bool)?
        var moveDown: (() -> Bool)?

        final class Coordinator {
            var action: (() -> Void)?
        }

        func makeCoordinator() -> Coordinator { Coordinator() }

        func makeUIView(context: Context) -> UIButton {
            let button = UIButton(type: .custom)
            let coordinator = context.coordinator
            button.addAction(UIAction { [weak coordinator] _ in coordinator?.action?() }, for: .primaryActionTriggered)
            button.layer.cornerRadius = 11
            button.isAccessibilityElement = true
            return button
        }

        func updateUIView(_ button: UIButton, context: Context) {
            context.coordinator.action = action
            if let tab = iconTab {
                let favicon = tab.faviconData.flatMap { UIImage(data: $0) }?
                    .preparingThumbnail(of: CGSize(width: 24, height: 24))
                let icon = favicon ?? UIImage(systemName: tab.pinned && !tab.isEssential ? "pin" : "globe")
                button.tintColor = .secondaryLabel
                button.setImage(tab.icon == nil ? icon : nil, for: .normal)
                button.setTitle(tab.icon, for: .normal)
                button.setTitleColor(.label, for: .normal)
                button.accessibilityIdentifier = "sidebar-split-pane-\(tab.id.uuidString)"
                button.backgroundColor = selected ? UIColor.label.withAlphaComponent(0.16) : .clear
            }
            button.accessibilityLabel = title
            button.accessibilityValue = value
            button.accessibilityTraits = selected ? [.button, .selected] : .button
            button.accessibilityCustomActions = [
                moveUp.map { move in
                    UIAccessibilityCustomAction(name: "Move Up") { _ in move() }
                },
                moveDown.map { move in
                    UIAccessibilityCustomAction(name: "Move Down") { _ in move() }
                },
            ].compactMap { $0 }
        }
    }

    private struct TouchSelectedTabBounds: ViewModifier {
        struct Preference: PreferenceKey {
            static let defaultValue: [TabStackItem: Anchor<CGRect>] = [:]

            static func reduce(value: inout Value, nextValue: () -> Value) {
                value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
            }
        }

        let id: UUID
        let target: UUID?

        func body(content: Content) -> some View {
            content
                .id(id)
                .anchorPreference(key: Preference.self, value: .bounds) { target == nil ? [:] : [.tab(id): $0] }
        }
    }

    struct WorkspaceSidebarActions {
        let selectTab: (UUID) -> Void
        let newTab: () -> Void
        let renameTab: (AvenTab) -> Void
        let editPinnedURL: (AvenTab) -> Void
        let searchFolder: (AvenFolder, UUID) -> Void
        let editFolder: (AvenFolder, UUID) -> Void
        let groupTabs: (UUID, UUID) -> Void
        let clearTabs: (UUID) -> Void
    }
#endif
