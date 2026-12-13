import SwiftUI

#if AVEN_MODULES
    import AvenModuleABI
    import EidosBridge
    import EidosHost
#endif

/// General owns the scroll view, section styling and navigation. Each mount owns its Eidos state.
struct ModuleSettingsSections: View {
    let showShortcuts: () -> Void

    var body: some View {
        #if AVEN_MODULES
            ForEach(GeneralContribution.all) { contribution in
                SettingsGroup(contribution.title) {
                    ModuleSurface(index: contribution.index, showShortcuts: showShortcuts)
                }
            }
        #else
            EmptyView()
        #endif
    }
}

#if AVEN_MODULES
    private struct GeneralContribution: Identifiable {
        let id: String
        let title: String
        let index: Int

        static let all: [Self] = (0..<aven_general_count_v1()).map { index in
            let info = aven_general_info_v1(index)
            return Self(id: String(cString: info.id), title: String(cString: info.title), index: index)
        }
    }

    private struct ModuleSurface: NSViewRepresentable {
        @Environment(\.colorScheme) private var appearance
        let index: Int
        let showShortcuts: () -> Void

        func makeNSView(context: Context) -> Container {
            Container(index: index)
        }

        func updateNSView(_ view: Container, context: Context) {
            view.host?.onIntent = { data in
                if data == Data([1, 1]) { showShortcuts() }
            }
            view.updateAppearance(appearance)
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Container, context: Context) -> CGSize? {
            guard let width = proposal.width, width > 0, Float(width).isFinite else { return nil }
            return nsView.host?.sizeThatFits(width: width)
        }

        static func dismantleNSView(_ view: Container, coordinator: ()) {
            view.close()
        }

        final class Container: NSView {
            private(set) var host: EidosHost?
            private var lastAppearance: ColorScheme?

            init(index: Int) {
                super.init(frame: .zero)
                guard let app = aven_general_create_v1(index) else {
                    unavailable()
                    return
                }
                let host = EidosHost(application: app, registry: EidosNativeRegistry())
                self.host = host
                addSubview(host.root)
                host.onPreferredSizeChanged = { [weak self] _ in self?.invalidateIntrinsicContentSize() }
                host.lifecycle(UInt32(EIDOS_LAUNCH))
            }

            required init?(coder: NSCoder) { nil }

            override var intrinsicContentSize: NSSize {
                subviews.first?.intrinsicContentSize ?? .zero
            }

            override func layout() {
                super.layout()
                subviews.first?.frame = bounds
            }

            func updateAppearance(_ scheme: ColorScheme) {
                guard let host, lastAppearance != scheme else { return }
                lastAppearance = scheme
                guard host.updateSnapshot(Data([1, scheme == .dark ? 1 : 0])) else {
                    unavailable()
                    return
                }
            }

            private func unavailable() {
                close()
                addSubview(NSTextField(labelWithString: "This section is unavailable."))
                invalidateIntrinsicContentSize()
            }

            func close() {
                host?.root.removeFromSuperview()
                host?.close()
                host = nil
            }
        }
    }
#endif
