import AvenCore
import SwiftUI

package struct SidebarSpaceButton: View {
    let space: AvenSpace
    let selected: Bool
    let select: () -> Void

    package init(space: AvenSpace, selected: Bool, select: @escaping () -> Void) {
        self.space = space
        self.selected = selected
        self.select = select
    }

    package var body: some View {
        #if os(macOS)
            let size: CGFloat = 28
        #else
            let size: CGFloat = 44
        #endif
        Button(action: select) {
            Group {
                #if os(macOS)
                    SpaceIcon(symbol: space.symbol).font(.system(size: 13))
                #else
                    if #available(iOS 18, *) {
                        SpaceIcon(symbol: space.symbol)
                    } else {
                        Label {
                            Text("Space \(space.name)")
                        } icon: {
                            if UIImage(systemName: space.symbol) != nil {
                                Image(systemName: space.symbol)
                            } else {
                                Text(space.symbol)
                            }
                        }.labelStyle(.iconOnly)
                    }
                #endif
            }
            #if os(iOS)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            #endif
            .foregroundStyle(selected ? .primary : .secondary)
            .frame(width: size, height: size)
            .background(.primary.opacity(selected ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        #if os(macOS)
            .buttonStyle(AvenButtonStyle(layout: .icon(28)))
        #else
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        #endif
        .help(space.name)
        .accessibilityLabel("Space \(space.name)")
    }
}
