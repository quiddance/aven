import SwiftUI

enum SidebarBoundsID: Hashable {
    case row(TabStackItem), pins, tabs
}

struct SidebarRowBounds: PreferenceKey {
    static let defaultValue: [SidebarBoundsID: Anchor<CGRect>] = [:]

    static func reduce(value: inout Value, nextValue: () -> Value) {
        value.merge(nextValue(), uniquingKeysWith: { first, _ in first })
    }
}

private struct SidebarTracksRowBounds: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var sidebarTracksRowBounds: Bool {
        get { self[SidebarTracksRowBounds.self] }
        set { self[SidebarTracksRowBounds.self] = newValue }
    }
}

struct SidebarTabReveal: ViewModifier {
    let target: TabStackItem?
    let order: [TabStackItem]
    let section: SidebarBoundsID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        ScrollViewReader { scroll in
            content
                .environment(\.sidebarTracksRowBounds, target != nil)
                .overlayPreferenceValue(SidebarRowBounds.self) { rows in
                    if let target {
                        GeometryReader { viewport in
                            let bounds = CGRect(origin: .zero, size: viewport.size)
                            if let edge = Self.edge(
                                of: target, in: order, viewport: bounds,
                                sectionFrame: rows[section].map { viewport[$0] },
                                frame: { item in rows[.row(item)].map { viewport[$0] } })
                            {
                                button(at: edge) {
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                        scroll.scrollTo(target, anchor: edge == .top ? .top : .bottom)
                                    }
                                }
                            }
                        }
                    }
                }
        }
    }

    static func edge(
        of target: TabStackItem, in order: [TabStackItem], viewport: CGRect,
        sectionFrame: CGRect? = nil, frame: (TabStackItem) -> CGRect?
    ) -> VerticalEdge? {
        guard !viewport.isEmpty, let index = order.firstIndex(of: target) else { return nil }
        func outside(_ row: CGRect) -> VerticalEdge? {
            if row.maxY <= viewport.minY { return .top }
            if row.minY >= viewport.maxY { return .bottom }
            return nil
        }
        if let row = frame(target) { return outside(row) }
        if let edge = sectionFrame.flatMap(outside) { return edge }
        // Lazy stacks may omit a distant target. The measured neighbors still establish its direction.
        let above = order.suffix(from: index + 1).contains { frame($0).map { $0.minY < viewport.maxY } == true }
        let below = order.prefix(index).contains { frame($0).map { $0.maxY > viewport.minY } == true }
        if above == below { return nil }
        return above ? .top : .bottom
    }

    private func button(at edge: VerticalEdge, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: edge == .top ? "arrow.up" : "arrow.down")
                .font(.system(size: 11, weight: .semibold))
        }
        .buttonStyle(AvenButtonStyle(layout: .icon(26), radius: 8))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.15)).allowsHitTesting(false) }
        .accessibilityLabel("Scroll to Selected Tab")
        .help(edge == .top ? "Scroll up to selected tab" : "Scroll down to selected tab")
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .top ? .top : .bottom)
    }
}
