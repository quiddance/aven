import AvenKit
import SwiftUI

enum TabStackItem: Hashable {
    case tab(UUID), folder(UUID), pinsEnd, divider, newTab
}

struct TabStackOrder {
    var items: [TabStackItem] = []
    private(set) var pins: [TabStackItem] = []
    private(set) var regular: [TabStackItem] = []
    var pitch: CGFloat = 40

    init(items: [TabStackItem] = [], pitch: CGFloat = 40) { self.items = items; self.pitch = pitch }
    init(space: AvenSpace, manager: Bool) {
        let standalone = space.standaloneTabs
        if manager || !space.pinsCollapsed {
            pins = standalone.filter { $0.pinned && !$0.isEssential && $0.folderID == nil }.map { .tab($0.id) }
            pins.append(.pinsEnd)
            for folder in space.folders {
                pins.append(.folder(folder.id))
                if !folder.collapsed { pins += standalone.filter { $0.folderID == folder.id }.map { .tab($0.id) } }
            }
        }
        items = pins
        if !manager || space.tabs.contains(where: \.pinned) || !space.folders.isEmpty { items.append(.divider) }
        if !manager { items.append(.newTab) }
        regular = space.sidebarTabRows.map { .tab($0.id) }
        items += regular
    }

    func distance(after tab: UUID?, to item: TabStackItem) -> Int? {
        guard let tab, let source = items.firstIndex(of: .tab(tab)),
            let destination = items.firstIndex(of: item), destination > source
        else { return nil }
        return destination - source - 1
    }

}

private struct TabStackOrderKey: EnvironmentKey { static let defaultValue = TabStackOrder() }
extension EnvironmentValues {
    var tabStackOrder: TabStackOrder {
        get { self[TabStackOrderKey.self] }
        set { self[TabStackOrderKey.self] = newValue }
    }
}

struct TabRowMotion: ViewModifier {
    let item: TabStackItem
    @EnvironmentObject private var drag: TabDragSession
    @Environment(\.tabStackOrder) private var order
    @Environment(\.sidebarTracksRowBounds) private var tracksRowBounds
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        let lifted = !drag.isSplitSource && order.distance(after: drag.tabID, to: item) != nil
        let distance = order.distance(after: drag.originID, to: item) ?? 0
        // A long tab list should still settle promptly.
        let delay = min(0.14, Double(distance) * 0.02)
        content.offset(y: lifted ? -order.pitch : 0)
            .animation(
                reduceMotion || item == drag.tabID.map(TabStackItem.tab)
                    ? nil : .spring(response: 0.3, dampingFraction: 0.82).delay(delay), value: drag.tabID
            )
            .anchorPreference(key: SidebarRowBounds.self, value: .bounds) { tracksRowBounds ? [.row(item): $0] : [:] }
    }
}
