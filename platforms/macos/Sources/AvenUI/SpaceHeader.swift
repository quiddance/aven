import AvenKit
import SwiftUI

struct SpaceHeader: View {
    let space: AvenSpace
    let toggle: () -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                ZStack {
                    SpaceIcon(symbol: space.symbol).opacity(hovered || focused ? 0 : 1)
                    Image(avenSymbol: "chevron.right")
                        .rotationEffect(.degrees(space.pinsCollapsed ? 0 : 90))
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.18), value: space.pinsCollapsed
                        )
                        .opacity(hovered || focused ? 1 : 0)
                }
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
                Text(space.name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(AvenButtonStyle(layout: .row))
        .foregroundStyle(.secondary)
        .focused($focused)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered || focused)
        .help(space.pinsCollapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs")
        .accessibilityLabel(space.name)
        .accessibilityValue(space.pinsCollapsed ? "Collapsed" : "Expanded")
        .accessibilityIdentifier("space-pins-disclosure")
    }
}
