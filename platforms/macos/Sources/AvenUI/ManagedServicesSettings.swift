#if AVEN_MODULES
    import AvenCore
    import AvenModuleABI
    import EidosBridge
    import EidosHost
    import SwiftUI

    /// Hosts only the trusted identity factory, never a catalog-supplied view.
    struct AccountSurface: NSViewRepresentable {
        let display: AccountDisplay
        var session: AccountSession?
        var fixed = false

        func makeNSView(context: Context) -> Container {
            Container(fixed: fixed, checkout: display.screen == .checkout ? session?.checkout : nil)
        }
        func updateNSView(_ view: Container, context: Context) {
            let screen = display.screen
            let epoch = session?.presentationID
            view.host?.onIntent = { [weak session] bytes in
                guard let epoch, bytes.count <= 4096,
                    let event = try? JSONDecoder().decode(AccountIntent.self, from: bytes)
                else { return }
                session?.handle(event, from: screen, epoch: epoch)
            }
            if let data = try? JSONEncoder().encode(display) { view.send(data) }
        }
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Container, context: Context) -> CGSize? {
            if fixed { return proposal.replacingUnspecifiedDimensions() }
            guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
            return nsView.host?.sizeThatFits(width: width)
        }
        static func dismantleNSView(_ view: Container, coordinator: ()) { view.close() }

        final class Container: NSView {
            private(set) var host: EidosHost?
            private var previous: Data?
            private let fixed: Bool
            init(fixed: Bool, checkout: AccountSession.Checkout?) {
                self.fixed = fixed
                super.init(frame: .zero)
                guard let app = aven_account_create_v1() else { return }
                let registry = EidosNativeRegistry()
                if let checkout { HostedPage.register(in: registry, url: checkout.url) }
                let host = EidosHost(application: app, registry: registry)
                self.host = host
                addSubview(host.root)
                host.onPreferredSizeChanged = { [weak self] _ in self?.invalidateIntrinsicContentSize() }
                host.lifecycle(UInt32(EIDOS_LAUNCH))
            }
            required init?(coder: NSCoder) { nil }
            override var intrinsicContentSize: NSSize { subviews.first?.intrinsicContentSize ?? .zero }
            override func layout() {
                super.layout()
                if fixed {
                    if host?.root.frame.size != bounds.size { host?.resize(bounds.size) }
                } else {
                    host?.root.frame = bounds
                }
            }
            func send(_ data: Data) {
                guard data != previous else { return }
                previous = data
                if host?.updateSnapshot(data) == false { close() }
            }
            func close() { host?.onIntent = nil; host?.close(); host = nil; previous = nil }
        }
    }

    /// The parent window supplies modality, accessibility isolation, scrolling and lifecycle.
    struct ManagedServicesSettings: View {
        let session: AccountSession

        private var showsModules: Bool {
            guard session.activity == nil, session.checkout == nil, session.pairing == nil || session.managingDevices
            else { return false }
            switch session.snapshot {
            case .empty, .connected: return true;
            default: return false
            }
        }
        private var scope: String? {
            guard session.deviceAccess, case .connected(let member) = session.snapshot,
                let proof = member.checkpoint
            else { return nil }
            return ModulePreferences.scope(identity: proof.identity, device: member.current.id)
        }
        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                if session.checkout != nil {
                    EmptyView()
                } else if let flow = session.pairing, !session.managingDevices {
                    PairingSurface(session: session, flow: flow)
                } else {
                    if session.deviceAccess, case .connected(let member) = session.snapshot {
                        AccountSurface(display: Self.header(member), session: session).id(session.presentationID)
                    }
                    if showsModules {
                        ModuleSettingsSections(
                            account: session.account, requestPage: session.request,
                            beginSubscription: { interval in
                                if case .empty = session.snapshot {
                                    session.chooseKit("create", preferredInterval: interval)
                                }
                            }, preferenceScope: scope, preferencesChanged: session.preferencesChanged, showShortcuts: {}
                        ).id(scope)
                    }
                    let display = AccountDisplay(session, devices: false)
                    AccountSurface(display: display, session: session).id(display.screen.rawValue).id(
                        session.presentationID)
                }
            }
            .onAppear { session.openPane(subscription: BrowserModules.accountTitle != nil) }
            .onDisappear { session.close() }
        }
        private static func header(_ member: ManagedMembership) -> AccountDisplay {
            var state = AccountDisplay(.header)
            state.name = member.currentDeviceName
            return state
        }
    }

    private struct PairingSurface: View {
        let session: AccountSession
        let flow: DevicePairing
        var body: some View {
            let state = AccountDisplay(flow)
            AccountSurface(display: state, session: session)
                .id(state.screen.rawValue + (state.copied ? ".copied" : ""))
                .task(id: ObjectIdentifier(flow)) { await flow.prepare() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)) { _ in
                    flow.interrupt()
                }
                .onDisappear { flow.interrupt() }
        }
    }

    struct AccountOverlay: View {
        let session: AccountSession
        @State private var contentHeight: CGFloat = 275
        var body: some View {
            ZStack {
                Color.black.opacity(0.28).ignoresSafeArea()
                Group {
                    if let checkout = session.checkout {
                        AccountSurface(display: AccountDisplay(.checkout), session: session, fixed: true)
                            .id(checkout.id).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 0) {
                                if let flow = session.pairing {
                                    PairingSurface(session: session, flow: flow).id(ObjectIdentifier(flow))
                                } else {
                                    let display = AccountDisplay(session, devices: true)
                                    AccountSurface(display: display, session: session).id(display.screen.rawValue).id(
                                        session.presentationID)
                                }
                            }.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { contentHeight = $0 }
                        }.padding(18)
                            .frame(maxWidth: 584)
                            .frame(height: min(560, max(190, contentHeight.rounded(.up) + 38)))
                    }
                }
                .background(Color(nsColor: .windowBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .shadow(color: .black.opacity(0.22), radius: 24)
                .padding(.horizontal, 24).padding(.top, 48).padding(.bottom, 12)
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
            }
        }
    }
#endif
