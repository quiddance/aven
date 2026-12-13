import AvenCore
import SwiftUI

#if AVEN_MODULES
    import AvenModuleABI
    import EidosBridge
    import EidosHost
#endif

/// A session lasts only while General is mounted. The parent owns navigation and account state.
struct ModuleSettingsSections: View {
    var account: ModuleAccount = .excluded
    let showShortcuts: () -> Void

    #if AVEN_MODULES
        @State private var registry: ModuleRegistry?
        @State private var active: [ActiveModule] = []
    #endif

    var body: some View {
        #if AVEN_MODULES
            VStack(alignment: .leading, spacing: 19) {
                ForEach(active, id: \.selfID) { module in
                    ForEach(Catalog.sections[module.id] ?? []) { section in
                        SettingsGroup(section.title) {
                            ModuleSurface(
                                module: module, index: section.index, account: account, showShortcuts: showShortcuts)
                        }
                    }
                }
            }
            .onChange(of: account, initial: true) {
                let session = registry ?? Catalog.makeRegistry()
                session.update(account: account, supportsShortcuts: true)
                if registry == nil { registry = session }
                active = session.active
            }
            .onDisappear {
                registry?.close()
                registry = nil
                active = []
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

    private enum Catalog {
        struct Section: Identifiable {
            let id: String
            let title: String
            let index: Int
        }

        struct Entry {
            let registration: ModuleRegistration
            let sections: [Section]
        }

        static let entries: [Entry] = (0..<aven_module_count_v1()).map { index in
            let info = aven_module_info_v1(index)
            let dependencies = (0..<info.dependency_count).map {
                String(cString: aven_module_dependency_v1(index, $0))
            }
            let registration = ModuleRegistration(
                id: String(cString: info.id), requires: dependencies,
                capabilities: ModuleCapabilities(rawValue: info.capabilities))
            let sections = (0..<info.section_count).map { offset in
                let position = info.first_section + offset
                let metadata = aven_general_info_v1(position)
                return Section(
                    id: String(cString: metadata.id), title: String(cString: metadata.title), index: position)
            }
            return Entry(registration: registration, sections: sections)
        }

        static let sections = Dictionary(
            entries.map { ($0.registration.id, $0.sections) }, uniquingKeysWith: { _, _ in [] })

        @MainActor static func makeRegistry() -> ModuleRegistry {
            ModuleRegistry(entries.map(\.registration)) { id in
                guard let index = entries.firstIndex(where: { $0.registration.id == id }),
                    let instance = aven_module_start_v1(index)
                else { return nil }
                return ModuleLifetime(
                    accountChanged: { aven_module_account_v1(instance, $0.rawValue) },
                    shutdown: { aven_module_stop_v1(instance) })
            }
        }
    }

    private struct ModuleSurface: NSViewRepresentable {
        @Environment(\.colorScheme) private var appearance
        let module: ActiveModule
        let index: Int
        let account: ModuleAccount
        let showShortcuts: () -> Void

        func makeNSView(context: Context) -> Container {
            Container(module: module, index: index)
        }

        func updateNSView(_ view: Container, context: Context) {
            view.host?.onIntent = { [weak module] data in
                if module?.intent(data) == .openShortcuts { showShortcuts() }
            }
            view.update(module.snapshot(dark: appearance == .dark, account: account))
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
