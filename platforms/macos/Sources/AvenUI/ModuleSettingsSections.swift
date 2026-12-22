import AvenCore
import SwiftUI

#if AVEN_MODULES
    import AvenModuleABI
    import EidosBridge
    import EidosHost
#endif

/// A session lasts only while its pane is mounted. The parent owns navigation and account state.
struct ModuleSettingsSections: View {
    var account: ModuleAccount = .excluded
    var requestPage: ((HostedAccountPage) -> Void)?
    var beginSubscription: ((BillingInterval?) -> Void)?
    var preferenceScope: String?
    var preferencesChanged: (() -> Void)?
    let showShortcuts: () -> Void

    #if AVEN_MODULES
        @State private var registry: ModuleRegistry?
        @State private var active: [ActiveModule] = []

        private var visibleModules: [ActiveModule] {
            guard requestPage != nil else { return active }
            return active.compactMap { module in
                ModuleCatalog.position(module.id, account: account).map { ($0, module) }
            }.sorted { $0.0 < $1.0 }.map(\.1)
        }
    #endif

    var body: some View {
        #if AVEN_MODULES
            let registrations = ModuleCatalog.registrations(accountPane: requestPage != nil)
            let available = ModuleCapabilities.available(account: account, supportsShortcuts: requestPage == nil)
            if registrations.contains(where: { available.isSuperset(of: $0.capabilities) }) {
                VStack(alignment: .leading, spacing: requestPage == nil ? 19 : 14) {
                    ForEach(visibleModules, id: \.selfID) { module in
                        ForEach(ModuleCatalog.sections[module.id] ?? []) { section in
                            let surface = ModuleSurface(
                                module: module, index: section.index, account: account, requestPage: requestPage,
                                beginSubscription: beginSubscription, preferenceScope: preferenceScope,
                                preferencesChanged: preferencesChanged, showShortcuts: showShortcuts)
                            if requestPage != nil {
                                surface
                            } else {
                                SettingsGroup(section.title) { surface }
                            }
                        }
                    }
                }
                .onChange(of: account, initial: true) {
                    let session = registry ?? ModuleCatalog.makeRegistry(registrations)
                    session.update(account: account, supportsShortcuts: requestPage == nil)
                    if registry == nil { registry = session }
                    active = session.active
                }
                .onDisappear {
                    registry?.close()
                    registry = nil
                    active = []
                }
            }
        #else
            EmptyView()
        #endif
    }
}

#if AVEN_MODULES
    extension ActiveModule {
        fileprivate var selfID: ObjectIdentifier { ObjectIdentifier(self) }
    }

    private struct ModuleSurface: NSViewRepresentable {
        @Environment(\.colorScheme) private var appearance
        let module: ActiveModule
        let index: Int
        let account: ModuleAccount
        let requestPage: ((HostedAccountPage) -> Void)?
        let beginSubscription: ((BillingInterval?) -> Void)?
        let preferenceScope: String?
        let preferencesChanged: (() -> Void)?
        let showShortcuts: () -> Void

        func makeNSView(context: Context) -> Container {
            Container(module: module, index: index)
        }

        func updateNSView(_ view: Container, context: Context) {
            view.host?.onIntent = { [weak module] data in
                switch module?.intent(data) {
                case .openShortcuts: showShortcuts()
                case .beginSubscription: beginSubscription?(nil)
                case .beginSubscriptionFor(let interval): beginSubscription?(interval)
                case .hostedPage(let page): requestPage?(page)
                case .preference(let key, let value):
                    if let module {
                        ModulePreferences.set(module: module, scope: preferenceScope, key: key, value: value)
                        preferencesChanged?()
                    }
                case nil: break
                }
            }
            view.update(
                module.snapshot(
                    dark: appearance == .dark, account: account,
                    preferences: ModulePreferences.enabled(module: module, scope: preferenceScope)))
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
            private var lastSnapshot: Data?
            private let module: ActiveModule
            private var token: UUID?

            init(module: ActiveModule, index: Int) {
                self.module = module
                super.init(frame: .zero)
                token = module.attach { [weak self] in self?.close() }
                guard token != nil else { return }
                guard let app = aven_general_create_v1(index) else {
                    unavailable()
                    return
                }
                let native = EidosNativeRegistry()
                let host = EidosHost(application: app, registry: native)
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

            func update(_ snapshot: Data?) {
                guard let host else { return }
                guard let snapshot else {
                    close()
                    return
                }
                guard lastSnapshot != snapshot else { return }
                lastSnapshot = snapshot
                if !host.updateSnapshot(snapshot) { unavailable() }
            }

            private func unavailable() {
                close()
                addSubview(NSTextField(labelWithString: "This section is unavailable."))
                invalidateIntrinsicContentSize()
            }

            func close() {
                if let token { module.detach(token) }
                token = nil
                host?.close()
                host = nil
            }
        }
    }
#endif
