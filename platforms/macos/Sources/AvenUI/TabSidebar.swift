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
        let tab = store.tabForDisplay(tab)
        Group {
            if tab.folioID != nil {
                Image(avenSymbol: "doc.text", size: size - 2)
            } else if let icon = tab.icon {
                SpaceIcon(symbol: icon).font(.system(size: size))
            } else if let image = store.pages[tab.id]?.favicon ?? tab.faviconData.flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFit()
            } else { Image(avenSymbol: "globe", size: size - 2).foregroundStyle(.secondary) }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

private struct TabDrop: ViewModifier {
    let store: AvenStore
    let spaceID: UUID
    let target: TabDropTarget
    var lastFolderPin: UUID?
    var group: ((UUID, UUID) -> Void)?
    private final class Measurement {
        let id = UUID()
        var frame: CGRect?
        var mounted = false
    }

    @State private var measurement = Measurement()
    private var id: UUID { measurement.id }
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.tabDropBounds) private var bounds
    @Environment(\.tabListOrigin) private var origin
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var incomingSplit: SidebarSplitDrop? {
        drag.targetID == id ? drag.sidebarSplit : nil
    }
    private var targeted: Bool {
        drag.targetID == id && target.showsHighlight(insertionFrame: drag.insertionFrame)
    }
    private struct Placement: Equatable {
        let frame: CGRect
        let viewport: CGRect?
        let lastPin: UUID?
    }

    func body(content: Content) -> some View {
        let enabled = dropEnabled
        let viewport = bounds
        let list = origin?.id
        let last = lastFolderPin
        return content.contentShape(Rectangle())
            .onGeometryChange(for: Placement?.self) { geometry in
                guard enabled else { return nil }
                return Placement(
                    frame: geometry.frame(in: list.map { .named($0) } ?? .global), viewport: viewport, lastPin: last)
            } action: { placement in
                measurement.frame = placement?.frame
                guard measurement.mounted else { return }
                if let placement { register(placement.frame) } else { drag.remove(id) }
            }
            .onAppear {
                // Reappearing lazy rows can keep their document coordinates.
                measurement.mounted = true
                if let frame = measurement.frame { register(frame) }
            }
            .background {
                if targeted { RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.09)) }
            }
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(.tint.opacity(0.8), lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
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
            .onDisappear {
                measurement.mounted = false
                drag.remove(id)
            }
    }
    private func register(_ frame: CGRect) {
        guard dropEnabled else { drag.remove(id); return }
        // Incoming drags from other windows need current frames even while idle.
        // Read the live workspace only when resolving an actual drop.
        let hit = target.hitFrame(frame, lastFolderPin: lastFolderPin)
        let origin = origin
        let store = store, target = target, owner = spaceID, group = group, area = id
        let isSource = { [weak drag] (moving: UUID, point: CGPoint) in
            if case .tab(let row) = target {
                let frame = origin?.global(frame) ?? frame
                return frame.contains(point) && (drag?.movingIDs(for: moving) ?? [moving]).contains(row)
                    && drag?.isSplitSource != true
            }
            return false
        }
        let resolve = { [weak drag] (moving: UUID, point: CGPoint) -> TabDropLocation? in
            guard let space = store.presentationWorkspace.spaces.first(where: { $0.id == owner }) else { return nil }
            let frame = origin?.global(frame) ?? frame
            let movingIDs = drag?.movingIDs(for: moving) ?? [moving]
            let multiple = movingIDs.count > 1
            let fromPane = drag?.isSplitSource == true
            let movingGroup =
                !multiple && !fromPane && store.space(containingTab: moving)?.split(containing: moving) != nil
            let allowSplit: Bool
            if case .tab = target, !multiple, !fromPane, !movingGroup, store.librarySection == nil,
                store.space.id == owner, space.tabs.contains(where: { $0.id == moving })
            {
                allowSplit = true
            } else {
                allowSplit = false
            }
            guard
                let result = target.location(
                    in: space, moving: moving, at: point, frame: frame, allowSplit: allowSplit,
                    groupPinned: !multiple && !fromPane && !movingGroup
                        && drag?.modifiers.contains(.option) != true,
                    excluding: Set(movingIDs), openTabIDs: store.openSidebarTabIDs(in: space))
            else { return nil }
            guard
                store.canPlaceSidebarTabs(
                    movingIDs, in: result.placement, before: result.before, beforeFolder: result.beforeFolder,
                    inSpace: owner)
            else {
                return nil
            }
            if movingGroup && (result.placement != .tabs || store.space(containingTab: moving)?.id != owner) {
                return nil
            }
            return result
        }
        drag.register(
            id, frame: hit, priority: target.priority, origin: origin, viewport: bounds,
            accepts: { isSource($0, $1) || resolve($0, $1) != nil }, insertion: { resolve($0, $1)?.line },
            cue: { moving, point in
                guard !isSource(moving, point) else { return nil }
                guard let location = resolve(moving, point) else { return nil }
                if let plan = location.split { return .splitRow(plan) }
                if location.line == nil { return .area(area) }
                return .insertion(
                    space: owner, placement: location.placement, before: location.beforeFolder ?? location.before,
                    groupWith: location.groupWith)
            }
        ) { [weak drag] moving, point in
            guard !isSource(moving, point), store.tab(moving) != nil, let location = resolve(moving, point),
                location.split == nil
            else { return }
            let movingIDs = drag?.movingIDs(for: moving) ?? [moving]
            if movingIDs.count > 1 {
                store.placeSidebarTabs(
                    movingIDs, in: location.placement, before: location.before, beforeFolder: location.beforeFolder,
                    inSpace: owner)
            } else if drag?.isSplitSource != true, store.space(containingTab: moving)?.split(containing: moving) != nil
            {
                store.reorderSplit(moving, before: location.before, inSpace: owner)
            } else if let other = location.groupWith {
                group?(moving, other)
            } else {
                store.placeTab(
                    moving, in: location.placement, before: location.before, beforeFolder: location.beforeFolder,
                    inSpace: owner)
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
    @State private var pointerLocation = CGPoint.zero
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: AvenSpace { space ?? store.space }
    private var ids: [UUID] { current.standaloneTabs.filter(\.isEssential).map(\.id) }
    private var prospectiveIDs: [UUID]? {
        guard let moving = drag.tabID, store.tab(moving) != nil else { return nil }
        let movingIDs = drag.movingIDs(for: moving)
        let remaining = ids.filter { !movingIDs.contains($0) }
        return remaining.count + movingIDs.count <= AvenSpace.essentialsLimit ? remaining + movingIDs : nil
    }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88) }
    var body: some View {
        let previewIDs = drag.targetID == dropID ? prospectiveIDs : nil
        let reordering = previewIDs != nil && drag.tabIDs.contains(where: ids.contains)
        let visibleIDs = previewIDs ?? ids
        let hosts = ids + (previewIDs ?? []).filter { !ids.contains($0) }
        GeometryReader { geometry in
            let frame = dropEnabled ? geometry.frame(in: .global) : .zero
            let normal = EssentialsLayout(ids: ids, width: geometry.size.width)
            let local = CGPoint(x: pointerLocation.x - frame.minX, y: pointerLocation.y - frame.minY)
            let preview = previewIDs.flatMap { _ in normal.preview(drag.tabIDs, at: local) }
            let layout = reordering ? normal : preview ?? normal
            ZStack(alignment: .topLeading) {
                if layout.ids.isEmpty {
                    Text("Drag tabs here for Essentials").font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).frame(height: EssentialsLayout.tileHeight)
                        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
                }
                ForEach(hosts, id: \.self) { id in
                    if let tab = store.tab(id) {
                        let index = layout.ids.firstIndex(of: id) ?? 0
                        EssentialTile(
                            tab: tab, space: current, store: store, edit: edit, open: open,
                            placeholder: previewIDs != nil && !reordering && drag.contains(id)
                        )
                        .opacity(layout.ids.contains(id) ? 1 : 0)
                        .frame(width: layout.tileWidth, height: EssentialsLayout.tileHeight)
                        .offset(x: layout.position(index).x, y: layout.position(index).y)
                    }
                }
                ForEach(reordering ? drag.tabIDs : [], id: \.self) { moving in
                    if let index = preview?.ids.firstIndex(of: moving) {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.tint.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                            .frame(width: preview?.tileWidth ?? layout.tileWidth, height: EssentialsLayout.tileHeight)
                            .offset(x: preview?.position(index).x ?? 0, y: preview?.position(index).y ?? 0)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            }.frame(
                width: geometry.size.width, height: max(layout.height, preview?.height ?? 0), alignment: .topLeading
            )
            .animation(motion, value: layout.ids)
            .contentShape(Rectangle())
            .onAppear { register(frame) }
            .onChange(of: frame) { register(frame) }
            .onChange(of: prospectiveIDs) { register(frame) }
            .onChange(of: dropEnabled) { register(frame) }
        }.frame(height: EssentialsLayout(ids: visibleIDs, width: 0).height)
            .animation(motion, value: visibleIDs)
            .onReceive(drag.pointer.$location) { point in
                if drag.targetID == dropID, pointerLocation != point { pointerLocation = point }
            }
            .onChange(of: drag.targetID) {
                if drag.targetID == dropID { pointerLocation = drag.location }
            }
            .onDisappear { drag.remove(dropID) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Essentials")
    }
    private func register(_ frame: CGRect) {
        guard dropEnabled else { drag.remove(dropID); return }
        let width = prospectiveIDs.map { EssentialsLayout(ids: $0, width: frame.width).tileWidth }
        let owner = current.id
        let preview = { [store, weak drag] (moving: UUID, point: CGPoint) -> EssentialsLayout? in
            guard let space = store.presentationWorkspace.spaces.first(where: { $0.id == owner }),
                store.tab(moving) != nil
            else {
                return nil
            }
            let normal = EssentialsLayout(ids: space.standaloneTabs.filter(\.isEssential).map(\.id), width: frame.width)
            let local = CGPoint(x: point.x - frame.minX, y: point.y - frame.minY)
            return normal.preview(drag?.movingIDs(for: moving) ?? [moving], at: local)
        }
        drag.register(
            dropID, frame: frame, priority: 0, essentialWidth: width,
            accepts: { [weak drag, store] moving, _ in
                store.canPlaceSidebarTabs(drag?.movingIDs(for: moving) ?? [moving], in: .essentials, inSpace: owner)
                    && ((drag?.tabIDs.count ?? 0) > 1 || drag?.isSplitSource == true
                        || store.space(containingTab: moving)?.split(containing: moving) == nil)
            },
            cue: { moving, point in
                guard let layout = preview(moving, point) else { return nil }
                return .insertion(
                    space: owner, placement: .essentials,
                    before: layout.ids.last(where: { drag.contains($0) }).flatMap { layout.next(after: $0) },
                    groupWith: nil)
            }
        ) { [store, weak drag] moving, point in
            let movingIDs = drag?.movingIDs(for: moving) ?? [moving]
            let before = preview(moving, point).flatMap { layout in
                layout.ids.last(where: movingIDs.contains).flatMap { layout.next(after: $0) }
            }
            if movingIDs.count > 1 {
                store.placeSidebarTabs(movingIDs, in: .essentials, before: before, inSpace: owner)
            } else {
                store.placeTab(moving, in: .essentials, before: before, inSpace: owner)
            }
        }
    }
}

struct EssentialTile: View {
    let tab: AvenTab
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    var placeholder = false
    @State private var renaming = false
    @State private var essentialPreview = false
    @State private var essentialPreviewSettings = false
    @State private var hovered = false
    @Environment(\.quickViewCoordinator) private var quickViews
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var selected: Bool { space.selectedTabID == tab.id }
    private var developer: Bool { !placeholder && store.sidebarDeveloperTabID == tab.id }

    var body: some View {
        let tab = store.tabForDisplay(tab)
        Group {
            if renaming {
                InlineTitle(value: tab.displayTitle, font: .system(size: 13), editing: $renaming) {
                    store.renameTab(tab.id, name: $0)
                }
                .padding(.horizontal, 8).frame(height: 52)
            } else {
                Button {
                    store.clickSidebarTab(tab.id, open: open)
                } label: {
                    TabFavicon(tab: tab, store: store, size: 24).frame(maxWidth: .infinity).frame(height: 52)
                }.buttonStyle(AvenButtonStyle(layout: .row, radius: 12, hoverOpacity: 0))
                    .help(tab.isSharedEssential ? "\(tab.displayTitle) · Shared across Spaces" : tab.displayTitle)
                    .accessibilityLabel(
                        tab.isSharedEssential ? "Shared Essential \(tab.displayTitle)" : "Essential \(tab.displayTitle)"
                    )
                    .accessibilityValue(developer ? "Developer Mode" : selected ? "Selected" : "")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu {
                        Button("Show Preview") { essentialPreview = true }
                            .disabled(store.dynamicEssentials.source(for: tab.id) == nil)
                        Button("Customize Preview…") { essentialPreviewSettings = true }
                        Divider()
                        TabContextMenu(
                            tab: tab, space: space, store: store, edit: edit, rename: { renaming = true }, open: open)
                    }
            }
        }.opacity(placeholder ? 0 : 1).frame(maxWidth: .infinity)
            .background { if developer { SidebarDeveloperStripes(radius: 12) } }
            .background {
                if !placeholder {
                    EssentialTileSurface(
                        selected: selected, hovered: hovered,
                        grouped: store.tabSelection.ids.contains(tab.id),
                        colors: EssentialIconColors.colors(
                            icon: tab.icon, image: store.pages[tab.id]?.favicon, data: tab.faviconData))
                }
            }
            .overlay {
                if placeholder {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.tint.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                        .allowsHitTesting(false)
                }
            }.accessibilityHidden(placeholder)
            .modifier(
                TabSelectionStyle(
                    store: store, id: tab.id, active: placeholder || space.selectedTabID == tab.id, radius: 12,
                    selectedOpacity: 0.14)
            )
            .modifier(
                TabDragSource(
                    id: tab.id, enabled: !renaming && !placeholder, selection: store.sidebarActionIDs(for: tab.id))
            )
            .environment(
                \.sidebarHoverEnabled, true
            )
            .modifier(
                DynamicEssentialPreview(
                    store: store, tab: tab, spaceID: space.id, enabled: !renaming && !placeholder,
                    presented: $essentialPreview, configuring: $essentialPreviewSettings)
            )
            .overlay(alignment: .topTrailing) {
                if !placeholder && !renaming, let quickViews {
                    QuickViewTabButton(coordinator: quickViews, tabID: tab.id, cornerBadge: true)
                        .offset(x: 4, y: -8)
                }
            }
            .middleClickClose(tab.id, store: store, enabled: !renaming && !placeholder)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
    }
}

// A single lazy stack estimates unmounted heights from nearby rows. A tall
// folder beside loose pins can then leave a gap on a distant scroll. Reserve
// each folder's projected height, grouping only consecutive loose pins.
private struct PinSection: Identifiable {
    let id: AvenSpace.PinnedItem
    var roots: [AvenSpace.PinnedItem]
    var rows: Int
    var branch: [TabStackItem] = []

    static func sections(_ order: TabStackOrder, tabs: [UUID: AvenTab]) -> [Self] {
        var sections = [Self]()
        var index = 0
        for root in order.roots {
            let start = index
            index += 1
            if case .folder(let id) = root, order.nestedRoots.contains(id) {
                while index < order.pins.count, (order.depths[order.pins[index]] ?? 0) > 0 { index += 1 }
                sections.append(
                    Self(id: root, roots: [root], rows: index - start, branch: Array(order.pins[start..<index])))
                continue
            } else if case .folder(let id) = root {
                while index < order.pins.count, case .tab(let tab) = order.pins[index],
                    tabs[tab]?.folderID == id
                { index += 1 }
            } else if let previous = sections.last?.id, case .tab = previous {
                sections[sections.count - 1].roots.append(root)
                sections[sections.count - 1].rows += 1
                continue
            }
            sections.append(Self(id: root, roots: [root], rows: index - start))
        }
        return sections
    }
}

// Keep the projected height even for unmounted folders. Construct the
// folder value outside the moving geometry reader to preserve its inputs.
private struct FolderSlot<Content: View>: View {
    let viewport: Namespace.ID
    let height: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        GeometryReader { slot in
            let frame = slot.frame(in: .named(viewport))
            // Give expanded folders room to prepare their nested lazy rows
            // before the scroll brings them on screen.
            let margin = frame.height > SidebarPinTarget.height ? height : 3 * SidebarPinTarget.pitch
            if voiceOver || (frame.maxY >= -margin && frame.minY <= height + margin) {
                content.frame(width: slot.size.width, alignment: .top)
            }
        }
    }
}

struct TabList: View {
    @ObservedObject var store: AvenStore
    var space: AvenSpace? = nil
    var manager = false
    var scrollPositions: SidebarScrollPositions? = nil
    let edit: (TabEdit) -> Void
    var open: (() -> Void)? = nil
    @State var pinTarget = SidebarPinTarget()
    @Namespace private var viewport
    @State private var contentHeight: CGFloat = 0
    @State private var folderDisclosure = [UUID: Bool]()
    @State private var folderAnimating = false
    @State private var folderAnimationID = UUID()
    @State private var renamingFolder: UUID?
    @State private var previewedFolder: UUID?
    @State private var folderPreviewPresentationID = UUID()
    @Environment(\.sidebarDropEnabled) private var dropEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var current: AvenSpace { space ?? store.space }
    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let openTabIDs = store.openSidebarTabIDs(in: current)
            let order = TabStackOrder(
                space: current, manager: manager, openTabIDs: openTabIDs, disclosure: folderDisclosure)
            let tabs = Dictionary(current.tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let selectedRow = current.activeSplit?.anchor ?? current.selectedTabID
            let target = selectedRow.map(TabStackItem.tab).flatMap { !manager && order.items.contains($0) ? $0 : nil }
            let pinIndex = target.flatMap { order.pins.firstIndex(of: $0) }
            let bottomRoom =
                manager ? 0 : (contentHeight > height + 0.5 ? height * 0.25 : min(30, max(0, height - contentHeight)))
            ScrollView {
                VStack(spacing: 3) {
                    if store.hasSpaceSidebar && !order.pins.isEmpty {
                        let showsPinPlaceholder = order.pins == [.pinsEnd]
                        let pinHeight =
                            showsPinPlaceholder
                            ? SidebarPinTarget.height : CGFloat(order.pins.count - 1) * SidebarPinTarget.pitch
                        VStack(spacing: 3) {
                            ForEach(PinSection.sections(order, tabs: tabs)) { section in
                                let extent = CGFloat(section.rows) * SidebarPinTarget.pitch - 3
                                if case .folder(let id) = section.id {
                                    FolderSlot(viewport: viewport, height: height) {
                                        if section.branch.isEmpty {
                                            folderRow(id, tabs: order.folderTabs[id] ?? [], openTabIDs: openTabIDs)
                                        } else {
                                            branch(section.branch, order: order, tabs: tabs, openIDs: openTabIDs)
                                        }
                                    }
                                    .frame(height: extent)
                                } else {
                                    LazyVStack(spacing: 3) {
                                        ForEach(section.roots, id: \.self) { item in
                                            if case .tab(let id) = item, let tab = tabs[id] {
                                                SidebarTab(
                                                    tab: tab, space: current, store: store, edit: beginEdit, open: open)
                                            }
                                        }
                                    }
                                    .frame(height: extent, alignment: .top)
                                }
                            }
                            pinsEnd(showsPlaceholder: showsPinPlaceholder)
                        }
                        .frame(height: pinHeight, alignment: .top)
                        .background {
                            if pinIndex != nil {
                                SidebarPinTarget.Origin(target: pinTarget)
                                    .allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                        .transformAnchorPreference(key: SidebarRowBounds.self, value: .bounds) { $0[.pins] = $1 }
                        .transition(.opacity)
                    }
                    if !manager || current.tabs.contains(where: { $0.pinned }) || !current.folders.isEmpty {
                        HStack(spacing: 0) {
                            Rectangle().fill(.primary.opacity(0.12)).frame(height: 0.5)
                            Button {
                                store.clearTabs(inSpace: current.id)
                            } label: {
                                Label("Clear", avenSymbol: "arrow.down").font(.system(size: 10, weight: .medium))
                                    .lineLimit(1).padding(.horizontal, 10).frame(height: 20).contentShape(Rectangle())
                            }.buttonStyle(AvenButtonStyle(layout: .row)).foregroundStyle(.secondary)
                                .disabled(!store.canClearTabs(inSpace: current.id))
                                .help("Archive Tabs").accessibilityLabel("Clear Tabs in \(current.name)")
                                .padding(.leading, 8)
                                .modifier(SidebarSecondaryControl(collapseWidth: true))
                        }.frame(minHeight: 20).padding(.horizontal, 10).modifier(TabRowMotion(item: .divider))
                            .contentShape(Rectangle())
                            .modifier(FolderDestination(store: store, space: current.id, parent: nil))
                    }
                    VStack(spacing: 3) {
                        if !manager {
                            Button {
                                store.selectSpace(current.id); open?(); store.showCommandBar()
                            } label: {
                                Label("New Tab", avenSymbol: "plus").font(.system(size: 13)).foregroundStyle(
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
                        RegularTabRows(
                            snapshot: .init(
                                space: current, order: order, tabs: tabs,
                                enabled: !reduceMotion && !manager && dropEnabled && !store.isSpaceLocked(current.id))
                        ) { id in
                            if let split = current.split(containing: id) {
                                SplitSidebarRow(split: split, space: current, store: store, open: open)
                            } else if let tab = tabs[id] {
                                SidebarTab(tab: tab, space: current, store: store, edit: beginEdit, open: open)
                            }
                        } departing: { id, prior in
                            if let split = prior.space.split(containing: id) {
                                SplitSidebarStrip(tabIDs: split.tabIDs, store: store, snapshot: prior.tabs)
                            } else if let tab = prior.tabs[id] {
                                SidebarTabLabel(
                                    tab: tab, store: store, selected: prior.space.selectedTabID == id,
                                    developer: false, picked: false, detail: false, open: nil,
                                    renaming: .constant(false))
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
                .background {
                    if let scrollPositions, contentHeight > 0 {
                        SidebarScrollPosition(positions: scrollPositions, space: current.id)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .modifier(TabListGeometry())
                .contentShape(Rectangle())
                .onTapGesture(perform: store.clearTabSelection)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Tabs")
                .accessibilityAction(named: "Deselect Tabs", store.clearTabSelection)
                .transformAnchorPreference(key: SidebarRowBounds.self, value: .bounds) { $0[.content] = $1 }
            }
            .coordinateSpace(name: viewport)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .modifier(
                SidebarTabReveal(
                    target: target, order: pinIndex == nil ? order.regular : order.pins,
                    pinIndex: pinIndex, showEdges: !manager, pinTarget: pinTarget)
            )
            .environment(\.tabDropBounds, dropEnabled ? geometry.frame(in: .global) : nil)
            .environment(\.sidebarDropEnabled, dropEnabled && !folderAnimating)
        }
        .onAppear {
            folderAnimationID = UUID(); folderAnimating = false
            folderDisclosure = Dictionary(uniqueKeysWithValues: current.folders.map { ($0.id, $0.collapsed) })
        }
        .onChange(of: current.id) {
            renamingFolder = nil; previewedFolder = nil
        }
        .onChange(of: current.folders) { old, new in
            let before = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0.collapsed) })
            let after = Dictionary(uniqueKeysWithValues: new.map { ($0.id, $0.collapsed) })
            guard before != after else { return }
            let animation = FolderDisclosureMotion.animation(from: before, to: after, reduceMotion: reduceMotion)
            let token = UUID()
            if animation != nil {
                folderAnimationID = token
                folderAnimating = true
            }
            withAnimation(animation, completionCriteria: .removed) {
                folderDisclosure = after
            } completion: {
                if animation != nil, folderAnimationID == token { folderAnimating = false }
            }
        }
    }

    private func collapsed(_ folder: AvenFolder) -> Bool { folderDisclosure[folder.id] ?? folder.collapsed }

    private func beginEdit(_ request: TabEdit) {
        guard case .group(let moving, let target) = request else { edit(request); return }
        let owner = current.id
        store.groupTabs(moving, withPinned: target, name: "New Folder") { folder in
            guard !store.isSpaceLocked(owner),
                store.presentationWorkspace.spaces.first(where: { $0.id == owner })?.folders.contains(where: {
                    $0.id == folder
                }) == true
            else { return }
            renamingFolder = folder
        }
    }

    private func branch(
        _ rows: [TabStackItem], order: TabStackOrder, tabs: [UUID: AvenTab], openIDs: Set<UUID>
    ) -> some View {
        LazyVStack(spacing: 3) {
            ForEach(rows, id: \.self) { item in
                Group {
                    switch item {
                    case .folder(let id):
                        folderRow(
                            id, tabs: order.folderTabs[id] ?? [], openTabIDs: openIDs,
                            headerOnly: true, partial: order.partialFolders.contains(id))
                    case .tab(let id):
                        if let tab = tabs[id] {
                            SidebarTab(
                                tab: tab, space: current, store: store, edit: beginEdit, open: open,
                                lastFolderPin: order.lastBranchPins.contains(id) ? id : nil)
                        }
                    default: EmptyView()
                    }
                }
                .padding(.leading, CGFloat(min(6, order.depths[item] ?? 0)) * 16)
                .transition(.opacity)
            }
        }
    }

    @ViewBuilder private func folderRow(
        _ id: UUID, tabs: [AvenTab], openTabIDs: Set<UUID>, headerOnly: Bool = false, partial: Bool = false
    ) -> some View {
        if let folder = current.folders.first(where: { $0.id == id }) {
            FolderRow(
                folder: folder, contents: tabs, openTabIDs: openTabIDs, headerOnly: headerOnly,
                create: {
                    if let child = store.addSubfolder(to: id, inSpace: current.id) { renamingFolder = child }
                },
                collapsed: partial || collapsed(folder), previewedFolder: $previewedFolder,
                previewPresentationID: folderPreviewPresentationID, space: current, store: store,
                connections: store.liveFolders,
                renaming: Binding(
                    get: { renamingFolder == id },
                    set: { value in
                        if value { renamingFolder = id } else if renamingFolder == id { renamingFolder = nil }
                    }), edit: beginEdit, open: open
            )
        }
    }

    private func pinsEnd(showsPlaceholder: Bool) -> some View {
        Group {
            if showsPlaceholder {
                Text("Drag tabs here to pin").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 37)
                    .modifier(TabDrop(store: store, spaceID: current.id, target: .area(.pins)))
            } else {
                Color.clear.frame(height: 12)
                    .modifier(TabDrop(store: store, spaceID: current.id, target: .end(.pins)))
                    .frame(height: 0)
            }
        }.modifier(TabRowMotion(item: .pinsEnd))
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
    var closeGroupTitle = "Close Split View"
    var draggedIDs = Set<UUID>()
    var selectedForClose = Set<UUID>()
    var snapshot: [UUID: AvenTab]?
    @Environment(\.connectedTabInset) private var connectedInset
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var inactive: Bool { select != nil && selectedID == nil }
    private var rowOpacity: Double {
        if select == nil { return 0.08 }
        if inactive { return hovered && !tabIDs.contains(where: store.tabSelection.ids.contains) ? 0.10 : 0 }
        return 0.16
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabIDs, id: \.self) { id in
                if let tab = snapshot?[id] ?? store.tabForDisplay(id) { segment(tab) }
            }
        }
        .padding(4)
        .frame(height: 37)
        .padding(.vertical, -connectedInset)
        .background(.primary.opacity(rowOpacity), in: RoundedRectangle(cornerRadius: 11))
        .padding(.vertical, connectedInset)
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
                closeButton(closeGroupTitle, wholeGroup: true, action: closeGroup)
            } else if selectedID != nil, let closePane {
                closeButton(
                    selectedForClose.count > 1 && selectedForClose.contains(tab.id)
                        ? "Close Selected Tabs" : "Close \(tab.displayTitle)"
                ) { closePane(tab.id) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .middleClickClose(tab.id, store: store, enabled: select != nil && !isDrop && !draggedIDs.contains(tab.id))
        .opacity(draggedIDs.contains(tab.id) ? 0.35 : 1)
        .accessibilityHidden(draggedIDs.contains(tab.id))
        .background { if developer { SidebarDeveloperStripes(radius: 7) } }
        .background(
            isDrop ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.primary.opacity(segmentOpacity(tab.id))),
            in: RoundedRectangle(cornerRadius: 7)
        )
        .modifier(
            TabSelectionStyle(store: store, id: tab.id, active: selectedID == tab.id, radius: 7, selectedOpacity: 0.08)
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
        if selectedID != id && store.tabSelection.ids.contains(id) { return 0 }
        if inactive { return 0 }
        return selectedID == id ? 0.15 : 0.08
    }

    private func closeButton(_ title: String, wholeGroup: Bool = false, action: @escaping () -> Void) -> some View {
        let size: CGFloat = wholeGroup ? 24 : 21
        return Button(action: action) {
            Image(avenSymbol: "xmark", size: wholeGroup ? 11 : 9, weight: .semibold)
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
    @EnvironmentObject private var drag: TabDragSession
    private var hasSelection: Bool { SplitSidebarSelection.participates(split, selection: store.selectedSidebarTabIDs) }

    var body: some View {
        SplitSidebarStrip(
            tabIDs: split.tabIDs, store: store,
            selectedID: space.activeSplit?.id == split.id ? space.selectedTabID : nil,
            select: { id in
                store.clickSidebarTab(id, open: open)
            },
            closePane: { id in store.closeSidebarTabs(store.sidebarActionIDs(for: id)) },
            closeGroup: { SplitSidebarSelection.close(split, in: space.id, store: store) },
            closeGroupTitle: hasSelection ? "Close Selected Tabs" : "Close Split View",
            draggedIDs: hasSelection ? Set(drag.tabIDs) : [],
            selectedForClose: Set(store.selectedSidebarTabIDs)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Split View")
        .modifier(
            TabDragSource(
                id: split.anchor, mutesSource: !hasSelection,
                resolveSource: { point, frame in
                    SplitSidebarSelection.drag(split, selection: store.selectedSidebarTabIDs, at: point, frame: frame)
                })
        )
        .modifier(TabDrop(store: store, spaceID: space.id, target: .tab(split.anchor)))
        .modifier(TabRowMotion(item: .tab(split.anchor)))
        .contextMenu {
            if split.tabIDs.contains(where: store.tabSelection.ids.contains) {
                TabSelectionMenu(ids: store.selectedSidebarTabIDs, space: space, store: store)
                Divider()
            }
            #if AVEN_FOLIO_SHARING
                if !store.isPrivate && space.protection == nil {
                    Button("Share Split View…") {
                        CollectionSharing.share(.split(split.id), in: space.id, store: store)
                    }
                }
            #endif
            Button("Unsplit Tabs") { store.dissolveSplit(split.id, inSpace: space.id) }
            Button("Close Split View") { store.closeSplitGroup(split, inSpace: space.id) }
        }
    }
}

// The row already owns hover feedback when both controls select the tab.
private struct TabSelectionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(RoundedRectangle(cornerRadius: 8, style: .circular))
    }
}

private struct SidebarTab: View {
    let tab: AvenTab
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    var lastFolderPin: UUID?
    var detail = false
    @EnvironmentObject private var drag: TabDragSession
    @State private var renaming = false
    private var selected: Bool { space.selectedTabID == tab.id }
    private var developer: Bool { selected && store.sidebarDeveloperTabID == tab.id }
    private func row(_ tab: AvenTab) -> some View {
        SidebarTabLabel(
            tab: tab, store: store, selected: selected, developer: developer,
            picked: store.tabSelection.ids.contains(tab.id), detail: detail, open: open, renaming: $renaming,
            folderPath: detail ? tab.folderID.map { space.folderLabel($0) } : nil)
    }

    var body: some View {
        let tab = store.tabForDisplay(tab)
        Group {
            if renaming {
                row(tab)
            } else {
                row(tab)
                    .middleClickClose(tab.id, store: store, enabled: drag.tabID == nil)
                    .focusable(tab.pinned && !tab.isEssential && tab.liveItem == nil && !detail && !store.isPrivate)
                    .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
                        guard key.modifiers == .option, !detail, !store.isPrivate,
                            let move = space.pinIndentation(tab.id, indent: key.key == .rightArrow)
                        else { return .ignored }
                        store.placeTab(tab.id, in: move.parent.map(TabPlacement.folder) ?? .pins, inSpace: space.id)
                        return .handled
                    }
                    .modifier(TabDragSource(id: tab.id, selection: store.sidebarActionIDs(for: tab.id)))
                    .modifier(
                        TabDrop(
                            store: store, spaceID: space.id, target: .tab(tab.id), lastFolderPin: lastFolderPin,
                            group: { edit(.group($0, $1)) })
                    )
                    .contextMenu { TabContextMenu(tab: tab, space: space, store: store, edit: edit, rename: { renaming = true }, open: open) }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(tab.displayTitle)
            .accessibilityValue(developer ? "Developer Mode" : "")
            .accessibilityHidden(drag.contains(tab.id))
            .modifier(TabRowMotion(item: .tab(tab.id)))
    }
}

// Keep the full Space and edit closures out of the label's inputs. A navigation
// in another row should not rebuild these controls while the list is scrolling.
private struct SidebarTabLabel: View {
    let tab: AvenTab
    let store: AvenStore
    let selected: Bool
    let developer: Bool
    let picked: Bool
    let detail: Bool
    let open: (() -> Void)?
    @Binding var renaming: Bool
    var folderPath: String?
    @State private var hovered = false
    @State private var returnHovered = false
    @Environment(\.connectedTabInset) private var connectedInset
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.quickViewCoordinator) private var quickViews
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var away: Bool { tab.isAwayFromPinnedURL }
    private var rowHeight: CGFloat { detail ? 44 : 37 }
    private var showHint: Bool { away && returnHovered && !renaming && drag.tabID != tab.id }
    private func activate() { store.clickSidebarTab(tab.id, open: open) }
    var body: some View {
        HStack(spacing: 0) {
            if !away && !renaming && !detail {
                Button(action: activate) {
                    HStack(spacing: 0) {
                        TabFavicon(tab: tab, store: store).frame(width: 37, height: 37)
                        Text(tab.displayTitle)
                            .font(.system(size: 13, weight: selected ? .medium : .regular))
                            .lineLimit(1).padding(.trailing, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: rowHeight).contentShape(Rectangle())
                }
                .buttonStyle(TabSelectionButtonStyle()).accessibilityLabel(tab.displayTitle)
            } else {
                if away {
                    Button {
                        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
                        if !flags.intersection([.command, .shift]).isEmpty {
                            activate()
                        } else {
                            store.returnToPinnedURL(tab.id)
                            open?()
                        }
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
                    Button(action: activate) {
                        TabFavicon(tab: tab, store: store, size: detail ? 15 : 16).frame(width: 37, height: 37)
                    }
                    .buttonStyle(TabSelectionButtonStyle()).accessibilityLabel(tab.displayTitle).disabled(renaming)
                }
                if renaming {
                    rowLabel
                } else if !away {
                    Button(action: activate) { regularLabel }.buttonStyle(TabSelectionButtonStyle())
                        .accessibilityLabel(tab.displayTitle)
                } else {
                    Button(action: activate) { awayLabel }.buttonStyle(AvenButtonStyle(layout: .row))
                        .environment(\.sidebarHoverEnabled, !selected && !picked)
                        .accessibilityLabel(tab.displayTitle)
                }
            }
            if !detail {
                // Keep the title width fixed without constructing an invisible button for every pin.
                Color.clear.frame(width: 24, height: 24)
                    .overlay {
                        if hovered && !renaming { SidebarCloseButton(tab: tab, store: store).transition(.opacity) }
                    }
                    .padding(.trailing, 6)
            }
            if !detail && !renaming, let quickViews {
                QuickViewTabButton(coordinator: quickViews, tabID: tab.id)
            }
        }.environment(\.sidebarHoverEnabled, !selected).frame(height: rowHeight)
            .padding(.vertical, -connectedInset)
            .background { if developer { SidebarDeveloperStripes(radius: detail ? 5 : 11) } }
            .background(
                Color.primary.opacity(
                    !detail && selected
                        ? 0.16 : !selected && !picked && !away && hovered ? 0.10 : 0),
                in: RoundedRectangle(cornerRadius: detail ? 5 : 11)
            )
            .modifier(TabSelectionStyle(store: store, id: tab.id, active: selected, radius: detail ? 5 : 11))
            .padding(.vertical, connectedInset)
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
            InlineTitle(
                value: tab.displayTitle, font: .system(size: 13, weight: selected ? .medium : .regular),
                editing: $renaming
            ) {
                store.renameTab(tab.id, name: $0)
            }.offset(y: detail || showHint ? -7 : 0)
            if away || detail {
                Group {
                    if detail && !showHint {
                        if let folderPath {
                            Text(folderPath).truncationMode(.middle)
                        } else if let visited = tab.lastVisitedAt { Text(visited, format: .relative(presentation: .named)) }
                        else { Text(tab.url.host ?? "Not opened yet") }
                    } else { Text("Back to pinned URL") }
                }.font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    .offset(y: detail || showHint ? 9 : rowHeight).opacity(detail || showHint ? 1 : 0)
                    .accessibilityHidden(!detail && !showHint)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).frame(height: rowHeight).clipped()
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.9), value: showHint)
    }
}

private struct SidebarCloseButton: View {
    let tab: AvenTab
    @ObservedObject var store: AvenStore

    var body: some View {
        let removesPin = store.canRemoveUnloadedPin(tab.id)
        let multiple = store.tabSelection.ids.contains(tab.id) && store.selectedSidebarTabIDs.count > 1
        let title =
            multiple
            ? "Close Selected Tabs"
            : tab.liveItem != nil
                ? "Remove from Live Folder" : removesPin ? "Close Pinned Tab" : tab.pinned ? "Reset Pin" : "Close Tab"
        return Button {
            if multiple { store.closeSidebarTabs(store.selectedSidebarTabIDs) }
            else if removesPin {
                store.removeUnloadedPin(tab.id)
            } else {
                store.closeTab(tab.id)
            }
        } label: {
            Image(avenSymbol: removesPin ? "minus" : "xmark", size: 10, weight: .medium)
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(24))).help(title).accessibilityLabel(title)
        .environment(\.sidebarHoverEnabled, true)
    }
}

private struct FolderRow: View {
    let folder: AvenFolder
    let contents: [AvenTab]
    let openTabIDs: Set<UUID>
    let headerOnly: Bool
    let create: () -> Void
    let collapsed: Bool
    @Binding var previewedFolder: UUID?
    let previewPresentationID: UUID
    let space: AvenSpace
    @ObservedObject var store: AvenStore
    @ObservedObject var connections: LiveFolders
    @Binding var renaming: Bool
    let edit: (TabEdit) -> Void
    var open: (() -> Void)?
    private var preview: Bool { previewedFolder == folder.id }
    @State private var insidePreview = false
    @State private var hoverTask: Task<Void, Never>?
    @State private var configuring = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var hovered = false
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var disclosureValue: String {
        guard collapsed else { return "Expanded" }
        let open = openTabIDs
        let count = contents.filter { open.contains($0.id) }.count
        return count == 0 ? "Collapsed" : "Partially expanded, \(count) open \(count == 1 ? "pin" : "pins")"
    }
    private var matches: [AvenTab] {
        guard !query.isEmpty else { return contents }
        let tree = FolderTree(pathsIn: space)
        return contents.filter {
            let tab = store.tabForDisplay($0)
            return tab.displayTitle.localizedCaseInsensitiveContains(query)
                || tab.folderID.map { tree.label($0).localizedCaseInsensitiveContains(query) } == true
                || tab.url.absoluteString.localizedCaseInsensitiveContains(query)
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                if let source = folder.live {
                    LiveFolderIcon(source: source, expanded: !collapsed, store: store)
                } else {
                    FolderIcon(icon: folder.icon, expanded: !collapsed)
                }
                if folder.live != nil {
                    Text(folder.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                } else {
                    InlineTitle(value: folder.name, font: .system(size: 13, weight: .semibold), editing: $renaming) {
                        store.renameFolder(folder.id, name: $0, inSpace: space.id)
                    }
                }
                Spacer()
                #if AVEN_FOLIO_SHARING
                    if hovered && !renaming && folder.live == nil && !store.isPrivate && space.protection == nil {
                        Button {
                            hoverTask?.cancel()
                            dismissPreview()
                            CollectionSharing.share(.folder(folder.id), in: space.id, store: store)
                        } label: {
                            Image(avenSymbol: "square.and.arrow.up", size: 13)
                        }.buttonStyle(AvenButtonStyle(layout: .icon(24)))
                            .help("Share Folder").accessibilityLabel("Share Folder")
                    }
                #endif
                if folder.live != nil {
                    if connections.statuses[folder.id]?.refreshing == true {
                        ProgressView().controlSize(.mini).frame(width: 12, height: 12)
                    } else {
                        Image(
                            avenSymbol: connections.statuses[folder.id]?.error == nil ? "bolt.fill" : "exclamationmark",
                            size: 11
                        )
                        .foregroundStyle(.secondary).accessibilityLabel("Live Folder")
                    }
                }
            }.padding(.horizontal, 10).frame(height: 37).contentShape(Rectangle())
                .background(
                    Color.primary.opacity(hovered || preview ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 11)
                )
                .animation(.easeOut(duration: 0.14), value: hovered)
                .onTapGesture {
                    guard !renaming else { return }
                    hoverTask?.cancel(); dismissPreview()
                    store.toggleFolder(folder.id, inSpace: space.id)
                }
                .modifier(
                    FolderOrganization(store: store, space: space, folder: folder, editing: renaming) {
                        hoverTask?.cancel()
                        dismissPreview()
                    }
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Folder \(folder.parentID == nil ? folder.name : space.folderLabel(folder.id))")
                .accessibilityValue(disclosureValue)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if !renaming { store.toggleFolder(folder.id, inSpace: space.id) } }
                .modifier(TabDrop(store: store, spaceID: space.id, target: .folderHeader(folder.id)))
                .modifier(TabRowMotion(item: .folder(folder.id)))
                .onHover { inside in
                    hovered = inside && drag.tabID == nil
                    schedulePreview()
                }
                .onChange(of: collapsed) {
                    hoverTask?.cancel(); insidePreview = false; dismissPreview()
                }
                .onChange(of: drag.tabID) { _, id in
                    guard id != nil else { return }
                    hoverTask?.cancel(); hovered = false; insidePreview = false; dismissPreview()
                }
                .avenPopover(
                    isPresented: Binding(get: { preview }, set: { if !$0 { dismissPreview() } }),
                    edge: store.sidebarPosition == .left ? .trailing : .leading, hover: true,
                    presentationID: previewPresentationID
                ) { folderPreview }
                .onChange(of: preview) { if !preview { query = ""; insidePreview = false } }
                .contextMenu {
                    if folder.live != nil {
                        Button("Refresh Now") { connections.refresh(folder.id, force: true) }
                        Button("Live Folder Settings…") {
                            dismissPreview(); configuring = true
                        }
                    } else {
                        Button("Rename…") {
                            hoverTask?.cancel(); dismissPreview(); renaming = true
                        }
                        Button("Change Icon…") { edit(.folderIcon(folder.id)) }
                        FolderActions(store: store, space: space, folder: folder) {
                            hoverTask?.cancel()
                            dismissPreview()
                            create()
                        }
                        Divider()
                        Button("Remove Folder, Move Contents Up") { store.removeFolder(folder.id, inSpace: space.id) }
                    }
                }
                .sheet(isPresented: $configuring) {
                    if let source = folder.live {
                        LiveFolderConnectionEditor(store: store, spaceID: space.id, service: source.service)
                    }
                }
            if !headerOnly {
                let pins = contents
                let openIDs = openTabIDs
                let last = TabDropTarget.lastFolderPin(in: pins, collapsed: collapsed, openTabIDs: openIDs)
                FolderPinStack(tabs: pins, openTabIDs: openIDs, collapsed: collapsed) { tab in
                    SidebarTab(tab: tab, space: space, store: store, edit: edit, open: open, lastFolderPin: last)
                        .padding(.leading, 16)
                }
            }
        }.onDisappear {
            hoverTask?.cancel(); dismissPreview()
        }
    }
    private func dismissPreview() {
        if preview { previewedFolder = nil }
    }

    private func schedulePreview() {
        hoverTask?.cancel()
        guard collapsed, !renaming, drag.tabID == nil else { return }
        let inside = hovered || insidePreview
        if inside, previewedFolder != nil {
            previewedFolder = folder.id
            return
        }
        hoverTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(inside ? 450 : 180))
            guard !Task.isCancelled, collapsed, drag.tabID == nil else { return }
            if inside { previewedFolder = folder.id } else { dismissPreview() }
        }
    }

    private var folderPreview: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(avenSymbol: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search \(folder.name)…", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                    .focused($searchFocused)
                    .onSubmit { if let first = matches.first { store.selectTab(first.id); dismissPreview(); open?() } }
            }.padding(.horizontal, 12).frame(height: 46)
            Divider()
            if let error = connections.statuses[folder.id]?.error, folder.live != nil {
                Text(error).font(.callout).foregroundStyle(Color.primary.opacity(0.75)).padding(12)
            }
            if matches.isEmpty {
                Text(
                    query.isEmpty
                        ? connections.statuses[folder.id]?.error
                            ?? (folder.live == nil ? "This folder is empty" : "No items match this integration yet")
                        : "No matching tabs"
                )
                .font(.callout).foregroundStyle(.secondary).padding(18)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(matches) { tab in
                            SidebarTab(
                                tab: tab, space: space, store: store, edit: edit,
                                open: {
                                    dismissPreview(); open?()
                                }, detail: true)
                        }
                    }
                    .padding(4)
                    .environment(\.sidebarTracksRowBounds, false)
                }.frame(height: min(266, CGFloat(matches.count) * 46 + 8)).id(folder.id)
            }
        }.frame(width: 240)
            .task(id: folder.id) { searchFocused = true }
            .onDisappear {
                if searchFocused && !store.commandBarPresented && store.librarySection == nil {
                    store.selectedPage?.focus()
                }
            }
            .modifier(TabDrop(store: store, spaceID: space.id, target: .area(.folder(folder.id))))
            .environment(\.tabListOrigin, nil)
            .onHover {
                insidePreview = $0; schedulePreview()
            }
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
        if store.tabSelection.ids.contains(tab.id), store.selectedSidebarTabIDs.count > 1 {
            TabSelectionMenu(ids: store.selectedSidebarTabIDs, space: space, store: store)
        } else if let id = tab.folioID {
            Button("Show in Folios") {
                store.selectedFolioID = id
                store.librarySection = .folios
            }
            Button("Rename…", action: rename)
            Button("Open in Split View") { store.openInSplit(tab.id) }.disabled(!store.canAddSplit)
            Divider()
            Button("Close Tab") { store.closeTab(tab.id) }
        } else {
            Button(BrowserCommand.copyURL.title(on: .macOS)) { store.copyLink(tab.id) }
                .disabled(!tab.canCopyPageLink)
            Button(BrowserCommand.copyExactURL.title) { store.copyLink(tab.id, format: .copyExactURL) }
                .disabled(!tab.canCopyPageLink)
            Menu("Share") {
                let services = NSSharingService.sharingServices(forItems: [tab.url])
                ForEach(Array(services.enumerated()), id: \.offset) { _, service in
                    Button(service.title) { service.perform(withItems: [tab.url]) }
                }
            }
            Divider()
            Button("Change Icon…") { edit(.icon(tab.id)) }
            Button("Rename…", action: rename)
            Button(tab.muted == true ? "Unmute" : "Mute") { store.toggleMute(tab.id) }
            if tab.isEssential {
                Button("Reset to Original URL") {
                    store.returnToPinnedURL(tab.id)
                    open?()
                }.disabled(!tab.isAwayFromPinnedURL)
            }
            if tab.pinned && tab.liveItem == nil {
                Menu("Edit Pinned Page") {
                    Button("Replace Pinned URL with Current") { store.replacePinnedURL(tab.id) }.disabled(
                        !tab.canReplacePinnedURL)
                    Button("Edit…") { edit(.address(tab.id)) }
                }
            }
            Divider()
            Button("Open in Split View") {
                store.openInSplit(tab.id); open?()
            }
            Button("Duplicate") {
                store.duplicateTab(tab.id); open?()
            }
            if let showInNewWindow = store.showTabInNewWindow {
                Button("Show in New Window") { showInNewWindow(tab.id) }
            }
            if store.hasSpaceSidebar {
                if tab.isSharedEssential {
                    Text("Shared across Spaces · Uses this Space’s profile")
                } else if let host = tab.assignableWebsiteHost {
                    Picker(
                        "Website Profile",
                        selection: Binding(
                            get: { store.websiteProfile(for: tab.url) },
                            set: { profile in
                                if let profile {
                                    store.assignWebsiteProfile(profile, toTab: tab.id)
                                } else {
                                    store.setWebsiteProfile(nil, for: host)
                                }
                            })
                    ) {
                        Text("No Website Rule").tag(nil as UUID?)
                        ForEach(store.presentationWorkspace.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }.disabled(tab.liveItem != nil)
                }
                if tab.liveItem != nil {
                    Button("Keep as Regular Pin") { store.keepLiveItemAsPin(tab.id) }
                    if let folder = tab.folderID {
                        let siblings = space.tabs.filter { $0.folderID == folder }
                        if let index = siblings.firstIndex(where: { $0.id == tab.id }) {
                            Button("Move Up in Folder") {
                                store.placeTab(
                                    tab.id, in: .folder(folder), before: siblings[index - 1].id, inSpace: space.id)
                            }.disabled(index == 0)
                            Button("Move Down in Folder") {
                                let next = index + 2 < siblings.count ? siblings[index + 2].id : nil
                                store.placeTab(tab.id, in: .folder(folder), before: next, inSpace: space.id)
                            }.disabled(index + 1 >= siblings.count)
                        }
                    }
                } else {
                    if !space.folders.isEmpty {
                        Menu("Move to Folder") {
                            let tree = FolderTree(pathsIn: space)
                            if tab.folderID != nil {
                                Button("Top Level") { store.placeTab(tab.id, in: .pins, inSpace: space.id) }
                            }
                            ForEach(space.folders.filter { $0.live == nil && $0.id != tab.folderID }) { folder in
                                Button(tree.label(folder.id)) {
                                    store.placeTab(tab.id, in: .folder(folder.id), inSpace: space.id)
                                }
                            }
                        }
                    }
                    Menu("Move to") {
                        ForEach(store.presentationWorkspace.spaces) { target in
                            Button {
                                store.moveTab(tab.id, toSpace: target.id, activate: open == nil)
                            } label: {
                                if target.id == space.id {
                                    Label(target.name, avenSymbol: "checkmark")
                                } else {
                                    Text(target.name)
                                }
                            }
                        }
                        Divider()
                        Button("New Space…") { edit(.newSpace(tab.id)) }
                    }.disabled(tab.isSharedEssential)
                    Divider()
                    if tab.pinned {
                        Button("Remove Pin") { store.placeTab(tab.id, in: .tabs, inSpace: space.id) }
                    } else {
                        Button("Pin") { store.placeTab(tab.id, in: .pins, inSpace: space.id) }
                    }
                }
            }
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
        let owner = spaceID.flatMap { id in store.presentationWorkspace.spaces.first { $0.id == id } } ?? store.space(containingTab: edit.target) ?? store.space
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
                if case .folderIcon = edit {
                    FolderIconPicker(icon: $text)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 8) {
                        ForEach(icons, id: \.self) { icon in
                            Button {
                                text = icon
                            } label: {
                                Text(icon).font(.system(size: 24)).frame(width: 40, height: 40)
                                    .background(
                                        .primary.opacity(text == icon ? 0.16 : 0.04),
                                        in: RoundedRectangle(cornerRadius: 8))
                            }.buttonStyle(AvenButtonStyle(layout: .icon(40))).accessibilityLabel(icon)
                        }
                    }
                    EmojiField(value: $text)
                    if case .icon = edit {
                        Button("Use Website Icon") {
                            store.setTabIcon(edit.target, icon: nil); dismiss()
                        }
                    }
                }
            } else {
                TextField(title == "New Folder" ? "Folder name" : "Name or URL", text: $text).textFieldStyle(.roundedBorder).onSubmit(save)
                if let validation { Text(validation).font(.callout).foregroundStyle(.red) }
                if case .newSpace = edit {
                    Picker("Profile", selection: $profile) { ForEach(store.presentationWorkspace.profiles) { profile in Text(profile.name).tag(profile.id) } }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(
                    BrowserEditorInput.name(text).isEmpty)
            }
        }.padding(26).frame(width: 350)
    }
    private func save() {
        switch edit {
        case .icon(let id): store.setTabIcon(id, icon: text)
        case .address(let id):
            guard BrowserEditorInput.pinnedURL(text) != nil else {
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
