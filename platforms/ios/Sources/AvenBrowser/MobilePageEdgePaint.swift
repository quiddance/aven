#if os(iOS)
    import SwiftUI

    struct MobilePageEdgePaint: View {
        let color: Color
        let edges: Edge.Set
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

        var body: some View {
            GeometryReader { geometry in
                color.ignoresSafeArea(.container, edges: edges)
                Color(uiColor: .systemBackground)
                    .opacity(reduceTransparency ? 1 : 0.88)
                    .frame(height: geometry.safeAreaInsets.top)
                    .offset(y: -geometry.safeAreaInsets.top)
                    .ignoresSafeArea(.container, edges: edges.intersection(.horizontal))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
#endif
