import AvenCore
import SwiftUI

package struct EssentialsSurface<Tile: View>: View {
    let layout: EssentialsLayout
    let realIDs: [UUID]
    let tile: (UUID) -> Tile

    package init(layout: EssentialsLayout, realIDs: [UUID], @ViewBuilder tile: @escaping (UUID) -> Tile) {
        self.layout = layout
        self.realIDs = realIDs
        self.tile = tile
    }

    package var body: some View {
        ZStack(alignment: .topLeading) {
            if layout.ids.isEmpty {
                EssentialsEmptyDropHint()
            }
            ForEach(realIDs, id: \.self) { id in
                let index = layout.ids.firstIndex(of: id)
                let position = layout.position(index ?? 0)
                tile(id)
                    .opacity(index == nil ? 0 : 1)
                    .frame(width: layout.tileWidth, height: layout.tileHeight)
                    .offset(x: position.x, y: position.y)
            }
        }
        .frame(width: layout.width, height: layout.height, alignment: .topLeading)
        .contentShape(Rectangle())
    }
}

struct EssentialsEmptyDropHint: View {
    var minimumHeight: CGFloat = 48

    var body: some View {
        Text("Drag tabs here for Essentials")
            #if os(macOS)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity).frame(height: minimumHeight)
            #else
                .font(.caption)
                .foregroundStyle(.primary.opacity(0.72))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: minimumHeight)
            #endif
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
    }
}

package struct EssentialTileSurface: ViewModifier {
    let selected: Bool
    let placeholder: Bool

    package init(selected: Bool, placeholder: Bool = false) {
        self.selected = selected
        self.placeholder = placeholder
    }

    package func body(content: Content) -> some View {
        content.opacity(placeholder ? 0 : 1).frame(maxWidth: .infinity)
            .background(
                .primary.opacity(placeholder ? 0 : selected ? 0.20 : 0.10),
                in: RoundedRectangle(cornerRadius: 12)
            )
            .overlay {
                if placeholder {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(.tint.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                        .allowsHitTesting(false)
                }
            }
            .accessibilityHidden(placeholder)
            .environment(\.sidebarHoverEnabled, !selected)
    }
}
