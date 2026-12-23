#if AVEN_FOLIO
    import SwiftUI

    struct FolioTooltip: Equatable {
        let title: String
        var key: String?
        var detail: String?
        static let delay = Duration.milliseconds(430)
    }

    // Resolve in the canvas overlay, outside scrolling inspectors and material plates.
    struct FolioTipAnchor: PreferenceKey {
        struct Target: Equatable {
            let tip: FolioTooltip
            let bounds: Anchor<CGRect>
            let button: CGRect?
        }
        static var defaultValue: Target? { nil }
        static func reduce(value: inout Target?, nextValue: () -> Target?) {
            value = nextValue() ?? value
        }
    }

    extension View {
        func folioTooltip(_ title: String, key: String? = nil, detail: String? = nil) -> some View {
            modifier(FolioHover(tip: FolioTooltip(title: title, key: key, detail: detail)))
        }

        func folioTooltipTarget(_ tip: FolioTooltip?, button: CGRect? = nil) -> some View {
            anchorPreference(key: FolioTipAnchor.self, value: .bounds) { bounds in
                tip.map { FolioTipAnchor.Target(tip: $0, bounds: bounds, button: button) }
            }
        }

        func folioTooltipOverlay() -> some View {
            overlayPreferenceValue(FolioTipAnchor.self) { target in
                if let target {
                    GeometryReader { proxy in
                        let bounds = proxy[target.bounds]
                        let button = target.button?.offsetBy(dx: bounds.minX, dy: bounds.minY) ?? bounds
                        FolioTipBubble(tip: target.tip, button: button, pane: proxy.size)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transaction { $0.animation = nil }
                }
            }
        }
    }

    private struct FolioHover: ViewModifier {
        let tip: FolioTooltip
        @State private var inside = false
        @State private var visible = false
        @Environment(\.controlActiveState) private var active

        func body(content: Content) -> some View {
            content
                .onHover { inside = $0 }
                .onChange(of: active) { if active == .inactive { inside = false } }
                .simultaneousGesture(TapGesture().onEnded { inside = false })
                .task(id: inside) {
                    visible = false
                    guard inside else { return }
                    do { try await Task.sleep(for: FolioTooltip.delay) } catch { return }
                    visible = true
                }
                .folioTooltipTarget(inside && visible ? tip : nil)
        }
    }

    struct FolioTipBubble: View {
        let tip: FolioTooltip
        let button: CGRect
        let pane: CGSize
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.colorScheme) private var scheme

        var body: some View {
            let ink = Color(white: contrast == .increased ? 0.05 : scheme == .dark ? 0.21 : 0.14)
            FolioTipLayout(button: button) {
                label.background(ink, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(ink).frame(width: 8, height: 8).rotationEffect(.degrees(45))
            }
        }

        private var label: some View {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 9) {
                    Text(verbatim: tip.title).font(.system(size: 12, weight: .semibold)).lineLimit(3)
                    if let key = tip.key {
                        if tip.detail != nil { Spacer(minLength: 0) }
                        Text(verbatim: key).font(.system(size: 11, weight: .medium)).fixedSize()
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if let detail = tip.detail {
                    Text(verbatim: detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.82))
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(minHeight: 30)
            .frame(maxWidth: max(1, min(248, pane.width - 12)), alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
        }
    }

    struct FolioTipLayout: Layout {
        let button: CGRect

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            proposal.replacingUnspecifiedDimensions()
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            guard subviews.count == 2 else { return }
            let size = subviews[0].sizeThatFits(.unspecified)
            let p = Self.placement(button: button, size: size, pane: bounds.size)
            subviews[0].place(
                at: CGPoint(x: bounds.minX + p.body.x, y: bounds.minY + p.body.y),
                anchor: .topLeading, proposal: .unspecified)
            subviews[1].place(
                at: CGPoint(x: bounds.minX + p.arrow.x, y: bounds.minY + p.arrow.y),
                anchor: .center, proposal: .unspecified)
        }

        // Keep the pointer aligned to the button even when the body meets a pane edge.
        nonisolated static func placement(button: CGRect, size: CGSize, pane: CGSize) -> (
            body: CGPoint, arrow: CGPoint, above: Bool
        ) {
            let above = button.minY >= size.height + 20
            let x = max(6, min(button.midX - size.width / 2, pane.width - size.width - 6)).rounded()
            let y = above ? button.minY - 14 - size.height : button.maxY + 14
            let arrowX = min(max(button.midX, x + 12), x + size.width - 12)
            return (CGPoint(x: x, y: y), CGPoint(x: arrowX, y: above ? y + size.height : y), above)
        }
    }
#endif
