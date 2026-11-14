#if os(iOS)
    import SwiftUI
    import UIKit

    struct MobileWindowControlClearance: ViewModifier {
        @Environment(\.windowControlTopInset) private var inset
        var enabled = true

        func body(content: Content) -> some View {
            content.padding(.top, enabled ? inset : 0)
        }
    }

    struct MobileWindowTopInset: UIViewRepresentable {
        @Binding var extraTopInset: CGFloat

        func makeUIView(context: Context) -> Reader { Reader() }

        func updateUIView(_ reader: Reader, context: Context) {
            reader.changed = { extraTopInset = $0 }
            reader.setNeedsLayout()
        }

        final class Reader: UIView {
            var changed: ((CGFloat) -> Void)?
            private var lastReported: CGFloat?

            init() {
                super.init(frame: .zero)
                isUserInteractionEnabled = false
                accessibilityElementsHidden = true
                if #available(iOS 26, *) {
                    let guide = layoutGuide(for: .safeArea(cornerAdaptation: .vertical))
                    let probe = UIView()
                    probe.translatesAutoresizingMaskIntoConstraints = false
                    probe.isHidden = true
                    addSubview(probe)
                    NSLayoutConstraint.activate([
                        probe.topAnchor.constraint(equalTo: guide.topAnchor),
                        probe.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
                        probe.widthAnchor.constraint(equalToConstant: 0),
                        probe.heightAnchor.constraint(equalToConstant: 0),
                    ])
                }
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) { fatalError() }

            override func layoutSubviews() {
                super.layoutSubviews()
                reportInset()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                setNeedsLayout()
            }

            private func reportInset() {
                guard #available(iOS 26, *), window != nil, traitCollection.userInterfaceIdiom == .pad else { return }
                let adapted = edgeInsets(for: .safeArea(cornerAdaptation: .vertical)).top
                let ordinary = safeAreaInsets.top
                let extra = max(0, adapted - ordinary)
                guard lastReported != extra else { return }
                lastReported = extra
                Task { @MainActor [weak self] in
                    guard let self, lastReported == extra else { return }
                    changed?(extra)
                }
            }
        }
    }
#endif
