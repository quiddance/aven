import SwiftUI

private struct SidebarControlsVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var sidebarControlsVisible: Bool {
        get { self[SidebarControlsVisibleKey.self] }
        set { self[SidebarControlsVisibleKey.self] = newValue }
    }
}

struct SidebarSecondaryControl: ViewModifier {
    var presented = false
    var collapseWidth = false
    @Environment(\.sidebarControlsVisible) private var sidebarHovered
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var accessibilityFocused: Bool

    private var visible: Bool { sidebarHovered || presented || focused || accessibilityFocused }

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: collapseWidth, vertical: false)
            .focused($focused)
            .accessibilityFocused($accessibilityFocused)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(visible)
            .frame(width: collapseWidth && !visible ? 0 : nil)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: visible)
    }
}
