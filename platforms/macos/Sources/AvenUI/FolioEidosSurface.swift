#if AVEN_FOLIO_EIDOS
    import EidosHost
    import SwiftUI

    /// Keep a mounted application per surface. Snapshots never carry document or pixel data.
    struct EidosFolioSurface: NSViewRepresentable {
        let create: () -> OpaquePointer?
        let snapshot: Data
        let onIntent: (Data) -> Void
        var configure: @MainActor (EidosNativeRegistry) -> Void = { _ in }

        func makeNSView(context: Context) -> Container {
            let registry = EidosNativeRegistry()
            configure(registry)
            guard let app = create() else { preconditionFailure("Invalid Folio UI configuration") }
            return Container(host: EidosHost(application: app, registry: registry))
        }

        func updateNSView(_ view: Container, context: Context) {
            view.host.onIntent = onIntent
            view.update(snapshot)
        }

        static func dismantleNSView(_ view: Container, coordinator: ()) {
            view.host.close()
        }

        final class Container: NSView {
            let host: EidosHost
            private var previous: Data?
            private var lastSize = CGSize.zero

            init(host: EidosHost) {
                self.host = host
                super.init(frame: .zero)
                addSubview(host.root)
                host.lifecycle(0)
            }

            required init?(coder: NSCoder) { nil }

            func update(_ snapshot: Data) {
                if snapshot != previous && host.updateSnapshot(snapshot) { previous = snapshot }
            }

            override func layout() {
                super.layout()
                guard bounds.size != lastSize, bounds.width > 0, bounds.height > 0 else { return }
                lastSize = bounds.size
                host.root.frame = bounds
                host.resize(bounds.size)
            }
        }
    }
#endif
