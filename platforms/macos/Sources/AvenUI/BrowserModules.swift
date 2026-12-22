import AvenCore

#if AVEN_MODULES
    import AvenModuleABI
#endif

@MainActor
enum BrowserModules {
    /// Browser services are started once per regular browser, independently of Settings.
    static func makeSubscription(
        provider: any ManagedProvider = managedProvider, monitor: Bool = false,
        sync: BrowserSync? = nil
    ) -> BrowserSubscription {
        #if AVEN_MODULES
            #if !DEBUG
                let provider = configuredIdentity(provider)
            #endif
            guard !AccountPolicy.primary.isEmpty, provider.availability != .excluded else {
                return BrowserSubscription()
            }
            let services = ModuleCatalog.entries.filter {
                $0.registration.capabilities.contains(.browserService) && $0.sections.isEmpty
            }.map(\.registration)
            let subscription = BrowserSubscription(
                provider: provider, modules: ModuleCatalog.makeRegistry(services), sync: sync,
                scope: { member in
                    guard let proof = member.checkpoint else { return nil }
                    return ModulePreferences.scope(identity: proof.identity, device: member.current.id)
                })
            if monitor { subscription.startMonitoring() }
            return subscription
        #else
            return BrowserSubscription()
        #endif
    }

    static var accountTitle: String? {
        #if AVEN_MODULES
            let matches = ModuleCatalog.entries.filter {
                $0.registration.id == AccountPolicy.primary
                    && $0.registration.capabilities.contains([.subscription, .accountStatus])
            }
            guard matches.count == 1 else { return nil }
            return matches.first?.sections.first?.title
        #else
            return nil
        #endif
    }
}

#if AVEN_MODULES
    enum ModuleCatalog {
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

        static func position(_ id: String, account: ModuleAccount) -> Int? {
            guard let index = entries.firstIndex(where: { $0.registration.id == id }) else { return nil }
            let position = aven_account_position_v1(index, account.status == .entitled ? 1 : 0)
            return position < 0 ? nil : Int(position)
        }

        static func registrations(accountPane: Bool) -> [ModuleRegistration] {
            entries.map(\.registration).filter {
                guard !$0.capabilities.contains(.browserService) else { return false }
                let needsAccount = !$0.capabilities.isDisjoint(with: [.accountStatus, .billing, .subscription])
                return needsAccount == accountPane
            }
        }

        @MainActor static func makeRegistry(_ registrations: [ModuleRegistration]) -> ModuleRegistry {
            ModuleRegistry(registrations) { id in
                guard let index = entries.firstIndex(where: { $0.registration.id == id }),
                    let instance = aven_module_start_v1(index)
                else { return nil }
                return ModuleLifetime(
                    accountChanged: { aven_module_account_v1(instance, $0.rawValue) },
                    shutdown: { aven_module_stop_v1(instance) })
            }
        }
    }
#endif
