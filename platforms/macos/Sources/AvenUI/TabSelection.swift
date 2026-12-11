import AppKit
import AvenKit
import SwiftUI

extension AvenStore {
    func clickSidebarTab(_ id: UUID, open: (() -> Void)? = nil) {
        let flags = NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags
        let range = flags.contains(.shift), individual = flags.contains(.command)
        selectSidebarTab(id, range: range, individual: individual)
        if !range && !individual { open?() }
    }
}

struct TabSelectionStyle: ViewModifier {
    @ObservedObject var store: AvenStore
    let id: UUID
    let active: Bool
    var radius: CGFloat = 11
    var selectedOpacity = 0.10

    func body(content: Content) -> some View {
        let selected = store.tabSelection.ids.contains(id)
        content
            .background(
                .primary.opacity(selected && !active ? selectedOpacity : 0), in: RoundedRectangle(cornerRadius: radius)
            )
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityAction(named: selected ? "Remove from Tab Selection" : "Add to Tab Selection") {
                store.selectSidebarTab(id, individual: true)
            }
    }
}

struct TabSelectionMenu: View {
    let ids: [UUID]
    let space: AvenSpace
    @ObservedObject var store: AvenStore

    var body: some View {
        Button("Close \(ids.count) Selected Tabs") { store.closeSidebarTabs(ids) }
        Menu("Move Selected Tabs to") {
            destination("Essentials", .essentials)
            destination("Pins", .pins)
            destination("Tabs", .tabs)
            if !space.folders.isEmpty {
                Divider()
                ForEach(space.folders) { folder in destination(folder.name, .folder(folder.id)) }
            }
        }
        if !store.isPrivate {
            Menu("Move Selected Tabs to Space") {
                ForEach(store.presentationWorkspace.spaces) { target in
                    Button(target.name) { store.placeSidebarTabs(ids, in: .tabs, inSpace: target.id) }
                        .disabled(!store.canPlaceSidebarTabs(ids, in: .tabs, inSpace: target.id))
                }
            }
        }
        Button("Deselect Tabs") { store.clearTabSelection() }
    }

    private func destination(_ name: String, _ placement: AvenKit.TabPlacement) -> some View {
        Button(name) { store.placeSidebarTabs(ids, in: placement, inSpace: space.id) }
            .disabled(!store.canPlaceSidebarTabs(ids, in: placement, inSpace: space.id))
    }
}

enum SplitSidebarSelection {
    static func participates(_ split: AvenSplit, selection: [UUID]) -> Bool {
        split.tabIDs.contains(where: selection.contains)
    }

    static func drag(
        _ split: AvenSplit, selection: [UUID], at point: CGPoint, frame: CGRect
    ) -> (id: UUID, selection: [UUID], fromSplit: Bool) {
        guard participates(split, selection: selection) else { return (split.anchor, [split.anchor], false) }
        let count = split.tabIDs.count
        let width = max(1, (frame.width - 8 - CGFloat(count - 1) * 4) / CGFloat(count))
        let index = min(count - 1, max(0, Int((point.x - frame.minX - 4) / (width + 4))))
        let id = split.tabIDs[index]
        let moving = selection.contains(id) ? selection : [id]
        return (id, moving, moving.count == 1)
    }

    @MainActor
    static func close(_ split: AvenSplit, in space: UUID, store: AvenStore) {
        let selected = store.selectedSidebarTabIDs
        if participates(split, selection: selected) {
            store.closeSidebarTabs(selected)
        } else {
            store.closeSplitGroup(split, inSpace: space)
        }
    }
}
