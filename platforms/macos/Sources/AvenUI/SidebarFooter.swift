import AvenKit
import SwiftUI

struct SidebarSpaceEdges: Equatable {
    let leading: Bool
    let trailing: Bool

    init(content: CGRect = .zero, viewport: CGFloat = 0) {
        leading = content.minX < -0.5
        trailing = content.maxX > viewport + 0.5
    }

    func mask(width: CGFloat) -> LinearGradient {
        let fade = min(0.5, 24 / max(1, width))
        return LinearGradient(
            stops: [
                .init(color: leading ? .clear : .black, location: 0),
                .init(color: .black, location: fade),
                .init(color: .black, location: 1 - fade),
                .init(color: trailing ? .clear : .black, location: 1),
            ], startPoint: .leading, endPoint: .trailing)
    }
}

struct SidebarFooter<Leading: View, SpaceButton: View, Trailing: View>: View {
    let spaces: [AvenSpace]
    let selection: UUID
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let spaceButton: (AvenSpace) -> SpaceButton
    @ViewBuilder let trailing: () -> Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var edges = SidebarSpaceEdges()

    var body: some View {
        HStack(spacing: 12) {
            leading().frame(width: 28, height: 28)
            if spaces.isEmpty {
                Spacer(minLength: 0)
            } else {
                GeometryReader { viewport in
                    ScrollViewReader { reader in
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(spaces) { space in
                                    spaceButton(space).id(space.id)
                                }
                            }
                            .onGeometryChange(for: SidebarSpaceEdges.self) { geometry in
                                SidebarSpaceEdges(
                                    content: geometry.frame(in: .scrollView(axis: .horizontal)),
                                    viewport: viewport.size.width)
                            } action: {
                                edges = $0
                            }
                            .frame(minWidth: viewport.size.width, minHeight: 28)
                        }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize)
                        .mask(edges.mask(width: viewport.size.width))
                        .onAppear { reader.scrollTo(selection, anchor: .center) }
                        .onChange(of: selection) {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                reader.scrollTo(selection, anchor: .center)
                            }
                        }
                    }
                }
                .frame(height: 28)
                .accessibilityElement(children: .contain).accessibilityLabel("Spaces")
            }
            trailing().frame(width: 28, height: 28)
        }
        .padding(.horizontal, 12).frame(height: 36).padding(.bottom, 8)
    }
}
