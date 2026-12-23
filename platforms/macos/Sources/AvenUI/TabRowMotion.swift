import AvenKit
import SwiftUI

typealias TabStackOrder = SidebarRows

struct TabRowMotion: ViewModifier {
    let item: TabStackItem
    @Environment(\.sidebarTracksRowBounds) private var tracksRowBounds
    func body(content: Content) -> some View {
        content
            .anchorPreference(key: SidebarRowBounds.self, value: .bounds) { tracksRowBounds ? [.row(item): $0] : [:] }
    }
}
