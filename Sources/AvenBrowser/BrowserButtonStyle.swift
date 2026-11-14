import SwiftUI

private struct SidebarHoverEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    package var sidebarHoverEnabled: Bool {
        get { self[SidebarHoverEnabledKey.self] }
        set { self[SidebarHoverEnabledKey.self] = newValue }
    }
}

package struct SidebarHover: ViewModifier {
    var radius: CGFloat = 8
    var trailingRadius: CGFloat?
    var pressed = false
    var hoverOpacity = 0.08
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.sidebarHoverEnabled) private var hoverEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    package init(
        radius: CGFloat = 8, trailingRadius: CGFloat? = nil, pressed: Bool = false, hoverOpacity: Double = 0.08
    ) {
        self.radius = radius
        self.trailingRadius = trailingRadius
        self.pressed = pressed
        self.hoverOpacity = hoverOpacity
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: radius, bottomLeadingRadius: radius,
            bottomTrailingRadius: trailingRadius ?? radius,
            topTrailingRadius: trailingRadius ?? radius, style: .circular)
    }
    package func body(content: Content) -> some View {
        content.contentShape(shape)
            .background(
                .primary.opacity(enabled && hoverEnabled ? (pressed ? 0.14 : hovered ? hoverOpacity : 0) : 0), in: shape
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
            .onHover { hovered = $0 }
    }
}

package struct AvenButtonStyle: ButtonStyle {
    package enum Layout { case label, icon(CGFloat), row }
    var layout: Layout = .label
    var radius: CGFloat = 8
    var trailingRadius: CGFloat?
    var hoverOpacity = 0.08

    package init(
        layout: Layout = .label, radius: CGFloat = 8, trailingRadius: CGFloat? = nil, hoverOpacity: Double = 0.08
    ) {
        self.layout = layout
        self.radius = radius
        self.trailingRadius = trailingRadius
        self.hoverOpacity = hoverOpacity
    }

    @ViewBuilder
    private func label(_ label: Configuration.Label) -> some View {
        switch layout {
        case .label: label.padding(.horizontal, 10).padding(.vertical, 6).frame(minHeight: 28)
        case .icon(let size): label.frame(width: size, height: size)
        case .row: label
        }
    }
    package func makeBody(configuration: Configuration) -> some View {
        label(configuration.label).modifier(
            SidebarHover(
                radius: radius, trailingRadius: trailingRadius, pressed: configuration.isPressed,
                hoverOpacity: hoverOpacity))
    }
}
