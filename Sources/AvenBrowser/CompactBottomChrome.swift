import Foundation

package struct ScrollChromePolicy {
    private let threshold: CGFloat = 22
    private var previous = CGPoint.zero
    private var verticalDistance: CGFloat = 0

    package init() {}

    package mutating func reset(at position: CGPoint = .zero) {
        previous = position
        verticalDistance = 0
    }

    package mutating func change(to position: CGPoint, canCollapse: Bool, atTop: Bool) -> Bool? {
        let horizontal = position.x - previous.x
        let vertical = position.y - previous.y
        previous = position
        guard abs(vertical) > abs(horizontal) else { return nil }
        if vertical > 0 && atTop {
            verticalDistance = 0
            return true
        }
        if verticalDistance.sign != vertical.sign { verticalDistance = 0 }
        verticalDistance += vertical
        if verticalDistance >= threshold {
            verticalDistance = 0
            return true
        }
        if verticalDistance <= -threshold {
            verticalDistance = 0
            return canCollapse ? false : nil
        }
        return nil
    }

    package static func displayHost(for url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
            let host = url.host(percentEncoded: false), !host.isEmpty
        else { return nil }
        return host
    }
}

#if os(iOS)
    import SwiftUI
    import WebKit

    struct WebInspectionIndicator: View {
        var body: some View {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .resizable().scaledToFit()
                .frame(width: 10, height: 10)
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    struct CompactBottomChrome<Controls: View>: View {
        @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
        let expanded: Bool
        let host: String?
        let insecure: Bool
        let webInspectionActive: Bool
        let expand: () -> Void
        @ViewBuilder let controls: () -> Controls

        var body: some View {
            Group {
                if expanded || host == nil {
                    controls()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                        .background {
                            toolbarMaterial
                                .ignoresSafeArea(.container, edges: [.horizontal, .bottom])
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                } else if let host {
                    Button(action: expand) {
                        HStack(spacing: 5) {
                            if insecure {
                                Image(systemName: "lock.open.fill").foregroundStyle(.red).accessibilityHidden(true)
                            }
                            Text(verbatim: host).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background { toolbarMaterial.clipShape(Capsule()) }
                        .overlay(alignment: .trailing) {
                            if webInspectionActive { WebInspectionIndicator().padding(.trailing, 3) }
                        }
                        .padding(.horizontal, 6)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Show Browser Controls")
                    .accessibilityValue(webInspectionActive ? Text("\(host), Web Inspection On") : Text(verbatim: host))
                    .accessibilityHint(insecure ? "Connection is not secure" : "")
                    .accessibilityIdentifier("collapsed-browser-address")
                }
            }
            .padding(.horizontal, expanded ? 0 : 12)
            .frame(maxWidth: .infinity)
        }

        @ViewBuilder private var toolbarMaterial: some View {
            if reduceTransparency {
                Color(uiColor: .secondarySystemBackground)
            } else {
                Rectangle().fill(.bar)
            }
        }
    }

    @MainActor
    final class WebKitScrollChromeObserver: NSObject {
        private weak var scrollView: UIScrollView?
        private var visibility: ((Bool) -> Void)?
        private var policy = ScrollChromePolicy()

        func attach(to page: WKWebView, onVisibility: @escaping (Bool) -> Void) {
            let scrollView = page.scrollView
            visibility = onVisibility
            if self.scrollView === scrollView { return }
            self.scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(didPan(_:)))
            policy.reset()
            self.scrollView = scrollView
            scrollView.panGestureRecognizer.addTarget(self, action: #selector(didPan(_:)))
        }

        func detach() {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(didPan(_:)))
            scrollView = nil
            visibility = nil
            policy.reset()
        }

        @objc private func didPan(_ gesture: UIPanGestureRecognizer) {
            guard let scrollView, scrollView.window != nil else { return }
            let position = gesture.translation(in: scrollView)
            switch gesture.state {
            case .began:
                policy.reset(at: position)
            case .changed:
                let inset = scrollView.adjustedContentInset
                let minimum = -inset.top
                let maximum = scrollView.contentSize.height - scrollView.bounds.height + inset.bottom
                let canCollapse = maximum - minimum > 1 && scrollView.contentOffset.y >= minimum
                let atTop = scrollView.contentOffset.y <= minimum + 2
                if let expanded = policy.change(to: position, canCollapse: canCollapse, atTop: atTop) {
                    visibility?(expanded)
                }
            default:
                policy.reset()
            }
        }
    }
#endif
