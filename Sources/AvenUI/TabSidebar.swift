import AppKit
import AvenKit
import SwiftUI

enum TabEdit: Identifiable {
    case icon(UUID), address(UUID), folderIcon(UUID), newSpace(UUID), group(UUID, UUID)
    var id: String { String(describing: self) }
    var target: UUID {
        switch self { case .icon(let id), .address(let id), .folderIcon(let id), .newSpace(let id): id; case .group(_, let target): target }
    }
}

struct TabEditRequest: Identifiable {
    let edit: TabEdit
    let spaceID: UUID
    var id: String { edit.id + spaceID.uuidString }
}

struct TabFavicon: View {
    let tab: AvenTab
    @ObservedObject var store: AvenStore
    var size: CGFloat = 16
    var body: some View {
        Group {
            if let icon = tab.icon { Text(icon).font(.system(size: size)) }
            else if let image = store.pages[tab.id]?.favicon ?? tab.faviconData.flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFit()
            } else { Image(systemName: "globe").font(.system(size: size - 2)).foregroundStyle(.secondary) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct TabDrop: ViewModifier {
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    let target: TabDropTarget
    var group: ((UUID, UUID) -> Void)?
    @State private var id = UUID()
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.tabDropBounds) private var bounds
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var incomingSplit: SidebarSplitDrop? {
        drag.targetID == id ? drag.sidebarSplit : nil
    }
    private var targeted: Bool { drag.targetID == id && target.isArea }
    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .background(
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear.onAppear { register(frame) }.onChange(of: frame) { register(frame) }
                        .onChange(of: drag.tabID) { register(frame) }
                        .onChange(of: bounds) { register(frame) }
                        .onChange(of: dropEnabled) { register(frame) }
                }
            )
            .background(.tint.opacity(targeted ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    .tint.opacity(targeted ? 0.8 : 0), lineWidth: 2
                ).allowsHitTesting(false)
            )
            .overlay {
                if let incomingSplit {
                    SplitSidebarStrip(tabIDs: incomingSplit.ids, store: store, dropID: drag.tabID)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: incomingSplit)
            .onDisappear { drag.remove(id) }
    }
    private func register(_ frame: CGRect) {
        guard dropEnabled else { drag.remove(id); return }
        if case .tab(let row) = target, row == drag.tabID { drag.remove(id); return }
        guard let space = store.workspace.spaces.first(where: { $0.id == spaceID }) else { drag.remove(id); return }
        // Global geometry already includes the row's source-removal offset.
        let hit = target.hitFrame(frame, in: space, moving: drag.tabID)
        let clipped = bounds.map { hit.intersection($0) } ?? hit
        let store = store, target = target, owner = spaceID, group = group, area = id
        let resolve = { [weak drag] (moving: UUID, point: CGPoint) -> TabDropLocation? in
            guard let space = store.workspace.spaces.first(where: { $0.id == owner }) else { return nil }
            let fromPane = drag?.isSplitSource == true
            let movingGroup = !fromPane && store.space(containingTab: moving)?.split(containing: moving) != nil
            let allowSplit: Bool
            if case .tab = target, !fromPane, !movingGroup, store.librarySection == nil,
                store.space.id == owner, space.tabs.contains(where: { $0.id == moving })
            {
                allowSplit = true
            } else {
                allowSplit = false
            }
            guard let result = target.location(
                in: space, moving: moving, at: point, frame: frame, allowSplit: allowSplit,
                groupPinned: !fromPane && !movingGroup
                    && (store.librarySection != nil || drag?.modifiers.contains(.option) == true))
            else { return nil }
            if movingGroup && (result.placement != .tabs || store.space(containingTab: moving)?.id != owner) {
                return nil
            }
            return result
        }
        drag.register(
            id, frame: clipped, priority: target.priority,
            accepts: { resolve($0, $1) != nil }, insertion: { resolve($0, $1)?.line },
            cue: { moving, point in
                guard let location = resolve(moving, point) else { return nil }
                if let plan = location.split { return .splitRow(plan) }
                if location.line == nil { return .area(area) }
                return .insertion(
                    space: owner, placement: location.placement, before: location.before, groupWith: location.groupWith)
            }
        ) { [weak drag] moving, point in
            guard store.tab(moving) != nil, let location = resolve(moving, point), location.split == nil
            else { return }
            if drag?.isSplitSource != true, store.space(containingTab: moving)?.split(containing: moving) != nil {
                store.reorderSplit(moving, before: location.before, inSpace: owner)
            } else if let other = location.groupWith {
                group?(moving, other)
            } else {
                store.placeTab(moving, in: location.placement, before: location.before, inSpace: owner)
            }
        }
    }
}

struct EssentialsGrid: View {
    @ObservedObject var store: AvenStore
    var space: AvenSpace? = nil
    let edit: (TabEdit) -> Void
    var open: (() -> Void)? = nil
    @State private var dropID = UUID()
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: AvenSpace { space ?? store.space }
    private var ids: [UUID] { current.standaloneTabs.filter(\.isEssential).map(\.id) }
    private var prospectiveIDs: [UUID]? {
        guard let moving = drag.tabID, store.tab(moving) != nil else { return nil }
        let remaining = ids.filter { $0 != moving }
        return remaining.count < AvenSpace.essentialsLimit ? remaining + [moving] : nil
    }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88) }
    var body: some View {
        let previewIDs = drag.targetID == dropID ? prospectiveIDs : nil
        let visibleIDs = previewIDs ?? ids.filter { $0 != drag.tabID }
        let hosts = ids + (previewIDs ?? []).filter { !ids.contains($0) }
        GeometryReader { geometry in
            let frame = geometry.frame(in: .global)
            let normal = EssentialsLayout(ids: ids, width: geometry.size.width)
            let local = CGPoint(x: drag.location.x - frame.minX, y: drag.location.y - frame.minY)
            let layout = previewIDs.flatMap { _ in drag.tabID.flatMap { normal.preview($0, at: local) } }
                ?? EssentialsLayout(ids: visibleIDs, width: geometry.size.width)
            ZStack(alignment: .topLeading) {
                if layout.ids.isEmpty {
                    Text("Drag tabs here for Essentials").font(.system(size: 11)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).frame(height: 48)
                        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                }
                ForEach(hosts, id: \.self) { id in
                    if let tab = store.tab(id) {
                        let index = layout.ids.firstIndex(of: id) ?? 0
                        EssentialTile(
                            tab: tab, space: current, store: store, edit: edit, open: open,
                            placeholder: previewIDs != nil && drag.tabID == id
                        )
                        .opacity(layout.ids.contains(id) ? 1 : 0)
                        .frame(width: layout.tileWidth, height: EssentialsLayout.tileHeight)
                        .offset(x: layout.position(index).x, y: layout.position(index).y)
                    }
                }
            }.frame(width: geometry.size.width, height: layout.height, alignment: .topLeading)
                .animation(motion, value: layout.ids)
                .contentShape(Rectangle())
                .onAppear { register(frame) }
                .onChange(of: frame) { register(frame) }
                .onChange(of: prospectiveIDs) { register(frame) }
                .onChange(of: dropEnabled) { register(frame) }
        }.frame(height: EssentialsLayout(ids: visibleIDs, width: 0).height)
            .animation(motion, value: visibleIDs)
            .onDisappear { drag.remove(dropID) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Essentials")
    }
    private func register(_ frame: CGRect) {
        guard dropEnabled else { drag.remove(dropID); return }
        let width = prospectiveIDs.map { EssentialsLayout(ids: $0, width: frame.width).tileWidth }
        let owner = current.id
        let preview = { [store] (moving: UUID, point: CGPoint) -> EssentialsLayout? in
            guard let space = store.workspace.spaces.first(where: { $0.id == owner }), store.tab(moving) != nil else {
                return nil
            }
            let normal = EssentialsLayout(ids: space.standaloneTabs.filter(\.isEssential).map(\.id), width: frame.width)
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            return normal.preview(moving, at: local)
        }
        drag.register(
            dropID, frame: frame, priority: 0, essentialWidth: width,
            accepts: { [weak drag, store] moving, _ in
                drag?.isSplitSource == true || store.space(containingTab: moving)?.split(containing: moving) == nil
            },
            cue: { moving, point in
                guard let layout = preview(moving, point) else { return nil }
                return .insertion(
                    space: owner, placement: .essentials, before: layout.next(after: moving), groupWith: nil)
            }
        ) { [store] moving, point in
            store.placeTab(moving, in: .essentials, before: preview(moving, point)?.next(after: moving), inSpace: owner)
        }
    }
}

private struct EssentialTile: View {
    let tab: AvenTab
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    var placeholder = false
    @State private var renaming = false
    private var developer: Bool { !placeholder && store.sidebarDeveloperTabID == tab.id }

    var body: some View {
        Group {
            if renaming {
                InlineTitle(value: tab.displayTitle, font: .system(size: 13), editing: $renaming) {
                    store.renameTab(tab.id, name: $0)
                }
                .padding(.horizontal, 8).frame(height: 52)
            } else {
                Button {
                    store.selectTab(tab.id); open?()
                } label: {
                    TabFavicon(tab: tab, store: store, size: 24).frame(maxWidth: .infinity).frame(height: 52)
                }.buttonStyle(AvenButtonStyle(layout: .row)).help(tab.displayTitle).accessibilityLabel(
                    "Essential \(tab.displayTitle)"
                )
                .accessibilityValue(developer ? "Developer Mode" : "")
                .modifier(TabDragSource(id: tab.id))
                .contextMenu {
                    TabContextMenu(
                        tab: tab, space: space, store: store, edit: edit, rename: { renaming = true }, open: open)
                }
            }
        }.opacity(placeholder ? 0 : 1).frame(maxWidth: .infinity)
            .background { if developer { SidebarDeveloperStripes(radius: 12) } }
            .background(
                .primary.opacity(placeholder ? 0 : space.selectedTabID == tab.id ? 0.20 : 0.10),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                if placeholder {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.tint.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                        .allowsHitTesting(false)
                }
            }.accessibilityHidden(placeholder)
            .environment(\.sidebarHoverEnabled, space.selectedTabID != tab.id)
    }
}

struct TabList: View {
    private struct ScrollEdges: Equatable {
        var above = false
        var below = false
    }

    @ObservedObject var store: AvenStore
    var space: AvenSpace? = nil
    var manager = false
    let edit: (TabEdit) -> Void
    var open: (() -> Void)? = nil
    @State private var contentHeight: CGFloat = 0
    @State private var scrollEdges = ScrollEdges()
    private var current: AvenSpace { space ?? store.space }
    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let order = TabStackOrder(space: current, manager: manager)
            let selectedRow = current.activeSplit?.anchor ?? current.selectedTabID
            let target = selectedRow.map(TabStackItem.tab).flatMap { !manager && order.items.contains($0) ? $0 : nil }
            let targetIsPinned = target.map(order.pins.contains) ?? false
            let bottomRoom =
                manager ? 0 : (contentHeight > height + 0.5 ? height * 0.25 : min(30, max(0, height - contentHeight)))
            ScrollView {
                VStack(spacing: 3) {
                    if !store.isPrivate && !order.pins.isEmpty {
                        let showsPinPlaceholder = !manager && order.pins == [.pinsEnd]
                        // A lazy height estimate here can shift the scroll anchor of the regular tabs below.
                        let pinHeight = CGFloat(order.pins.count - 1) * order.pitch + (showsPinPlaceholder ? 32 : 0)
                        LazyVStack(spacing: 3) {
                            ForEach(order.pins, id: \.self) { item in
                                pinRow(item, showsPlaceholder: showsPinPlaceholder)
                            }
                        }
                        .frame(height: pinHeight, alignment: .top)
                        .transformAnchorPreference(key: SidebarRowBounds.self, value: .bounds) { $0[.pins] = $1 }
                        .transition(.opacity)
                    }
                    if !manager || current.tabs.contains(where: { $0.pinned }) || !current.folders.isEmpty {
                        HStack(spacing: 0) {
                            Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.5)
                            Button {
                                store.clearTabs(inSpace: current.id)
                            } label: {
                                Label("Clear", systemImage: "arrow.down").font(.system(size: 10, weight: .medium))
                                    .lineLimit(1).padding(.horizontal, 10).frame(height: 20).contentShape(Rectangle())
                            }.buttonStyle(AvenButtonStyle(layout: .row)).foregroundStyle(.secondary)
                                .disabled(!current.tabs.contains { !$0.pinned && store.pages[$0.id]?.audible != true })
                                .help("Archive Tabs").accessibilityLabel("Clear Tabs in \(current.name)")
                                .padding(.leading, 8)
                                .modifier(SidebarSecondaryControl(collapseWidth: true))
                        }.padding(.horizontal, 10).modifier(TabRowMotion(item: .divider))
                    }
                    VStack(spacing: 3) {
                        if !manager {
                            Button {
                                store.selectSpace(current.id); open?(); store.showCommandBar()
                            } label: {
                                Label("New Tab", systemImage: "plus").font(.system(size: 13)).foregroundStyle(
                                    .secondary
                                )
                                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).frame(
                                    height: 36)
                            }.buttonStyle(AvenButtonStyle(layout: .row)).help(store.shortcutHelp("New Tab", .newTab))
                                .modifier(TabRowMotion(item: .newTab))
                            if store.releaseNotesSpaceID == current.id {
                                WhatsNewSidebarTab(store: store)
                            }
                        }
                        LazyVStack(spacing: 3) {
                            ForEach(order.regular, id: \.self) { item in
                                if case .tab(let id) = item, let tab = current.tabs.first(where: { $0.id == id }) {
                                    if let split = current.split(containing: id) {
                                        SplitSidebarRow(split: split, space: current, store: store, open: open)
                                    } else {
                                        SidebarTab(tab: tab, space: current, store: store, edit: edit, open: open)
                                    }
                                }
                            }
                        }
                        .transformAnchorPreference(key: SidebarRowBounds.self, value: .bounds) { $0[.tabs] = $1 }
                        Spacer(minLength: manager ? 30 : 0)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.bottom, bottomRoom)
                        .modifier(TabDrop(store: store, spaceID: current.id, target: .area(.tabs)))
                }
                .padding(.horizontal, 8)
                .onGeometryChange(for: CGFloat.self) {
                    max(0, $0.size.height - bottomRoom)
                } action: {
                    contentHeight = $0
                }
                .frame(minHeight: height, alignment: .top)
                .onGeometryChange(for: ScrollEdges.self) { proxy in
                    guard !manager, proxy.size.height > height + 0.5 else { return ScrollEdges() }
                    let frame = proxy.frame(in: .scrollView(axis: .vertical))
                    return ScrollEdges(above: frame.minY < -0.5, below: frame.maxY > height + 0.5)
                } action: {
                    scrollEdges = $0
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .overlay(alignment: .top) { scrollEdge.opacity(scrollEdges.above ? 1 : 0) }
            .overlay(alignment: .bottom) { scrollEdge.opacity(scrollEdges.below ? 1 : 0) }
            .modifier(
                SidebarTabReveal(
                    target: target, order: targetIsPinned ? order.pins : order.regular,
                    section: targetIsPinned ? .pins : .tabs)
            )
            .environment(\.tabDropBounds, geometry.frame(in: .global))
            .environment(\.tabStackOrder, order)
        }
    }

    @ViewBuilder private func pinRow(_ item: TabStackItem, showsPlaceholder: Bool) -> some View {
        switch item {
        case .tab(let id):
            if let tab = current.tabs.first(where: { $0.id == id }) {
                SidebarTab(tab: tab, space: current, store: store, edit: edit, open: open)
                    .padding(.leading, tab.folderID == nil ? 0 : 16)
            }
        case .folder(let id):
            if let folder = current.folders.first(where: { $0.id == id }) {
                FolderRow(folder: folder, space: current, store: store, edit: edit, open: open)
            }
        case .pinsEnd:
            Group {
                if showsPlaceholder {
                    Text("Drag tabs here to pin").font(.system(size: 11)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .modifier(TabDrop(store: store, spaceID: current.id, target: .area(.pins)))
                } else {
                    Color.clear.frame(height: 12)
                        .modifier(TabDrop(store: store, spaceID: current.id, target: .end(.pins)))
                        .frame(height: 0)
                }
            }.modifier(TabRowMotion(item: .pinsEnd))
        default:
            EmptyView()
        }
    }

    private var scrollEdge: some View {
        Rectangle().fill(.primary.opacity(0.14)).frame(height: 0.5).padding(.horizontal, 8)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct SplitSidebarStrip: View {
    let tabIDs: [UUID]
    @ObservedObject var store: AvenStore
    var selectedID: UUID?
    var dropID: UUID?
    var select: ((UUID) -> Void)?
    var closePane: ((UUID) -> Void)?
    var closeGroup: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var inactive: Bool { select != nil && selectedID == nil }
    private var rowOpacity: Double {
        if select == nil { return 0.08 }
        if inactive { return hovered ? 0.10 : 0 }
        return 0.16
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabIDs, id: \.self) { id in
                if let tab = store.tab(id) { segment(tab) }
            }
        }
        .padding(4)
        .frame(height: 37)
        .background(.primary.opacity(rowOpacity), in: RoundedRectangle(cornerRadius: 11))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
    }

    private func segment(_ tab: AvenTab) -> some View {
        let last = tab.id == tabIDs.last
        let isDrop = dropID == tab.id
        let developer = selectedID == tab.id && store.sidebarDeveloperTabID == tab.id
        return HStack(spacing: 0) {
            if let select {
                Button {
                    select(tab.id)
                } label: {
                    label(tab)
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .environment(\.sidebarHoverEnabled, false)
                .help(tab.displayTitle)
                .accessibilityLabel(tab.displayTitle)
                .accessibilityValue(developer ? "Developer Mode" : "")
                .accessibilityAddTraits(selectedID == tab.id ? .isSelected : [])
            } else {
                label(tab)
            }
            if inactive, last, let closeGroup {
                closeButton("Close Split View", wholeGroup: true, action: closeGroup)
            } else if selectedID != nil, let closePane {
                closeButton("Close \(tab.displayTitle)") { closePane(tab.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { if developer { SidebarDeveloperStripes(radius: 7) } }
        .background(
            isDrop ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(segmentOpacity(tab.id))),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .overlay {
            if isDrop {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .trailing) {
            if inactive && !last {
                Rectangle().fill(.primary.opacity(0.16))
                    .frame(width: 1, height: 15)
                    .offset(x: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func segmentOpacity(_ id: UUID) -> Double {
        if inactive { return 0 }
        return selectedID == id ? 0.15 : 0.08
    }

    private func closeButton(_ title: String, wholeGroup: Bool = false, action: @escaping () -> Void) -> some View {
        let size: CGFloat = wholeGroup ? 24 : 21
        return Button(action: action) {
            Image(systemName: "xmark").font(.system(size: wholeGroup ? 11 : 9, weight: .semibold))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(size), radius: 6))
        .background(.primary.opacity(wholeGroup ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
        .padding(.trailing, 2)
        .help(title)
        .accessibilityLabel(title)
        .opacity(hovered ? 1 : 0)
        .allowsHitTesting(hovered)
        .accessibilityHidden(!hovered)
    }

    private func label(_ tab: AvenTab) -> some View {
        HStack(spacing: 6) {
            TabFavicon(tab: tab, store: store, size: 14)
            Text(tab.displayTitle)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct SplitSidebarRow: View {
    let split: AvenSplit
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    var open: (() -> Void)?

    var body: some View {
        SplitSidebarStrip(
            tabIDs: split.tabIDs, store: store,
            selectedID: space.activeSplit?.id == split.id ? space.selectedTabID : nil,
            select: { id in
                store.selectTab(id); open?()
            },
            closePane: { store.closeTab($0) },
            closeGroup: { store.closeSplitGroup(split, inSpace: space.id) }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Split View")
        .modifier(TabDragSource(id: split.anchor))
        .modifier(TabDrop(store: store, spaceID: space.id, target: .tab(split.anchor)))
        .modifier(TabRowMotion(item: .tab(split.anchor)))
        .contextMenu {
            Button("Unsplit Tabs") { store.dissolveSplit(split.id, inSpace: space.id) }
            Button("Close Split View") { store.closeSplitGroup(split, inSpace: space.id) }
        }
    }
}

private struct SidebarTab: View {
    let tab: AvenTab
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    var detail = false
    @State private var hovered = false
    @State private var returnHovered = false
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.quickViewCoordinator) private var quickViews
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming = false
    private var away: Bool { tab.isAwayFromPinnedURL }
    private var selected: Bool { space.selectedTabID == tab.id }
    private var developer: Bool { selected && store.sidebarDeveloperTabID == tab.id }
    private var rowHeight: CGFloat { detail ? 44 : 37 }
    private var showHint: Bool { away && returnHovered && !renaming && drag.tabID != tab.id }
    var body: some View {
        Group {
            if renaming { row }
            else {
                row
                    .modifier(TabDragSource(id: tab.id))
                    .modifier(
                        TabDrop(store: store, spaceID: space.id, target: .tab(tab.id), group: { edit(.group($0, $1)) })
                    )
                    .contextMenu { TabContextMenu(tab: tab, space: space, store: store, edit: edit, rename: { renaming = true }, open: open) }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(tab.displayTitle)
            .accessibilityValue(developer ? "Developer Mode" : "")
            .accessibilityHidden(drag.tabID == tab.id)
            .modifier(TabRowMotion(item: .tab(tab.id)))
    }
    private func activate() { store.selectTab(tab.id); open?() }
    private var row: some View {
        HStack(spacing: 0) {
            if away {
                Button {
                    store.returnToPinnedURL(tab.id); open?()
                } label: {
                    TabFavicon(tab: tab, store: store, size: detail ? 15 : 16)
                }
                .buttonStyle(
                    AvenButtonStyle(
                        layout: .icon(37), radius: selected ? (detail ? 5 : 11) : 8,
                        trailingRadius: selected ? 0 : nil)
                )
                .environment(\.sidebarHoverEnabled, true)
                .accessibilityLabel("Back to pinned URL").disabled(renaming)
                .onHover { returnHovered = $0 }
            } else {
                Button(action: activate) { TabFavicon(tab: tab, store: store, size: detail ? 15 : 16) }
                    .buttonStyle(AvenButtonStyle(layout: .icon(37))).accessibilityLabel(tab.displayTitle).disabled(
                        renaming
                    )
                    .environment(\.sidebarHoverEnabled, false)
            }
            if renaming {
                rowLabel
            } else {
                Button(action: activate) { rowLabel }.buttonStyle(AvenButtonStyle(layout: .row))
                    .environment(\.sidebarHoverEnabled, away && !selected).accessibilityLabel(tab.displayTitle)
            }
            if !detail {
                closeButton.padding(.trailing, 6).opacity(hovered && !renaming ? 1 : 0).disabled(!hovered || renaming)
                    .accessibilityHidden(!hovered || renaming)
            }
            if !detail && !renaming, let quickViews {
                QuickViewTabButton(
                    coordinator: quickViews,
                    selected: store.librarySection == nil && space.id == store.space.id && space.selectedTabID == tab.id
                )
            }
        }.environment(\.sidebarHoverEnabled, !selected).frame(height: rowHeight)
            .background { if developer { SidebarDeveloperStripes(radius: detail ? 5 : 11) } }
            .background(
                Color.primary.opacity(!detail && selected ? 0.16 : !selected && !away && hovered ? 0.10 : 0),
                in: RoundedRectangle(cornerRadius: detail ? 5 : 11)
            )
            .contentShape(Rectangle()).onHover {
                hovered = $0; if !$0 { returnHovered = false }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
    }
    @ViewBuilder private var rowLabel: some View { if away { awayLabel } else { regularLabel } }
    private var regularLabel: some View {
        title.padding(.trailing, 10).frame(maxWidth: .infinity).frame(height: rowHeight).contentShape(Rectangle())
    }
    private var awayLabel: some View {
        HStack(spacing: 4) {
            Text("/").font(.system(size: 17, weight: .medium)).foregroundStyle(.tertiary)
                .opacity(showHint ? 0 : 1).frame(width: showHint ? 0 : 5).accessibilityHidden(true)
            title
        }.padding(.trailing, 10).frame(maxWidth: .infinity).frame(height: rowHeight).contentShape(Rectangle())
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.9), value: showHint)
    }
    private var title: some View {
        ZStack(alignment: .leading) {
            InlineTitle(value: tab.displayTitle, font: .system(size: 13, weight: space.selectedTabID == tab.id ? .medium : .regular), editing: $renaming) {
                store.renameTab(tab.id, name: $0)
            }.offset(y: detail || showHint ? -7 : 0)
            if away || detail {
                Group {
                    if detail && !showHint {
                        if let visited = tab.lastVisitedAt { Text(visited, format: .relative(presentation: .named)) }
                        else { Text(tab.url.host ?? "Not opened yet") }
                    } else { Text("Back to pinned URL") }
                }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .offset(y: detail || showHint ? 9 : rowHeight).opacity(detail || showHint ? 1 : 0)
                    .accessibilityHidden(!detail && !showHint)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).frame(height: rowHeight).clipped()
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.9), value: showHint)
    }
    private var closeButton: some View {
        let removesPin = store.canRemoveUnloadedPin(tab.id)
        let title = removesPin ? "Close Pinned Tab" : tab.pinned ? "Reset Pin" : "Close Tab"
        return Button {
            if removesPin {
                store.removeUnloadedPin(tab.id)
            } else {
                store.closeTab(tab.id)
            }
        } label: {
            Image(systemName: removesPin ? "minus" : "xmark").font(.system(size: 10, weight: .medium))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(24))).help(title).accessibilityLabel(title)
        .environment(\.sidebarHoverEnabled, true)
    }
}

private struct FolderRow: View {
    let folder: AvenFolder
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    @State private var preview = false
    @State private var insidePreview = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var renaming = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var contents: [AvenTab] { space.standaloneTabs.filter { $0.folderID == folder.id } }
    private var matches: [AvenTab] {
        contents.filter { query.isEmpty || $0.displayTitle.localizedCaseInsensitiveContains(query) || $0.url.absoluteString.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 9) {
                FolderIcon(icon: folder.icon, expanded: !folder.collapsed)
                InlineTitle(value: folder.name, font: .system(size: 13, weight: .semibold), editing: $renaming) {
                    store.renameFolder(folder.id, name: $0, inSpace: space.id)
                }
                Spacer()
            }.padding(.horizontal, 10).frame(height: 37).contentShape(Rectangle())
                .background(Color.primary.opacity(hovered || preview ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 11))
                .animation(.easeOut(duration: 0.14), value: hovered)
                .onTapGesture {
                    guard !renaming else { return }
                    hoverTask?.cancel(); preview = false
                    store.toggleFolder(folder.id, inSpace: space.id)
                }
                .accessibilityElement(children: .contain).accessibilityLabel("Folder \(folder.name)")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if !renaming { store.toggleFolder(folder.id, inSpace: space.id) } }
                .modifier(TabDrop(store: store, spaceID: space.id, target: .folderHeader(folder.id)))
                .modifier(TabRowMotion(item: .folder(folder.id)))
                .onHover { inside in
                    hovered = inside
                    hoverTask?.cancel()
                    guard !renaming else { return }
                    hoverTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(inside ? 450 : 180))
                        guard !Task.isCancelled else { return }
                        if inside { preview = true } else if !insidePreview { preview = false }
                    }
                }
                .avenPopover(isPresented: $preview, edge: store.sidebarPosition == .left ? .trailing : .leading, hover: true) { folderPreview }
                .onChange(of: preview) { if !preview { query = "" } }
                .contextMenu {
                    Button("Rename…") { hoverTask?.cancel(); preview = false; renaming = true }
                    Button("Change Icon…") { edit(.folderIcon(folder.id)) }
                    Divider()
                    Button("Remove Folder, Keep Pins") { store.removeFolder(folder.id, inSpace: space.id) }
                }
        }.onDisappear { hoverTask?.cancel() }
    }
    private var folderPreview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search \(folder.name)…", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                    .focused($searchFocused)
                    .onSubmit { if let first = matches.first { store.selectTab(first.id); preview = false; open?() } }
            }.padding(.horizontal, 12).frame(height: 46)
            Divider()
            if matches.isEmpty {
                Text(query.isEmpty ? "This folder is empty" : "No matching tabs").font(.callout).foregroundStyle(.secondary).padding(18)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(matches) { tab in
                            SidebarTab(tab: tab, space: space, store: store, edit: edit, open: { preview = false; open?() }, detail: true)
                        }
                    }
                    .padding(4)
                    .environment(\.tabStackOrder, TabStackOrder(items: matches.map { .tab($0.id) }, pitch: 46))
                    .environment(\.sidebarTracksRowBounds, false)
                }.frame(height: min(266, CGFloat(matches.count) * 46 + 8))
            }
        }.frame(width: 240)
            .onAppear { searchFocused = true }
            .onDisappear {
                if searchFocused && !store.commandBarPresented && store.librarySection == nil {
                    store.selectedPage?.focus()
                }
            }
            .modifier(TabDrop(store: store, spaceID: space.id, target: .area(.folder(folder.id))))
            .onHover { insidePreview = $0; if !$0 { preview = false } }
    }
}

private struct TabContextMenu: View {
    let tab: AvenTab
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    let rename: () -> Void
    var open: (() -> Void)?
    var body: some View {
        Button("Copy Link") { store.copyLink(tab.id) }
        Menu("Share") {
            let services = NSSharingService.sharingServices(forItems: [tab.url])
            ForEach(Array(services.enumerated()), id: \.offset) { _, service in Button(service.title) { service.perform(withItems: [tab.url]) } }
        }
        Divider()
        Button("Change Icon…") { edit(.icon(tab.id)) }
        Button("Rename…", action: rename)
        Button(tab.muted == true ? "Unmute" : "Mute") { store.toggleMute(tab.id) }
        if tab.pinned {
            Menu("Edit Pinned Page") {
                Button("Replace Pinned URL with Current") { store.replacePinnedURL(tab.id) }.disabled((tab.pinnedURL ?? tab.url) == tab.url)
                Button("Edit…") { edit(.address(tab.id)) }
            }
        }
        Divider()
        Button("Open in Split View") { store.openInSplit(tab.id); open?() }
        Button("Duplicate") { store.duplicateTab(tab.id); open?() }
        if let showInNewWindow = store.showTabInNewWindow {
            Button("Show in New Window") { showInNewWindow(tab.id) }
        }
        if !store.isPrivate {
            if let host = WebsiteProfile.host(of: tab.url), WebsiteProfile.allowsAssignment(for: host) {
                Picker(
                    "Website Profile",
                    selection: Binding(
                        get: { store.websiteProfile(for: tab.url) },
                        set: { profile in
                            if let profile { store.assignWebsiteProfile(profile, toTab: tab.id) }
                            else { store.setWebsiteProfile(nil, for: host) }
                        })
                ) {
                    Text("No Website Rule").tag(nil as UUID?)
                    ForEach(store.workspace.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
            }
            Menu("Move to") {
                ForEach(store.workspace.spaces) { target in
                    Button { store.moveTab(tab.id, toSpace: target.id, activate: open == nil) } label: {
                        if target.id == space.id { Label(target.name, systemImage: "checkmark") } else { Text(target.name) }
                    }
                }
                Divider()
                Button("New Space…") { edit(.newSpace(tab.id)) }
            }
            Divider()
            if tab.pinned { Button("Remove Pin") { store.placeTab(tab.id, in: .tabs, inSpace: space.id) } }
            else { Button("Pin") { store.placeTab(tab.id, in: .pins, inSpace: space.id) } }
        }
    }
}

struct TabEditor: View {
    let edit: TabEdit
    @ObservedObject var store: AvenStore
    let spaceID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var profile: UUID
    @State private var validation: String?
    private let icons = ["📁", "💻", "🛠️", "📚", "🌿", "🏠", "💼", "🎨", "🎮", "🎵", "⭐️", "🔖", "🧪", "💬", "📰", "✈️", "🍿", "🛒"]
    init(edit: TabEdit, store: AvenStore, spaceID: UUID? = nil) {
        self.edit = edit; self.store = store
        let owner = spaceID.flatMap { id in store.workspace.spaces.first { $0.id == id } } ?? store.space(containingTab: edit.target) ?? store.space
        self.spaceID = owner.id
        let tab = store.tab(edit.target)
        let folder = owner.folders.first { $0.id == edit.target }
        let value: String
        switch edit {
        case .icon: value = tab?.icon ?? ""
        case .address: value = (tab?.pinnedURL ?? tab?.url)?.absoluteString ?? ""
        case .folderIcon: value = folder?.icon ?? "📁"
        case .newSpace, .group: value = ""
        }
        _text = State(initialValue: value); _profile = State(initialValue: owner.profileID)
    }
    private var iconMode: Bool { switch edit { case .icon, .folderIcon: true; default: false } }
    private var title: String {
        switch edit { case .icon, .folderIcon: "Change Icon"; case .address: "Edit Pinned Page"; case .newSpace: "Move to New Space"; case .group: "New Folder" }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title2.weight(.semibold))
            if iconMode {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                    ForEach(icons, id: \.self) { icon in
                        Button { text = icon } label: {
                            Text(icon).font(.system(size: 24)).frame(width: 40, height: 40)
                                .background(.primary.opacity(text == icon ? 0.16 : 0.04), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(AvenButtonStyle(layout: .icon(40))).accessibilityLabel(icon)
                    }
                }
                EmojiField(value: $text)
                if case .icon = edit { Button("Use Website Icon") { store.setTabIcon(edit.target, icon: nil); dismiss() } }
            } else {
                TextField(title == "New Folder" ? "Folder name" : "Name or URL", text: $text).textFieldStyle(.roundedBorder).onSubmit(save)
                if let validation { Text(validation).font(.callout).foregroundStyle(.red) }
                if case .newSpace = edit {
                    Picker("Profile", selection: $profile) { ForEach(store.workspace.profiles) { profile in Text(profile.name).tag(profile.id) } }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(26).frame(width: 350)
    }
    private func save() {
        switch edit {
        case .icon(let id): store.setTabIcon(id, icon: text)
        case .address(let id):
            guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), NavigationInput.isAllowed(url) else {
                validation = "Enter a valid browser address."; return
            }
            store.editPinnedURL(id, address: text)
        case .folderIcon(let id): store.setFolderIcon(id, icon: text, inSpace: spaceID)
        case .newSpace(let id): store.moveTabToNewSpace(id, name: text, profileID: profile)
        case .group(let moving, let target): store.groupTabs(moving, withPinned: target, name: text)
        }
        dismiss()
    }
}
