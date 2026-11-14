import SwiftUI

package struct SpaceIcons: View {
    @Binding var selection: String

    package init(selection: Binding<String>) { _selection = selection }
    #if os(macOS)
        private let columns = 6
        private let tileHeight: CGFloat = 34
    #else
        private let columns = 4
        private let tileHeight: CGFloat = 44
    #endif

    private static let icons = [
        (symbol: "circle.fill", name: "Circle"), (symbol: "house.fill", name: "Home"),
        (symbol: "briefcase.fill", name: "Briefcase"), (symbol: "terminal", name: "Terminal"),
        (symbol: "globe", name: "Globe"), (symbol: "book.closed.fill", name: "Book"),
        (symbol: "heart.fill", name: "Heart"), (symbol: "star.fill", name: "Star"),
        (symbol: "leaf.fill", name: "Leaf"), (symbol: "paintpalette.fill", name: "Palette"),
        (symbol: "gamecontroller.fill", name: "Game Controller"), (symbol: "cup.and.saucer.fill", name: "Coffee"),
    ]

    package var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: columns), spacing: 6) {
            ForEach(Self.icons, id: \.symbol) { item in
                let selected = selection == item.symbol
                Button {
                    selection = item.symbol
                } label: {
                    SpaceIcon(symbol: item.symbol)
                        .font(.system(size: 16, weight: .medium))
                        .frame(maxWidth: .infinity).frame(height: tileHeight).contentShape(Rectangle())
                        .background(
                            selected
                                ? AnyShapeStyle(.tint.opacity(0.20)) : AnyShapeStyle(.primary.opacity(0.045)),
                            in: .rect(cornerRadius: 8)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(.tint.opacity(selected ? 0.7 : 0))
                                .allowsHitTesting(false)
                        }
                }
                .buttonStyle(AvenButtonStyle(layout: .row))
                .accessibilityLabel(item.name).help(item.name)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}
