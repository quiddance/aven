import AvenKit
import SwiftUI

struct TabStackOrder {
    var items: [TabStackItem] = []
    private(set) var pins: [TabStackItem] = []
    private(set) var regular: [TabStackItem] = []
    let pitch: CGFloat = 40

    init(space: AvenSpace, manager: Bool, openTabIDs: Set<UUID> = []) {
        let rows = SidebarRows(space: space, manager: manager, openTabIDs: openTabIDs)
        items = rows.items
        pins = rows.pins
        regular = rows.regular
    }

}

struct TabRowMotion: ViewModifier {
    let item: TabStackItem
    @Environment(\.sidebarTracksRowBounds) private var tracksRowBounds
    func body(content: Content) -> some View {
        content
            .anchorPreference(key: SidebarRowBounds.self, value: .bounds) { tracksRowBounds ? [.row(item): $0] : [:] }
    }
}
