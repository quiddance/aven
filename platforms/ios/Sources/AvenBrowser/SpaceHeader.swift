import AvenCore
#if os(macOS)
    import AppKit
#elseif os(iOS)
    import UIKit
#endif
import SwiftUI

package struct SpaceHeader: View {
    let space: AvenSpace
    let toggle: () -> Void
    @State private var hovered = false
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
        @Environment(\.dynamicTypeSize) private var typeSize
    #endif

    package init(space: AvenSpace, toggle: @escaping () -> Void) {
        self.space = space
        self.toggle = toggle
    }

    package var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                ZStack {
                    #if os(macOS)
                        SpaceIcon(symbol: space.symbol).opacity(hovered || focused ? 0 : 1)
                    #endif
                    Image(systemName: "chevron.right")
                        .rotationEffect(.degrees(space.pinsCollapsed ? 0 : 90))
                        .animation(
                            reduceMotion ? nil : .easeInOut(duration: 0.18), value: space.pinsCollapsed
                        )
                        #if os(macOS)
                            .opacity(hovered || focused ? 1 : 0)
                        #else
                            .font(.system(size: 14, weight: .semibold))
                        #endif
                }
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
                #if os(iOS)
                    SpaceIcon(symbol: space.symbol).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    Text(space.name).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                #else
                    Text(space.name).lineLimit(1)
                #endif
                Spacer(minLength: 0)
            }
            #if os(macOS)
                .font(.system(size: 12, weight: .semibold))
            #else
                .font(.headline)
            #endif
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            #if os(macOS)
                .frame(height: 28)
            #else
                .frame(minHeight: 44)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(AvenButtonStyle(layout: .row))
        #if os(macOS)
            .foregroundStyle(.secondary)
        #else
            .foregroundStyle(.primary)
        #endif
        .focused($focused)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered || focused)
        .help(space.pinsCollapsed ? "Expand Pinned Tabs" : "Collapse Pinned Tabs")
        .accessibilityLabel(space.name)
        .accessibilityValue(space.pinsCollapsed ? "Collapsed" : "Expanded")
        .accessibilityIdentifier("space-pins-disclosure")
    }
}

package struct SpaceIcon: View {
    let symbol: String

    package init(symbol: String) { self.symbol = symbol }

    private var isSymbol: Bool {
        #if os(macOS)
            NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil
        #else
            UIImage(systemName: symbol) != nil
        #endif
    }

    package var body: some View {
        Group {
            if isSymbol {
                Image(systemName: symbol)
            } else {
                Text(symbol)
            }
        }.accessibilityHidden(true)
    }
}
