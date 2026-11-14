import AvenKit
import SwiftUI

struct TabStackOrder {
    var items: [TabStackItem] = []
    private(set) var pins: [TabStackItem] = []
    private(set) var regular: [TabStackItem] = []
    var pitch: CGFloat = 40

    init(items: [TabStackItem] = [], pitch: CGFloat = 40) { self.items = items; self.pitch = pitch }

    init(space: AvenSpace, manager: Bool) {
        let rows = SidebarRows(space: space, manager: manager)
        items = rows.items
        pins = rows.pins
        regular = rows.regular
    }

    func distance(after tab: UUID?, to item: TabStackItem) -> Int? {
        SidebarRows.distance(after: tab, to: item, in: items)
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
