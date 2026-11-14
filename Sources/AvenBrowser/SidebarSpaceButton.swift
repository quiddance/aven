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
            SpaceIcon(symbol: space.symbol)
                #if os(macOS)
                    .font(.system(size: 13))
                #else
                    .font(.body)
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
