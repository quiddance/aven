#if os(iOS)
    import SwiftUI

    enum CompactDrawerStyle: String {
        case overlay, push

        static let current: CompactDrawerStyle = {
            #if DEBUG
                if let requested = ProcessInfo.processInfo.environment["AVEN_COMPACT_SIDEBAR"],
                    let style = Self(rawValue: requested)
                {
                    return style
                }
            #endif
            return .overlay
        }()
    }

    struct CompactBrowserDrawer<Pages: View, Sidebar: View>: View {
        let available: Bool
        let open: Bool
        let style: CompactDrawerStyle
        let close: () -> Void
        @ViewBuilder let pages: () -> Pages
        @ViewBuilder let sidebar: () -> Sidebar

        var body: some View {
            GeometryReader { geometry in
                let width = min(300, max(0, geometry.size.width - 48))
                let presented = available && open
                ZStack(alignment: .topLeading) {
                    pages()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .offset(x: presented && style == .push ? width : 0)
                        .disabled(presented)
                        .allowsHitTesting(!presented)
                        .accessibilityHidden(presented)
                    if presented {
                        (style == .overlay ? Color.black.opacity(0.22) : Color.clear)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .contentShape(Rectangle())
                            .onTapGesture(perform: close)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                            .zIndex(1)

                        sidebar()
                            .frame(width: width, height: geometry.size.height)
                            .accessibilityAddTraits(.isModal)
                            .transition(.offset(x: -width - 8))
                            .zIndex(2)
                    }
                }
                .clipped()
            }
        }
    }
#endif
