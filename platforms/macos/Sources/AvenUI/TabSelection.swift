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

@MainActor
struct TabMiddleClick {
    let store: AvenStore
    let id: UUID
    var enabled = true

    static func recognizer() -> NSClickGestureRecognizer {
        let click = NSClickGestureRecognizer()
        click.buttonMask = 1 << 2
        return click
    }

    func close() {
        // A middle click targets one page, never a selection or a saved shortcut.
        guard enabled, let tab = store.tab(id), !tab.pinned || !store.canRemoveUnloadedPin(id) else { return }
        store.closeTab(id)
    }
}

@available(macOS 26, *)
extension TabMiddleClick: NSGestureRecognizerRepresentable {
    func makeNSGestureRecognizer(context: Context) -> NSClickGestureRecognizer {
        let click = Self.recognizer()
        click.isEnabled = enabled
        return click
    }

    func updateNSGestureRecognizer(_ recognizer: NSClickGestureRecognizer, context: Context) {
        recognizer.isEnabled = enabled
    }

    func handleNSGestureRecognizerAction(_ recognizer: NSClickGestureRecognizer, context: Context) {
        close()
    }
}

// Older SwiftUI cannot attach an AppKit recognizer directly to a row.
private struct TabMiddleClickOverlay: NSViewRepresentable {
    let click: TabMiddleClick

    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.click = click }

    final class Target: NSView {
        var click: TabMiddleClick?

        override init(frame: NSRect) {
            super.init(frame: frame)
            let gesture = TabMiddleClick.recognizer()
            gesture.target = self
            gesture.action = #selector(closeTab)
            addGestureRecognizer(gesture)
            setAccessibilityElement(false)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, event.type == .otherMouseDown, event.buttonNumber == 2 else {
                return nil
            }
            return super.hitTest(point)
        }

        @objc private func closeTab() { click?.close() }
    }
}

extension View {
    @ViewBuilder
    func middleClickClose(_ id: UUID, store: AvenStore, enabled: Bool = true) -> some View {
        let click = TabMiddleClick(store: store, id: id, enabled: enabled)
        if #available(macOS 26, *) {
            gesture(click)
        } else {
            overlay {
                if enabled { TabMiddleClickOverlay(click: click) }
            }
        }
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
                let tree = FolderTree(pathsIn: space)
                ForEach(space.folders) { folder in destination(tree.label(folder.id), .folder(folder.id)) }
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
        #if AVEN_FOLIO_SHARING
            if ids.count > 1 && !store.isPrivate && space.protection == nil {
                Button("Share Selected Tabs…") { CollectionSharing.share(.tabs(Set(ids)), in: space.id, store: store) }
            }
        #endif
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
