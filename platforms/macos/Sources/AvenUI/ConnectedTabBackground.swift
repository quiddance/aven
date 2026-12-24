import AvenCore
import SwiftUI

extension EnvironmentValues {
    @Entry var connectedTabInset: CGFloat = 0
}

/// Paint through the list spacing. Inset only the row's highlight so forming
/// a group never changes row positions, hit areas or scroll geometry.
struct ConnectedTabBackground: ViewModifier {
    static let spacing: CGFloat = 3
    private static let inset: CGFloat = 3
    let connection: SidebarRows.Connection?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    private var fill: Color {
        let dark = scheme == .dark
        if opaque { return Color(white: dark ? 0.24 : 0.86) }
        let opacity = contrast == .increased ? 0.14 : (dark ? 0.085 : 0.065)
        return (dark ? Color.white : .black).opacity(opacity)
    }

    func body(content: Content) -> some View {
        let first = connection?.index == 0
        let last = connection.map { $0.index == $0.count - 1 } ?? false
        content
            .environment(\.connectedTabInset, connection == nil ? 0 : Self.inset)
            .background {
                if connection != nil {
                    UnevenRoundedRectangle(
                        topLeadingRadius: first ? 14 : 0, bottomLeadingRadius: last ? 14 : 0,
                        bottomTrailingRadius: last ? 14 : 0, topTrailingRadius: first ? 14 : 0
                    )
                    .fill(fill)
                    .padding(.horizontal, -Self.inset)
                    .padding(.bottom, last ? 0 : -Self.spacing)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .accessibilityHint(
                connection.map { Text("Connected tab \($0.index + 1) of \($0.count)") } ?? Text(""))
    }
}
