import AvenCore
import SwiftUI

package struct BrowserSidebarRows<Row: View>: View {
    let items: [TabStackItem]
    let row: (TabStackItem) -> Row

    package init(_ items: [TabStackItem], @ViewBuilder row: @escaping (TabStackItem) -> Row) {
        self.items = items
        self.row = row
    }

    package var body: some View {
        LazyVStack(spacing: 3) {
            ForEach(items, id: \.self, content: row)
        }
    }
}

package struct SidebarTabSurface: ViewModifier {
    let selected: Bool
    let highlighted: Bool
    let hovered: Bool
    let radius: CGFloat

    package init(selected: Bool, highlighted: Bool? = nil, hovered: Bool = false, radius: CGFloat = 11) {
        self.selected = selected
        self.highlighted = highlighted ?? selected
        self.hovered = hovered
        self.radius = radius
    }

    package func body(content: Content) -> some View {
        content
            .background(
                .primary.opacity(highlighted ? 0.16 : hovered ? 0.10 : 0),
                in: RoundedRectangle(cornerRadius: radius)
            )
            .contentShape(Rectangle())
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

package struct SidebarNewTabLabel: View {
    package init() {}

    package var body: some View {
        Label("New Tab", systemImage: "plus")
            #if os(macOS)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            #else
                .font(.body)
                .foregroundStyle(.primary)
            #endif
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            #if os(macOS)
                .frame(height: 36)
            #else
                .frame(minHeight: 44)
            #endif
    }
}
